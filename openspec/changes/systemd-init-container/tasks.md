# Tasks

## 1. Feasibility spike

- [x] 1.1 Prove NixOS stage 2 boots from a nix2container image before any option plumbing: hand-write a throwaway flake that builds an image whose entrypoint is `${config.system.build.toplevel}/init` for a one-unit NixOS config with `boot.isContainer = true`, run it under rootful podman with `--systemd=always`, and verify `systemctl is-system-running` reports `running` or `degraded` and the unit is `active`
- [x] 1.2 Record in `design.md` under Decisions the writable paths stage 2 actually needed (`/run`, `/etc`, `/var`, cgroup) and whether docker needed anything podman did not; verify by diffing the recorded list against the flags the spike used

## 2. Option surface

- [x] 2.1 PLAN DRIFT: declared NixOS-only in `nix/modules/_nixos-oci/init/options.nix`, NOT in `_options/`, because `_options/` is imported into the user-facing submodule and would surface a dead settable option. Declares `options.init` as `types.enum [ "none" "systemd" ]` with default `"none"`; verify `nix eval .#checks` still evaluates and an invalid value fails with a type error naming both accepted values
- [x] 2.2 PLAN DRIFT: NOT added to `tier1Files`. The namespace file now carries an explicit comment saying init is declared NixOS-only instead. Originally: verify `oci.container.init` is readable from a module inside the container's NixOS eval
- [x] 2.3 Create `nix/modules/oci/containers/nixosConfig/init.nix` declaring the user-facing `nixosConfig.init` option, mirroring `nixosConfig/mainService.nix`; verify the option appears in the generated option docs
- [x] 2.4 Thread `init` through `evalContainerNixos` in `nix/lib/eval-container.nix` (new argument, forwarded into the `oci.container` attrset) and pass it from `nix/modules/oci/containers/nixosConfig/eval.nix`; verify a container setting `nixosConfig.init = "systemd"` is observed as `oci.container.init == "systemd"` inside the eval
- [x] 2.5 Pass `init` from the deploy path in `nix/modules/deploy/nix-oci/options/_containers/nixos-config.nix` so both callers of `evalContainerNixos` agree; verify by evaluating the same container definition through the flake-parts and deploy paths and comparing the resolved `oci.container.init`

## 3. Init entrypoint and image contents

- [x] 3.1 Create `nix/modules/_nixos-oci/init/outputs.nix` adding `nix2container.buildLayer { deps = [ config.system.build.toplevel ]; }` to the image `layers` when `init == "systemd"`, in both `nix/lib/oci.nix`'s image builder and `nix/modules/deploy/nix-oci/options/_containers/image.nix`; verify the toplevel is in the image closure AND that no `/etc` is pre-baked (design D6 explains why `extraPackages` is the wrong route); verify it works with `optimizeLayers = false`, which is the default
- [x] 3.2 Add an `init == "systemd"` branch to `_output.entrypoint` in `nix/modules/_nixos-oci/entrypoint/outputs.nix`, ahead of the service-derived and explicit branches; verify the built image config `Entrypoint` is the toplevel `init` path, and that a `"none"` container's entrypoint is unchanged
- [x] 3.3 Add the `SIGRTMIN+3` default to `_output.stopSignal` for `init == "systemd"`, keeping an explicit `stopSignal` winning, and extend `validSignals` to accept it; verify the image config `StopSignal` for the three cases (systemd default, systemd with explicit signal, `"none"`)
- [x] 3.5 Create `nix/modules/_nixos-oci/init/profile.nix` applying the design D12 profile at `mkDefault` when `init == "systemd"`: `boot.nixStoreMountOpts = [ ]`, `environment.variables.container = "oci"`, `system.activationScripts.specialfs = mkForce ""`, `security.enableWrappers = false`, `services.nscd.enable = false`, `system.nssModules = mkForce [ ]`, `systemd.oomd.enable = false`, each with a comment naming the failure it prevents; verify a built image boots to `systemctl is-system-running` reporting `running` with zero failed units, matching `lab/systemd-init` variant `image-profile`
- [x] 3.6 Switch the `environment.etc` entries named by `oci.container.runtimeOverriddenEtcNames` off in systemd mode so `setup-etc.pl` stops failing on the runtime's bind-mounted `/etc/hostname` and `/etc/hosts`; verify the container boots with no `could not create symlink` lines in its log
- [ ] 3.7 Resolve design.md's `DynamicUser=` open question before relying on 3.5: build a container with a `DynamicUser = true` service under `init = "systemd"` and check whether it starts with `system.nssModules` forced empty; if it does not, revisit the `nscd` entry of the D12 profile and record the outcome in design.md
- [x] 3.4 Make `environment.defaultPackages` in `nix/modules/_nixos-oci/base.nix` conditional on the mode (`mkForce [ ]` for `"none"`, `mkDefault [ ]` for `"systemd"`) per design D7; verify a `"none"` container's `rootFilesystem` closure size is unchanged and a `"systemd"` container can still override the list

## 4. Conditional guards and coherence assertions

- [x] 4.1 Make the `system.activationScripts`, `systemd.tmpfiles.rules` and `systemd.tmpfiles.settings` assertions in `nix/modules/_nixos-oci/forbidden-options.nix` conditional on `init == "none"`, leaving the firewall and AppArmor assertions unconditional; verify each of the five still fails in `"none"` mode and only the first three pass in `"systemd"` mode
- [x] 4.2 Satisfy the no-entrypoint assertion in `nix/modules/_nixos-oci/entrypoint/outputs.nix` when `init == "systemd"`; verify a container with two services, no `mainService`, no `entrypoint` and no `package` builds, and that the same container with `init = "none"` still fails with the existing message
- [x] 4.3 Flip the `isRoot` and `hardening.readOnlyRootfs` defaults at `mkDefault` priority when `init == "systemd"` per design D4; verify a container setting only `init = "systemd"` resolves to `isRoot = true` and `readOnlyRootfs = false`
- [x] 4.4 Add the two coherence assertions for explicitly conflicting `isRoot = false` and `hardening.readOnlyRootfs = true`, each naming the option and the required value; verify both messages via eval tests, and that neither fires when the options are left at their defaults
- [ ] 4.5 Add the eval-level test file covering tasks 4.1 to 4.4 under `nix/modules/oci/containers/_tests/init/` following the existing `_tests` conventions, and additionally assert the group 2 forwarding that has no other home: that a container setting `nixosConfig.init = "systemd"` is observed as `oci.container.init == "systemd"` inside the NixOS eval, and that the flake-parts and deploy paths resolve it identically; verify the whole file passes and that removing any one guard makes exactly one scenario fail

## 5. Deploy backend runtime setup

- [ ] 5.1 Emit the systemd-mode run flags from `nix/modules/deploy/nix-oci/options/_containers/security.nix` per design D8: docker gets exactly `--tmpfs /run --tmpfs /tmp --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw` with `--read-only` suppressed and NO added capabilities, podman gets `--systemd=always`; verify the emitted argument list against `lab/systemd-init/FINDINGS.md`, and add a regression assertion that `SYS_ADMIN` is never emitted, because the spike showed it makes systemd exit 255
- [ ] 5.2 Emit the equivalent Quadlet keys so the declarative path matches the imperative one; verify by generating both for the same container and diffing the resulting settings
- [ ] 5.3 Guard the opposite hazard to the one originally anticipated: the spike showed docker runs systemd mode with four unprivileged flags, so add an assertion that no `init = "systemd"` container is ever emitted with `SYS_ADMIN` or `--privileged`, because granting SYS_ADMIN makes systemd exit 255; verify the assertion fires when a user sets `hardening.capabilities` to add `SYS_ADMIN` alongside `init = "systemd"`
- [ ] 5.4 Document the emitted flags in the deploy reference page alongside the existing hardening flag table; verify the documented flags match the emitter output

## 6. Runtime behavior test and example

- [x] 6.1 Add `examples/flake/nixos-containers/with-systemd-init-cst-01.nix` declaring a container with `init = "systemd"`, two units and one `systemd.tmpfiles.rules` entry; verify the example builds standalone
- [ ] 6.2 PARTIAL: `nix/modules/oci/containers/_tests/init/systemd.test.nix` exists with three `level = "inspect"` specs proving the image is systemd-shaped. Still owed, the `level = "deploy"` variant referencing that example via `exampleFile`, asserting `systemctl is-system-running` reports `running` (not `degraded`, which is what catches a nixpkgs bump introducing a new privileged unit), PID 1 is systemd, both units are `active`, the tmpfiles directory exists, and the container stops without hitting the backend stop timeout; verify the test passes in the VM harness
- [ ] 6.3 Add a scenario to the same test asserting an activation-script marker file exists inside the running container; verify it fails when the activation branch from task 4.1 is reverted

## 7. Documentation

- [x] 7.1 Write the init-mode guide covering the two modes, with the size cost and the uid 0 plus writable root filesystem requirements stated before the usage example, and the integration-test-container use case; verify by building the docs site and following the documented example end to end. PLAN DRIFT: landed as `docs/content/how-to/systemd-containers.md`, a Diataxis how-to, not `docs/content/reference/container-init.md`. "How do I create one" is a working-toward-a-goal question, and `docs/content/reference/` holds only autogenerated option pages
- [x] 7.2 Qualify the unconditional "no init system" statements in `nix/modules/_nixos-oci/forbidden-options.nix`, `nix/modules/oci/containers/nixosConfig/modules.nix`, `nix/modules/deploy/nix-oci/options/_containers/nixos-config.nix` and the comparison pages under `docs/content/`; verify by grepping for "no init system" and confirming each remaining occurrence is mode-scoped
- [ ] 7.3 Record the rootless podman answer from design.md Open Questions in the reference page once known; verify the documented requirement matches what the test harness actually needs

## 8. Integration check

- [ ] 8.1 Force every check's `drvPath` across the flake and confirm no `"none"` container's image derivation hash changed relative to the merge base; verify with a scripted comparison of derivation paths before and after the branch
- [ ] 8.2 Run the repo's own gates (`task` targets for fix, lint, build and test, as declared in `Taskfile.yaml`); verify all pass with no new warnings

## Workflow follow-up

- Archive the change once the review requirements are satisfied, merging the `container/init-system` delta into `openspec/specs/`.
- Close GitHub issue #33 referencing the merged pull request.
