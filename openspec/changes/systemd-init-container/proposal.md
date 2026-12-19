## Why

nix-oci images have no PID 1. `nixosConfig.mainService` is translated into a
generated entrypoint wrapper that replays one systemd unit's `preStart`,
`ExecStartPre` and `ExecStart`, so anything whose semantics live outside a
single `ExecStart` is silently inert: `system.activationScripts`,
`systemd.tmpfiles`, timers, socket units, and services that coordinate several
units (nginx with `enableACME` is the canonical example).
`nix/modules/_nixos-oci/forbidden-options.nix` converts that into eval-time
assertions, which is honest but unconditional, and it is a denylist that has to
grow every time nixpkgs moves work into activation or tmpfiles.

Raised in the r/NixOS thread (https://github.com/Dauliac/nix-oci/issues/33):
"Maybe the init system should be optional", and the scaling objection
"forbidden-options.nix as a growing denylist seems hard to scale". The nixpkgs
machinery for a non-booting, nspawn-shaped NixOS system already exists and
`boot.isContainer = true` is already set in `nix/modules/_nixos-oci/base.nix`;
what is missing is shipping `config.system.build.toplevel` into the image and
making it PID 1.

## What Changes

- New Tier 1 option `init`, an enum `"none"` (default, today's behavior) or
  `"systemd"`, declared in `nix/modules/oci/containers/_options/init.nix`,
  surfaced to users as `nixosConfig.init` via a new
  `nix/modules/oci/containers/nixosConfig/init.nix`, mounted into the NixOS eval
  by adding one line to `nix/modules/_nixos-oci/container-options-namespace.nix`,
  and threaded through `nix/lib/eval-container.nix` plus the deploy-side mirror
  `nix/modules/deploy/nix-oci/options/_containers/nixos-config.nix`.
- New NixOS-side module directory `nix/modules/_nixos-oci/init/` that, when
  `init == "systemd"`, sets `oci.container._output.entrypoint` to
  `[ "${config.system.build.toplevel}/init" ]`, adds the toplevel closure to the
  image contents, sets `stopSignal` to `SIGRTMIN+3`, and relaxes
  `environment.defaultPackages`.
- `forbidden-options.nix` assertions for `system.activationScripts`,
  `systemd.tmpfiles.rules` and `systemd.tmpfiles.settings` become conditional on
  `init == "none"`. The `networking.firewall` and `security.apparmor` assertions
  stay unconditional in both modes because they are host kernel concerns.
- `mainService` becomes optional when `init == "systemd"`: the no-entrypoint
  assertion in `nix/modules/_nixos-oci/entrypoint/outputs.nix` is satisfied by
  the init entrypoint.
- `init = "systemd"` flips the defaults of `isRoot` and
  `hardening.readOnlyRootfs` to the values systemd as PID 1 requires (both
  currently point the other way: `readOnlyRootfs` defaults to `true`, `isRoot`
  to `false`), and asserts only when a user explicitly set a conflicting value.
  See design.md decision D4.
- Deploy emitters gain the runtime setup systemd PID 1 needs: podman
  `--systemd=always`, docker `--cgroupns=host` plus the `/run` and `/tmp` tmpfs
  mounts, emitted from `nix/modules/deploy/nix-oci/options/_containers/security.nix`
  and the Quadlet path.
- Service adapters keep working unchanged in `"none"` mode and are bypassed in
  `"systemd"` mode, where the unit runs as itself.
- BDD test `nix/modules/oci/containers/_tests/init/systemd.test.nix` with a
  matching example under `examples/flake/nixos-containers/`, exercising a
  container whose service needs tmpfiles and a second unit.
- Docs: `docs/content/reference/container-init.md`, plus the honest size and
  privilege tradeoff, and a pointer from the comparison pages that currently
  claim "no init system" without qualification.

## Capabilities

### New Capabilities
- `container/init-system`: how a container image chooses its PID 1, what NixOS
  mechanisms each choice makes available, and which option combinations are
  coherent with it.

### Modified Capabilities
None. No existing spec under `openspec/specs/` describes entrypoint derivation
or the forbidden-option denylist, so there is no delta to write against them.

## Impact

- Non-breaking and opt-in. `init` defaults to `"none"`, which is the current
  code path byte for byte, and stays the recommended production shape.
- Image size in `"systemd"` mode grows by the systemd closure and the full
  toplevel, which is a large regression against nix-oci's minimal-image claim.
  This is why it is a toggle and why the docs state the cost.
- Hardening posture in `"systemd"` mode is weaker by construction: uid 0,
  writable root filesystem, and a cgroup-writable container. The coherence
  assertions make that explicit rather than letting it fail at runtime.
- Touches `nix/lib/eval-container.nix`, which both the flake-parts and deploy
  paths share, so the option has to be threaded in both or the two paths
  diverge.
- Unlocks the integration-test-container workflow (one container per target,
  real units inside), which the repo's BDD VM harness can consume.
