# BDD test specs for `nixosConfig.init = "systemd"`.
#
# Covers the `container/init-system` capability in
# openspec/changes/systemd-init-container/specs/container/init-system/spec.md
#
# Scope note. These are `level = "inspect"`: they verify that the IMAGE is
# shaped like a systemd image, which is checkable from image metadata alone.
# Proving the units actually RUN needs the container started with
# `--tmpfs /run --tmpfs /tmp --cgroupns=host -v /sys/fs/cgroup:rw`, which the
# deploy emitters do not yet produce (tasks 5.1 to 5.3). The deploy-level
# scenario lands with them. lab/systemd-init/ already demonstrates the
# running behaviour by hand in the meantime.
{ ... }:
{
  perSystem =
    { ... }:
    {
      test.oci.perContainer.init-systemd = {
        init-systemd-stop-signal-is-rtmin3 = {
          given = "a container with init = systemd and two services, no mainService";
          "when" = "the built image's OCI config is inspected";
          "then" = "the stop signal is the one systemd reads as an orderly shutdown";
          level = "inspect";
          target = "oci";
          container = {
            nixosConfig = {
              init = "systemd";
              modules = [
                (
                  { pkgs, ... }:
                  {
                    systemd.services.demo-alpha = {
                      wantedBy = [ "multi-user.target" ];
                      serviceConfig = {
                        Type = "oneshot";
                        RemainAfterExit = true;
                        ExecStart = "${pkgs.coreutils}/bin/touch /run/demo-alpha-started";
                      };
                    };
                    systemd.services.demo-beta = {
                      wantedBy = [ "multi-user.target" ];
                      serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
                    };
                    systemd.tmpfiles.rules = [ "d /var/lib/demo-tmpfiles 0755 root root -" ];
                  }
                )
              ];
            };
          };
          assertions.imageConfig = {
            StopSignal = "SIGRTMIN+3";
          };
          exampleFile = ../../../../../../examples/flake/nixos-containers/with-systemd-init-cst-01.nix;
        };

        init-systemd-declares-containerhood = {
          given = "a container with init = systemd";
          "when" = "the built image's environment is inspected";
          "then" = "the image declares containerhood so stage 2 skips its bare-metal mounts";
          level = "inspect";
          target = "oci";
          container = {
            nixosConfig = {
              init = "systemd";
              modules = [
                (
                  { pkgs, ... }:
                  {
                    systemd.services.demo-alpha = {
                      wantedBy = [ "multi-user.target" ];
                      serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
                    };
                  }
                )
              ];
            };
          };
          assertions.envVarSet = {
            container = "oci";
          };
        };

        init-none-keeps-the-single-process-shape = {
          given = "a container left at the default init = none";
          "when" = "the built image's OCI config is inspected";
          "then" = "it still carries the service-derived stop signal, not systemd's";
          level = "inspect";
          target = "oci";
          container = {
            isRoot = true;
            nixosConfig = {
              mainService = "caddy";
              modules = [
                (
                  { ... }:
                  {
                    services.caddy = {
                      enable = true;
                      virtualHosts.":8080".extraConfig = ''
                        respond "init-none-ok"
                      '';
                    };
                  }
                )
              ];
            };
          };
          # The caddy service adapter sets SIGTERM; the point of this spec is
          # that init = "none" keeps the service-derived signal rather than
          # picking up systemd's SIGRTMIN+3.
          assertions.imageConfig = {
            StopSignal = "SIGTERM";
          };
        };
      };
    };
}
