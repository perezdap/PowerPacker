function Test-WingetManifestHasProperty {
    param(
        [AllowNull()]$Map,
        [Parameter(Mandatory = $true)][string]$Name
    )

    if ($null -eq $Map) {
        return $false
    }

    if ($Map -is [System.Collections.IDictionary]) {
        foreach ($key in $Map.Keys) {
            if ([string]$key -ieq $Name) {
                return $true
            }
        }
        return $false
    }

    return ($null -ne $Map.PSObject.Properties[$Name])
}

function Get-WingetManifestProperty {
    param(
        [AllowNull()]$Map,
        [Parameter(Mandatory = $true)][string]$Name
    )

    if ($null -eq $Map) {
        return $null
    }

    if ($Map -is [System.Collections.IDictionary]) {
        foreach ($key in $Map.Keys) {
            if ([string]$key -ieq $Name) {
                return $Map[$key]
            }
        }
        return $null
    }

    $prop = $Map.PSObject.Properties[$Name]
    if ($null -ne $prop) {
        return $prop.Value
    }

    return $null
}

function Format-WingetManifestScalarString {
    param([AllowNull()]$Value)

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [datetime]) {
        return $Value.ToString('yyyy-MM-dd')
    }

    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }

    return $text
}

function Merge-WingetInstallerSwitches {
    param(
        [AllowNull()]$RootSwitches,
        [AllowNull()]$EntrySwitches
    )

    $merged = [ordered]@{}
    foreach ($source in @($RootSwitches, $EntrySwitches)) {
        if ($null -eq $source) { continue }
        if ($source -is [System.Collections.IDictionary]) {
            foreach ($key in $source.Keys) {
                $val = Format-WingetManifestScalarString -Value $source[$key]
                if ($null -ne $val) {
                    $merged[[string]$key] = $val
                }
            }
        }
        else {
            foreach ($prop in $source.PSObject.Properties) {
                $val = Format-WingetManifestScalarString -Value $prop.Value
                if ($null -ne $val) {
                    $merged[$prop.Name] = $val
                }
            }
        }
    }

    if ($merged.Count -eq 0) {
        return $null
    }

    return $merged
}

function ConvertTo-WingetAppsAndFeaturesList {
    param([AllowNull()]$Entries)

    if ($null -eq $Entries) {
        return @()
    }

    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($item in @($Entries)) {
        if ($null -eq $item) { continue }
        $normalized = [ordered]@{}
        foreach ($field in @('DisplayName', 'Publisher', 'DisplayVersion', 'ProductCode', 'UpgradeCode', 'InstallerType')) {
            $val = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $item -Name $field)
            if ($null -ne $val) {
                $normalized[$field] = $val
            }
        }
        if ($normalized.Count -gt 0) {
            $result.Add([pscustomobject]$normalized)
        }
    }

    return @($result)
}

function ConvertTo-WingetExpectedReturnCodesList {
    param([AllowNull()]$Entries)

    if ($null -eq $Entries) {
        return @()
    }

    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($item in @($Entries)) {
        if ($null -eq $item) { continue }
        $codeRaw = Get-WingetManifestProperty -Map $item -Name 'InstallerReturnCode'
        if ($null -eq $codeRaw) { continue }

        $code = [long]0
        if (-not [long]::TryParse([string]$codeRaw, [ref]$code)) { continue }

        $entry = [ordered]@{
            InstallerReturnCode = $code
        }
        $response = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $item -Name 'ReturnResponse')
        if ($null -ne $response) {
            $entry['ReturnResponse'] = $response
        }
        $responseUrl = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $item -Name 'ReturnResponseUrl')
        if ($null -ne $responseUrl) {
            $entry['ReturnResponseUrl'] = $responseUrl
        }

        $result.Add([pscustomobject]$entry)
    }

    return @($result)
}

function ConvertTo-WingetSuccessCodesList {
    param([AllowNull()]$Codes)

    if ($null -eq $Codes) {
        return @()
    }

    $result = [System.Collections.Generic.List[long]]::new()
    foreach ($raw in @($Codes)) {
        if ($null -eq $raw) { continue }
        $parsed = [long]0
        if ([long]::TryParse([string]$raw, [ref]$parsed)) {
            $result.Add($parsed)
        }
    }

    return @($result)
}

function ConvertTo-WingetPackageDependenciesList {
    param([AllowNull()]$DependenciesNode)

    if ($null -eq $DependenciesNode) {
        return @()
    }

    $pkgDeps = Get-WingetManifestProperty -Map $DependenciesNode -Name 'PackageDependencies'
    if ($null -eq $pkgDeps) {
        return @()
    }

    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($dep in @($pkgDeps)) {
        if ($null -eq $dep) { continue }
        $pkgId = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $dep -Name 'PackageIdentifier')
        if ($null -eq $pkgId) { continue }

        $item = [ordered]@{
            PackageIdentifier = $pkgId
        }
        $minVersion = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $dep -Name 'MinimumVersion')
        if ($null -ne $minVersion) {
            $item['MinimumVersion'] = $minVersion
        }
        $result.Add([pscustomobject]$item)
    }

    return @($result)
}

function ConvertTo-WingetNestedInstallerFilesList {
    param([AllowNull()]$NestedFiles)

    if ($null -eq $NestedFiles) {
        return @()
    }

    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($file in @($NestedFiles)) {
        if ($null -eq $file) { continue }
        $relPath = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $file -Name 'RelativeFilePath')
        if ($null -eq $relPath) { continue }

        $item = [ordered]@{
            RelativeFilePath = $relPath
        }
        $alias = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $file -Name 'PortableCommandAlias')
        if ($null -ne $alias) {
            $item['PortableCommandAlias'] = $alias
        }
        $result.Add([pscustomobject]$item)
    }

    return @($result)
}

function ConvertFrom-WingetManifest {
    [CmdletBinding(DefaultParameterSetName = 'Text')]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Text')]
        [string]$InstallerYaml,

        [Parameter(ParameterSetName = 'Text')]
        [string]$LocaleYaml,

        [Parameter(ParameterSetName = 'Text')]
        [string]$VersionYaml,

        [Parameter(Mandatory = $true, ParameterSetName = 'Path')]
        [string]$InstallerYamlPath,

        [Parameter(ParameterSetName = 'Path')]
        [string]$LocaleYamlPath,

        [Parameter(ParameterSetName = 'Path')]
        [string]$VersionYamlPath,

        [switch]$ForceBuiltInYamlParser
    )

    if ($PSCmdlet.ParameterSetName -eq 'Path') {
        if (-not (Test-Path -LiteralPath $InstallerYamlPath -PathType Leaf)) {
            throw "Installer manifest file '$InstallerYamlPath' was not found."
        }
        $InstallerYaml = Get-Content -LiteralPath $InstallerYamlPath -Raw -Encoding UTF8

        if ($LocaleYamlPath -and (Test-Path -LiteralPath $LocaleYamlPath -PathType Leaf)) {
            $LocaleYaml = Get-Content -LiteralPath $LocaleYamlPath -Raw -Encoding UTF8
        }
        if ($VersionYamlPath -and (Test-Path -LiteralPath $VersionYamlPath -PathType Leaf)) {
            $VersionYaml = Get-Content -LiteralPath $VersionYamlPath -Raw -Encoding UTF8
        }
    }

    $yamlParams = @{}
    if ($ForceBuiltInYamlParser) {
        $yamlParams.ForceBuiltIn = $true
    }

    $manifest = ConvertFrom-SimpleYaml -Yaml $InstallerYaml @yamlParams
    if ($null -eq $manifest) {
        throw 'Installer manifest YAML parsed to null.'
    }

    $locale = if (-not [string]::IsNullOrWhiteSpace($LocaleYaml)) {
        ConvertFrom-SimpleYaml -Yaml $LocaleYaml @yamlParams
    } else {
        $null
    }

    $versionDoc = if (-not [string]::IsNullOrWhiteSpace($VersionYaml)) {
        ConvertFrom-SimpleYaml -Yaml $VersionYaml @yamlParams
    } else {
        $null
    }

    $packageIdentifier = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'PackageIdentifier')
    if (-not $packageIdentifier -and $locale) {
        $packageIdentifier = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'PackageIdentifier')
    }
    if (-not $packageIdentifier -and $versionDoc) {
        $packageIdentifier = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $versionDoc -Name 'PackageIdentifier')
    }

    $packageVersion = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'PackageVersion')
    if (-not $packageVersion -and $locale) {
        $packageVersion = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'PackageVersion')
    }
    if (-not $packageVersion -and $versionDoc) {
        $packageVersion = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $versionDoc -Name 'PackageVersion')
    }

    $packageName = if ($locale) { Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'PackageName') } else { $null }
    if (-not $packageName) {
        $packageName = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'PackageName')
    }

    $publisher = if ($locale) { Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'Publisher') } else { $null }
    if (-not $publisher) {
        $publisher = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'Publisher')
    }

    $moniker = if ($locale) { Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'Moniker') } else { $null }
    if (-not $moniker) {
        $moniker = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'Moniker')
    }

    $defaultLocale = if ($versionDoc) { Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $versionDoc -Name 'DefaultLocale') } else { $null }
    if (-not $defaultLocale -and $locale) {
        $defaultLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $locale -Name 'PackageLocale')
    }
    if (-not $defaultLocale) {
        $defaultLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'PackageLocale')
    }

    $topReleaseDate = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'ReleaseDate')
    $topType = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'InstallerType')
    $topScope = Resolve-WingetInstallScope -Scope (Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'Scope'))
    $topLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'InstallerLocale')
    $topSwitches = Get-WingetManifestProperty -Map $manifest -Name 'InstallerSwitches'
    $topSuccessCodes = @(ConvertTo-WingetSuccessCodesList -Codes (Get-WingetManifestProperty -Map $manifest -Name 'InstallerSuccessCodes'))
    $topReturnCodes = @(ConvertTo-WingetExpectedReturnCodesList -Entries (Get-WingetManifestProperty -Map $manifest -Name 'ExpectedReturnCodes'))
    $topArpEntries = @(ConvertTo-WingetAppsAndFeaturesList -Entries (Get-WingetManifestProperty -Map $manifest -Name 'AppsAndFeaturesEntries'))
    $topProductCode = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'ProductCode')
    $topPackageFamilyName = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'PackageFamilyName')
    $topNestedType = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'NestedInstallerType')
    $topNestedFiles = @(ConvertTo-WingetNestedInstallerFilesList -NestedFiles (Get-WingetManifestProperty -Map $manifest -Name 'NestedInstallerFiles'))
    $topDependencies = @(ConvertTo-WingetPackageDependenciesList -DependenciesNode (Get-WingetManifestProperty -Map $manifest -Name 'Dependencies'))
    $topUpgradeBehavior = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'UpgradeBehavior')
    $topElevation = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $manifest -Name 'ElevationRequirement')

    $installers = [System.Collections.Generic.List[object]]::new()
    $rawInstallers = Get-WingetManifestProperty -Map $manifest -Name 'Installers'

    foreach ($entry in @($rawInstallers)) {
        if ($null -eq $entry) { continue }

        $url = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'InstallerUrl')
        if ([string]::IsNullOrWhiteSpace($url)) { continue }

        $rawSha = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'InstallerSha256')
        $sha = if ($rawSha) { $rawSha.ToLowerInvariant() } else { $null }

        $rawArch = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'Architecture')
        $arch = Resolve-WingetNormalizedArchitecture -Architecture $rawArch -Url $url
        $canonicalArch = if ($arch) { ConvertTo-CanonicalArchitectureLabel -Architecture $arch } else { $null }

        $rawType = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'InstallerType')
        $effectiveTypeRaw = if ($rawType) { $rawType } else { $topType }
        $installerType = Resolve-WingetInstallerType -InstallerType $effectiveTypeRaw -Url $url

        $entryScope = Resolve-WingetInstallScope -Scope (Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'Scope'))
        $scope = if ($entryScope) { $entryScope } else { $topScope }

        $entryLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'InstallerLocale')
        $installerLocale = if ($entryLocale) { $entryLocale } else { $topLocale }

        $entryReleaseDate = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'ReleaseDate')
        $releaseDate = if ($entryReleaseDate) { $entryReleaseDate } else { $topReleaseDate }

        $entrySwitches = Get-WingetManifestProperty -Map $entry -Name 'InstallerSwitches'
        $switches = Merge-WingetInstallerSwitches -RootSwitches $topSwitches -EntrySwitches $entrySwitches

        $silentSwitch = $null
        $customSwitch = $null
        if ($switches) {
            $silentCandidate = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $switches -Name 'Silent')
            if (-not $silentCandidate) {
                $silentCandidate = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $switches -Name 'SilentWithProgress')
            }
            $silentSwitch = $silentCandidate
            $customSwitch = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $switches -Name 'Custom')
        }

        $hasEntrySuccessCodes = Test-WingetManifestHasProperty -Map $entry -Name 'InstallerSuccessCodes'
        $successCodes = @(if ($hasEntrySuccessCodes) {
            ConvertTo-WingetSuccessCodesList -Codes (Get-WingetManifestProperty -Map $entry -Name 'InstallerSuccessCodes')
        } else {
            $topSuccessCodes
        })

        $hasEntryReturnCodes = Test-WingetManifestHasProperty -Map $entry -Name 'ExpectedReturnCodes'
        $returnCodes = @(if ($hasEntryReturnCodes) {
            ConvertTo-WingetExpectedReturnCodesList -Entries (Get-WingetManifestProperty -Map $entry -Name 'ExpectedReturnCodes')
        } else {
            $topReturnCodes
        })

        $hasEntryArp = Test-WingetManifestHasProperty -Map $entry -Name 'AppsAndFeaturesEntries'
        $arpEntries = @(if ($hasEntryArp) {
            ConvertTo-WingetAppsAndFeaturesList -Entries (Get-WingetManifestProperty -Map $entry -Name 'AppsAndFeaturesEntries')
        } else {
            $topArpEntries
        })

        $productCode = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'ProductCode')
        $upgradeCode = $null
        $arpDisplayName = $null
        $arpDisplayVersion = $null

        foreach ($arp in $arpEntries) {
            if (-not $productCode) {
                $arpPc = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $arp -Name 'ProductCode')
                if ($arpPc) { $productCode = $arpPc }
            }
            if (-not $upgradeCode) {
                $arpUc = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $arp -Name 'UpgradeCode')
                if ($arpUc) { $upgradeCode = $arpUc }
            }
            if (-not $arpDisplayName) {
                $arpDn = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $arp -Name 'DisplayName')
                if ($arpDn) { $arpDisplayName = $arpDn }
            }
            if (-not $arpDisplayVersion) {
                $arpDv = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $arp -Name 'DisplayVersion')
                if ($arpDv) { $arpDisplayVersion = $arpDv }
            }
        }
        if (-not $productCode) {
            $productCode = $topProductCode
        }

        $entryPfn = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'PackageFamilyName')
        $packageFamilyName = if ($entryPfn) { $entryPfn } else { $topPackageFamilyName }

        $entryNestedType = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'NestedInstallerType')
        $nestedTypeRaw = if ($entryNestedType) { $entryNestedType } else { $topNestedType }
        $nestedInstallerType = if ($nestedTypeRaw) { $nestedTypeRaw.ToLowerInvariant() } else { $null }

        $hasEntryNestedFiles = Test-WingetManifestHasProperty -Map $entry -Name 'NestedInstallerFiles'
        $nestedFiles = @(if ($hasEntryNestedFiles) {
            ConvertTo-WingetNestedInstallerFilesList -NestedFiles (Get-WingetManifestProperty -Map $entry -Name 'NestedInstallerFiles')
        } else {
            $topNestedFiles
        })
        $nestedRelativePath = if ($nestedFiles.Count -gt 0) { $nestedFiles[0].RelativeFilePath } else { $null }

        $entryDepsRaw = Get-WingetManifestProperty -Map $entry -Name 'Dependencies'
        $hasEntryPkgDeps = ($null -ne $entryDepsRaw) -and (Test-WingetManifestHasProperty -Map $entryDepsRaw -Name 'PackageDependencies')
        $packageDependencies = @(if ($hasEntryPkgDeps) {
            ConvertTo-WingetPackageDependenciesList -DependenciesNode $entryDepsRaw
        } else {
            $topDependencies
        })

        $silentSwitchPlausible = $true
        $silentSwitchWarnings = @()
        if (-not [string]::IsNullOrWhiteSpace($silentSwitch) -and (Get-Command -Name 'Test-WingetSilentSwitchPlausible' -ErrorAction SilentlyContinue)) {
            $plausibility = Test-WingetSilentSwitchPlausible -Switch $silentSwitch -InstallerUrl $url -InstallerType $installerType -Architecture ([string]$arch)
            $silentSwitchPlausible = [bool]$plausibility.Plausible
            $silentSwitchWarnings = @($plausibility.Reasons)
        }

        $entryUpgradeBehavior = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'UpgradeBehavior')
        $upgradeBehavior = if ($entryUpgradeBehavior) { $entryUpgradeBehavior } else { $topUpgradeBehavior }

        $entryElevation = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $entry -Name 'ElevationRequirement')
        $elevationRequirement = if ($entryElevation) { $entryElevation } else { $topElevation }

        $installers.Add([pscustomobject]@{
            Architecture                = $arch
            CanonicalArchitecture       = $canonicalArch
            InstallerUrl                = $url
            InstallerSha256             = $sha
            InstallerType               = $installerType
            Scope                       = $scope
            InstallerLocale             = $installerLocale
            ReleaseDate                 = $releaseDate
            InstallerSwitches           = $switches
            SilentSwitch                = $silentSwitch
            SilentSwitchPlausible       = $silentSwitchPlausible
            SilentSwitchWarnings        = @($silentSwitchWarnings)
            CustomSwitch                = $customSwitch
            InstallerSuccessCodes       = @($successCodes)
            ExpectedReturnCodes         = @($returnCodes)
            ProductCode                 = $productCode
            UpgradeCode                 = $upgradeCode
            ArpDisplayName              = $arpDisplayName
            ArpDisplayVersion           = $arpDisplayVersion
            AppsAndFeaturesEntries      = @($arpEntries)
            PackageFamilyName           = $packageFamilyName
            NestedInstallerType         = $nestedInstallerType
            NestedInstallerRelativePath = $nestedRelativePath
            NestedInstallerFiles        = @($nestedFiles)
            PackageDependencies         = @($packageDependencies)
            UpgradeBehavior             = $upgradeBehavior
            ElevationRequirement        = $elevationRequirement
        })
    }

    [pscustomobject]@{
        PackageIdentifier = $packageIdentifier
        PackageVersion    = $packageVersion
        PackageName       = $packageName
        Publisher         = $publisher
        Moniker           = $moniker
        DefaultLocale     = $defaultLocale
        ReleaseDate       = $topReleaseDate
        Installers        = @($installers)
        RawInstallerYaml  = $InstallerYaml
        RawLocaleYaml     = $LocaleYaml
    }
}
