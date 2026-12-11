# nix-oci

[![CI](https://github.com/Dauliac/nix-oci/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Dauliac/nix-oci/actions/workflows/ci.yml)
[![Deploy Documentation](https://github.com/Dauliac/nix-oci/actions/workflows/deploy-docs.yml/badge.svg?branch=main)](https://github.com/Dauliac/nix-oci/actions/workflows/deploy-docs.yml)
[![License: MIT](https://img.shields.io/github/license/Dauliac/nix-oci?color=blue)](./LICENSE)
[![Latest tag](https://img.shields.io/github/v/tag/Dauliac/nix-oci?label=release&sort=semver)](https://github.com/Dauliac/nix-oci/tags)
[![Built with Nix](https://img.shields.io/static/v1?label=built%20with&message=nix&color=5277C3&logo=nixos&logoColor=white)](https://nixos.org)
[![Powered by nix2container](https://img.shields.io/static/v1?label=powered%20by&message=nix2container&color=informational)](https://github.com/nlewo/nix2container)

<details>
<summary>More badges</summary>

[![Contributors](https://img.shields.io/github/contributors/Dauliac/nix-oci)](https://github.com/Dauliac/nix-oci/graphs/contributors)
[![Stars](https://img.shields.io/github/stars/Dauliac/nix-oci?style=flat)](https://github.com/Dauliac/nix-oci/stargazers)
[![Forks](https://img.shields.io/github/forks/Dauliac/nix-oci?style=flat)](https://github.com/Dauliac/nix-oci/network/members)
[![Last commit](https://img.shields.io/github/last-commit/Dauliac/nix-oci)](https://github.com/Dauliac/nix-oci/commits/main)
[![Open issues](https://img.shields.io/github/issues/Dauliac/nix-oci)](https://github.com/Dauliac/nix-oci/issues)
[![Open PRs](https://img.shields.io/github/issues-pr/Dauliac/nix-oci)](https://github.com/Dauliac/nix-oci/pulls)
[![flake-parts](https://img.shields.io/static/v1?label=module&message=flake-parts&color=5277C3)](https://flake.parts)
[![NixOS](https://img.shields.io/static/v1?label=module&message=NixOS&color=5277C3&logo=nixos&logoColor=white)](https://nixos.org/manual/nixos/stable/)
[![home-manager](https://img.shields.io/static/v1?label=module&message=home-manager&color=5277C3)](https://nix-community.github.io/home-manager/)
[![system-manager](https://img.shields.io/static/v1?label=module&message=system-manager&color=5277C3)](https://github.com/numtide/system-manager)

</details>

A [flake-parts](https://flake.parts), [NixOS](https://nixos.org/manual/nixos/stable/), [Home Manager](https://nix-community.github.io/home-manager/) and [system-manager](https://system-manager.net) module system for OCI containers, powered by [nix2container](https://github.com/nlewo/nix2container).

nix-oci lets you **build**, **deploy** and **run** containers entirely from Nix, including building images directly from NixOS service definitions.

📚 **Docs:** <https://dauliac.github.io/nix-oci/>

## Why nix-oci

nix-oci owns the full container lifecycle from a single declarative config: **declare, build, test, secure, publish, run**. Each stage is a Nix derivation: reproducible, cacheable, and identical on a laptop and in CI. What that buys you depends on where you sit.

### For developers

- **Local first, shift left.** `nix build` and `nix flake check` run the same image builds, CVE scans, and structure tests on your machine that CI runs later. Problems surface before the push, not after.
- **Flavors without friction.** A minimal production image, a debug image with a shell, a CI variant with test tooling: each is a small module override of the same container, not another Dockerfile to maintain.

Start with the [getting started guide](https://dauliac.github.io/nix-oci/getting-started.html).

### For platform engineers

- **One build cache for everyone.** Images that share a nixpkgs revision share store paths and registry layers. CI builds each dependency once for the whole organization, and pushes move only the layers that changed.
- **Standard tools, open pipeline.** The output is a plain OCI image, the toolchain is the community standard (Trivy, Grype, Syft, Cosign, Dockle, Container Structure Tests, dgoss, dive), and every library function (`lib.oci.*`) is overridable, so you can extend any stage without forking.

See the [architecture pages](https://dauliac.github.io/nix-oci/architecture/index.html).

### For security engineers

- **One dependency tree to audit.** Pin one nixpkgs revision and every image in the company inherits it. When the next CVE wave hits, you audit and patch one input instead of chasing a different base image and package manager in every Dockerfile.
- **Hardening is one line.** Seccomp with argument-level syscall filtering, AppArmor, capability dropping, and read-only rootfs ship with the module. CVE scanning (Trivy, Grype, Vulnix) and build-time coherence assertions run as part of the build.

See the [security pages](https://dauliac.github.io/nix-oci/security/index.html).

### For engineering managers

- **One container toolchain, not one per team.** Shared layers cut CI minutes and registry traffic, and a new service is a few lines of config instead of a new Dockerfile lineage to own.
- **Variants stop being a negotiation.** Debug, CI, and production images come from the same config, so teams stop shipping one bloated image because alternatives were too expensive to define.

### For legal and compliance

- **Provenance from the build, not from a wiki page.** OCI standard labels, build metadata, hardening posture, and Kubernetes PSS hints are stamped on every image automatically, and Cosign signing is built in.
- **SBOMs on every image.** Syft generation, CIS compliance checking, and image linting (Dockle) give audits a machine-readable trail.

## What you write vs. what you get

```mermaid
flowchart LR
    A["services.nginx.enable = true"] -->|"nix-oci"| B["Minimal image"]
    B --> C["Healthcheck"]
    B --> D["Hardening"]
    B --> E["Labels + metadata"]
    B --> F["Deploy-ready"]
```

## Three ways to use it

```mermaid
flowchart TD
    START(["I want a container"]) --> Q1{"What's my starting point?"}

    Q1 -->|"I have a binary / package"| PATH1["<b>Package mode</b><br/>package = pkgs.hello"]
    Q1 -->|"I have a NixOS service"| PATH2["<b>NixOS mode</b><br/>services.nginx.enable = true"]
    Q1 -->|"I have a Docker base image"| PATH3["<b>Base image mode</b><br/>fromImage.imageName = &quot;ubuntu&quot;"]

    PATH1 --> BUILD["nix build .#oci-hello"]
    PATH2 --> BUILD
    PATH3 --> BUILD

    BUILD --> DEPLOY{"Where do I run it?"}
    DEPLOY -->|"NixOS server"| D1["modules.nixos.nix-oci"]
    DEPLOY -->|"User desktop"| D2["modules.homeManager.nix-oci"]
    DEPLOY -->|"Any Linux distro"| D3["modules.systemManager.nix-oci"]
    DEPLOY -->|"CI / Registry"| D4["nix run .#oci-push-hello"]
```

## What you get for free

```mermaid
flowchart LR
    subgraph NO_CONFIG ["Zero config — enabled by default"]
        direction TB
        H["Healthchecks<br/><i>10 service adapters</i>"]
        S["Stop signals<br/><i>graceful shutdown</i>"]
        L["OCI labels<br/><i>annotations + K8s hints</i>"]
        V["Volumes + workdir<br/><i>from systemd dirs</i>"]
        O["Optimized layers<br/><i>shared across images</i>"]
    end

    subgraph ONE_LINE ["One line to enable"]
        direction TB
        SEC["Seccomp + AppArmor<br/><i>hardening.enable = true</i>"]
        PERF["Allocator + march<br/><i>performance.enable = true</i>"]
        HM["Dotfiles in containers<br/><i>homeManager.modules = [...]</i>"]
    end

    subgraph SCANNING ["Built-in scanning"]
        direction TB
        CVE["CVE scanning<br/><i>Trivy, Grype, Vulnix</i>"]
        SBOM["SBOM generation<br/><i>Syft</i>"]
        SIGN["Image signing<br/><i>Cosign</i>"]
    end
```

## Features

- **Build OCI images** declaratively from packages or NixOS modules
- **Deploy and run** containers on NixOS, Home Manager and system-manager via a unified `oci.*` API
- **Build containers from NixOS services**: write `services.nginx.enable = true` and get a minimal container image
- **10 service adapters**: nginx, httpd, caddy, postgresql, redis, bind, dnsmasq, postfix, vsftpd, php-fpm; each autoinjects healthcheck endpoints, stop signals, and foreground mode
- **Automatic metadata**: healthchecks, stop signals, working directories and volume declarations autoderived from NixOS service configuration
- **fromImage base images**: build on top of external OCI images (for example Docker Hub); identity files (`/etc/passwd`, `/etc/group`) pre-extracted at lock time, no IFD
- **Home Manager in containers**: use `homeManager.modules` to configure dotfiles, shell, git, and editors inside containers via Home Manager
- **Health-aware systemd services**: containers with healthchecks get `sdnotify` integration so dependent services wait until the container is healthy (`READY=1`)
- **Optimized layer sharing**: [popularity-based store-path layering](https://grahamc.com/blog/nix-and-layered-docker-images) so images sharing common dependencies share registry layers, reducing push and pull times
- **Multi-arch cross-compilation**: build `aarch64` images on `x86_64` without emulation
- **Hardening**: seccomp syscall filtering with argument-level filtering (namespace, socket, ioctl restrictions), io_uring blocking, memfd_create blocking, audit mode for profile discovery, AppArmor MAC (deny mount, ptrace, user namespace creation), capability dropping, read-only rootfs, no-new-privileges, DNS/TLS restrictions
- **Build-time assertions**: validates port/privilege coherence (for example privileged ports require root or capabilities) and hardening configuration consistency
- **Performance**: alternative memory allocators (mimalloc, tcmalloc) via `LD_PRELOAD`, glibc tunables, CPU-targeted builds (`-march`), glibc-hwcaps multi-level library optimization, zstd layer compression
- **Security scanning**: CVE scanning (Trivy, Grype, Vulnix), SBOM generation (Syft), credentials leak detection, image signing (cosign), CIS compliance checking, image linting (Dockle)
- **Automatic OCI labels**: OCI standard annotations, build metadata, hardening posture, Kubernetes PSS level, network ports, security hints
- **Nix-lib**: overridable pure function library (`config.lib.oci.*`) for ports, layers, labels, seccomp profiles, identity parsing, deploy helpers
- **initializeNixDatabase**: optionally populate `/nix/var/nix/db/db.sqlite` to run `nix` commands inside containers
- **Testing**: Container Structure Tests, dgoss, dive
- **Debug variants**: add shells and tools to any image for troubleshooting

## Quick Start: Build an image (flake-parts)

```nix
{
  inputs.nix-oci.url = "github:Dauliac/nix-oci";

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.nix-oci.modules.flake.nix-oci ];

      oci.enabled = true;

      perSystem = { pkgs, ... }: {
        oci.containers.hello = {
          package = pkgs.hello;
        };
      };
    };
}
```

Or use the template:

```bash
nix flake init -t github:Dauliac/nix-oci
```

## Quick Start: Deploy a container (NixOS)

```nix
{ inputs, pkgs, ... }:
{
  imports = [ inputs.nix-oci.modules.nixos.nix-oci ];

  oci = {
    enable = true;
    backend = "podman";
    containers.my-server = {
      package = pkgs.python3Minimal;
      entrypoint = [ "${pkgs.python3Minimal}/bin/python3" "-m" "http.server" "8080" ];
      autoStart = true;
      ports = [ "8080:8080" ];
    };
  };
}
```

## Quick Start: Build from a NixOS service

```nix
perSystem = { ... }: {
  oci.containers.my-caddy = {
    nixosConfig = {
      mainService = "caddy";
      modules = [
        ({ ... }: {
          services.caddy = {
            enable = true;
            virtualHosts."localhost:8080".extraConfig = ''
              respond "Hello from nix-oci!"
            '';
          };
        })
      ];
    };
    isRoot = true;
  };
};
```

## Documentation

- [Full documentation](https://dauliac.github.io/nix-oci/) (built with [mdBook](https://rust-lang.github.io/mdBook/))
- [nix-oci on flake.parts](https://flake.parts/options/nix-oci.html)
- [NixOS manual](https://nixos.org/manual/nixos/stable/)
- [Home Manager manual](https://nix-community.github.io/home-manager/)
- [system-manager](https://system-manager.net)
- [nix2container](https://github.com/nlewo/nix2container)
- [flake-parts](https://flake.parts)

## Examples

See the [examples](./examples) directory:

- [`examples/flake/`](./examples/flake/): flake-parts image building
- [`examples/deploy-nixos/`](./examples/deploy-nixos/): NixOS deployment
- [`examples/deploy-home-manager/`](./examples/deploy-home-manager/): Home Manager deployment
- [`examples/deploy-system-manager/`](./examples/deploy-system-manager/): system-manager deployment

## Contributing

Contributions are welcome! See [CONTRIBUTING.md](./CONTRIBUTING.md) for guidelines.

## License

MIT. See [LICENSE](./LICENSE).

## Acknowledgments

Thanks to the contributors of [nix2container](https://github.com/nlewo/nix2container) and [flake-parts](https://github.com/hercules-ci/flake-parts). Logo set in [Frames Part One](https://nathanlaurent.github.io/frames.html) by Nathan Laurent (SIL Open Font License).
