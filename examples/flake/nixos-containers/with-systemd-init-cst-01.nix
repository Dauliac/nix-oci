# Example: a container running systemd as PID 1, with two services.
#
# The point of `init = "systemd"` is the things a single-process container
# cannot do, so this example uses all three of them at once:
#   1. two units, with no single `mainService` to derive an entrypoint from
#   2. a `systemd.tmpfiles.rules` entry
#   3. a `system.activationScripts` entry
#
# `isRoot` and `hardening.readOnlyRootfs` are deliberately NOT set here:
# `init = "systemd"` flips both defaults to what systemd needs.
{ ... }:
{
  config = {
    perSystem =
      { ... }:
      {
        config.oci.containers = {
          systemdInitCst = {
            nixosConfig = {
              init = "systemd";
              modules = [
                (
                  { pkgs, ... }:
                  {
                    # Service one: writes a marker and stays active.
                    systemd.services.demo-alpha = {
                      description = "Demo unit alpha";
                      wantedBy = [ "multi-user.target" ];
                      serviceConfig = {
                        Type = "oneshot";
                        RemainAfterExit = true;
                        ExecStart = "${pkgs.coreutils}/bin/touch /run/demo-alpha-started";
                      };
                    };

                    # Service two: a long-running process alongside it.
                    systemd.services.demo-beta = {
                      description = "Demo unit beta";
                      wantedBy = [ "multi-user.target" ];
                      serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
                    };

                    # Inert without an init system; applied with one.
                    systemd.tmpfiles.rules = [
                      "d /var/lib/demo-tmpfiles 0755 root root -"
                    ];

                    # Also inert without an init system.
                    system.activationScripts.demoMarker = {
                      deps = [ "etc" ];
                      text = ''
                        echo "activation ran" > /etc/demo-activation-marker
                      '';
                    };

                    environment.systemPackages = [ pkgs.coreutils ];
                  }
                )
              ];
            };
          };
        };
      };
  };
}
