# Deploy Destiny with Agones

The matchmaker POSTs the [allocation policy](allocation/gameserverallocation.yaml) to the namespaced Agones allocation API. The policy selects a Ready simulation GameServer from the environment's Fleet. Each allocation reserves one complete Ballpark. PostgreSQL stores the authority, affinity bindings, tick journal and command outcomes. Simulation workers reach the Agones SDK sidecar over loopback and serve HTTP on port 8081 because the SDK reserves port 8080 for its own health server. The placement advertises gRPC and HTTP origins for the worker and the replication Service. If replication HTTP is exposed through a different origin, set `DESTINY_REPLICATION_HTTP_TARGET` on the matchmaker to that origin.

The worker's advertised gRPC port comes from the Fleet's `grpc` GameServer port. Its HTTP port comes from the simulation container's named `http` port. Keep these declarations consistent with the simulation listener settings when overriding the defaults.

## Cluster setup

Install Agones 1.62 with Helm on a supported Kubernetes cluster with a default storage class. The overlays create the namespace resources and bind the local Agones SDK service account to the ClusterRole provided by Agones. [Agones Helm installation](https://agones.dev/site/docs/installation/install-agones/helm/) · [Agones SDK service accounts](https://agones.dev/site/docs/advanced/service-accounts/)

| Overlay | Namespace | Fleet capacity |
| --- | --- | --- |
| `overlays/shadow` | `destiny-shadow` | 3–6 workers |
| `overlays/canary` | `destiny-canary` | 3–8 workers |
| `overlays/production` | `destiny` | 3–30 workers |

Provision a separate `destiny-secrets` Secret and database for each namespace. The bundled StatefulSet uses a 10 GiB persistent volume and the database and username `destiny`. Set `POSTGRES_PASSWORD` for initialization and `DATABASE_URL` to the corresponding PostgreSQL URI at `destiny-postgres:5432/destiny`, with the password percent-encoded where necessary. Supply `credentials.json` with the trusted service principals, distinct high-entropy authorization values and their capabilities.

| Principal | Capabilities |
| --- | --- |
| Gameplay service | `place`, `resolve`, `command` |
| Scheduler | `relocate`, `retire` |
| Replication worker | `watch_all` |
| Session gateway | `resolve`, `watch_view` |

To prepare the shadow namespace, store each PostgreSQL value in a separate file without a trailing newline and keep the authorization values in the credentials JSON file.

```sh
kubectl apply -f deploy/overlays/shadow/namespace.yaml
kubectl -n destiny-shadow create secret generic destiny-secrets \
  --from-file=POSTGRES_PASSWORD=/secure/path/postgres-password \
  --from-file=DATABASE_URL=/secure/path/postgres-uri \
  --from-file=credentials.json=/secure/path/credentials.json
```

Render the overlay and substitute the tested image digest for the `destiny-services` image alias. The Fleet's image is also covered by the Kustomize image transformer.

```sh
kubectl kustomize deploy/overlays/shadow > /tmp/destiny-shadow.yaml
python3 shadow/pin_image.py /tmp/destiny-shadow.yaml "$DESTINY_IMAGE_DIGEST"
kubectl apply --server-side --dry-run=server -f /tmp/destiny-shadow.yaml
kubectl apply --server-side -f /tmp/destiny-shadow.yaml
kubectl -n destiny-shadow rollout status statefulset/destiny-postgres
kubectl -n destiny-shadow rollout status deployment/destiny-matchmaker
kubectl -n destiny-shadow rollout status deployment/destiny-replication
kubectl -n destiny-shadow get fleet destiny-simulation
```

## Shadow and canary promotion

1. Compare captured native ticks against an isolated candidate using the [shadow replay instructions](../shadow/README.md). Check the reports for mismatches and replay failures.
2. Deploy the digest that passed comparison through the canary job. Verify that PostgreSQL and both service deployments are ready and the simulation Fleet has Ready GameServers. Exercise placement, simulation and replication in the canary namespace.
3. Route a selected cohort of whole matches to the canary matchmaker. Keep every interacting affinity on one authority. For rollback, stop new canary placements and drain or retire the remaining canary matches before routing their affinity keys elsewhere.
4. Promote the tested digest to production after canary verification. The Fleet rolls Ready capacity as allocated workers finish their matches. Relocate a live match within its environment when an explicit change of worker is required.

## Nix dependency management and non-Kubernetes Incus helpers

On CachyOS, keep the host OS and Kubernetes installation unchanged. Run the
Nix-managed setup from PowerShell in this repository:

```powershell
pwsh -File tools/Install-NixIncus.ps1
nix --extra-experimental-features 'nix-command flakes' develop
```

The first command bootstraps the official Nix installer if necessary and
installs the pinned `ci-tools` profile (PowerShell, Rustup, Python 3.12,
CMake/LLVM, Incus, Helm, kubectl and other development dependencies).
Neither command starts Incus or any container during ordinary development.

To explicitly prepare the separate Incus runtime and two NixOS support images:

```powershell
pwsh -File tools/Install-NixIncus.ps1 -ConfigureIncus -BuildImages
```

This imports NixOS system container images `destiny-ci-support` and
`destiny-ci-postgres`. Use `-LaunchSupport` to launch a support instance.
The PostgreSQL image uses disposable `shadow` test credentials and must
not be published or used for persistent databases.

The existing differential CI runner now creates ephemeral NixOS Incus
PostgreSQL instead of using `postgres:17-bookworm`. Its remaining Docker
images are preserved: they build and test exactly the OCI artifacts used by
the **unchanged** Kind/Agones cluster tests. In CI, a pinned Nix installation
step prepares user-space dependencies on every runner; the differential job
also enables Incus and imports the NixOS images. Host Docker still supplies
Kubernetes application images and the legacy test reference.

Litmus remains opt-in, using an explicit kubeconfig. Helm and kubectl are
provisioned automatically through the same Nix dependency profile if missing:

```powershell
pwsh -File tools/Install-Litmus.ps1 -Kubeconfig "$HOME/.kube/destiny-k3s.yaml" -Install
```

**Provenance:** `DESTINY_SUSPEND_HASH_PROVENANCE=true` is set in the CI jobs,
bootstrapper and Nix development shell. This only suspends the checked-in
workflow executable/source inventory hash check; Nix integrity and real
image identity checks remain enabled. The canary stage stays disabled.
The Incus/NixOS CI integration is experimental until verified on a runner.
Do not assume it passed merely because these files were committed.

## Local CachyOS Kubernetes

Run K3s directly on the developer's CachyOS host using `pwsh -File tools/Install-HostK3s.ps1 -Install`. The control plane, kubelet and containerd run as host systemd services, not inside Kind, Docker or a VM. Set `$env:KUBECONFIG = Join-Path $HOME '.kube/destiny-k3s.yaml'` before using the overlay commands above. Run the same script without `-Install` to verify the service. Provision Agones and namespace secrets separately. CI's disposable Kind installation remains isolated and does not modify the local cluster.
