# Forbidden NixOS options: guard against init-dependent features.
#
# With the default `init = "none"`, a nix-oci container has NO init system
# (no systemd PID 1, no activation scripts, no tmpfiles). NixOS options that
# depend on those mechanisms silently do nothing when baked into an image,
# leading to confusion when expected behavior doesn't appear at runtime.
# This module asserts at eval time that none of those footguns are set.
#
# With `init = "systemd"` the mechanisms actually run, so those assertions
# are lifted. The firewall and AppArmor ones are NOT: they are host kernel
# concerns in either mode, and no init system inside the container changes
# that.
{
  config,
  lib,
  ...
}:
let
  # Only the init-dependent guards are conditional. See the header.
  initIsNone = config.oci.container.init == "none";

  # system.activationScripts: runs at NixOS boot via switch-to-configuration.
  # Containers never run activation, so these scripts are dead code.
  hasActivationScripts =
    (config.system.activationScripts or { }) != { }
    # NixOS always defines a few internal activation scripts (e.g. "stdio",
    # "var", "usrbinenv"). Only flag user-added ones by checking for non-default
    # keys. The base set is defined by NixOS internals and is safe to ignore.
    &&
      builtins.length (
        builtins.filter (
          name:
          !(lib.elem name [
            "stdio"
            "var"
            "usrbinenv"
            "specialfs"
            "users"
            "groups"
            "etc"
            "nix"
            "wrappers"
            "modprobe"
          ])
        ) (builtins.attrNames (config.system.activationScripts or { }))
      ) > 0;

  # systemd.tmpfiles.rules / systemd.tmpfiles.settings: requires systemd-tmpfiles
  # which never runs inside a nix-oci container.
  hasTmpfilesRules = (config.systemd.tmpfiles.rules or [ ]) != [ ];
  hasTmpfilesSettings = (config.systemd.tmpfiles.settings or { }) != { };

  # networking.firewall: requires iptables/nftables + kernel modules.
  # Container networking is managed by the runtime (--publish, --network).
  hasFirewall = config.networking.firewall.enable or false;

  # security.pam: requires pam modules + NSS integration.
  # Containers don't authenticate users via PAM.
  hasPamRules =
    let
      pamServices = config.security.pam.services or { };
      # NixOS defines a few PAM services by default (login, su, etc.).
      # Only flag if user added custom rules beyond the defaults.
      customServices = lib.filterAttrs (
        name: _:
        !(lib.elem name [
          "login"
          "su"
          "other"
        ])
      ) pamServices;
    in
    customServices != { }
    && (builtins.any (svc: (svc.rules or { }) != { }) (builtins.attrValues customServices));

  # security.apparmor / security.audit: kernel-level features.
  hasAppArmor = config.security.apparmor.enable or false;
in
{
  config.assertions = [
    {
      assertion = !(initIsNone && hasActivationScripts);
      message = ''
        nix-oci: `system.activationScripts` is set but this container runs no init
        system (`init = "none"`).
        Activation scripts run during NixOS boot (switch-to-configuration) which
        never happens inside a container image.
        Fix: use Nix derivations to place files (e.g. `pkgs.writeTextDir`), add
        them to `dependencies`, or set `nixosConfig.init = "systemd"` so
        activation actually runs.
      '';
    }
    {
      assertion = !(initIsNone && hasTmpfilesRules);
      message = ''
        nix-oci: `systemd.tmpfiles.rules` is set but this container runs no systemd
        (`init = "none"`).
        systemd-tmpfiles never runs inside a nix-oci container, so these rules
        will be silently ignored.
        Fix: create them via Nix derivations and add them to `dependencies`,
        create them in the entrypoint script, or set
        `nixosConfig.init = "systemd"` so systemd-tmpfiles actually runs.
      '';
    }
    {
      assertion = !(initIsNone && hasTmpfilesSettings);
      message = ''
        nix-oci: `systemd.tmpfiles.settings` is set but this container runs no
        systemd (`init = "none"`).
        systemd-tmpfiles never runs inside a nix-oci container, so these settings
        will be silently ignored.
        Fix: create them via Nix derivations and add them to `dependencies`,
        create them in the entrypoint script, or set
        `nixosConfig.init = "systemd"` so systemd-tmpfiles actually runs.
      '';
    }
    {
      assertion = !hasFirewall;
      message = ''
        nix-oci: `networking.firewall.enable = true` but containers have no kernel
        access for iptables/nftables. Container networking is managed by the
        runtime (--publish, --network, Kubernetes NetworkPolicy).
        Fix: remove `networking.firewall.enable` and configure port exposure via
        the `ports` option in your container config.
      '';
    }
    {
      assertion = config.oci.container.init != "systemd" || config.oci.container.isRoot;
      message = ''
        nix-oci: `init = "systemd"` requires `isRoot = true`, but `isRoot` is
        explicitly false. systemd as PID 1 needs uid 0 to perform activation
        and to manage its own cgroup.
        Fix: remove the explicit `isRoot = false`, or use `init = "none"`.
      '';
    }
    {
      assertion =
        config.oci.container.init != "systemd" || !config.oci.container.hardening.readOnlyRootfs;
      message = ''
        nix-oci: `init = "systemd"` requires `hardening.readOnlyRootfs = false`,
        but it is explicitly true. NixOS activation writes /etc, /var and /run
        on every start, so the root filesystem cannot be read-only.
        Fix: remove the explicit `hardening.readOnlyRootfs = true`, or use
        `init = "none"` which keeps the read-only default.
      '';
    }
    {
      assertion = !hasAppArmor;
      message = ''
        nix-oci: `security.apparmor.enable = true` but AppArmor profiles are
        loaded by the host kernel, not the container. Container AppArmor profiles
        are applied by the runtime (--security-opt apparmor=profile).
        Fix: remove `security.apparmor.enable` and configure AppArmor at the
        deploy/runtime level instead.
      '';
    }
  ];
}
