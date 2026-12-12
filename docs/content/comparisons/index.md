+++
title = "Comparisons"
description = "How nix-oci compares with Docker, Justfile, mise, shell glue and Dagger: side-by-side code for the same scenario, with counted lines"
+++

# Comparing nix-oci with other container toolchains

These pages put nix-oci next to the stacks teams commonly assemble for the
same job and show the code both sides must write and maintain, scenario by
scenario:

- [nix-oci versus Docker with a Justfile and mise](./vs-docker.md): the
  classic stack of a Dockerfile, a task runner, pinned CLI tools and shell
  glue.
- [nix-oci versus Dagger](./vs-dagger.md): pipeline-as-code in a
  general-purpose language.

They're explanation pages, not benchmarks: each scenario states its
acceptance criteria, shows complete working code for every stack, and counts
the lines you'd keep in a repository. Opinions are flagged as opinions, and
scenarios where the alternatives tie or win are called out.

## Personas and the scenarios picked for them

Each scenario was picked because it's where that persona spends real
maintenance time, and because the stacks diverge there. Tasks both sides
solve in one line (pull an image, run a shell) aren't compared.

| Persona | What they own | Scenario |
|---|---|---|
| Application developer | Getting their service into a correct image | [Minimal image with a healthcheck](./vs-docker.md#scenario-1-a-minimal-service-image-with-a-healthcheck), [image from a NixOS service](./vs-docker.md#scenario-2-an-image-from-a-nixos-service) |
| Security engineer | Hardening posture and proving it holds | [Hardened container](./vs-docker.md#scenario-3-a-hardened-container) |
| Platform engineer | The delivery pipeline and its local parity | [Supply-chain pipeline](./vs-docker.md#scenario-4-a-supply-chain-pipeline), [pipeline-as-code](./vs-dagger.md#scenario-1-a-build-scan-sign-and-push-pipeline) |
| Self-hosting operator | Containers supervised on a long-lived host | [systemd-supervised deployment](./vs-docker.md#scenario-5-systemd-supervised-deployment) |

## How the lines are counted

- Every file the scenario forces you to write is shown and counted:
  Dockerfiles, task runner recipes, tool pins, profiles, CI workflows,
  units, scripts and Nix modules.
- Blank lines and comment-only lines don't count.
- One-time bootstrap is excluded on both sides: installing Nix and the
  flake skeleton that imports nix-oci, and installing Docker, `just` and
  `mise` with their shims.
- Both sides are written to the same acceptance criteria, stated at the top
  of each scenario. Neither side is a straw man: the Docker code follows
  current upstream practice (multi-stage patterns, official actions,
  `compose up --wait`).

## Summary of the counts

| Scenario | Persona | nix-oci | Docker + Justfile + mise | Dagger |
|---|---|---|---|---|
| [Minimal image with healthcheck](./vs-docker.md#scenario-1-a-minimal-service-image-with-a-healthcheck) | Application developer | 12 | 19 | not compared |
| [Image from a NixOS service](./vs-docker.md#scenario-2-an-image-from-a-nixos-service) | Application developer | 19 | 21 | not compared |
| [Hardened container](./vs-docker.md#scenario-3-a-hardened-container) | Security engineer | 19 | about 316 | not compared |
| [Supply-chain pipeline](./vs-docker.md#scenario-4-a-supply-chain-pipeline) | Platform engineer | 34 | about 61 | [about 56](./vs-dagger.md#scenario-1-a-build-scan-sign-and-push-pipeline) |
| [systemd-supervised deployment](./vs-docker.md#scenario-5-systemd-supervised-deployment) | Self-hosting operator | 14 | 23 | not compared |

Two patterns show up across every scenario:

1. **The counts converge where an off-the-shelf artifact exists** (an
   official nginx image, `compose up --wait`) and diverge where you must
   author the artifact yourself (a seccomp profile, a pipeline with local
   parity, posture validation).
2. **The nix-oci lines are declarations, the alternative lines are
   procedures.** A declaration can't drift from the image it describes;
   a Justfile recipe, a CI step and a Dockerfile describing the same fact
   three times can.

## What the numbers don't show

Line counts are a proxy, and they hide costs in both directions.

Costs on the nix-oci side:

- You need Nix and flakes knowledge on the team; the error messages of the
  module system are harder to read than a Dockerfile build log.
- Evaluation takes time, and uncached builds of large closures take longer
  than pulling a pre-built base image.
- Images are Linux-only, and the deploy modules target NixOS, Home Manager
  and system-manager hosts.

Costs on the alternative side that no snippet shows:

- Drift: the `EXPOSE` line, the `-p` flag in the Justfile and the port in
  the compose file are three unlinked copies of one fact.
- Reproducibility: `FROM python:3.12-slim` means something different every
  week; a Nix closure is pinned by the lock file and rebuilds
  bit-for-bit.
- Parity: the local `just` recipes and the CI workflow are two
  implementations of the same pipeline; with nix-oci both run the same
  derivation and share a binary cache.
