# Minimal NixOS system for the systemd-in-OCI spike.
#
# Deliberately exercises the three mechanisms that a nix-oci container
# without an init system cannot run today, so a passing probe proves
# something the current code path cannot do:
#   1. two units at once (no single mainService to derive an entrypoint from)
#   2. systemd.tmpfiles.rules
#   3. system.activationScripts
{
  pkgs,
  lib,
  ...
}:
{
  boot.isContainer = true;
  system.stateVersion = "25.05";
  documentation.enable = false;
  documentation.man.enable = false;
  documentation.nixos.enable = false;
  fonts.fontconfig.enable = false;

  # The probe needs systemctl. nix-oci's base.nix force-empties
  # environment.defaultPackages, which is design decision D7's problem;
  # here we keep a usable /run/current-system/sw so the probe can run.
  environment.systemPackages = [
    pkgs.systemd
    pkgs.coreutils
    # The probe shells in over `docker exec`; without bash there is no
    # interpreter at a predictable absolute path.
    pkgs.bash
  ];

  # Mechanism 1: two independent units, neither one "the" main service.
  systemd.services.lab-alpha = {
    description = "Lab unit alpha";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/touch /run/lab-alpha-started";
    };
  };

  systemd.services.lab-beta = {
    description = "Lab unit beta";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
    };
  };

  # Mechanism 2: tmpfiles. Inert in a nix-oci container today.
  systemd.tmpfiles.rules = [
    "d /var/lib/lab-tmpfiles-marker 0755 root root -"
  ];

  # Mechanism 3: an activation script. Inert in a nix-oci container today.
  system.activationScripts.labMarker = lib.stringAfter [ "etc" ] ''
    echo "activation ran" > /etc/lab-activation-marker
  '';
}
