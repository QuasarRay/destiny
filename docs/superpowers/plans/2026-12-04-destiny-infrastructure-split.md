# Destiny infrastructure split implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Configure Nix-first native CachyOS development, a host Rūsternetes alternative to K3s, and opt-in Litmus, while preserving all current CI tests and workflows until a real Talos/Incus replacement is verified.

**Architecture:** CachyOS runs native toolchains and Rūsternetes; Agones remains an OCI/Kubernetes component when enabled. CI's desired infrastructure is separate Incus NixOS support instances and Talos Kubernetes nodes, with Agones and the same existing workload acceptance contract.

**Tech stack:** Nix, CachyOS, PowerShell 7, Rust, Rūsternetes, Agones, Litmus Helm charts, Incus, Talos.

**Spec:** `docs/superpowers/specs/2026-12-04-destiny-infrastructure-split-design.md`

## Global constraints

- Do not create any new tests or GitHub Actions pipelines.
- Do not remove existing tests, provenance controls, rollback or acceptance criteria.
- Do not run chaos experiments automatically.
- Do not replace native host CachyOS with NixOS.
- Do not claim Talos/Incus runs on GitHub Actions without an actual cluster smoke pass.
- Do not overwrite or stop a pre-existing K3s installation.

## Review focus

- Unexpected root or host-wide network modifications: never perform without an explicit `-Install`.
- Kubeconfig target: verify it exists and is the intended cluster before deploying Litmus.
- Unsupported or missing Rūsternetes container backend: fail early without declaring Agones ready.
- Version drift of external Git revisions, Nix inputs and Helm charts: pin before production adoption.
- GitHub Actions VM restrictions and local image loading: block Talos promotion until verified.

### Task 1: Declarative dependencies
**Files:** create `flake.nix`.
- [ ] Define a CachyOS-compatible Nix devShell with build, Kubernetes and infrastructure tools.
- [ ] Define the NixOS support image for Incus separately from Talos machines.
- [ ] Evaluate with `nix flake show` and enter with `nix develop`.
- [ ] Commit generated `flake.lock` after evaluation on a Nix-equipped host.

### Task 2: Native host Rūsternetes
**Files:** create `tools/Install-HostRusternetes.ps1`; preserve `tools/Install-HostK3s.ps1`.
- [ ] Pin the selected upstream Rūsternetes commit and build the binary without OCI packaging.
- [ ] Configure loopback-only, dev-only runtime, data paths and an opt-in process launch.
- [ ] Verify API discovery and Node registration using the resulting kubeconfig.
- [ ] Separate lightweight native iteration from actual Agones Pod execution.

### Task 3: Litmus installation
**Files:** create `tools/Install-Litmus.ps1`.
- [ ] Install `litmus-core` only with explicit `-Install` and `-Kubeconfig`.
- [ ] Provide status and optional `-Uninstall`; do not launch experiments.
- [ ] Verify Helm release, CRDs and operator availability with kubectl.

### Task 4: Existing CI compatibility
**Files:** adapt `.github/workflows/src/cluster.rs` and `.github/workflows/destiny-shadow.yml` only once Talos bootstrapping, private registry, image identity, node access and teardown work.
- [ ] Provision Talos node(s) with Incus VMs; build or import a pinned NixOS support image.
- [ ] Preserve the existing Agones installation, Pod readiness and real network checks.
- [ ] Demonstrate the old `ci-cluster` smoke contract on the new provider.
- [ ] Run existing Rust workflow unit/integration checks and the complete differential pipeline, without adding tests.

### Task 5: Documentation and integration
**Files:** modify `deploy/README.md`.
- [ ] Document current/local/CI modes, commands, limitations and rollback.
- [ ] Clearly mark unverified infrastructure as experimental.
- [ ] Verify all references and generated config before merging.

## Verification status

This branch is **not** a declaration that all five tasks are complete. Runtime execution on the user's CachyOS laptop and on a GitHub-hosted nested-virtualization runner requires those real environments.
