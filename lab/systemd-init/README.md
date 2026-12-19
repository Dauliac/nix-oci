<!-- vale off -->
<!-- Spike notes, not published prose. Same rationale .vale.ini gives for
     openspec/changes/: throwaway exploration coins terms faster than the
     vocab can absorb them. Delete this lab, or lint it, when it graduates. -->

# Lab: systemd as PID 1 in a nix2container OCI image

Throwaway spike for bead `docs-ci-deploy-2th.1.1`, backing design decision D1
of `openspec/changes/systemd-init-container`. Self-contained flake, pinned to
the parent's locked nixpkgs and nix2container revisions. Nothing here is
imported by the parent flake, so a broken experiment cannot break the project.

## The question

Can `${config.system.build.toplevel}/init` run as PID 1 inside an image built
by nix2container, under docker, and actually deliver the three NixOS mechanisms
a nix-oci container cannot run today?

## What the code reading already established

Read before writing the lab, from `nixpkgs/nixos/modules/system/boot/`:

- With `boot.isContainer = true`, `boot.initrd.enable` is false, so
  `top-level.nix` makes `${toplevel}/init` the **stage 2 script**, not the
  systemd binary. Stage 2 runs `$systemConfig/activate` and then
  `exec systemd`. That is why this approach gets activation scripts for free,
  and why execing systemd directly would not.
- `stage-2-init.sh` line 29 guards `mount -n -o remount,rw none /` on
  `[ -z "$container" ]`. **systemd-nspawn and podman set `$container`; docker
  sets nothing.** So under docker, stock stage 2 takes the bare-metal path.
- Lines 92 to 100 bind-mount `/nix/store` onto itself whenever the current
  mount options lack any entry of `boot.nixStoreMountOpts`, which defaults to
  `[ "ro" "nosuid" "nodev" ]`. A docker rootfs has none of those on
  `/nix/store`, so stock stage 2 calls `mount(2)` there too.

Two levers follow directly, and the matrix tests both:

1. Declare containerhood in the image (`Env = [ "container=docker" ]`) so stage
   2 takes the container path regardless of what the runtime sets.
2. Set `boot.nixStoreMountOpts = [ ]` so stage 2 has no reason to touch
   `mount(2)` at all.

## Matrix

Images (`flake.nix`):

| output | `container` env baked in | `nixStoreMountOpts` |
|---|---|---|
| `image-plain` | no | default (`ro,nosuid,nodev`) |
| `image-plain-env` | yes | default |
| `image-tuned` | yes | `[ ]` |

Docker privilege ladder (`run-matrix.sh`), each column adding to the previous:

| column | flags |
|---|---|
| `bare` | none |
| `tmpfs` | `--tmpfs /run --tmpfs /tmp` |
| `cgroup` | `+ --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw` |
| `capadd` | `+ --cap-add SYS_ADMIN` |
| `privileged` | `--privileged --cgroupns=host` |

The **leftmost passing column is the answer** we document as the minimum
requirement. If only `privileged` passes, systemd mode is a far worse deal than
the proposal assumes and D1 needs revisiting.

A cell passes only when all five hold: PID 1 is `systemd`, `lab-alpha` and
`lab-beta` are both `active`, `/var/lib/lab-tmpfiles-marker` exists (tmpfiles
ran), and `/etc/lab-activation-marker` exists (activation ran). The last two
are the mechanisms `forbidden-options.nix` currently forbids outright.

## Run it

```bash
nix flake lock
./run-matrix.sh                                   # full 5x5 sweep
LAB_IMAGES=image-profile LAB_LADDER=cgroup ./run-matrix.sh   # one cell
```

Each image load moves roughly 2 GB through the docker daemon, so a full sweep
takes well over an hour on a loaded machine and leaves about 8 GB of images
behind. Use the `LAB_IMAGES` and `LAB_LADDER` overrides to check one cell.
`FINDINGS.md` in this directory was recorded by hand from individual runs for
that reason, and each result there names the command that produced it.

Needs a rootful docker daemon on a cgroup v2 host. Podman is not installed on
this machine, so the podman half of design D8 stays unverified by this lab.

Expected outcome: `image-profile` on the `cgroup` rung reaches
`systemctl is-system-running` = `running` with zero failed units. Every other
combination either degrades or exits, and `FINDINGS.md` says which and why.

## Cleanup

```bash
docker rm -f $(docker ps -aq --filter name=lab-systemd) 2>/dev/null
docker rmi lab-systemd-plain:lab lab-systemd-plain-env:lab lab-systemd-tuned:lab
```
