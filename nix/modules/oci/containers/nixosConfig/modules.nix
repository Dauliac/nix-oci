# Container nixosConfig.modules option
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
          options.nixosConfig.modules = mkOption {
            type = types.listOf types.unspecified;
            description = ''
              NixOS modules to evaluate for this container.

              These modules are evaluated with `boot.isContainer = true` and
              the resulting config files, packages, users/groups, and entrypoint
              are extracted into the container image.

              With the default `init = "none"` there is no init system, so
              only one service should be enabled per container, and
              `nixosConfig.mainService` designates which one it runs. With
              `init = "systemd"` several coordinated units are supported and
              `mainService` is rejected: systemd runs the units and
              none of them is "the" entrypoint.
            '';
            default = [ ];
            example = lib.literalExpression ''
              [
                ({ pkgs, ... }: {
                  services.nginx = {
                    enable = true;
                    virtualHosts."app".root = "/var/www";
                  };
                })
              ]
            '';
          };
        };
    };
}
