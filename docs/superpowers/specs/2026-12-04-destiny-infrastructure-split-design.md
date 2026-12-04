# Destiny Nix + Incus infrastructure design (revised 2026-12-04)

## Scope of current migration

**Keep Kubernetes completely unchanged.** GitHub Actions continues to use the existing Kind/Agones cluster, Docker image build/import, manifests, GameServer readiness and existing acceptance tests. Talos and EKS emulation are deferred. The CachyOS K3s script remains available; this change does not install or modify Rūsternetes.

**Replace non-Kubernetes helper containers only.** The standalone `postgres:17-bookworm` container used for the shadow comparison's disposable database is replaced with an ephemeral **Incus NixOS system container**. The Destiny OCI images are retained because the same images are exercised by the existing Kubernetes tests and the differential oracle.

**Install missing user-space dependencies through Nix** on both CachyOS and GitHub's Ubuntu runners. `flake.nix` pins nixpkgs, provides `ci-tools`, and defines `ciSupport` and `ciPostgres` NixOS Incus image configurations. The initial Nix bootstrap necessarily uses the official Nix installer; everything after that is Nix-managed. On a non-NixOS host, the Nix-provided Incus daemon is enabled through a dedicated systemd service, without replacing the OS or K3s.

**Litmus** remains an opt-in Helm installation targeting an explicit existing Kubernetes kubeconfig; its CLI prerequisites are installed by Nix. No experiments are scheduled and no additional tests or workflows are introduced.

## Existing tests that must remain

- Rust workflow tool build, existing repository policy/contract tests.
- Docker-built Destiny image candidate identity used by the Kind/Agones smoke test.
- Shadow fixture comparisons, live-capture replay, mutation-negative controls, and real Agones Fleet readiness.
- Kubernetes manifests, API version, cluster smoke, Helm Agones and existing artifact handling.
- Canary promotion guard, currently disabled during provenance suspension.

## Hash behavior

`DESTINY_SUSPEND_HASH_PROVENANCE=true` skips the **checked-in CI Rust executable/source hash inventory**. It does not disable Nix store content integrity, downloaded release checksums, OCI image identity checks, or comparison correctness assertions. Canary promotion remains disabled while provenance is suspended.

## Runtime boundaries

The new NixOS database container runs on the Incus private bridge and is only intended for disposable CI validation; it contains the fixed `shadow` test account. The application candidate Docker container accesses its private Incus address through the host routing; connectivity must be validated on the actual GitHub runner. Incus host bridge and Docker networking are distinct, and the migration is incomplete until that network route and clean teardown pass.

## Remaining verification

No local CachyOS or GitHub-hosted CI run has yet been confirmed to pass the new Incus integration. Missing Nix tooling, Incus capabilities, NixOS image activation, package closure errors or blocked cross-bridge traffic must fail visibly rather than silently reverting to Docker PostgreSQL.

See `tools/Install-NixIncus.ps1`, `tools/Install-Litmus.ps1` and the existing `.github/workflows/destiny-shadow.yml`.
