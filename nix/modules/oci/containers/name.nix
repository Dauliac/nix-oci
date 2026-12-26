# Container name option (flake-parts wrapper with computed default)
{ config, ... }:
let
  cfg = config;
in
{
  config.perSystem =
    { ... }:
    {
      oci.perContainer =
        {
          config,
          lib,
          ...
        }:
        {
          imports = [ ./_options/name.nix ];
          # A container running an init system has no single package by
          # design, so there is no mainProgram to derive an image name from.
          # Fall back to the container's own attribute name rather than
          # making every systemd container repeat itself with an explicit
          # `name`, which would undercut the "one toggle" promise.
          config.name = lib.mkDefault (
            if
              config.package == null
              && !(config.fromImage.enabled or false)
              && (config.nixosConfig.init or "none") == "systemd"
            then
              lib.strings.toLower config._containerName
            else
              cfg.lib.flake.oci.mkOCIName { inherit (config) package fromImage; }
          );
        };
    };
}
