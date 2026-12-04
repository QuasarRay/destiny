#Requires -Version 7.4
# Installs only Litmus execution infrastructure; never creates/runs a chaos experiment.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [string] $Kubeconfig,
    [switch] $Install,
    [switch] $Uninstall,
    [string] $Namespace = 'litmus',
    [string] $ChartVersion = '3.31.1'
)

$ErrorActionPreference = 'Stop'
if ($Install -and $Uninstall) { throw 'Choose only one of -Install or -Uninstall.' }
if (-not (Test-Path -LiteralPath $Kubeconfig -PathType Leaf)) {
    throw "Kubeconfig does not exist: $Kubeconfig"
}
if ($Namespace -notmatch '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$') {
    throw 'Namespace must be a DNS label.'
}
$resolved = (Resolve-Path -LiteralPath $Kubeconfig).Path
# Resolve missing Helm/kubectl through the same pinned Nix dependency profile
# as native development and CI. This does not start Incus or any chaos workload.
$missing = @('kubectl', 'helm') | Where-Object {
    -not (Get-Command $_ -ErrorAction SilentlyContinue)
}
if ($missing.Count -gt 0) {
    & (Join-Path $PSScriptRoot 'Install-NixIncus.ps1')
}
foreach ($tool in @('kubectl', 'helm')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "The Nix dependency setup did not provide $tool."
    }
}

$context = (& kubectl --kubeconfig $resolved config current-context) -join ''
if ($LASTEXITCODE -ne 0 -or -not $context) { throw 'Unable to resolve Kubernetes context.' }
$server = (& kubectl --kubeconfig $resolved config view --minify -o 'jsonpath={.clusters[0].cluster.server}') -join ''
if ($LASTEXITCODE -ne 0 -or -not $server) { throw 'Unable to resolve Kubernetes API endpoint.' }
Write-Host "Target Kubernetes context: $context ($server)"

# Never choose a different cluster implicitly or create default chaos resources.
if ($Install) {
    if ($PSCmdlet.ShouldProcess("$context / namespace $Namespace", "Install Litmus-core $ChartVersion")) {
        & helm repo add litmuschaos https://litmuschaos.github.io/litmus-helm/ --force-update
        if ($LASTEXITCODE -ne 0) { throw 'Failed to register Litmus Helm repository.' }
        & helm repo update litmuschaos
        if ($LASTEXITCODE -ne 0) { throw 'Failed to update Litmus Helm index.' }
        & helm upgrade --install chaos-core litmuschaos/litmus-core `
            --version $ChartVersion --namespace $Namespace --create-namespace `
            --kubeconfig $resolved --wait --timeout 10m
        if ($LASTEXITCODE -ne 0) { throw 'Litmus-core Helm installation failed.' }
    }
} elseif ($Uninstall) {
    if ($PSCmdlet.ShouldProcess("$context / namespace $Namespace", 'Uninstall Litmus-core')) {
        & helm uninstall chaos-core --namespace $Namespace --kubeconfig $resolved
        if ($LASTEXITCODE -ne 0) { throw 'Litmus-core uninstall failed.' }
        Write-Warning 'Helm may leave Litmus CRDs installed. Review CRDs explicitly before removing any.'
        return
    }
} else {
    Write-Host 'Read-only mode. Pass -Install explicitly to install infrastructure.'
}

& helm status chaos-core --namespace $Namespace --kubeconfig $resolved
if ($LASTEXITCODE -ne 0) {
    if (-not $Install) {
        Write-Warning 'Litmus-core is not installed on this cluster.'
        return
    }
    throw 'Litmus-core is not healthy after installation.'
}
& kubectl --kubeconfig $resolved --namespace $Namespace get deployments
if ($LASTEXITCODE -ne 0) { throw 'Could not list Litmus deployments.' }
& kubectl --kubeconfig $resolved get crd chaosengines.litmuschaos.io chaosexperiments.litmuschaos.io chaosresults.litmuschaos.io
if ($LASTEXITCODE -ne 0) { throw 'Litmus CRDs are not all established.' }
Write-Host 'Litmus infrastructure is installed. No chaos experiment was created or started.'
