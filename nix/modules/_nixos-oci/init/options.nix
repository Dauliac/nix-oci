# Init system for the container image: which process runs as PID 1.
#
# Declared HERE rather than in oci/containers/_options/ on purpose. Files in
# _options/ are imported wholesale into the user-facing container submodule
# (perContainer.nix, deploy containers.nix) AND mounted into the NixOS eval.
# That would surface a second, settable `oci.containers.<name>.init` that
# nothing reads: setting it would be silently ignored while the user believed
# they had asked for systemd, which is exactly the silent-wrong state this
# feature exists to remove.
#
# `nixosConfig.init` is the single user-facing spelling. Same pattern as
# oci.container.installNix in nix-support/options.nix.
{ lib, ... }:
{
  options.oci.container.init = lib.mkOption {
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
        (`system.activationScripts`, `systemd.tmpfiles`) do nothing, and are
        rejected at eval time by `forbidden-options.nix`. Timers and socket
        units are not rejected, they never run, because nothing
        starts them. This is the minimal, hardened shape and
        the recommended default for production.

      - `"systemd"`: the image runs the evaluated NixOS system's own init
        as PID 1, which performs activation and then hands off to systemd.
        Activation scripts, tmpfiles rules, timers and multi-unit services
        work as they do on NixOS. `mainService` is rejected in this mode:
        systemd runs the units and none of them is "the" entrypoint, and a
        service adapter would otherwise apply a single-process stop signal
        that systemd does not treat as a shutdown request.

        The cost is real and deliberate. The image carries the full system
        closure, so it is roughly an order of magnitude larger. It runs as
        uid 0 with a writable root filesystem, so `isRoot` and
        `hardening.readOnlyRootfs` defaults flip accordingly. The runtime
        also needs a writable cgroup hierarchy. Use it for containers that
        genuinely need several coordinated units, and for integration-test
        containers that exercise real NixOS units.
    '';
    example = "systemd";
  };
}
