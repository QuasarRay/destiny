#Requires -Version 7.4
# Nix-managed tools on CachyOS or Ubuntu; Incus is opt-in during native development.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch] $ConfigureIncus,
    [switch] $BuildImages,
    [switch] $LaunchSupport,
    [switch] $SkipNixBootstrap,
    [string] $SupportInstance = 'destiny-ci-support'
)

$ErrorActionPreference = 'Stop'
if (-not $IsLinux) { throw 'Linux is required for Nix/Incus bootstrap.' }
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'The Nix/Incus image configurations currently target x86_64-linux.'
}
if ($LaunchSupport -and -not $BuildImages) {
    throw 'Pass -BuildImages together with -LaunchSupport.'
}
if ($BuildImages -and -not $ConfigureIncus) {
    throw 'Pass -ConfigureIncus when building and importing Incus images.'
}
if ($SupportInstance -notmatch '^[a-z][a-z0-9-]*$') {
    throw 'Invalid Incus instance name.'
}

$root = Split-Path -Parent $PSScriptRoot
$profile = Join-Path $HOME '.local/state/nix/profiles/destiny-ci-tools'
$installNix = (Get-Command nix -ErrorAction SilentlyContinue)
if (-not $installNix) {
    foreach ($candidate in @('/nix/var/nix/profiles/default/bin/nix',
            (Join-Path $HOME '.nix-profile/bin/nix'))) {
        if (Test-Path -LiteralPath $candidate) {
            $env:PATH = "$(Split-Path -Parent $candidate):$env:PATH"
            $installNix = Get-Command nix -ErrorAction SilentlyContinue
            break
        }
    }
}
if (-not $installNix) {
    if ($SkipNixBootstrap) { throw 'Nix is missing and -SkipNixBootstrap was selected.' }
    if ($PSCmdlet.ShouldProcess('Nix package manager', 'Install via the official NixOS community installer')) {
        $script = Join-Path ([IO.Path]::GetTempPath()) "destiny-nix-installer-$PID.sh"
        try {
            & curl --proto '=https' --tlsv1.2 --fail --location --silent --show-error `
                --output $script https://channels.nixos.org/nix-latest/nix-installer
            if ($LASTEXITCODE -ne 0) { throw 'Could not download the official Nix installer.' }
            & sh $script install linux --no-confirm
            if ($LASTEXITCODE -ne 0) { throw 'Nix installation failed.' }
        } finally {
            Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
        }
        $env:PATH = "/nix/var/nix/profiles/default/bin:$env:PATH"
    }
}

if (-not (Get-Command nix -ErrorAction SilentlyContinue)) {
    if ($WhatIfPreference) { return }
    throw 'Nix is not available after installation.'
}

if ($PSCmdlet.ShouldProcess($profile, 'Install the complete Destiny CI/host dependency profile with Nix')) {
    $parent = Split-Path -Parent $profile
    [void][IO.Directory]::CreateDirectory($parent)
    Push-Location -LiteralPath $root
    try {
        # Nix itself verifies store contents; only Destiny workflow provenance is suspended.
        & nix --extra-experimental-features 'nix-command flakes' profile install `
            --profile $profile '.#ci-tools'
        if ($LASTEXITCODE -ne 0) { throw 'Nix failed to install the Destiny dependency profile.' }
    } finally { Pop-Location }
}

$toolsBin = Join-Path $profile 'bin'
if (Test-Path -LiteralPath $toolsBin) {
    $env:PATH = "${toolsBin}:$env:PATH"
    if ($env:GITHUB_PATH) {
        # GitHub prepends every GITHUB_PATH entry in order. Keep the runner's
        # native PowerShell and Python launcher ahead of Nix tools to prevent
        # Nix's newer glibc/libdl runtime from entering Ubuntu Python processes.
        Add-Content -LiteralPath $env:GITHUB_PATH -Value $toolsBin
        Add-Content -LiteralPath $env:GITHUB_PATH -Value '/usr/bin'
    }
}
$env:DESTINY_SUSPEND_HASH_PROVENANCE = 'true'
if ($env:GITHUB_ENV) {
    Add-Content -LiteralPath $env:GITHUB_ENV -Value 'DESTINY_SUSPEND_HASH_PROVENANCE=true'
}
if ($WhatIfPreference) { return }

foreach ($name in @('nix', 'incus', 'incusd', 'helm', 'kubectl', 'pwsh', 'python3', 'rustup')) {
    if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
        throw "Missing $name in the Nix profile."
    }
}

# sudo commonly removes the user Nix profile from PATH, so use an absolute
# executable path from the Nix profile for every elevated Incus operation.
$incusExecutable = (Get-Command incus -ErrorAction Stop).Source
$env:DESTINY_INCUS_BIN = $incusExecutable
if ($env:GITHUB_ENV) {
    Add-Content -LiteralPath $env:GITHUB_ENV -Value "DESTINY_INCUS_BIN=$incusExecutable"
}
if (-not $ConfigureIncus) {
    Write-Host "Nix profile ready: $profile. No containers or Incus daemon were started."
    return
}

# Incus reads root's subordinate UID/GID allocations at daemon startup.
# Nix provides the binaries and images, but cannot create these host mappings.
# The large contiguous range follows the upstream Incus source-install guidance.
# Never modify an existing developer host's account mappings automatically.
function Test-RootSubidRange([string] $File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $false }
    foreach ($line in (Get-Content -LiteralPath $File)) {
        if ($line -match '^root:[0-9]+:([0-9]+)
# without installing an OS-distribution Incus package.
# The administrative daemon socket group is required even if access uses sudo.
& getent group incus-admin *> $null
if ($LASTEXITCODE -ne 0) {
    & sudo groupadd --system incus-admin
    if ($LASTEXITCODE -ne 0) { throw 'Could not create incus-admin system group.' }
}
$existingDaemon = & systemctl is-active incus.service 2>$null
$activeSystemIncus = ($LASTEXITCODE -eq 0)
if (-not $activeSystemIncus) {
    $unitName = 'destiny-incus.service'
    $unitPath = "/etc/systemd/system/$unitName"
    $daemon = (Get-Command incusd -ErrorAction Stop).Source
    # The Nix tool profile provides dnsmasq with DBus support disabled;
    # bridge DHCP/DNS therefore needs no cross-distribution library paths.
    $unitText = @"
[Unit]
Description=Destiny Incus daemon from a Nix-managed tool profile
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=PATH=${toolsBin}:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$daemon --group incus-admin
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
"@
    $tempUnit = Join-Path ([IO.Path]::GetTempPath()) "destiny-incus-$PID.service"
    try {
        [IO.File]::WriteAllText($tempUnit, $unitText)
        & sudo install -m 0644 -- $tempUnit $unitPath
        if ($LASTEXITCODE -ne 0) { throw 'Unable to install Incus systemd unit.' }
    } finally {
        Remove-Item -LiteralPath $tempUnit -Force -ErrorAction SilentlyContinue
    }
    & sudo systemctl daemon-reload
    if ($LASTEXITCODE -ne 0) { throw 'Could not reload systemd.' }
    & sudo systemctl enable --now $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not start Nix-managed Incus daemon.' }
    & sudo systemctl restart $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not restart Nix-managed Incus with updated dependencies.' }
}

# System containers are privileged to manage the host through the daemon.
# Never add the active user to incus-admin implicitly. Use sudo for management.
# Fail quickly with actionable systemd diagnostics instead of losing ninety
# seconds waiting for a socket that will never appear.
Start-Sleep -Seconds 3
& sudo systemctl is-active --quiet destiny-incus.service
$localIncusActive = ($LASTEXITCODE -eq 0)
& sudo systemctl is-active --quiet incus.service
$systemIncusActive = ($LASTEXITCODE -eq 0)
if (-not $localIncusActive -and -not $systemIncusActive) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon service stopped unexpectedly; see journal above.'
}
& sudo $incusExecutable admin waitready --timeout 20
if ($LASTEXITCODE -ne 0) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon is not ready; see journal above.'
}

# Incus generates its dnsmasq AppArmor profile with #include <abstractions/base>.
# On non-NixOS hosts the default base omits /nix/store. Allow read and mmap
# of immutable store artifacts while keeping dnsmasq's AppArmor confinement.
# A writable/raw.dnsmasq workaround would disable confinement and is forbidden.
$aaBase = '/etc/apparmor.d/abstractions/base'
if ((Test-Path -LiteralPath '/sys/kernel/security/apparmor') -and
    (Test-Path -LiteralPath $aaBase -PathType Leaf)) {
    $aaContents = Get-Content -LiteralPath $aaBase -Raw
    if ($aaContents -notmatch 'include(?:\s+if\s+exists)?\s*<abstractions/base\.d>') {
        throw 'AppArmor base lacks an abstraction extension. Configure a narrowly scoped Nix store policy manually before initializing Incus.'
    }
    $aaDir = '/etc/apparmor.d/abstractions/base.d'
    $aaRuleFile = Join-Path $aaDir 'destiny-nix-store'
    $aaText = @'
# Destiny: read/mmap immutable Nix store libraries for Incus helpers.
# No writes, no executable transitions, and no AppArmor bypass.
/nix/store/** mr,
'@
    $tempRule = Join-Path ([IO.Path]::GetTempPath()) "destiny-nix-apparmor-$PID"
    try {
        [IO.File]::WriteAllText($tempRule, $aaText + [Environment]::NewLine)
        & sudo install -d -m 0755 -- $aaDir
        if ($LASTEXITCODE -ne 0) { throw 'Could not create AppArmor extension directory.' }
        & sudo install -m 0644 -- $tempRule $aaRuleFile
        if ($LASTEXITCODE -ne 0) { throw 'Could not install Nix store AppArmor access rule.' }
    } finally { Remove-Item -LiteralPath $tempRule -Force -ErrorAction SilentlyContinue }
    Write-Host "Installed read/mmap-only AppArmor Nix store extension: $aaRuleFile"
}
$pools = & sudo $incusExecutable storage list --format json
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect Incus storage pools.' }
if ((@($pools | ConvertFrom-Json).Count) -eq 0) {
    & sudo $incusExecutable admin init --minimal
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize Incus.' }
}
Write-Host 'Nix-managed Incus daemon ready.'

if (-not $BuildImages) { return }

function Import-Image([string] $Configuration, [string] $Alias) {
    $exists = & sudo $incusExecutable image info $Alias 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "Incus image already available: $Alias"
        return
    }
    Push-Location -LiteralPath $root
    try {
        $path = ".#nixosConfigurations.$Configuration.config.system.build"
        $metadata = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.metadata") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix image metadata build failed: $Configuration" }
        $filesystem = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.squashfs") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix squashfs build failed: $Configuration" }
        # NixOS changed the metadata archive's name across releases.
        $metadataDir = Join-Path $metadata 'tarball'
        $metadataArchives = @(Get-ChildItem -LiteralPath $metadataDir -Filter '*.tar.xz' -File)
        if ($metadataArchives.Count -ne 1) {
            throw "Expected one Incus metadata archive in: $metadataDir"
        }
        $metaTar = $metadataArchives[0].FullName
        # The squashfs derivation may output a directory containing an image.
        $rootfs = if (Test-Path -LiteralPath $filesystem -PathType Leaf) {
            $filesystem
        } else {
            $images = @(Get-ChildItem -LiteralPath $filesystem -Filter '*.squashfs' -File)
            if ($images.Count -ne 1) {
                throw "Expected one NixOS squashfs root filesystem in: $filesystem"
            }
            $images[0].FullName
        }
        & sudo $incusExecutable image import $metaTar $rootfs --alias $Alias
        if ($LASTEXITCODE -ne 0) { throw "Incus image import failed: $Configuration" }
    } finally { Pop-Location }
}
Import-Image -Configuration 'ciSupport' -Alias 'destiny-ci-support'
Import-Image -Configuration 'ciPostgres' -Alias 'destiny-ci-postgres'

if ($LaunchSupport) {
    & sudo $incusExecutable info $SupportInstance *> $null
    if ($LASTEXITCODE -ne 0) {
        & sudo $incusExecutable launch destiny-ci-support $SupportInstance -c security.nesting=true
        if ($LASTEXITCODE -ne 0) { throw 'Could not launch NixOS support container.' }
    }
    & sudo $incusExecutable exec $SupportInstance -- /run/current-system/sw/bin/pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'
    if ($LASTEXITCODE -ne 0) { throw 'Incus NixOS support container is not ready.' }
}
Write-Host 'NixOS Incus images installed. Kubernetes configuration was not modified.'
 -and [long] $Matches[1] -ge 10000000) {
            return $true
        }
    }
    return $false
}

$subidFiles = @('/etc/subuid', '/etc/subgid')
$missingRootRanges = @($subidFiles | Where-Object { -not (Test-RootSubidRange $_) })
if ($missingRootRanges.Count -gt 0) {
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
        throw "Incus needs a >=10M subordinate UID/GID range for root in $($missingRootRanges -join ', '). Configure the host's idmap allocation before starting Incus."
    }

    # GitHub-hosted runners are ephemeral. Refuse collisions instead of silently
    # taking host IDs that are already delegated to another account.
    $firstId = [long] 1000000
    $lastId = [long] 10999999
    foreach ($file in $missingRootRanges) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "Missing $file; cannot safely configure Incus subordinate IDs."
        }
        foreach ($line in (Get-Content -LiteralPath $file)) {
            if ($line -match '^[^:#]+:([0-9]+):([0-9]+)
# without installing an OS-distribution Incus package.
# The administrative daemon socket group is required even if access uses sudo.
& getent group incus-admin *> $null
if ($LASTEXITCODE -ne 0) {
    & sudo groupadd --system incus-admin
    if ($LASTEXITCODE -ne 0) { throw 'Could not create incus-admin system group.' }
}
$existingDaemon = & systemctl is-active incus.service 2>$null
$activeSystemIncus = ($LASTEXITCODE -eq 0)
if (-not $activeSystemIncus) {
    $unitName = 'destiny-incus.service'
    $unitPath = "/etc/systemd/system/$unitName"
    $daemon = (Get-Command incusd -ErrorAction Stop).Source
    # The Nix tool profile provides dnsmasq with DBus support disabled;
    # bridge DHCP/DNS therefore needs no cross-distribution library paths.
    $unitText = @"
[Unit]
Description=Destiny Incus daemon from a Nix-managed tool profile
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=PATH=${toolsBin}:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$daemon --group incus-admin
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
"@
    $tempUnit = Join-Path ([IO.Path]::GetTempPath()) "destiny-incus-$PID.service"
    try {
        [IO.File]::WriteAllText($tempUnit, $unitText)
        & sudo install -m 0644 -- $tempUnit $unitPath
        if ($LASTEXITCODE -ne 0) { throw 'Unable to install Incus systemd unit.' }
    } finally {
        Remove-Item -LiteralPath $tempUnit -Force -ErrorAction SilentlyContinue
    }
    & sudo systemctl daemon-reload
    if ($LASTEXITCODE -ne 0) { throw 'Could not reload systemd.' }
    & sudo systemctl enable --now $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not start Nix-managed Incus daemon.' }
    & sudo systemctl restart $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not restart Nix-managed Incus with updated dependencies.' }
}

# System containers are privileged to manage the host through the daemon.
# Never add the active user to incus-admin implicitly. Use sudo for management.
# Fail quickly with actionable systemd diagnostics instead of losing ninety
# seconds waiting for a socket that will never appear.
Start-Sleep -Seconds 3
& sudo systemctl is-active --quiet destiny-incus.service
$localIncusActive = ($LASTEXITCODE -eq 0)
& sudo systemctl is-active --quiet incus.service
$systemIncusActive = ($LASTEXITCODE -eq 0)
if (-not $localIncusActive -and -not $systemIncusActive) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon service stopped unexpectedly; see journal above.'
}
& sudo $incusExecutable admin waitready --timeout 20
if ($LASTEXITCODE -ne 0) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon is not ready; see journal above.'
}

# Incus generates its dnsmasq AppArmor profile with #include <abstractions/base>.
# On non-NixOS hosts the default base omits /nix/store. Allow read and mmap
# of immutable store artifacts while keeping dnsmasq's AppArmor confinement.
# A writable/raw.dnsmasq workaround would disable confinement and is forbidden.
$aaBase = '/etc/apparmor.d/abstractions/base'
if ((Test-Path -LiteralPath '/sys/kernel/security/apparmor') -and
    (Test-Path -LiteralPath $aaBase -PathType Leaf)) {
    $aaContents = Get-Content -LiteralPath $aaBase -Raw
    if ($aaContents -notmatch 'include(?:\s+if\s+exists)?\s*<abstractions/base\.d>') {
        throw 'AppArmor base lacks an abstraction extension. Configure a narrowly scoped Nix store policy manually before initializing Incus.'
    }
    $aaDir = '/etc/apparmor.d/abstractions/base.d'
    $aaRuleFile = Join-Path $aaDir 'destiny-nix-store'
    $aaText = @'
# Destiny: read/mmap immutable Nix store libraries for Incus helpers.
# No writes, no executable transitions, and no AppArmor bypass.
/nix/store/** mr,
'@
    $tempRule = Join-Path ([IO.Path]::GetTempPath()) "destiny-nix-apparmor-$PID"
    try {
        [IO.File]::WriteAllText($tempRule, $aaText + [Environment]::NewLine)
        & sudo install -d -m 0755 -- $aaDir
        if ($LASTEXITCODE -ne 0) { throw 'Could not create AppArmor extension directory.' }
        & sudo install -m 0644 -- $tempRule $aaRuleFile
        if ($LASTEXITCODE -ne 0) { throw 'Could not install Nix store AppArmor access rule.' }
    } finally { Remove-Item -LiteralPath $tempRule -Force -ErrorAction SilentlyContinue }
    Write-Host "Installed read/mmap-only AppArmor Nix store extension: $aaRuleFile"
}
$pools = & sudo $incusExecutable storage list --format json
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect Incus storage pools.' }
if ((@($pools | ConvertFrom-Json).Count) -eq 0) {
    & sudo $incusExecutable admin init --minimal
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize Incus.' }
}
Write-Host 'Nix-managed Incus daemon ready.'

if (-not $BuildImages) { return }

function Import-Image([string] $Configuration, [string] $Alias) {
    $exists = & sudo $incusExecutable image info $Alias 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "Incus image already available: $Alias"
        return
    }
    Push-Location -LiteralPath $root
    try {
        $path = ".#nixosConfigurations.$Configuration.config.system.build"
        $metadata = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.metadata") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix image metadata build failed: $Configuration" }
        $filesystem = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.squashfs") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix squashfs build failed: $Configuration" }
        # NixOS changed the metadata archive's name across releases.
        $metadataDir = Join-Path $metadata 'tarball'
        $metadataArchives = @(Get-ChildItem -LiteralPath $metadataDir -Filter '*.tar.xz' -File)
        if ($metadataArchives.Count -ne 1) {
            throw "Expected one Incus metadata archive in: $metadataDir"
        }
        $metaTar = $metadataArchives[0].FullName
        # The squashfs derivation may output a directory containing an image.
        $rootfs = if (Test-Path -LiteralPath $filesystem -PathType Leaf) {
            $filesystem
        } else {
            $images = @(Get-ChildItem -LiteralPath $filesystem -Filter '*.squashfs' -File)
            if ($images.Count -ne 1) {
                throw "Expected one NixOS squashfs root filesystem in: $filesystem"
            }
            $images[0].FullName
        }
        & sudo $incusExecutable image import $metaTar $rootfs --alias $Alias
        if ($LASTEXITCODE -ne 0) { throw "Incus image import failed: $Configuration" }
    } finally { Pop-Location }
}
Import-Image -Configuration 'ciSupport' -Alias 'destiny-ci-support'
Import-Image -Configuration 'ciPostgres' -Alias 'destiny-ci-postgres'

if ($LaunchSupport) {
    & sudo $incusExecutable info $SupportInstance *> $null
    if ($LASTEXITCODE -ne 0) {
        & sudo $incusExecutable launch destiny-ci-support $SupportInstance -c security.nesting=true
        if ($LASTEXITCODE -ne 0) { throw 'Could not launch NixOS support container.' }
    }
    & sudo $incusExecutable exec $SupportInstance -- /run/current-system/sw/bin/pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'
    if ($LASTEXITCODE -ne 0) { throw 'Incus NixOS support container is not ready.' }
}
Write-Host 'NixOS Incus images installed. Kubernetes configuration was not modified.'
) {
                $start = [long] $Matches[1]
                $end = $start + [long] $Matches[2] - 1
                if ($start -le $lastId -and $end -ge $firstId) {
                    throw "Incus idmap allocation overlaps $file entry '$line'; refusing to overwrite host allocations."
                }
            }
        }
    }

    $args = @()
    if ('/etc/subuid' -in $missingRootRanges) {
        $args += @('--add-subuids', "$firstId-$lastId")
    }
    if ('/etc/subgid' -in $missingRootRanges) {
        $args += @('--add-subgids', "$firstId-$lastId")
    }
    & sudo /usr/sbin/usermod @args root
    if ($LASTEXITCODE -ne 0) { throw 'Failed to allocate root subordinate IDs for Incus.' }
    foreach ($file in $subidFiles) {
        if (-not (Test-RootSubidRange $file)) {
            throw "Incus idmap prerequisite remains unsatisfied in $file after usermod."
        }
    }
    Write-Host 'Configured root subordinate UID/GID ranges for ephemeral Incus containers.'
}

# On Ubuntu runner and CachyOS we run the *Nix-installed* daemon from systemd,
# without installing an OS-distribution Incus package.
# The administrative daemon socket group is required even if access uses sudo.
& getent group incus-admin *> $null
if ($LASTEXITCODE -ne 0) {
    & sudo groupadd --system incus-admin
    if ($LASTEXITCODE -ne 0) { throw 'Could not create incus-admin system group.' }
}
$existingDaemon = & systemctl is-active incus.service 2>$null
$activeSystemIncus = ($LASTEXITCODE -eq 0)
if (-not $activeSystemIncus) {
    $unitName = 'destiny-incus.service'
    $unitPath = "/etc/systemd/system/$unitName"
    $daemon = (Get-Command incusd -ErrorAction Stop).Source
    # The Nix tool profile provides dnsmasq with DBus support disabled;
    # bridge DHCP/DNS therefore needs no cross-distribution library paths.
    $unitText = @"
[Unit]
Description=Destiny Incus daemon from a Nix-managed tool profile
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=PATH=${toolsBin}:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$daemon --group incus-admin
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
"@
    $tempUnit = Join-Path ([IO.Path]::GetTempPath()) "destiny-incus-$PID.service"
    try {
        [IO.File]::WriteAllText($tempUnit, $unitText)
        & sudo install -m 0644 -- $tempUnit $unitPath
        if ($LASTEXITCODE -ne 0) { throw 'Unable to install Incus systemd unit.' }
    } finally {
        Remove-Item -LiteralPath $tempUnit -Force -ErrorAction SilentlyContinue
    }
    & sudo systemctl daemon-reload
    if ($LASTEXITCODE -ne 0) { throw 'Could not reload systemd.' }
    & sudo systemctl enable --now $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not start Nix-managed Incus daemon.' }
    & sudo systemctl restart $unitName
    if ($LASTEXITCODE -ne 0) { throw 'Could not restart Nix-managed Incus with updated dependencies.' }
}

# System containers are privileged to manage the host through the daemon.
# Never add the active user to incus-admin implicitly. Use sudo for management.
# Fail quickly with actionable systemd diagnostics instead of losing ninety
# seconds waiting for a socket that will never appear.
Start-Sleep -Seconds 3
& sudo systemctl is-active --quiet destiny-incus.service
$localIncusActive = ($LASTEXITCODE -eq 0)
& sudo systemctl is-active --quiet incus.service
$systemIncusActive = ($LASTEXITCODE -eq 0)
if (-not $localIncusActive -and -not $systemIncusActive) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon service stopped unexpectedly; see journal above.'
}
& sudo $incusExecutable admin waitready --timeout 20
if ($LASTEXITCODE -ne 0) {
    & sudo systemctl --no-pager --full status destiny-incus.service
    & sudo journalctl --no-pager -u destiny-incus.service -n 100
    throw 'Incus daemon is not ready; see journal above.'
}

# Incus generates its dnsmasq AppArmor profile with #include <abstractions/base>.
# On non-NixOS hosts the default base omits /nix/store. Allow read and mmap
# of immutable store artifacts while keeping dnsmasq's AppArmor confinement.
# A writable/raw.dnsmasq workaround would disable confinement and is forbidden.
$aaBase = '/etc/apparmor.d/abstractions/base'
if ((Test-Path -LiteralPath '/sys/kernel/security/apparmor') -and
    (Test-Path -LiteralPath $aaBase -PathType Leaf)) {
    $aaContents = Get-Content -LiteralPath $aaBase -Raw
    if ($aaContents -notmatch 'include(?:\s+if\s+exists)?\s*<abstractions/base\.d>') {
        throw 'AppArmor base lacks an abstraction extension. Configure a narrowly scoped Nix store policy manually before initializing Incus.'
    }
    $aaDir = '/etc/apparmor.d/abstractions/base.d'
    $aaRuleFile = Join-Path $aaDir 'destiny-nix-store'
    $aaText = @'
# Destiny: read/mmap immutable Nix store libraries for Incus helpers.
# No writes, no executable transitions, and no AppArmor bypass.
/nix/store/** mr,
'@
    $tempRule = Join-Path ([IO.Path]::GetTempPath()) "destiny-nix-apparmor-$PID"
    try {
        [IO.File]::WriteAllText($tempRule, $aaText + [Environment]::NewLine)
        & sudo install -d -m 0755 -- $aaDir
        if ($LASTEXITCODE -ne 0) { throw 'Could not create AppArmor extension directory.' }
        & sudo install -m 0644 -- $tempRule $aaRuleFile
        if ($LASTEXITCODE -ne 0) { throw 'Could not install Nix store AppArmor access rule.' }
    } finally { Remove-Item -LiteralPath $tempRule -Force -ErrorAction SilentlyContinue }
    Write-Host "Installed read/mmap-only AppArmor Nix store extension: $aaRuleFile"
}
$pools = & sudo $incusExecutable storage list --format json
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect Incus storage pools.' }
if ((@($pools | ConvertFrom-Json).Count) -eq 0) {
    & sudo $incusExecutable admin init --minimal
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize Incus.' }
}
Write-Host 'Nix-managed Incus daemon ready.'

if (-not $BuildImages) { return }

function Import-Image([string] $Configuration, [string] $Alias) {
    $exists = & sudo $incusExecutable image info $Alias 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "Incus image already available: $Alias"
        return
    }
    Push-Location -LiteralPath $root
    try {
        $path = ".#nixosConfigurations.$Configuration.config.system.build"
        $metadata = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.metadata") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix image metadata build failed: $Configuration" }
        $filesystem = (& nix --extra-experimental-features 'nix-command flakes' build `
            --no-link --print-out-paths "$path.squashfs") -join ''
        if ($LASTEXITCODE -ne 0) { throw "Nix squashfs build failed: $Configuration" }
        # NixOS changed the metadata archive's name across releases.
        $metadataDir = Join-Path $metadata 'tarball'
        $metadataArchives = @(Get-ChildItem -LiteralPath $metadataDir -Filter '*.tar.xz' -File)
        if ($metadataArchives.Count -ne 1) {
            throw "Expected one Incus metadata archive in: $metadataDir"
        }
        $metaTar = $metadataArchives[0].FullName
        # The squashfs derivation may output a directory containing an image.
        $rootfs = if (Test-Path -LiteralPath $filesystem -PathType Leaf) {
            $filesystem
        } else {
            $images = @(Get-ChildItem -LiteralPath $filesystem -Filter '*.squashfs' -File)
            if ($images.Count -ne 1) {
                throw "Expected one NixOS squashfs root filesystem in: $filesystem"
            }
            $images[0].FullName
        }
        & sudo $incusExecutable image import $metaTar $rootfs --alias $Alias
        if ($LASTEXITCODE -ne 0) { throw "Incus image import failed: $Configuration" }
    } finally { Pop-Location }
}
Import-Image -Configuration 'ciSupport' -Alias 'destiny-ci-support'
Import-Image -Configuration 'ciPostgres' -Alias 'destiny-ci-postgres'

if ($LaunchSupport) {
    & sudo $incusExecutable info $SupportInstance *> $null
    if ($LASTEXITCODE -ne 0) {
        & sudo $incusExecutable launch destiny-ci-support $SupportInstance -c security.nesting=true
        if ($LASTEXITCODE -ne 0) { throw 'Could not launch NixOS support container.' }
    }
    & sudo $incusExecutable exec $SupportInstance -- /run/current-system/sw/bin/pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'
    if ($LASTEXITCODE -ne 0) { throw 'Incus NixOS support container is not ready.' }
}
Write-Host 'NixOS Incus images installed. Kubernetes configuration was not modified.'
