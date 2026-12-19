# Container nixosConfig.init option
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  config.perSystem =
    { ... }:
    {
      oci.perContainer =
        { ... }:
        {
          options.nixosConfig.init = mkOption {
            type = types.enum [
              "none"
              "systemd"
            ];
            description = ''
              Which init system this container runs as PID 1.

              `"none"` is the default and is today's behaviour: no init
              system, a single entrypoint derived from `mainService`, and
              eval-time rejection of NixOS options that need an init system.

              `"systemd"` runs the evaluated NixOS system's own init as PID 1,
              so activation scripts, tmpfiles rules and multi-unit services
              work, and `mainService` becomes optional. The image is much
              larger, runs as uid 0 with a writable root filesystem, and needs
              a writable cgroup hierarchy at runtime.

              Declared here for the user-facing surface; the canonical option
              lives in `_options/init.nix` and is forwarded into the NixOS
              evaluation as `oci.container.init`.
            '';
            default = "none";
            example = "systemd";
          };
        };
    };
}
