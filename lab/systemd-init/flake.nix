# Spike: can NixOS stage 2 run as PID 1 inside a nix2container-built OCI image?
#
# Self-contained on purpose. Inputs are pinned to the exact revisions the
# parent flake locks, so the store is already warm and a broken experiment
# here can never break the parent flake's eval.
#
# This answers openspec/changes/systemd-init-container design decision D1
# before any option plumbing is written. See README.md for the matrix.
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/1cabc318c11299f07ca53e3cb719854682fe6eb3";
    nix2container.url = "github:nlewo/nix2container/76be9608a7f4d6c985d28b0e7be903ae2547df3e";
    nix2container.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      nixpkgs,
      nix2container,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      n2c = nix2container.packages.${system}.nix2container;

      # Build the container's NixOS system. `boot.isContainer = true` drops
      # the kernel, initrd and bootloader, so `${toplevel}/init` is the
      # stage 2 script (nixpkgs top-level.nix picks bootStage2 when
      # boot.initrd.enable is false).
      mkSystem =
        extra:
        (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            ./system.nix
            extra
          ];
        }).config.system.build.toplevel;

      # Closure-only layer. `deps` includes the store closure WITHOUT
      # rewriting anything into the image root, which is what nix-oci's
      # copyToRoot + buildEnv path cannot express (it links only
      # /bin, /lib and /etc). This is the mechanism design D6 should use.
      mkImage =
        {
          name,
          toplevel,
          env ? [ ],
        }:
        n2c.buildImage {
          inherit name;
          tag = "lab";
          layers = [ (n2c.buildLayer { deps = [ toplevel ]; }) ];
          config = {
            entrypoint = [ "${toplevel}/init" ];
            Env = env;
            StopSignal = "SIGRTMIN+3";
          };
        };

      # Variant A: stock NixOS settings. Stage 2 will try to
      # `mount --rbind /nix/store /nix/store` because boot.nixStoreMountOpts
      # defaults to [ "ro" "nosuid" "nodev" ] and a docker rootfs has none
      # of those options on /nix/store.
      plainSystem = mkSystem { };

      # Variant B: remove the reason stage 2 touches mount(2) at all.
      tunedSystem = mkSystem { boot.nixStoreMountOpts = [ ]; };

      # Variant D: the full candidate "OCI payload" profile. Every entry here
      # was derived from an observed failure in an earlier variant, not guessed.
      profileSystem = mkSystem (
        { lib, ... }:
        {
          # Stage 2 bind-mounts /nix/store unless no mount options are wanted.
          boot.nixStoreMountOpts = [ ];
          # Unconditional in nixpkgs; mounts /dev, /proc, /run, /run/keys. The
          # OCI runtime already provides them, so it is pure EPERM noise here.
          system.activationScripts.specialfs = lib.mkForce "";
          # run-wrappers.mount needs a suid tmpfs mount we cannot perform.
          security.enableWrappers = false;
          # nsncd failed with 217/USER: its unit wants CAP_SYS_ADMIN, which
          # docker's default bounding set does not include. Granting SYS_ADMIN
          # is not the answer: it makes systemd itself exit 255.
          services.nscd.enable = false;
          # Required by a NixOS assertion once nscd is off. The cost is that
          # NSS modules (notably nss_systemd) are gone, so `DynamicUser=`
          # services cannot resolve their generated users. See design.md.
          system.nssModules = lib.mkForce [ ];
          # systemd-oomd needs host cgroup pressure data.
          systemd.oomd.enable = false;
        }
      );

      # Variant C: additionally neutralise `system.activationScripts.specialfs`.
      # That snippet is UNCONDITIONAL in nixpkgs (no boot.isContainer guard)
      # and mounts /dev, /dev/pts, /dev/shm, /proc, /run and /run/keys. An OCI
      # runtime already provides all of them, so under docker it only produces
      # EPERM noise and leaves the system `degraded`.
      noSpecialfsSystem = mkSystem (
        { lib, ... }:
        {
          boot.nixStoreMountOpts = [ ];
          system.activationScripts.specialfs = lib.mkForce "";
        }
      );
    in
    {
      packages.${system} = {
        # No image-level env: stage 2 sees $container unset under docker and
        # takes the bare-metal path (`mount -n -o remount,rw none /`).
        image-plain = mkImage {
          name = "lab-systemd-plain";
          toplevel = plainSystem;
        };

        # Declares containerhood in the image itself, so stage 2 takes the
        # container path even when the runtime does not set $container
        # (docker does not; podman does).
        image-plain-env = mkImage {
          name = "lab-systemd-plain-env";
          toplevel = plainSystem;
          env = [ "container=docker" ];
        };

        # Both levers: containerhood declared and no store remount wanted.
        image-tuned = mkImage {
          name = "lab-systemd-tuned";
          toplevel = tunedSystem;
          env = [ "container=docker" ];
        };

        # Both levers plus no specialfs. Expected to be the quiet, non-degraded
        # configuration and the one nix-oci should actually generate.
        image-nospecialfs = mkImage {
          name = "lab-systemd-nospecialfs";
          toplevel = noSpecialfsSystem;
          env = [ "container=docker" ];
        };

        # Expected to reach `running` rather than `degraded`.
        image-profile = mkImage {
          name = "lab-systemd-profile";
          toplevel = profileSystem;
          env = [ "container=docker" ];
        };

        # Escape hatch for inspecting the system closures by hand.
        inherit
          plainSystem
          tunedSystem
          noSpecialfsSystem
          profileSystem
          ;
      };
    };
}
