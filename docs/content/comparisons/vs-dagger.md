+++
title = "nix-oci versus Dagger"
description = "Pipeline-as-code compared: a Dagger TypeScript module against nix-oci options, with counted lines, caching and parity trade-offs"
+++

# nix-oci versus Dagger

Dagger and nix-oci overlap on one promise: define your delivery pipeline as
code, run it identically everywhere, cache aggressively. They come at it
from opposite ends. Dagger is a general-purpose pipeline engine: you write
functions in TypeScript, Go or Python that the Dagger engine executes as a
DAG of containerized steps. nix-oci is declarative: you state facts about
the image, and builds, scanners, signing and push apps are derived from
them. The honest comparison is the scenario where both claims meet, using
the counting rules from the [comparison overview](./index.md#how-the-lines-are-counted).

## Scenario 1: a build, scan, sign and push pipeline

Persona: platform engineer. Acceptance criteria are the same as the
[supply-chain scenario](./vs-docker.md#scenario-4-a-supply-chain-pipeline)
on the Docker page:

- Multi-arch image pushed to a registry.
- SBOM generated, CVE scan gating the pipeline, image signed with Cosign.
- The same pipeline runs locally and in CI.

### With nix-oci: 34 lines

The code is identical to the Docker page's
[nix-oci side](./vs-docker.md#with-nix-oci-34-lines): 11 lines of
container options plus a 23-line GitHub Actions workflow that calls
`nix flake check`, the per-architecture push apps and the manifest merge.

### With Dagger: about 56 lines

`.dagger/src/index.ts` (31 lines):

```typescript
import { dag, object, func, Directory, Platform } from "@dagger.io/dagger"

@object()
export class Pipeline {
  @func()
  async publish(source: Directory, tag: string): Promise<string> {
    const platforms = ["linux/amd64", "linux/arm64"] as Platform[]
    const variants = platforms.map((platform) =>
      dag.container({ platform }).build(source),
    )
    const ref = await dag
      .container()
      .publish(`ghcr.io/acme/web:${tag}`, { platformVariants: variants })
    await dag
      .container()
      .from("aquasec/trivy:0.58.0")
      .withExec(["trivy", "image", "--exit-code", "1", "--severity", "CRITICAL,HIGH", ref])
      .sync()
    await dag
      .container()
      .from("anchore/syft:v1.18.0")
      .withExec(["syft", ref, "-o", "spdx-json=/sbom.json"])
      .file("/sbom.json")
      .export("sbom.spdx.json")
    await dag
      .container()
      .from("ghcr.io/sigstore/cosign/cosign:v2.4.1")
      .withExec(["cosign", "sign", "--yes", ref])
      .sync()
    return ref
  }
}
```

`dagger.json` (5 lines):

```json
{
  "name": "pipeline",
  "sdk": "typescript",
  "engineVersion": "v0.15.1"
}
```

GitHub Actions workflow (10 lines):

```yaml
jobs:
  publish:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: dagger/dagger-for-github@v7
        with:
          verb: call
          module: .dagger
          args: publish --source=. --tag=${{ github.ref_name }}
```

Plus the Dockerfile that `.build(source)` reads, 10 lines from the
[Docker page's scenario 1](./vs-docker.md#with-docker--justfile--mise-19-lines).

### The gap

| Stack | Files | Lines |
|---|---|---|
| nix-oci | 2 | 34 |
| Dagger | 4 | about 56 |

The count is closer than against raw CI YAML because Dagger genuinely
delivers local parity: `dagger call publish` on a laptop runs the same
function CI runs. The structural differences sit elsewhere:

- **The image content stays imperative.** Dagger orchestrates the
  pipeline, but the image is still a Dockerfile (or `withExec` steps),
  with the same drift, base-image mutability and userland-bloat
  properties as on the [Docker page](./vs-docker.md). nix-oci replaces
  that layer too.
- **Caching granularity.** Dagger caches per operation, keyed on the
  recorded inputs of each step; a cache-buster early in a Dockerfile still
  invalidates everything after it. Nix caches per derivation,
  content-addressed over the full dependency graph, and the cache is a
  plain binary cache shareable between laptops and CI.
- **Runtime footprint.** Dagger needs its engine (a BuildKit-based daemon)
  running wherever the pipeline executes, plus a Node.js, Go or Python
  toolchain for the SDK. The nix-oci pipeline needs the Nix daemon that
  Nix users already run.
- **The multi-arch builds emulate.** The `linux/arm64` variant above runs
  under QEMU on an `x86_64` runner; nix-oci cross-compiles or builds
  natively per runner.

## Scenario 2: local and CI parity

Persona: application developer. Both tools pass this test, so no table;
what differs is what "the same" means.

With Dagger, parity means the same *function* executes in both places. The
steps re-run in containers on each machine, and produce the same result as
long as every `from()` tag and package installation inside the steps still
resolves the same way, which tags don't guarantee.

With nix-oci, parity means the same *derivation hash*. If a laptop and CI
agree on the flake lock, they build bit-for-bit identical images, and a
shared binary cache means whoever builds second downloads instead of
rebuilding. `nix build .#oci-web` locally and in CI isn't two runs of one
script; it's one build, reused:

```sh
nix build .#oci-web
nix run .#trivy-web
```

## When Dagger is the better choice

- Your pipeline is more than images: test matrices, ephemeral service
  dependencies, notifications, release chores. Dagger is a general
  pipeline language; nix-oci only covers the container lifecycle and
  delegates the rest to `nix` and your CI.
- The team ships TypeScript, Go or Python and wants pipeline logic in the
  language it already knows, with its testing and typing tools.
- You're keeping existing Dockerfiles and want portable CI around them
  without adopting Nix.
- You need caching for non-Nix build systems (npm installs, Gradle
  builds) without teaching Nix about them; Dagger's cache volumes handle
  that directly.

The two also compose: a Dagger pipeline can call `nix build` for the image
and keep orchestration in Dagger, which keeps the reproducible-image
property while using Dagger for the surrounding workflow.
