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

`_options/init.nix` for the Tier 1 declaration, one line added to
`container-options-namespace.nix`, `nixosConfig/init.nix` for the user-facing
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

`_output.entrypoint` gains a first branch for `init == "systemd"` ahead of the
service-derived and explicit-entrypoint branches; `_output.stopSignal` gains a
`SIGRTMIN+3` default for the same condition. The no-entrypoint assertion in
`entrypoint/outputs.nix` gains `init == "systemd"` as a satisfying condition.
Service adapters are untouched: in systemd mode their `mainService` derivation
is simply not consulted for the entrypoint.

### D6. Ship the toplevel through the existing dependency collector

`config.system.build.toplevel` is appended to `oci.container.extraPackages` (the
documented extension point that performance, gpu, nix-support and the service
adapters already use), so the toplevel closure lands in the image through the
unchanged `root-filesystem` collector and the unchanged layer strategy. The
entrypoint then references the absolute store path, so nothing has to be
symlinked into `/bin`.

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

## Risks / Trade-offs

- **Image size regression.** The toplevel closure plus systemd is large
  compared to a minimal single-process image. Mitigation: opt-in only,
  documented up front, and the existing size-focused tests only run against
  `"none"` containers.
- **Weaker hardening posture by construction** (uid 0, writable root, writable
  cgroup). Mitigation: D4's assertions make the user acknowledge it, and the
  docs state it before the usage example.
- **Stage 2 may need writable paths the nix2container rootfs does not provide.**
  The image root is a buildEnv symlink farm plus the store, not a conventional
  filesystem tree. Mitigation: this is the first thing the implementation
  should prove, before any option plumbing. The task breakdown puts a
  throwaway spike first for that reason.
- **Docker support may lag podman.** podman has first-class systemd container
  support; docker needs more manual cgroup and tmpfs handling and may need
  `--privileged` on some hosts. Mitigation: if docker cannot be made to work
  without `--privileged`, emit an assertion naming the backend rather than
  shipping a configuration that only appears to work.
- **`forbidden-options.nix` becoming conditional could regress the `"none"`
  path.** Mitigation: keep an eval test asserting each forbidden option still
  fails in `"none"` mode, not only that it passes in `"systemd"` mode.
- **A nixpkgs bump could change stage 2's container assumptions.** Mitigation:
  the BDD test boots the image, so a break shows up as a failing test rather
  than a silently inert container.

## Migration Plan

No migration. `init` defaults to `"none"`, which is the existing behavior, and
no existing option changes meaning. Rollback is removing the opt-in from a
container definition.

## Open Questions

- Whether rootless podman can run systemd mode without host-level cgroup
  delegation setup, or whether the docs have to require a rootful backend. This
  does not change the option surface or the task breakdown, only a paragraph in
  the reference page and possibly one more assertion.
