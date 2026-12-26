## Purpose

Define how a container image chooses its PID 1, which NixOS mechanisms each
choice makes available, and which option combinations are coherent with that
choice, so that NixOS modules depending on activation, tmpfiles or several
coordinated units are either supported or rejected explicitly instead of
silently doing nothing.

## ADDED Requirements

### Requirement: Init mode selection

The system SHALL expose a per-container option `init` accepting `"none"` or
`"systemd"`, defaulting to `"none"`. The option SHALL be surfaced to users as
`nixosConfig.init` and SHALL be readable inside the container's NixOS
evaluation.

#### Scenario: Default is the existing single-process behavior
- **WHEN** a container is declared without setting `init`
- **THEN** the option evaluates to `"none"` and the built image entrypoint is identical to the entrypoint built before this change for the same declaration.

#### Scenario: Mode is visible to the NixOS evaluation
- **WHEN** `nixosConfig.init = "systemd"` is set
- **THEN** modules evaluated for that container read `oci.container.init == "systemd"`.

#### Scenario: Invalid mode is rejected at eval time
- **WHEN** `nixosConfig.init = "s6"` is set
- **THEN** evaluation fails with an option type error naming the accepted values.

### Requirement: systemd as PID 1

With `init = "systemd"`, the image SHALL run the evaluated NixOS system's init
as PID 1, so that stage 2 performs activation and then hands off to systemd,
and the image SHALL contain that system closure.

#### Scenario: Entrypoint is the NixOS system init
- **WHEN** a container is built with `init = "systemd"`
- **THEN** the image entrypoint is the `init` program of the container's evaluated NixOS system closure, and that closure is present in the image.

#### Scenario: Units reach active state
- **WHEN** the image is started with its backend's systemd support enabled
- **THEN** PID 1 is systemd and every unit enabled by the container's NixOS modules reaches `active`.

### Requirement: Init-dependent NixOS mechanisms become available

With `init = "systemd"`, the eval-time assertions that forbid
`system.activationScripts`, `systemd.tmpfiles.rules` and
`systemd.tmpfiles.settings` SHALL NOT apply, and those mechanisms SHALL take
effect at container start. With `init = "none"` the assertions SHALL apply
unchanged.

#### Scenario: tmpfiles rules are applied
- **WHEN** a container sets `init = "systemd"` and declares a `systemd.tmpfiles.rules` entry creating a directory
- **THEN** the build succeeds and the directory exists inside the running container.

#### Scenario: Activation scripts run
- **WHEN** a container sets `init = "systemd"` and declares a `system.activationScripts` entry writing a marker file
- **THEN** the build succeeds and the marker file exists inside the running container.

#### Scenario: Assertions still fire without an init system
- **WHEN** a container leaves `init` at `"none"` and declares `systemd.tmpfiles.rules`
- **THEN** evaluation fails with the existing forbidden-option message.

### Requirement: Host kernel options stay forbidden in every init mode

Options whose effect belongs to the host kernel rather than the container
SHALL remain rejected regardless of init mode, specifically
`networking.firewall.enable` and `security.apparmor.enable`.

#### Scenario: Firewall is still refused under systemd init
- **WHEN** a container sets `init = "systemd"` and `networking.firewall.enable = true`
- **THEN** evaluation fails with the existing firewall forbidden-option message.

#### Scenario: AppArmor is still refused under systemd init
- **WHEN** a container sets `init = "systemd"` and `security.apparmor.enable = true`
- **THEN** evaluation fails with the existing AppArmor forbidden-option message.

### Requirement: mainService and entrypoint are rejected under systemd init

With `init = "systemd"`, a container SHALL build without `mainService`,
`entrypoint` or `package` being set, because the init entrypoint is itself a
runnable entrypoint. `mainService` and an explicit `entrypoint` SHALL be
rejected in that mode rather than silently ignored, because each designates a
single main program that an init system does not have. With `init = "none"` at
least one of those SHALL still be required.

#### Scenario: Multi-unit container with no designated main service
- **WHEN** a container sets `init = "systemd"` and enables two services in `nixosConfig.modules` without setting `mainService`
- **THEN** the build succeeds and both services run in the started container.

#### Scenario: mainService is rejected, not silently degraded
- **WHEN** a container sets both `init = "systemd"` and `mainService`
- **THEN** evaluation fails with a message naming both options, rather than building an image whose stop signal came from the service adapter.

#### Scenario: Explicit entrypoint is rejected, not silently ignored
- **WHEN** a container sets both `init = "systemd"` and `entrypoint`
- **THEN** evaluation fails, rather than building an image where the explicit entrypoint is replaced by the system's init.

#### Scenario: A package may still be shipped without being run
- **WHEN** a container sets `init = "systemd"` and `package`
- **THEN** the build succeeds and the package is present in the image, since shipping a program without designating it as PID 1 is legitimate.

#### Scenario: Requirement is unchanged without an init system
- **WHEN** a container leaves `init` at `"none"` and sets none of `mainService`, `entrypoint` or `package`
- **THEN** evaluation fails with the existing no-entrypoint message.

### Requirement: Coherence with identity and filesystem options

With `init = "systemd"`, the defaults of `isRoot` and
`hardening.readOnlyRootfs` SHALL become the values systemd as PID 1 requires,
namely uid 0 and a writable root filesystem. An explicitly set conflicting
value SHALL be rejected at eval time with a message naming the option and the
value required.

#### Scenario: Defaults flip so the toggle alone is enough
- **WHEN** a container sets only `init = "systemd"` and does not set `isRoot` or `hardening.readOnlyRootfs`
- **THEN** the build succeeds, the container runs as uid 0, and the emitted runtime configuration does not mark the root filesystem read-only.

#### Scenario: Explicit non-root user is rejected
- **WHEN** a container sets `init = "systemd"` and `isRoot = false`
- **THEN** evaluation fails with a message naming `isRoot` and stating that systemd as PID 1 requires uid 0.

#### Scenario: Explicit read-only root filesystem is rejected
- **WHEN** a container sets `init = "systemd"` and `hardening.readOnlyRootfs = true`
- **THEN** evaluation fails with a message naming `hardening.readOnlyRootfs` and stating that activation needs a writable root filesystem.

#### Scenario: Defaults are untouched without an init system
- **WHEN** a container leaves `init` at `"none"`
- **THEN** `isRoot` defaults to `false` and `hardening.readOnlyRootfs` defaults to `true`, as before this change.

### Requirement: Graceful stop signal matches systemd PID 1

With `init = "systemd"` and no explicit `stopSignal`, the image stop signal
SHALL be the signal systemd interprets as an orderly shutdown request rather
than `SIGTERM`. An explicit `stopSignal` SHALL still win.

#### Scenario: Default stop signal under systemd init
- **WHEN** a container is built with `init = "systemd"` and no `stopSignal`
- **THEN** the image configuration declares `SIGRTMIN+3` as its stop signal.

#### Scenario: Container shuts down in an orderly way
- **WHEN** the running container is stopped through its backend
- **THEN** systemd stops its units and the container exits without being killed by the backend's stop timeout.

#### Scenario: Explicit stop signal is preserved
- **WHEN** a container sets `init = "systemd"` and `stopSignal = "SIGINT"`
- **THEN** the image configuration declares `SIGINT`.

### Requirement: A systemd-mode container reaches a fully started state

A container built with `init = "systemd"` SHALL boot to a fully started
systemd with no failed units, rather than to a partially started or degraded
state. Units that require privileges an OCI runtime does not grant SHALL be
disabled by default rather than left to fail.

#### Scenario: System reports itself fully running
- **WHEN** an `init = "systemd"` container is started with its documented runtime configuration and systemd has settled
- **THEN** `systemctl is-system-running` reports `running`, and `systemctl list-units --state=failed` lists nothing.

#### Scenario: Boot log is free of permission errors
- **WHEN** the same container's startup log is inspected
- **THEN** it contains no `permission denied` mount failures and no `could not create symlink` lines.

#### Scenario: A newly privileged upstream unit is caught, not absorbed
- **WHEN** a nixpkgs update introduces a unit that requires privileges the runtime does not grant
- **THEN** the acceptance test fails because the system reports `degraded` rather than passing with a silently broken unit.

#### Scenario: Defaults remain overridable
- **WHEN** a project re-enables one of the units the systemd profile disables
- **THEN** its setting wins over the profile's default.

### Requirement: Deploy backends emit the runtime setup systemd needs

Deploy emitters SHALL produce, for `init = "systemd"` containers, the
backend-specific runtime configuration that lets systemd run as PID 1, and
SHALL produce equivalent configuration in both the imperative run invocation
and the generated Quadlet.

#### Scenario: podman invocation enables systemd mode
- **WHEN** an `init = "systemd"` container is deployed with the podman backend
- **THEN** the emitted run invocation enables podman's systemd container support and does not pass a read-only root filesystem flag.

#### Scenario: docker invocation gets the required cgroup and tmpfs setup
- **WHEN** an `init = "systemd"` container is deployed with the docker backend
- **THEN** the emitted run invocation declares the cgroup namespace and the writable `/run` and `/tmp` mounts systemd requires.

#### Scenario: No additional capabilities are granted
- **WHEN** an `init = "systemd"` container is deployed with any backend
- **THEN** the emitted invocation grants no Linux capabilities beyond the runtime default and does not request a privileged container.

#### Scenario: Quadlet matches the run invocation
- **WHEN** the same container is emitted as a Quadlet unit
- **THEN** the Quadlet declares the equivalent settings in the same order as the run invocation.

### Requirement: The cost of systemd init is declared, not discovered

Because `init = "systemd"` increases image size and weakens the container's
hardening posture, `"none"` SHALL remain the default, and the documentation
SHALL state the size cost and the privilege requirements before the usage
example.

#### Scenario: Reference documentation states the tradeoff
- **WHEN** a reader consults the container init reference page
- **THEN** it states that `"systemd"` images are larger, run as uid 0 with a writable root filesystem, and that `"none"` is the recommended production default.

#### Scenario: Claims about having no init system are qualified
- **WHEN** a reader consults project pages that state nix-oci containers have no init system
- **THEN** those statements are qualified by the available `init = "systemd"` mode.
