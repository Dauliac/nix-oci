# Deploy: nixosConfig options + NixOS eval for containers.
#
# Mirrors the flake-parts nixosConfig/ modules but in deploy submodule scope.
# Delegates to the shared evalContainerNixos function so both contexts
# use the exact same eval pipeline.
{
  name,
  config,
  lib,
  pkgs,
  ociNixOSModules,
  nixLibNixosModule ? null,
  backend ? null,
  ...
}:
let
  inherit (lib) mkOption types;
  evalContainerLib = import ../../../../../lib/eval-container.nix { inherit lib; };
  nixosCfg = config.nixosConfig;
  # The NixOS eval is needed when any feature that produces labels,
  # env vars, or filesystem artifacts through the eval pipeline is active.
  enabled =
    nixosCfg.mainService != null
    || nixosCfg.modules != [ ]
    || (config.gpu.enable or false)
    || (config.performance.enable or false)
    || (config.hardening.enable or false)
    || (config.installNix or false)
    || nixosCfg.init != "none"
    || (config.homeConfig.homeManagerFlake or null) != null;

  result = evalContainerLib.evalContainerNixos {
    inherit
      pkgs
      ociNixOSModules
      nixLibNixosModule
      backend
      ;
    containerName = name;
    containerConfig = config;
    nixosModules = nixosCfg.modules;
    mainService = nixosCfg.mainService;
    inherit (nixosCfg) init;
    homeManagerFlake = config.homeConfig.homeManagerFlake or null;
    homeModules = config.homeConfig.modules or [ ];
  };
in
{
  options.nixosConfig = {
    modules = mkOption {
      type = types.listOf types.unspecified;
      description = ''
        NixOS modules to evaluate for this container.

        These modules are evaluated with `boot.isContainer = true` and
        the resulting config files, packages, users/groups, and entrypoint
        are extracted into the container image.

        With the default `init = "none"` there is no init system, so only
        one service should be enabled per container, and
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

    mainService = mkOption {
      type = types.nullOr types.str;
      description = ''
        The NixOS service that this container runs.

        When set, the container's package is auto-derived from the service
        module's package option, and an entrypoint wrapper script is
        generated from the service's systemd unit (preStart, ExecStartPre,
        ExecStart, directory creation).

        Cannot be set together with `package` - they are mutually exclusive
        sources for the container's main program.
      '';
      default = null;
      example = "nginx";
    };

    init = mkOption {
      type = types.enum [
        "none"
        "systemd"
      ];
      description = ''
        Which init system this container runs as PID 1.

        Mirrors the flake-parts `nixosConfig.init` option so both eval
        paths agree. Forwarded into the NixOS evaluation as
        `oci.container.init`, declared in
        `nix/modules/_nixos-oci/init/options.nix`.
      '';
      default = "none";
      example = "systemd";
    };

    eval = mkOption {
      type = types.nullOr types.unspecified;
      internal = true;
      readOnly = true;
      description = "The fully evaluated NixOS configuration for this container.";
      default = if enabled then result.evalResult else null;
    };
  };

  config = lib.mkMerge [
    (lib.mkIf enabled {
      # Auto-derive user from eval (service package → package → containerName).
      user = lib.mkDefault result.containerUser;
    })
    # systemd as PID 1 needs a writable root filesystem. The flake-parts
    # path flips this in nixosConfig/init.nix; without the same flip here a
    # deploy container setting only `nixosConfig.init = "systemd"` trips the
    # readOnlyRootfs coherence assertion in forbidden-options.nix. The spec's
    # "the toggle alone is enough" has to hold on BOTH eval paths or it is
    # not a contract.
    #
    # isRoot is deliberately NOT set here: _defaults.nix already defaults
    # every deploy container to isRoot = true, so repeating it would be dead
    # code at the same priority.
    (lib.mkIf (nixosCfg.init == "systemd") {
      hardening.readOnlyRootfs = lib.mkDefault false;
    })
  ];
}
