<!-- vale off -->
<!-- Spike notes, not published prose. Same rationale .vale.ini gives for
     openspec/changes/: throwaway exploration coins terms faster than the
     vocab can absorb them. Delete this lab, or lint it, when it graduates. -->

# Findings: systemd as PID 1 in a nix2container OCI image under docker

Host: docker 29.8.1, cgroup v2, systemd cgroup driver, host PID 1 is systemd.
nixpkgs `1cabc318c11299f07ca53e3cb719854682fe6eb3`, nix2container
`76be9608a7f4d6c985d28b0e7be903ae2547df3e`.

**Recorded by hand from individual runs, not from a single matrix sweep.**
`./run-matrix.sh` regenerates the full 5x5 table and is the reproducer, but on
a loaded machine each image load moves roughly 2 GB through the docker daemon
and a full sweep takes over an hour. The results below each name the command
that produced them so any single one can be re-checked cheaply.

## Headline

NixOS stage 2 boots as PID 1 from a nix2container image. The nix2container
rootfs shape was never an obstacle: every variant tried, including one run with
no extra docker flags at all, reaches `starting systemd`.

A stock NixOS system boots but settles **degraded**. The curated profile in
`flake.nix` (`image-profile`) reaches **running** with zero failed units and a
clean log.

## Minimum working docker configuration

```
docker run -d \
  --tmpfs /run --tmpfs /tmp \
  --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
  lab-systemd-profile:lab
```

Default capability set. No `--cap-add`, no `--privileged`.

The dividing line between a working and a dead container is **cgroup write
access**. Without `-v /sys/fs/cgroup:...:rw` systemd starts and then exits,
whatever else is granted.

## Result per variant

Probe: PID 1 is `systemd`, `lab-alpha` and `lab-beta` both `active`,
`/var/lib/lab-tmpfiles-marker` exists (tmpfiles ran),
`/etc/lab-activation-marker` exists (activation ran).

| variant | flags | outcome |
|---|---|---|
| `image-plain` | bare | starts stage 2, systemd exits |
| `image-plain` | tmpfs only | starts stage 2, systemd exits |
| `image-plain` | cgroup set | all probes pass, `degraded` |
| `image-tuned` | cgroup set | all probes pass, `degraded`, 3 fewer EPERM lines |
| `image-nospecialfs` | cgroup set | all probes pass, `degraded`, clean log |
| `image-nospecialfs` | cgroup set + `--cap-add SYS_ADMIN` | systemd exits 255 |
| `image-profile` | cgroup set | all probes pass, **`running`**, 0 failed units, 0 error lines |

## What each lever actually fixes

Established by diffing container logs between variants.

`container=` in the image `Env` removes one line. Stage 2 line 29 guards
`mount -n -o remount,rw none /` on `$container` being non-empty, and docker
sets nothing while podman and nspawn do:

```
mount: /: permission denied.
```

`boot.nixStoreMountOpts = [ ]` removes two lines. Stage 2 bind-mounts
`/nix/store` onto itself when the live options lack any entry of that list,
whose default is `ro,nosuid,nodev`, none of which a container rootfs has:

```
mount: /nix/store: permission denied.   (x2)
```

`system.activationScripts.specialfs = mkForce ""` removes six lines. That
snippet is **unconditional** in nixpkgs, with no `boot.isContainer` guard, and
mounts `/dev`, `/dev/pts`, `/dev/shm`, `/proc`, `/run`, `/run/keys`, all of
which the runtime already provides.

The four failed units in a stock system, from
`systemctl list-units --state=failed`:

| unit | cause | fix |
|---|---|---|
| `run-wrappers.mount` | cannot mount a suid tmpfs on `/run/wrappers` | `security.enableWrappers = false` |
| `nscd.service` | `Failed to keep CAP_SYS_ADMIN`, exits `217/USER` | `services.nscd.enable = false` plus `system.nssModules = mkForce [ ]` |
| `systemd-oomd.service` | needs host cgroup pressure data | `systemd.oomd.enable = false` |
| `systemd-oomd.socket` | same | same |

## Why not simply grant the capability

`nscd` asks for `CAP_SYS_ADMIN`, so granting it looks like the obvious fix. It
is not: `--cap-add SYS_ADMIN` makes **systemd itself exit 255**, with or
without `specialfs` neutralised. Disabling the units that want privileges is
both the only thing observed to work and the better outcome for a project that
sells hardened containers.

## Known unresolved

`setup-etc.pl` cannot create `/etc/hostname` or `/etc/hosts` because the
runtime bind-mounts them, so every boot logs two `could not create symlink`
lines. nix-oci already enumerates exactly those files in
`oci.container.runtimeOverriddenEtcNames`.

`system.nssModules = mkForce [ ]` removes `nss_systemd`, so `DynamicUser=`
services may not resolve their generated users. Untested here and tracked as
an open question in `design.md`, because it cuts against the feature's premise
of reusing NixOS service modules.

## Size

Profile system: Nix closure **0.81 GiB over 418 store paths**, which docker
stores as **2.02 GiB** extracted.

## Not covered

Podman. It is not installed on this machine, so every podman claim in the
design rests on documentation. Someone with podman should re-run this lab with
a podman ladder before the docs promise podman support.
