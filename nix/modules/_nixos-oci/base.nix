# Container baseline: boot.isContainer, disable docs, strip defaults, stateVersion
#
# NixOS's environment.defaultPackages pulls in a huge set (systemd, sudo, iptables,
# openssh, perl, strace, libcap, etc.) that containers don't need. Setting it to []
# removes ~100 packages and eliminates CVEs from unused Go binaries (e.g. captree).
# Service adapters add packages via oci.container.extraPackages.
{
  config,
  lib,
  ...
}:
{
  options.oci.container.fromImageEnabled = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Whether this container builds on top of an external base image (fromImage).";
  };

  config = {
    boot.isContainer = true;
    documentation.enable = lib.mkDefault false;
    documentation.man.enable = lib.mkDefault false;
    documentation.nixos.enable = lib.mkDefault false;
    # mkForce cannot be overridden from another module without a priority
    # conflict, so the mode decision lives here. Under systemd the system
    # needs a usable /run/current-system/sw (systemctl for healthchecks and
    # for debugging via exec), so only default it away.
    environment.defaultPackages =
      if config.oci.container.init == "systemd" then lib.mkDefault [ ] else lib.mkForce [ ];
    system.stateVersion = lib.mkDefault "25.05";

    # Headless container images never render text - skip fontconfig entirely.
    # Also works around the upstream `etc-fonts` builder bug: nixpkgs ships
    # `fontconfig-etc/2.11/fonts.conf` as a dangling symlink to /etc/fonts,
    # and NixOS's `cp -rL` dereferences it, aborting the build.
    fonts.fontconfig.enable = lib.mkDefault false;
  };
}
