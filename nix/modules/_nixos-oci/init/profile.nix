# OCI payload profile for `init = "systemd"`.
#
# Every entry here was derived from an observed failure in lab/systemd-init,
# not from reasoning. Without them a stock NixOS system boots but settles
# `degraded` with four failed units and nine EPERM lines; with them it
# reaches `running` with zero failed units and a clean log.
#
# All at mkDefault (except where a mkForce in nixpkgs forces our hand) so a
# project can put any of them back.
{
  config,
  lib,
  ...
}:
let
  isSystemd = config.oci.container.init == "systemd";
in
{
  config = lib.mkIf isSystemd {
    # stage-2-init.sh guards `mount -n -o remount,rw none /` on $container
    # being non-empty. Docker sets nothing; podman and systemd-nspawn do.
    # Declaring it in the image makes the image correct under any runtime.
    # "oci" rather than "docker" so the image does not lie about its runtime;
    # systemd classifies an unrecognised value as container-other.
    environment.variables.container = lib.mkDefault "oci";

    # stage 2 bind-mounts /nix/store onto itself whenever the live mount
    # options lack any entry of this list, whose default is ro,nosuid,nodev.
    # A container rootfs has none of them, so stock stage 2 always attempts
    # a mount it cannot perform. The store is already immutable in an image.
    boot.nixStoreMountOpts = lib.mkDefault [ ];

    # Unconditional in nixpkgs, with no boot.isContainer guard. Mounts /dev,
    # /dev/pts, /dev/shm, /proc, /run and /run/keys, all of which an OCI
    # runtime already provides, so under one it is pure EPERM noise.
    system.activationScripts.specialfs = lib.mkForce "";

    # run-wrappers.mount needs a suid tmpfs mount we cannot perform.
    security.enableWrappers = lib.mkDefault false;

    # nscd fails with 217/USER: its unit wants CAP_SYS_ADMIN, which docker's
    # default bounding set does not include. Granting SYS_ADMIN is NOT the
    # answer, it makes systemd itself exit 255.
    services.nscd.enable = lib.mkDefault false;

    # Required by a NixOS assertion once nscd is off. The cost is real:
    # nss_systemd goes with it, so `DynamicUser=` services cannot resolve
    # their generated users. Tracked in design.md Open Questions.
    system.nssModules = lib.mkForce [ ];

    # systemd-oomd needs host cgroup pressure data it cannot see here.
    systemd.oomd.enable = lib.mkDefault false;

    # The four below only surface under `init = "systemd"`, because that is
    # the first mode to demand system.build.toplevel, which in turn forces
    # NixOS's own assertion set. A container eval was never subjected to it
    # before.

    # NixOS defaults the firewall on. forbidden-options.nix rejects it in
    # BOTH modes, since it is a host kernel concern either way, so the
    # profile turns it off rather than letting the assertion fire.
    networking.firewall.enable = lib.mkDefault false;

    # NixOS refuses to build a system where no account can log in. A
    # container has no login path at all, which is the point.
    users.allowNoPasswordLogin = lib.mkDefault true;

    # The runtime bind-mounts these over anything in the image, and NixOS
    # defines them by default. Disabling the entries stops setup-etc.pl
    # trying to symlink files it cannot replace, and satisfies nix-oci's
    # own runtime-overrides guard.
    environment.etc = lib.genAttrs config.oci.container.runtimeOverriddenEtcNames (_: {
      enable = lib.mkDefault false;
    });
  };
}
