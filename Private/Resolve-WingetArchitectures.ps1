function Resolve-WingetArchitectures {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$Name,
        [string]$Version,
        [string]$Source,
        [string]$InstallerType,
        [string]$Locale,
        [ValidateSet('user', 'machine')]
        [string]$Scope,

        [string]$ManifestPath,
        [string]$WingetPkgsPath
    )

    $probeDefinitions = @(
        @{ Winget = 'x64'; Canonical = 'X64' },
        @{ Winget = 'arm64'; Canonical = 'ARM64' },
        @{ Winget = 'x86'; Canonical = 'X86' },
        @{ Winget = 'neutral'; Canonical = 'NEUTRAL' }
    )

    $items = [System.Collections.Generic.List[object]]::new()
    $seenInstallerUrls = @{}

    $hasExplicitManifestSource = (-not [string]::IsNullOrWhiteSpace($ManifestPath)) -or
        (-not [string]::IsNullOrWhiteSpace($WingetPkgsPath))

    $manifestLookupAttempted = $false

    if ((Get-Command -Name 'Get-WingetManifest' -ErrorAction SilentlyContinue) -and
        (Get-Command -Name 'Select-WingetManifestInstaller' -ErrorAction SilentlyContinue)) {
        $manifestLookupAttempted = $true
        $manifestParams = @{
            Id = $Id
        }
        if ($Name) { $manifestParams.Name = $Name }
        if ($Version) { $manifestParams.Version = $Version }
        if ($Source) { $manifestParams.Source = $Source }
        if ($ManifestPath) { $manifestParams.ManifestPath = $ManifestPath }
        if ($WingetPkgsPath) { $manifestParams.WingetPkgsPath = $WingetPkgsPath }

        $loadedManifest = $null
        try {
            $loadedManifest = Get-WingetManifest @manifestParams
        }
        catch {
            if ($hasExplicitManifestSource) {
                throw
            }
            Write-Verbose "Structured WinGet manifest lookup failed for '$Id': $($_.Exception.Message). Falling back to per-architecture winget show probing."
            $loadedManifest = $null
        }

        if ($null -ne $loadedManifest) {
            foreach ($probe in $probeDefinitions) {
                $selectParams = @{
                    Manifest     = $loadedManifest
                    RequestedId  = $Id
                    Architecture = $probe.Winget
                }
                if ($Scope) { $selectParams.Scope = $Scope }
                if ($InstallerType) { $selectParams.InstallerType = $InstallerType }
                if ($Locale) { $selectParams.Locale = $Locale }
                if ($Version) { $selectParams.RequestedVersion = $Version }

                $metadata = Select-WingetManifestInstaller @selectParams
                if ($null -eq $metadata -or [string]::IsNullOrWhiteSpace($metadata.InstallerUrl)) {
                    continue
                }

                if ($seenInstallerUrls.ContainsKey($metadata.InstallerUrl)) {
                    continue
                }

                $seenInstallerUrls[$metadata.InstallerUrl] = $true
                $items.Add(
                    [pscustomobject]@{
                        CanonicalLabel     = $probe.Canonical
                        WingetArchitecture = $probe.Winget
                        Metadata           = $metadata
                    }
                )
            }

            return [pscustomobject]@{
                Items    = @($items)
                Manifest = $loadedManifest
            }
        }
    }

    foreach ($probe in $probeDefinitions) {
        $metadataParams = @{
            Id           = $Id
            Name         = $Name
            Architecture = $probe.Winget
        }

        if ($Version) {
            $metadataParams.Version = $Version
        }

        if ($Source) {
            $metadataParams.Source = $Source
        }

        if ($InstallerType) {
            $metadataParams.InstallerType = $InstallerType
        }

        if ($Locale) {
            $metadataParams.Locale = $Locale
        }

        if ($Scope) {
            $metadataParams.Scope = $Scope
        }

        if ($manifestLookupAttempted) {
            $metadataParams.SkipManifestLookup = $true
        }

        try {
            $metadata = Get-WingetPackageMetadata @metadataParams
        }
        catch {
            continue
        }

        if ([string]::IsNullOrWhiteSpace($metadata.InstallerUrl)) {
            continue
        }

        if ($seenInstallerUrls.ContainsKey($metadata.InstallerUrl)) {
            continue
        }

        $seenInstallerUrls[$metadata.InstallerUrl] = $true
        $items.Add(
            [pscustomobject]@{
                CanonicalLabel     = $probe.Canonical
                WingetArchitecture = $probe.Winget
                Metadata           = $metadata
            }
        )
    }

    [pscustomobject]@{
        Items = @($items)
    }
}
