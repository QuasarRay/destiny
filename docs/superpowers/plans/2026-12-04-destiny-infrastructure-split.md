# Destiny Nix + Incus non-Kubernetes migration plan

> **For agentic workers:** Use superpowers:executing-plans for implementation and verification.

**Goal:** Keep the existing Kubernetes/Agones implementation unchanged; replace the independent shadow database image with Incus NixOS and bootstrap the missing tools via Nix on host and CI.

**Architecture:** `flake.nix` supplies the CI/host tools and NixOS Incus system images. The established Rust CI executor creates an Incus database instance for non-Kubernetes tests while Kind uses its existing OCI images and test implementation.

**Tech stack:** Nix, CachyOS/Ubuntu, PowerShell, Incus, NixOS, Rust, Litmus Helm.

**Spec:** `docs/superpowers/specs/2026-12-04-destiny-infrastructure-split-design.md`

## Global constraints

- No new tests, pipelines, changed Kubernetes manifests, or different Kind node images.
- No silent Docker fallback for the migrated PostgreSQL instance.
- No host OS replacement; Incus is a separate host service.
- Preserve `DESTINY_SUSPEND_HASH_PROVENANCE=true`; do not disable Nix store or downloaded-image integrity.
- Do not launch chaos experiments or enable canary while provenance is suspended.

## Work items

### Task 1: Declarative dependencies
**Files:** `flake.nix`
- [x] Define pinned nixpkgs CI/host tool profile.
- [x] Define NixOS support and PostgreSQL instance images.
- [ ] Evaluate with `nix flake show` and build both images on an x86_64-linux host.
- [ ] Commit generated `flake.lock` if desired for lockfile immutability beyond the pinned input commit.

### Task 2: Non-invasive host and CI bootstrap
**Files:** `tools/Install-NixIncus.ps1`
- [x] Bootstrap Nix when absent and install the tool profile.
- [x] Configure an independent Incus systemd daemon and import Nix-built images when requested.
- [ ] Run against real CachyOS and Ubuntu 24.04 hosts.
- [ ] Check package paths, cgroups, daemon and network capabilities.

### Task 3: Replace only non-Kubernetes helper image
**Files:** `.github/workflows/src/shadow.rs`
- [x] Replace the PostgreSQL Docker test instance with disposable Incus NixOS.
- [x] Pass the private Incus database address to the unchanged Docker-built candidate.
- [ ] Verify PostgreSQL health, cross-bridge routing, teardown, and full differential report.

### Task 4: Preserve and adapt existing workflows
**Files:** `.github/workflows/verify-rust-workflows.yml`, `.github/workflows/destiny-shadow.yml`, `.github/workflows/destiny-docs.yml`
- [x] Add pinned Nix installation and common bootstrap steps to existing jobs.
- [x] Preserve all stages, tests, manifests, Docker/Kind/Agones steps and promotion gates.
- [ ] Execute existing repository policy tests, Rust tests, docs and full E2E CI.
- [ ] Correct any observed integration errors without suppressing tests.

### Task 5: Litmus and user documentation
**Files:** `tools/Install-Litmus.ps1`, `deploy/README.md`
- [x] Resolve missing Litmus CLI dependencies through Nix.
- [ ] Confirm Helm chart availability and explicitly targeted kubeconfig against a disposable Kubernetes installation.
- [ ] Confirm no chaos experiment is created.

## Review focus

- Nix profile makes no host-wide OS changes except optional Nix bootstrap.
- Incus requires root access; only `sudo incus`, not implicit membership in `incus-admin`.
- NixOS PostgreSQL credentials are ephemeral and private; never publish its port.
- The existing Kind container images must not be changed or discarded.
- Any failing dependency or runtime check must return nonzero rather than publish an old success report.
