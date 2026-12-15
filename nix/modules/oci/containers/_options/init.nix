# Shared: init system for the container image.
#
# Selects what runs as PID 1. The default produces today's behaviour: a
# single generated entrypoint wrapper replaying one systemd unit's
# ExecStart, with no init system at all.
#
# See openspec/changes/systemd-init-container/design.md for why this is an
# enum rather than a boolean, and lab/systemd-init/ for the spike that
# established what "systemd" actually requires at runtime.
{ lib, ... }:
let
  example = "systemd";
in
{
  options.init = lib.mkOption {
    type = lib.types.enum [
      "none"
      "systemd"
    ];
    default = "none";
    description = ''
      Which init system the image runs as PID 1.

      - `"none"`: no init system. nix-oci derives a single entrypoint
        wrapper from `mainService`, or uses an explicit `entrypoint` or
        `package`. NixOS options that depend on an init system
        (`system.activationScripts`, `systemd.tmpfiles`, timers, socket
        units) do nothing, and are rejected at eval time by
        `forbidden-options.nix`. This is the minimal, hardened shape and
        the recommended default for production.

      - `"systemd"`: the image runs the evaluated NixOS system's own init
        as PID 1, which performs activation and then hands off to systemd.
        Activation scripts, tmpfiles rules, timers and multi-unit services
        work as they do on NixOS, and `mainService` becomes optional.

        The cost is real and deliberate. The image carries the full system
        closure, so it is roughly an order of magnitude larger. It runs as
        uid 0 with a writable root filesystem, so `isRoot` and
        `hardening.readOnlyRootfs` defaults flip accordingly. The runtime
        also needs a writable cgroup hierarchy. Use it for containers that
        genuinely need several coordinated units, and for integration-test
        containers that exercise real NixOS units.
    '';
    inherit example;
  };
}
