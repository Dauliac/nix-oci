# Design

## Context

See proposal.md for motivation. The constraints that shape the approach:

- `nix/modules/_nixos-oci/base.nix` already sets `boot.isContainer = true`, so
  the evaluated system is already nspawn-shaped (no kernel, no initrd, no
  bootloader). It also sets `environment.defaultPackages = lib.mkForce [ ]`.
- `config.system.build.toplevel` is never referenced anywhere in the repo. The
  image root is `oci.container._output.rootFilesystem`, a buildEnv assembled by
  `nix/modules/_nixos-oci/root-filesystem/` from `package`, `dependencies` and
  `extraPackages`. nix2container then builds layers from that closure.
- The entrypoint, stop signal, working directory and declared volumes are all
  computed in one place: `oci.container._output.*` in
  `nix/modules/_nixos-oci/entrypoint/outputs.nix`. Those options are
  `readOnly`, so a second module cannot override them; the init branch has to
  live inside their `default` expressions.
- `nix/lib/eval-container.nix` is shared by the flake-parts path
  (`nix/modules/oci/containers/nixosConfig/eval.nix`) and the deploy path
  (`nix/modules/deploy/nix-oci/options/_containers/`). Anything not threaded
  through both diverges.
- The option tiers are explicit: Tier 1 options are declared once in
  `nix/modules/oci/containers/_options/`, listed in
  `nix/modules/_nixos-oci/container-options-namespace.nix` to appear as
  `oci.container.*` inside the NixOS eval, and forwarded by
  `eval-container.nix`. `mainService` is the closest precedent and is declared
  twice on purpose: `_options/main-service.nix` for the eval namespace and
  `nixosConfig/mainService.nix` for the user-facing surface.
- `hardening.readOnlyRootfs` defaults to `true` and `isRoot` to `false`, both at
  plain option-default priority, so a `mkDefault` from another module wins over
  them while an explicit user value does not.

## What the spike established

`lab/systemd-init/` is a self-contained flake plus a docker experiment matrix.
It settles D1 empirically. Results are reproducible with `./run-matrix.sh`;
per-cell logs land in `lab/systemd-init/logs/`.

**D1 is validated.** NixOS stage 2 boots from a nix2container image. Every
cell in the matrix reaches `starting systemd`, including the one with no extra
docker flags at all. The nix2container rootfs shape was never the obstacle,
which retires the design's largest stated risk.

**The feature premise holds.** In a passing cell: PID 1 is `systemd`, two units
with no designated `mainService` are both `active`, a `systemd.tmpfiles.rules`
directory exists, and a `system.activationScripts` marker file exists. Those
last two are exactly what `forbidden-options.nix` forbids today. Shutdown via
`SIGRTMIN+3` is orderly and completes in 1 second.

**The minimum docker configuration is modest.** Observed:

```
--tmpfs /run --tmpfs /tmp --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw
```

No added capabilities, no `--privileged`. The dividing line between a working
and a dead container is **cgroup write access**, not mount privileges.

**Adding `--cap-add SYS_ADMIN` makes things worse, not better.** With the
default capability set the system runs; with SYS_ADMIN added, systemd exits
255. This holds whether or not `specialfs` is neutralised, so it is not a
`specialfs` interaction. The practical consequence is a good one for this
project: systemd mode does **not** need a privileged container, and the
implementation must not be tempted to ask for one.

**A curated NixOS profile is the real deliverable, not just an entrypoint.**
A stock NixOS system boots but settles at `degraded`, with four failed units
and nine EPERM lines in the log. Each one traced to a concrete cause, and the
profile below reaches `running` with zero failed units and zero error lines:

| Setting | Failure it fixes |
|---|---|
| `boot.nixStoreMountOpts = [ ]` | two `mount: /nix/store: permission denied` from stage 2 |
| `environment.variables.container` | one `mount: /: permission denied` from stage 2 line 29 |
| `system.activationScripts.specialfs = mkForce ""` | six EPERM lines mounting `/dev`, `/proc`, `/run`, `/run/keys` |
| `security.enableWrappers = false` | `run-wrappers.mount` cannot mount a suid tmpfs |
| `services.nscd.enable = false` | `nscd.service` fails `217/USER` wanting CAP_SYS_ADMIN |
| `system.nssModules = mkForce [ ]` | required by a NixOS assertion once nscd is off |
| `systemd.oomd.enable = false` | `systemd-oomd` needs host cgroup pressure data |

**Two unresolved interactions, both real.** `setup-etc.pl` cannot create
`/etc/hostname` or `/etc/hosts` because the runtime bind-mounts them; nix-oci
already enumerates exactly those three files in
`oci.container.runtimeOverriddenEtcNames`, so the list is already there to
reuse. And disabling NSS modules removes `nss_systemd`, so `DynamicUser=`
services cannot resolve their generated users. That last one cuts against the
feature's own premise of reusing NixOS service modules and is tracked as an
open question below.

## Goals / Non-Goals

**Goals:**

- One toggle, no second set of options to remember. Setting `init = "systemd"`
  should be sufficient for a container that previously needed `mainService`.
- Keep the `"none"` path byte-identical. No shared code path may change
  behavior for containers that do not opt in.
- Keep one place computing the entrypoint, so a reader does not have to
  discover which of two modules won.
- Make the forbidden-option denylist a property of the `"none"` mode rather
  than of nix-oci, which is the scaling answer the thread asked for.

**Non-Goals:**

- Supporting a third init (s6, runit, tini). The enum leaves room; nothing in
  this change generalizes for it.
- Making systemd mode pass the same hardening checks as minimal mode. It
  cannot, and pretending otherwise is worse than stating the cost.
- Changing how layers are computed or how nix2container is invoked.

## Decisions

### D1. Run NixOS stage 2 as PID 1, not systemd directly

The entrypoint becomes `${config.system.build.toplevel}/init`, the same program
`systemd-nspawn` and `nixos-container` boot. Stage 2 sets up `/run`, runs the
activation script, then execs systemd.

Alternatives considered:

- Exec `${pkgs.systemd}/lib/systemd/systemd` directly with a pre-baked `/etc`.
  Rejected: activation never runs, so `system.activationScripts` and the NixOS
  `/etc` generation stay inert. That is half of what the thread asked for, and
  it would leave the denylist in place for exactly the options people cited.
- A generic supervisor (s6-overlay, tini plus a process list). Rejected: it
  does not reuse NixOS unit semantics, which is the whole value proposition of
  the project. A supervisor would be a third translation layer to maintain.

### D2. An enum `init`, not a boolean

`init = "none" | "systemd"` rather than `systemd.enable = true`. A boolean
would need a deprecation cycle the day a second init is supported, and reads
badly next to the existing `"none"` behavior, which is a real mode and not an
absence of configuration.

### D3. Declare the option the way `mainService` is declared

REVISED during implementation. The original plan said `_options/init.nix`
for a Tier 1 declaration plus one line in `container-options-namespace.nix`.
That was wrong and was reverted: files in `_options/` are imported wholesale
into the user-facing container submodule, so it surfaced a second, settable
`oci.containers.<name>.init` that nothing read. Setting it was silently
ignored while the user believed they had asked for systemd, which is the
exact failure this change exists to remove. The option is now declared
NixOS-only in `nix/modules/_nixos-oci/init/options.nix`, following the
`installNix` precedent, leaving `nixosConfig.init` as the single user-facing
spelling. What remains correct from the original plan: `nixosConfig/init.nix` for the user-facing
surface, a new argument on `evalContainerNixos` forwarded into
`oci.container.init`, and the same wiring in the deploy mirror
`options/_containers/nixos-config.nix`.

`init` is a plain user input, so it is cycle-safe to read from `containerConfig`
in `eval-container.nix`, unlike `user`, `name` and `entrypoint`.

Alternative considered: declare it only on the flake side. Rejected:
`forbidden-options.nix` and `entrypoint/outputs.nix` both run inside the NixOS
eval and both need to read it.

### D4. Flip the conflicting defaults, assert only on explicit conflict

`init = "systemd"` sets `isRoot` and `hardening.readOnlyRootfs` at `mkDefault`
priority to the values systemd needs. An explicitly set conflicting value is an
eval-time assertion naming the option.

This keeps the "simple toggle" promise while staying loud when the user really
did ask for a read-only root filesystem. Silently `mkForce`-ing a hardening
option the user wrote down would be the worst of both worlds.

Alternative considered: assert in both cases, so every systemd container
carries three lines instead of one. Rejected as hostile for the common case.

### D5. The init branch lives inside the existing `_output` defaults

REVISED during implementation, and this is the most important constraint in
the change. `_output.entrypoint` must NOT reference
`${config.system.build.toplevel}/init`. `_output` lives inside the NixOS
eval, and `system.build.toplevel` transitively contains the whole evaluated
system, so any in-eval reader of it closes an **infinite recursion**. This
was not theoretical: it reached CI and broke every systemd container.

The rule that replaced it: in-eval code gates on the plain `init` option and
never on `_output.initToplevel`; only the two image builders, which sit
outside the eval, may dereference the toplevel, and they substitute the
entrypoint there. `_output.entrypoint` returns `[ ]` under systemd.

With that correction, `_output.entrypoint` gains a first branch for
`init == "systemd"` ahead of the service-derived and explicit-entrypoint
branches; `_output.stopSignal` gains a
`SIGRTMIN+3` default for the same condition. The no-entrypoint assertion in
`entrypoint/outputs.nix` gains `init == "systemd"` as a satisfying condition.
Service adapters are untouched, and in systemd mode they cannot fire at all,
because `mainService` is rejected there. That rejection is not cosmetic.
Adapters key off `mainService` alone with no init gate, and set
`oci.container.stopSignal = mkDefault "SIGTERM"`. `_output.stopSignal`
consults `cfg.stopSignal` BEFORE the systemd branch, so permitting the
combination ships an image whose stop signal systemd does not read as a
shutdown request, and the container hangs until the runtime's kill timeout.
Rejecting the pair removes the bug at its source rather than ordering
priorities between an adapter default and a mode default.

### D6. Ship the toplevel as a closure-only layer

Add `nix2container.buildLayer { deps = [ config.system.build.toplevel ]; }` to
the image's `layers`, and point the entrypoint at the absolute store path.
`deps` includes a closure without rewriting anything into the image root.

The earlier version of this decision said to append the toplevel to
`oci.container.extraPackages`. That is wrong. `extraPackages` feeds
`_output.rootFilesystem`, a `buildEnv` with
`pathsToLink = [ "/bin" "/etc" "/home" "/root" "/tmp" "/var" "/lib" ]` and a
`postBuild` that **dereferences symlinks under `/etc`**. Routing the toplevel
through it would bake a copy of the system's `/etc` into the image, which
NixOS activation then tries to own at runtime. The spike's images carry no
pre-baked `/etc` at all and activation builds it correctly from scratch.

One wrinkle: `optimizeLayers` defaults to `false`, and the non-optimized path
passes only `copyToRoot` with no `layers` key, so `mkImageLayers`'s existing
`prependLayerDefs` hook is not reached for a default container.
`nix2container.buildImage` accepts `layers` and `copyToRoot` together, so
systemd mode adds the closure layer unconditionally rather than forcing users
to flip `optimizeLayers`.

### D7. Relax `environment.defaultPackages` by mode, in base.nix

`base.nix` currently sets it with `mkForce [ ]`, which cannot be overridden
from another module without a priority conflict. Rather than fight it, make
that line conditional on the mode in `base.nix` itself: `mkForce [ ]` for
`"none"`, plain `mkDefault [ ]` for `"systemd"`.

### D8. Backend setup belongs in the existing security emitter

`options/_containers/security.nix` already owns the mapping from hardening
options to run flags, including the `--read-only` and `--tmpfs=/tmp` pair.
The systemd-mode flags (podman `--systemd=always`, docker `--cgroupns=host`
plus writable `/run`) go there, next to the flags they interact with, instead
of into a new emitter that would have to be kept in sync.

The spike fixes the flag set: `--tmpfs /run`, `--tmpfs /tmp`,
`--cgroupns=host`, `-v /sys/fs/cgroup:/sys/fs/cgroup:rw`, and suppression of
`--read-only`. The emitter must **not** add `SYS_ADMIN`, which breaks systemd.

### D9. Declare containerhood in the image, not at the runtime

Set `environment.variables.container` in the init module. Stage 2 branches on
`$container` being non-empty, and docker sets nothing (podman and nspawn do),
so without this the image depends on who runs it. `_output.envVars` already
reads `config.environment.variables`, so this needs no emitter change at all.

Value: `"oci"` rather than `"docker"`. systemd classifies an unrecognised
value as `container-other`, which is accurate, and it avoids an image that
lies about its runtime when the same image is run under podman.

### D10. Stop stage 2 from touching the Nix store mount

Set `boot.nixStoreMountOpts = [ ]` at `mkDefault`. Stage 2 bind-mounts
`/nix/store` onto itself whenever the live mount options lack any entry of
that list, whose default is `[ "ro" "nosuid" "nodev" ]`. A container rootfs
has none of them, so stock stage 2 always attempts a mount it cannot perform.
The store is already immutable in an image, so nothing is lost.

### D11. Neutralise the `specialfs` activation snippet

Set `system.activationScripts.specialfs = lib.mkForce ""`. That snippet is
**unconditional** in nixpkgs, with no `boot.isContainer` guard, and mounts
`/dev`, `/dev/pts`, `/dev/shm`, `/proc`, `/run` and `/run/keys`. Under nspawn
this works because nspawn grants mount privileges in its own namespace. Under
an OCI runtime all six paths are already provided, so the snippet contributes
only EPERM noise.

### D12. Disable host-privileged units rather than granting capabilities

`init = "systemd"` sets `security.enableWrappers = false`,
`services.nscd.enable = false`, `system.nssModules = lib.mkForce [ ]` and
`systemd.oomd.enable = false`, all at `mkDefault` so a user can put any of
them back.

The alternative was to grant the capabilities those units ask for. The spike
rules it out: `--cap-add SYS_ADMIN` makes systemd exit 255. Disabling the
units is also the better outcome for a project whose pitch is hardened
containers, because systemd mode then runs under docker's default capability
set.

These belong in one `nix/modules/_nixos-oci/init/profile.nix` so the list has
a single home and each entry can carry the failure it prevents as a comment.

## Risks / Trade-offs

Revised against the spike. Resolved items are kept, marked, so a later reader
does not re-litigate them.

- **Image size regression.** Measured on the spike's two-unit system: a Nix
  closure of **0.81 GiB over 418 store paths**, which docker stores as
  **2.02 GiB** extracted. The two figures measure different things (nar closure
  versus docker's on-disk size) and the docs should quote the one a user
  actually feels, which is docker's. Either way this is roughly an order of
  magnitude above a minimal single-service image. Mitigation: opt-in only,
  stated in the docs before the usage example, and size-focused tests stay on
  `"none"` containers.
- **`DynamicUser=` services may not work.** D12 removes NSS modules, so
  `nss_systemd` is gone and dynamically allocated users cannot be resolved by
  name. Many modern NixOS service modules use `DynamicUser=`, so this partly
  undercuts the feature's own premise. Mitigation: none yet. This is the first
  thing to measure after the option surface lands, and it may force a different
  answer for `nscd` than D12's. Tracked as an open question.
- **`/etc/hostname` and `/etc/hosts` cannot be managed by NixOS.** The runtime
  bind-mounts them, so `setup-etc.pl` logs two failures on every boot.
  Mitigation: reuse the existing `oci.container.runtimeOverriddenEtcNames` list
  to switch the corresponding `environment.etc` entries off in systemd mode,
  so NixOS does not try. The list already names exactly these files.
- **Weaker hardening posture** (uid 0, writable root). Mitigation: D4's
  assertions make the user acknowledge it. Better than feared on one axis: the
  spike shows the **default** docker capability set suffices, so systemd mode
  does not need a privileged container.
- **RESOLVED: stage 2 may need writable paths the nix2container rootfs does
  not provide.** It does not. Stage 2 boots in every matrix cell, and
  activation builds `/etc` from scratch with no pre-baked copy.
- **RESOLVED: docker support may lag podman and need `--privileged`.** Docker
  works with four unprivileged flags. The remaining asymmetry is the reverse of
  what was assumed: podman is the **unverified** backend here, because it is
  not installed on the development machine.
- **`forbidden-options.nix` becoming conditional could regress the `"none"`
  path.** Unchanged. Keep an eval test asserting each forbidden option still
  fails in `"none"` mode, not only that it passes in `"systemd"` mode.
- **A nixpkgs bump could change stage 2 or the failing-unit set.** The D12
  profile is a snapshot of which units want privileges at one nixpkgs revision,
  so a bump can add a new one and silently reintroduce `degraded`. Mitigation:
  the BDD test must assert `systemctl is-system-running` reports `running`,
  not merely that the container is up. A new privileged unit then fails the
  test instead of quietly degrading the image.

## Migration Plan

No migration. `init` defaults to `"none"`, which is the existing behavior, and
no existing option changes meaning. Rollback is removing the opt-in from a
container definition.

## Open Questions

- **Does `DynamicUser=` survive D12?** Removing NSS modules is the documented
  NixOS route once `nscd` is off, but it may break the very service modules
  this feature exists to support. If it does, the alternatives are to keep
  `nscd` and accept one permanently failed unit plus a `degraded` system, or
  to patch the unit's capability request. This changes the D12 profile and one
  acceptance scenario, so it should be settled early in group 4 rather than
  deferred.
- **Can rootless podman run systemd mode without host cgroup delegation?**
  Unverified: podman is not installed on the development machine, so the whole
  podman half of D8 rests on documentation rather than observation. Someone
  with podman should re-run `lab/systemd-init/run-matrix.sh` with a podman
  ladder before the docs claim podman support.
