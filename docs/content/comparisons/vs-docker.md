+++
title = "nix-oci versus Docker + Justfile + mise"
description = "Five persona scenarios implemented twice: once with nix-oci options, once with a Dockerfile, a Justfile, mise tool pins and shell glue, with counted lines"
+++

# nix-oci versus Docker with a Justfile and mise

The most common alternative to nix-oci isn't one tool, it's a stack: a
Dockerfile for the image, a Justfile (or Makefile, or a pile of shell
scripts) for the commands, `mise` to pin the CLI tools, and YAML for CI and
deployment. Each scenario below implements the same acceptance criteria with
both stacks and counts the lines, using the rules from the
[comparison overview](./index.md#how-the-lines-are-counted).

The nix-oci snippets use real options from the
[tested examples](../examples/flake.md); the `perSystem` blocks assume the
[getting started](../getting-started.html) flake skeleton, which is excluded
from the counts on both sides along with tool installation.

## Scenario 1: a minimal service image with a healthcheck

Persona: application developer. Acceptance criteria:

- An image serving HTTP on port 8080, running as a non-root user.
- A healthcheck baked into the image manifest.
- A declared port and a one-command local build.

### With nix-oci: 12 lines

```nix
perSystem = { pkgs, ... }: {
  oci.containers.web = {
    package = pkgs.python3Minimal;
    entrypoint = [ "${pkgs.python3Minimal}/bin/python3" "-m" "http.server" "8080" ];
    ports = [ "8080:8080" ];
    healthcheck = {
      command = [ "${pkgs.curl}/bin/curl" "-f" "http://localhost:8080/" ];
      interval = 15;
      retries = 3;
    };
  };
};
```

`nix build .#oci-web` produces the image. Without writing them, you also
get: a distroless root filesystem with no shell or package manager, a
non-root user, OCI standard annotations and
[automatic labels](../architecture/automatic-labeling.md), a stop signal,
optimized shared layers and a bit-for-bit reproducible build pinned by the
lock file.

### With Docker + Justfile + mise: 19 lines

`Dockerfile` (10 lines):

```dockerfile
FROM python:3.12-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl \
 && rm -rf /var/lib/apt/lists/*
RUN useradd --system --uid 1000 web
USER web
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD curl -f http://localhost:8080/ || exit 1
ENTRYPOINT ["python3", "-m", "http.server", "8080"]
```

`.dockerignore` (2 lines):

```text
.git
*.md
```

`Justfile` (5 lines):

```just
image := "acme/web:dev"

build:
    docker build -t {{image}} .

run: build
    docker run --rm -p 8080:8080 {{image}}
```

`mise.toml` (2 lines):

```toml
[tools]
just = "1.36.0"
```

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 1 | 12 |
| Docker + Justfile + mise | 4 | 19 |

The counts are close; the content isn't. The Docker image ships a full
Debian userland, a package manager and `curl` installed only to serve the
healthcheck. `python:3.12-slim` resolves to a different image every week,
so yesterday's green build doesn't prove today's. And the port now lives in
two unlinked places (`EXPOSE` and the `run` recipe); nix-oci derives both
from one `ports` declaration.

## Scenario 2: an image from a NixOS service

Persona: application developer. Acceptance criteria:

- An nginx image answering `hello` on port 8080.
- Foreground mode, healthcheck and stop signal handled correctly.

### With nix-oci: 19 lines

```nix
perSystem = { ... }: {
  oci.containers.nginx = {
    mainService = "nginx";
    nixosConfig.modules = [
      {
        services.nginx = {
          enable = true;
          virtualHosts."localhost" = {
            root = "/var/www";
            locations."/".extraConfig = ''
              return 200 "hello";
              default_type text/plain;
            '';
          };
        };
      }
    ];
  };
};
```

The nginx [service adapter](../architecture/automatic-metadata.md) injects
foreground mode, the healthcheck endpoint, the stop signal, working
directory and volume declarations. The configuration is checked by the
NixOS module system at build time: a typo in an option name fails
evaluation instead of shipping a broken configuration file.

### With Docker + Justfile + mise: 21 lines

`nginx.conf` (15 lines):

```nginx
worker_processes auto;
pid /tmp/nginx.pid;
events {}
http {
  access_log /dev/stdout;
  error_log /dev/stderr;
  server {
    listen 8080;
    root /var/www;
    location / {
      return 200 "hello";
      default_type text/plain;
    }
  }
}
```

`Dockerfile` (6 lines):

```dockerfile
FROM nginx:1.27-alpine
COPY nginx.conf /etc/nginx/nginx.conf
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s \
  CMD wget -qO- http://localhost:8080/ || exit 1
STOPSIGNAL SIGQUIT
```

Plus the Justfile and `mise.toml` from scenario 1, not recounted.

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 1 | 19 |
| Docker + Justfile + mise | 2 (+ task files) | 21 |

With a well-maintained official image the line counts tie. The gap opens
when no such image exists: your in-house daemon, PostgreSQL with specific
extensions, or a service whose container configuration must stay in sync
with the same service on a host. nix-oci reuses the NixOS module as the
single source of truth in all of those cases; the Docker stack starts a
second configuration dialect (`nginx.conf` here) that nothing
cross-checks, and you must know per-service lore like `SIGQUIT` being
nginx's graceful stop signal. The adapter ships that lore for 10 services.

## Scenario 3: a hardened container

Persona: security engineer. Acceptance criteria:

- Strict seccomp allowlist, not the runtime default.
- All capabilities dropped except `NET_BIND_SERVICE`.
- Read-only root filesystem and `no-new-privileges`.
- The posture is validated, not only written down.

### With nix-oci: 19 lines

```nix
perSystem = { pkgs, ... }: {
  oci.containers.web = {
    package = pkgs.nginx;
    isRoot = false;
    hardening = {
      enable = true;
      seccomp = {
        enable = true;
        profile = "strict";
      };
      capabilities = {
        drop = [ "ALL" ];
        add = [ "NET_BIND_SERVICE" ];
      };
      readOnlyRootfs = true;
      noNewPrivileges = true;
    };
  };
};
```

The `strict` [seccomp profile](../security/hardening.md) is generated for
you, including argument-level filters, io_uring and `memfd_create`
blocking, and an audit mode for discovering what a workload needs.
Build-time assertions catch incoherent configurations (a privileged port
without the capability to bind it), the posture is embedded as
[OCI labels](../architecture/automatic-labeling.md) so the
[deploy modules](../how-to/deploy-modules.md) translate it into runtime
flags automatically, and
[policy coherence testing](../security/policy-coherence-testing.md) checks
that labels and runtime flags agree.

### With Docker + Justfile + mise: about 316 lines

`seccomp-strict.json`: a syscall allowlist you author and maintain
yourself. Docker's stock `default.json` is more than 800 lines of JSON; a
trimmed strict allowlist for one workload still lands around 300 lines,
found by iterating on `strace` output. Excerpt:

```json
{
  "defaultAction": "SCMP_ACT_ERRNO",
  "architectures": ["SCMP_ARCH_X86_64"],
  "syscalls": [
    { "names": ["accept4", "bind", "listen", "read", "write"],
      "action": "SCMP_ACT_ALLOW" }
  ]
}
```

`Justfile` recipe (7 lines): the posture lives in run flags, repeated
wherever the container is started:

```just
run-hardened:
    docker run --rm \
      --security-opt seccomp=./seccomp-strict.json \
      --security-opt no-new-privileges \
      --cap-drop ALL --cap-add NET_BIND_SERVICE \
      --read-only --tmpfs /tmp \
      -p 8080:8080 acme/web:dev
```

`check-hardening.sh` (9 lines): nothing validates the posture unless you
write the validation:

```sh
#!/usr/bin/env sh
set -eu
cid=$(docker run -d --security-opt seccomp=./seccomp-strict.json \
  --cap-drop ALL --cap-add NET_BIND_SERVICE --read-only acme/web:dev)
trap 'docker rm -f "$cid"' EXIT
docker exec "$cid" sh -c 'touch /probe' && { echo "rootfs writable"; exit 1; }
caps=$(docker inspect --format '{{.HostConfig.CapAdd}}' "$cid")
[ "$caps" = "[NET_BIND_SERVICE]" ] || { echo "unexpected caps: $caps"; exit 1; }
echo ok
```

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 1 | 19 |
| Docker + Justfile + mise | 3 | about 316 |

This is the widest gap of the five scenarios, and it's structural: the
expensive artifact is the seccomp profile, and nix-oci generates it while
the Docker stack makes you author it. Worse than the count is the
coupling: the flags in the Justfile are prose as far as Docker is
concerned. Rename the image, forget `--security-opt` in one of the three
places it's repeated, and the container runs unconfined without any error.

## Scenario 4: a supply-chain pipeline

Persona: platform engineer. Acceptance criteria:

- Multi-arch image (`x86_64` and `aarch64`) pushed to a registry.
- SBOM generated, CVE scan gating the pipeline, image signed with Cosign.
- The same pipeline runs locally and in CI.

### With nix-oci: 34 lines

Container options (11 lines):

```nix
perSystem = { pkgs, ... }: {
  oci.containers.web = {
    package = pkgs.nginx;
    registry = "ghcr.io/acme";
    tags = [ "1.0.0" "latest" ];
    multiArch.systems = [ "x86_64-linux" "aarch64-linux" ];
    sbom.syft.enabled = true;
    cve.trivy.enabled = true;
    signing.cosign.enabled = true;
  };
};
```

GitHub Actions workflow (23 lines): each runner builds and pushes its
native architecture, a final job merges the manifest list and signs it.

```yaml
jobs:
  push:
    strategy:
      matrix:
        include:
          - os: ubuntu-24.04
            system: x86_64-linux
          - os: ubuntu-24.04-arm
            system: aarch64-linux
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v4
      - uses: DeterminateSystems/nix-installer-action@main
      - run: nix flake check
      - run: nix run .#oci-push-tmp-web-${{ matrix.system }}
  merge:
    needs: push
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: DeterminateSystems/nix-installer-action@main
      - run: nix run .#oci-merge-web
      - run: nix run .#sign-cosign-web -- ghcr.io/acme/web:1.0.0
```

Scanner, SBOM and signing tools are pinned by the flake lock and exposed as
flake outputs, so `nix flake check` and `nix run .#trivy-web` run the
identical gate on a laptop. No QEMU: each architecture builds natively or
cross-compiles.

### With Docker + Justfile + mise: about 61 lines

GitHub Actions workflow (40 lines):

```yaml
name: release
on:
  push:
    tags: ["v*"]
jobs:
  release:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: write
      id-token: write
    steps:
      - uses: actions/checkout@v4
      - uses: docker/setup-qemu-action@v3
      - uses: docker/setup-buildx-action@v3
      - uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
      - uses: docker/build-push-action@v6
        id: build
        with:
          context: .
          platforms: linux/amd64,linux/arm64
          push: true
          tags: ghcr.io/acme/web:${{ github.ref_name }}
      - uses: aquasecurity/trivy-action@0.28.0
        with:
          image-ref: ghcr.io/acme/web:${{ github.ref_name }}
          exit-code: "1"
          severity: CRITICAL,HIGH
      - uses: anchore/sbom-action@v0
        with:
          image: ghcr.io/acme/web:${{ github.ref_name }}
          format: spdx-json
          output-file: sbom.spdx.json
      - uses: sigstore/cosign-installer@v3
      - name: Sign image
        run: cosign sign --yes ghcr.io/acme/web@${{ steps.build.outputs.digest }}
```

`Justfile` additions for local parity (6 lines), a second implementation
of the same gates:

```just
scan:
    trivy image --exit-code 1 --severity CRITICAL,HIGH {{image}}

sbom:
    syft {{image}} -o spdx-json=sbom.spdx.json

sign digest:
    cosign sign --yes ghcr.io/acme/web@{{digest}}
```

`mise.toml` (5 lines), because the four CLIs must match CI's versions:

```toml
[tools]
just = "1.36.0"
trivy = "0.58.0"
syft = "1.18.0"
cosign = "2.4.1"
```

Plus the Dockerfile from scenario 1 (10 lines).

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 2 | 34 |
| Docker + Justfile + mise | 4 | about 61 |

Half the alternative's lines exist because local and CI are different
machines running different tool installations: the mise pins, the Justfile
recipes and the workflow steps all restate the pipeline. The `aarch64`
build also runs under QEMU emulation on the `buildx` path, which is
routinely several times slower than the native or cross-compiled build
nix-oci does.

## Scenario 5: systemd-supervised deployment

Persona: self-hosting operator. Acceptance criteria:

- The container runs supervised by systemd on a server, starts on boot and
  restarts on failure.
- Services depending on it wait until it's actually healthy.

### With nix-oci: 14 lines

In the server's NixOS configuration:

```nix
{ inputs, pkgs, ... }:
{
  imports = [ inputs.nix-oci.modules.nixos.nix-oci ];
  oci = {
    enable = true;
    backend = "podman";
    containers.web = {
      package = pkgs.nginx;
      autoStart = true;
      ports = [ "8080:8080" ];
    };
  };
}
```

The image is built from the same flake on (or for) the host: no registry,
no pull, no login. A container whose image carries a healthcheck gets
`sdnotify` integration, so `after = [ "web" ]` dependents start only once
the container reports healthy. The deployment rolls back together with the
rest of the system via `nixos-rebuild --rollback`. The same `oci.containers`
block works on [Home Manager and system-manager](../how-to/deploy-modules.md)
hosts.

### With Docker Compose + systemd: 23 lines

`compose.yaml` (11 lines):

```yaml
services:
  web:
    image: ghcr.io/acme/web:1.0.0
    ports:
      - "8080:8080"
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8080/"]
      interval: 15s
      timeout: 3s
      retries: 3
```

`/etc/systemd/system/web.service` (12 lines): `up --wait` blocks until
healthy, which gives dependents a readiness signal.

```ini
[Unit]
Description=web stack
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=true
WorkingDirectory=/opt/web
ExecStart=/usr/bin/docker compose up -d --wait
ExecStop=/usr/bin/docker compose down

[Install]
WantedBy=multi-user.target
```

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 1 | 14 |
| Docker Compose + systemd | 2 | 23 |

The counted lines are the smaller half of the work. The compose path also
needs the image delivered (a registry with credentials, or `docker save`
over `scp`), the unit copied to the host by some other mechanism, and the
healthcheck duplicated from the Dockerfile into the compose file. Updates
are `pull` + `up`, with no transactional rollback; the nix-oci path updates
and rolls back atomically with the host configuration it lives in.

## When this stack is the better choice

- Your images are built from ecosystems with first-class Dockerfile
  workflows and the team has no Nix experience to amortize.
- You deploy to hosts where you can't install Nix or run NixOS, Home
  Manager or system-manager.
- You need Windows containers; nix-oci images are Linux-only.
- Official upstream images plus small overlays genuinely cover your needs,
  as in scenario 2's tie.
