+++
title = "Run systemd inside a container"
description = "How to build a container whose PID 1 is systemd, so multi-unit NixOS services, tmpfiles and activation scripts work"
+++

# How to run systemd inside a container

By default a nix-oci container has no init system. One service runs as PID 1
through a generated entrypoint wrapper, and NixOS options that depend on an
init system do nothing. That's the right shape for production, and it's
what `init = "none"` gives you.

Set `init = "systemd"` when you need what a single process can't do:
several coordinated units, `systemd.tmpfiles.rules`, activation scripts, or
an integration-test container that exercises real NixOS units.

## Read this first

`init = "systemd"` is a real trade, not a free upgrade.

- **The image is much larger.** A two-unit system measures 0.81 GiB of Nix
  closure over 418 store paths, which docker stores as 2.02 GiB extracted.
  That's roughly an order of magnitude above a minimal single-service image.
- **It runs as uid 0 with a writable root filesystem.** Setting
  `init = "systemd"` flips the `isRoot` and `hardening.readOnlyRootfs`
  defaults, because activation writes `/etc`, `/var` and `/run` on every
  start and systemd needs uid 0 to manage its own cgroup.
- **The runtime needs a writable cgroup hierarchy.** See
  [Run it](#run-it) below.

If none of the init-dependent mechanisms are what you are after, stay on
`init = "none"`.

## Declare the container

```nix
oci.containers.my-stack = {
  nixosConfig = {
    init = "systemd";
    modules = [
      ({ pkgs, ... }: {
        systemd.services.alpha = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/touch /run/alpha-started";
          };
        };

        systemd.services.beta = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
        };

        # Both of these are inert with init = "none" and rejected at eval
        # time. With systemd they apply.
        systemd.tmpfiles.rules = [ "d /var/lib/alpha 0755 root root -" ];
        system.activationScripts.marker = {
          deps = [ "etc" ];
          text = ''echo ok > /etc/marker'';
        };
      })
    ];
  };
};
```

See [`oci.containers.<name>.nixosConfig`](../reference/flake-parts-options.md)
for the full option reference.

Two things worth noticing:

- There is **no `mainService`**. With an init system the container has no
  single main program, so `mainService` is rejected in this mode. With
  `init = "none"` you still need one of `mainService`, `entrypoint` or
  `package`.
- There is no `isRoot` or `hardening.readOnlyRootfs`. The toggle flips both
  defaults for you. If you set either to a conflicting value explicitly, the
  build fails with a message naming the option rather than producing an image
  that can't boot.

## Run it

systemd as PID 1 needs a writable `/run`, a writable `/tmp` and a writable
cgroup hierarchy. Under docker:

```bash
docker run -d \
  --tmpfs /run --tmpfs /tmp \
  --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
  my-stack:latest
```

See [`oci.containers.<name>.hardening`](../reference/flake-parts-options.md)
for the options the runtime flags are derived from.

Do **not** add `--cap-add SYS_ADMIN`. It looks like the fix when a unit
complains about a missing capability, but it makes systemd itself exit 255.
The default capability set is both sufficient and safer.

Verify it came up:

```bash
docker exec my-stack systemctl is-system-running   # running
docker exec my-stack systemctl list-units --state=failed
```

## What the toggle changes for you

Setting `init = "systemd"` applies a small profile of NixOS settings, each of
which exists to prevent a specific failure observed in an OCI runtime. They
are all defaults, so you can put any of them back.

| Setting | Failure it prevents |
|---|---|
| `environment.variables.container` | stage 2 attempting `mount -n -o remount,rw none /` |
| `boot.nixStoreMountOpts = [ ]` | stage 2 bind-mounting `/nix/store` onto itself |
| `system.activationScripts.specialfs` emptied | six EPERM lines mounting `/dev`, `/proc`, `/run` |
| `security.enableWrappers = false` | `run-wrappers.mount` failing on a suid tmpfs |
| `services.nscd.enable = false` | `nscd` exiting `217/USER` wanting `CAP_SYS_ADMIN` |
| `system.nssModules` emptied | a NixOS assertion once `nscd` is off |
| `systemd.oomd.enable = false` | `systemd-oomd` needing host cgroup pressure data |

One consequence is worth stating plainly: emptying `system.nssModules`
removes `nss_systemd`, so services using `DynamicUser = true` can't resolve
their generated users. If you depend on `DynamicUser`, re-enable `nscd` and
`system.nssModules` for that container and expect `systemctl
is-system-running` to report `degraded`.

## What stays forbidden

An init system doesn't make the container a machine. These remain rejected
at eval time in both modes, because they're host kernel concerns:

- `networking.firewall.enable`
- `security.apparmor.enable`

Configure them on the host, or through the flags your container runtime
provides.

## See also

- [NixOS Containers](nixos-containers.md) for the default single-service shape.
- `examples/flake/nixos-containers/with-systemd-init-cst-01.nix` for a
  complete version of the example above that builds as written.
