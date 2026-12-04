# Destiny infrastructure split (2026-12-04)

## Target environments

- **GitHub Actions:** conventional Kubernetes with Agones on Talos Linux nodes. Incus manages infrastructure; NixOS is used for separate build/support instances, **not** as the Talos node operating system.
- **CachyOS laptop:** Rūsternetes binaries execute as host processes. Nix provides host dependencies; Destiny services run directly on the host for ordinary iteration.
- **Local chaos mode:** actual OCI Pods and Litmus infrastructure are started only when explicitly requested.

## Compatibility boundaries

1. Upstream Agones compatibility with Rūsternetes has not been demonstrated. Admission webhooks, APIService aggregation, Pod status transitions, UDP/hostPort and GameServer readiness require verification.
2. Agones controllers and SDK sidecars run in Pods and therefore cannot be active on fake, container-free nodes. Rūsternetes's optional youki runtime removes the Docker/Podman daemon but **does not** remove OCI-container overhead.
3. Litmus-core installs operators and CRDs; it cannot inject Pod faults against native host processes. Never deploy chaos experiments as part of normal development.
4. Talos is a node OS, not a NixOS application image. Incus Talos VMs require reliable nested virtualization. Standard GitHub-hosted nested virtualization is not guaranteed.
5. The existing CI Rust `cluster::smoke` provisions Kind, uses Docker image IDs and loads images via Kind. Changing the OS backend requires a separate Talos image-distribution, node-provisioning and cleanup implementation. The existing acceptance checks must remain intact.

## Changes authorized

- Add Nix-based host development dependencies, without replacing CachyOS.
- Provide opt-in Rūsternetes host setup and Litmus-core installation/verification.
- Preserve the existing CI workflow and existing tests. Only modify their existing implementation when the replacement is functionally equivalent and verified.
- Keep existing K3s script as a documented fallback until Rūsternetes + Agones compatibility is proven.

## Acceptance conditions

- Nix shell resolves the documented tools and does not start containers.
- Host Rūsternetes binary starts with a loopback-only API endpoint and remains separate from K3s.
- Litmus installation is opt-in, targets an explicit kubeconfig, installs **no** ChaosExperiment/ChaosEngine resources, and supports verification/upgrade.
- CI continues to execute the existing differential, negative control, Agones readiness, and real network checks.
- No new test suites or GitHub Actions workflows are introduced.

## Outstanding upstream dependencies

- Implement and validate a Talos-on-Incus VM provisioner plus an Incus NixOS support image, using official or verified images and suitable GitHub-hosted/self-hosted runner capabilities.
- Replace `cluster::smoke`'s Kind-specific image injection and lifecycle with Talos equivalents **before** switching CI's default provider.
- Prove Agones + Litmus-core functionality on the selected Rūsternetes commit in an isolated cluster. Do not silently drop Agones checks.
