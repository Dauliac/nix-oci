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
        { config, ... }:
        {
          # systemd as PID 1 needs uid 0 and a writable root filesystem, and
          # both defaults point the other way. Flip them at mkDefault so the
          # toggle alone is enough; an explicitly conflicting value still
          # wins here and is then rejected by forbidden-options.nix, rather
          # than being silently overridden.
          config = lib.mkIf (config.nixosConfig.init == "systemd") {
            isRoot = lib.mkDefault true;
            hardening.readOnlyRootfs = lib.mkDefault false;
          };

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
              work, and `mainService` is rejected because no single unit is
              "the" entrypoint. The image is much
              larger, runs as uid 0 with a writable root filesystem, and needs
              a writable cgroup hierarchy at runtime.

              This is the canonical user-facing spelling. It is forwarded
              into the NixOS evaluation as `oci.container.init`, declared in
              `nix/modules/_nixos-oci/init/options.nix`.
            '';
            default = "none";
            example = "systemd";
          };
        };
    };
}
