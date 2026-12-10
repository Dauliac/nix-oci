{
  description = "Nix OCI";

  # CI does not need this: cachix-action configures the substituter from
  # the cache name. This is for local builds and for consumers of the
  # flake, who otherwise rebuild every nix2container layer themselves.
  nixConfig = {
    extra-substituters = [ "https://nix-oci.cachix.org" ];
    extra-trusted-public-keys = [
      "nix-oci.cachix.org-1:k3+lyJLil2woQucnLT+H79goR6GIXZ88e5jvhYQZKJU="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nix2container = {
      url = "github:nlewo/nix2container";
    };
    nix2container-turbo = {
      url = "github:schlarpc/nix2container-turbo";
      inputs.nix2container.follows = "nix2container";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
    };
    import-tree = {
      url = "github:denful/import-tree";
    };
    nix-lib = {
      url = "github:Dauliac/nix-lib";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    inputs@{
      flake-parts,
      nix2container,
      nix-lib,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      imports = [
        inputs.flake-parts.flakeModules.modules
        inputs.flake-parts.flakeModules.partitions
        ./nix/module.nix
        ./nix/templates.nix
      ];

      _module.args.import-tree = inputs.import-tree;

      # Dev-only outputs come from the dev partition
      partitionedAttrs.apps = "dev";
      partitionedAttrs.packages = "dev";
      partitionedAttrs.checks = "dev";
      partitionedAttrs.devShells = "dev";
      partitionedAttrs.formatter = "dev";
      partitionedAttrs.tests = "dev";

      # Doc-only outputs (isolated from consumers)
      partitionedAttrs.legacyPackages = "docs";

      partitions.docs = {
        extraInputsFlake = ./docs;
        module =
          { inputs, ... }:
          {
            imports = [
              inputs.github-actions-nix.flakeModules.default
              ./nix/docs.nix
              (import ./nix/flake-module.nix inputs)
            ];
            oci.enabled = true;
          };
      };

      partitions.dev = {
        extraInputsFlake = ./dev;
        module =
          { inputs, ... }:
          {
            imports = [
              # Full OCI library (same as consumers would import).
              (import ./nix/flake-module.nix inputs)
              # BDD test infrastructure (collector, VM builder, probes).
              (import ./nix/test-flake-module.nix inputs)
              # Example containers (auto-discovered via import-tree).
              # We import them here so `xi check` from root runs the full
              # BDD suite in one command, but `oci.enableFlakeOutputs = false`
              # keeps the ~160 per-container apps/packages/checks out of
              # `nix flake show`.
              (import ./nix/examples.nix { })
              # Treefmt formatter and check.
              ./nix/treefmt.nix
              # Vale prose lint (aggressive profile).
              ./nix/lint-vale.nix
            ];
            oci.enabled = true;
            # Suppress auto-emission of oci.flake.{apps,packages,checks} so
            # the root flake output stays clean. BDD checks are still wired
            # manually in perSystem below.
            oci.enableFlakeOutputs = false;
            # Expose nix-lib's auto-generated `flake.tests` output at root
            # only (extenders and the BDD `./tests` flake keep it hidden).
            oci.flake.exposeUnitTests = true;
            debug = true;
            perSystem =
              {
                config,
                pkgs,
                lib,
                ...
              }:
              {
                # Enable turbo push backend for all containers.
                oci.turbo.enable = true;
                # Lock files live at <project-root>/oci/.
                oci.fromImageManifestRootPath = ./oci + "/";

                # Expose BDD checks. `xi check` from root builds these:
                #   - `bdd-vm-<group>`: one VM per BDD spec-prefix bucket
                #     (deploy, runtime, hardening, performance, probes,
                #     ...), running that bucket's specs plus (on the
                #     designated host group, default `deploy`) the
                #     registry push pipeline. Replaces the single
                #     aggregate `bdd-vm` which kept getting killed by
                #     Azure spot preemption past the 4-15 min mark.
                #   - `bdd-app-<containerId>`: one minimal VM per container,
                #     loading only that container's oci-load-podman-* and
                #     probe apps. Nix's build scheduler runs them in parallel
                #     via `--max-jobs`; wall clock is `boot + max(per-container-load)`
                #     instead of the old aggregate's `boot + sum(per-container-load)`
                #     (which serialized ~44 apps at ~15 min each on cold storage).
                # The old `bdd-vm` aggregate is gone: nothing built it,
                # and it had drifted from the live path in two ways
                # (read the global `_vmBackend` so `requiresBackend` was
                # ignored, and waited on docker-registry unconditionally
                # where the shard path gates it), so it would have
                # failed for anyone who tried. `test.oci._bddAppsCheck`
                # still exists for the single-VM apps shape, but running
                # it via `nix flake check` is never the right call
                # because Nix cannot parallelize inside one derivation.
                checks =
                  lib.mapAttrs' (name: drv: lib.nameValuePair "bdd-vm-${name}" drv) (
                    config.test.oci._bddVmChecks or { }
                  )
                  // lib.mapAttrs' (name: drv: lib.nameValuePair "bdd-app-${name}" drv) (
                    config.test.oci._bddAppsChecks or { }
                  )
                  # `spec-eval` is the reader for `level = "eval"` specs,
                  # which nothing read before: test-vm.nix keeps only
                  # runtime and deploy. Its INSTANTIATION is the
                  # assertion, so the CI `eval` job catches a broken spec
                  # without building anything. See testing/spec-eval.nix.
                  // lib.optionalAttrs (config.test.oci._specEvalCheck != null) {
                    spec-eval = config.test.oci._specEvalCheck;
                  };

                # Opt-in multi-arch aggregate (design D8): NOT wired into
                # `checks.<sys>.*` because `nix flake check` unconditionally
                # builds every attr there, and cross-compile / emulated /
                # merge paths require a remote builder, QEMU binfmt, or a
                # live registry. Exposed under `packages.<sys>.multi-arch`
                # so it is buildable via `nix build .#multi-arch` (or the
                # explicit `nix build .#packages.<sys>.multi-arch`) but
                # never traversed by `nix flake check`. Task 8.5 wires a
                # workflow_dispatch job to build this on demand.
                packages.multi-arch =
                  let
                    layouts = lib.attrValues (config.oci.internal.multiArchOCILayouts or { });
                    mergeApps = lib.attrValues (config.oci.internal.mergeMultiArchApps or { });
                    parts = layouts ++ mergeApps;
                  in
                  pkgs.runCommand "nix-oci-multi-arch-aggregate"
                    {
                      # Force realisation of every multi-arch layout + merge
                      # app so a single `nix build .#multi-arch` covers all
                      # multi-arch build paths declared in the flake.
                      buildInputs = parts;
                    }
                    ''
                      mkdir -p "$out"
                      echo "multi-arch aggregate: ${toString (builtins.length parts)} derivation(s)" > "$out/report.txt"
                      ${lib.concatMapStringsSep "\n" (p: ''echo "${p}" >> "$out/report.txt"'') parts}
                    '';

                devShells.default = pkgs.mkShell {
                  packages =
                    with pkgs;
                    [
                      cosign
                      conftest
                      bats
                      parallel
                      lefthook
                      convco
                      regclient
                      act
                      vale
                      go-task
                    ]
                    ++ config.oci.internal.packages;
                  shellHook = ''
                    ${pkgs.go-task}/bin/task init
                  '';
                };
              };
          };
      };
    };
}
