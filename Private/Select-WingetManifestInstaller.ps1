function Select-WingetManifestInstaller {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [pscustomobject]$Manifest,

        [string]$RequestedId,

        [string]$Architecture,

        [ValidateSet('user', 'machine')]
        [string]$Scope,

        [string]$InstallerType,

        [string]$Locale,

        [string]$RequestedVersion
    )

    $installers = @($Manifest.Installers)
    if ($installers.Count -eq 0) {
        return $null
    }

    $normalizedArch = if (-not [string]::IsNullOrWhiteSpace($Architecture)) {
        Resolve-WingetNormalizedArchitecture -Architecture $Architecture
    } else {
        $null
    }

    $normalizedType = if (-not [string]::IsNullOrWhiteSpace($InstallerType)) {
        $InstallerType.Trim().ToLowerInvariant()
    } else {
        $null
    }

    $normalizedScope = if (-not [string]::IsNullOrWhiteSpace($Scope)) {
        $Scope.Trim().ToLowerInvariant()
    } else {
        $null
    }

    $normalizedLocale = if (-not [string]::IsNullOrWhiteSpace($Locale)) {
        $Locale.Trim()
    } else {
        $null
    }

    $candidates = [System.Collections.Generic.List[object]]::new()
    $index = 0

    foreach ($inst in $installers) {
        $index++
        if ($null -eq $inst -or [string]::IsNullOrWhiteSpace([string]$inst.InstallerUrl)) {
            continue
        }

        if ($normalizedArch -and ($inst.Architecture -ine $normalizedArch)) {
            continue
        }

        if ($normalizedType -and ($inst.InstallerType -ine $normalizedType)) {
            continue
        }

        $scopeRank = 0
        if ($normalizedScope) {
            if ($inst.Scope -ieq $normalizedScope) {
                $scopeRank = 0
            }
            elseif ([string]::IsNullOrWhiteSpace([string]$inst.Scope)) {
                if ($normalizedScope -eq 'user' -and $inst.InstallerType -in @('msi', 'wix', 'burn')) {
                    continue
                }
                $scopeRank = 1
            }
            else {
                continue
            }
        }

        $localeRank = 0
        if ($normalizedLocale) {
            if ($inst.InstallerLocale -ieq $normalizedLocale) {
                $localeRank = 0
            }
            elseif ([string]::IsNullOrWhiteSpace([string]$inst.InstallerLocale)) {
                $localeRank = 2
            }
            elseif ($inst.InstallerLocale -like "$normalizedLocale-*") {
                $localeRank = 1
            }
            else {
                continue
            }
        }
        else {
            if ([string]::IsNullOrWhiteSpace([string]$inst.InstallerLocale) -or $inst.InstallerLocale -ieq 'en-US') {
                $localeRank = 0
            }
            elseif ($inst.InstallerLocale -like 'en-*' -or $inst.InstallerLocale -ieq 'en') {
                $localeRank = 1
            }
            else {
                $localeRank = 2
            }
        }

        $typeRank = if (-not $normalizedType -and $inst.InstallerType -eq 'portable') { 1 } else { 0 }

        $candidates.Add([pscustomobject]@{
            Installer  = $inst
            ScopeRank  = $scopeRank
            LocaleRank = $localeRank
            TypeRank   = $typeRank
            Order      = $index
        })
    }

    if ($candidates.Count -eq 0) {
        return $null
    }

    $selected = ($candidates | Sort-Object -Property ScopeRank, LocaleRank, TypeRank, Order | Select-Object -First 1).Installer
    $resolvedId = if ($Manifest.PackageIdentifier) { $Manifest.PackageIdentifier } else { $RequestedId }
    $effectiveRequestedId = if ($RequestedId) { $RequestedId } else { $resolvedId }

    $sameArchCount = @($installers | Where-Object { $_.Architecture -ieq $selected.Architecture }).Count

    [pscustomobject]@{
        MetadataSource              = 'winget-manifest'
        ManifestSource              = if ($Manifest.PSObject.Properties['ManifestSource']) { $Manifest.ManifestSource } else { $null }
        IdResolvedByWinget          = if ($Manifest.PSObject.Properties['IdResolvedByWinget']) { [bool]$Manifest.IdResolvedByWinget } else { $false }
        RawOutput                   = $Manifest.RawInstallerYaml
        RawInstallerYaml            = $Manifest.RawInstallerYaml
        RawLocaleYaml               = $Manifest.RawLocaleYaml
        PackageName                 = $Manifest.PackageName
        WingetId                    = $resolvedId
        RequestedId                 = $effectiveRequestedId
        ResolvedId                  = $resolvedId
        Version                     = $Manifest.PackageVersion
        Publisher                   = $Manifest.Publisher
        Moniker                     = $Manifest.Moniker
        InstallerType               = $selected.InstallerType
        InstallerLocale             = $selected.InstallerLocale
        InstallerArchitecture       = $selected.Architecture
        CanonicalArchitecture       = $selected.CanonicalArchitecture
        InstallerUrl                = $selected.InstallerUrl
        InstallerSha256             = $selected.InstallerSha256
        ReleaseDate                 = $selected.ReleaseDate
        Scope                       = $selected.Scope
        InstallerSwitches           = $selected.InstallerSwitches
        SilentSwitch                = $selected.SilentSwitch
        SilentSwitchPlausible       = if ($selected.PSObject.Properties['SilentSwitchPlausible']) { $selected.SilentSwitchPlausible } else { $true }
        SilentSwitchWarnings        = if ($selected.PSObject.Properties['SilentSwitchWarnings']) { @($selected.SilentSwitchWarnings) } else { @() }
        CustomSwitch                = $selected.CustomSwitch
        InstallerSuccessCodes       = @($selected.InstallerSuccessCodes)
        ExpectedReturnCodes         = @($selected.ExpectedReturnCodes)
        ProductCode                 = $selected.ProductCode
        UpgradeCode                 = $selected.UpgradeCode
        ArpDisplayName              = $selected.ArpDisplayName
        ArpDisplayVersion           = $selected.ArpDisplayVersion
        AppsAndFeaturesEntries      = @($selected.AppsAndFeaturesEntries)
        PackageFamilyName           = $selected.PackageFamilyName
        NestedInstallerType         = $selected.NestedInstallerType
        NestedInstallerRelativePath = $selected.NestedInstallerRelativePath
        NestedInstallerFiles        = @($selected.NestedInstallerFiles)
        PackageDependencies         = @($selected.PackageDependencies)
        UpgradeBehavior             = $selected.UpgradeBehavior
        ElevationRequirement        = $selected.ElevationRequirement
        HasMultipleArchEntries      = ($sameArchCount -gt 1)
        RequestedVersion            = $RequestedVersion
        RequestedScope              = $Scope
        RequestedArchitecture       = $Architecture
    }
}
