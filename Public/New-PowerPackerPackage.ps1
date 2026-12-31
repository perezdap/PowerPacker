function New-PowerPackerPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DefinitionPath,

        [Parameter(Mandatory = $true)]
        [string]$DeployScriptPath,

        [string]$OutputDirectory = (Join-Path $PSScriptRoot '..\Artifacts'),

        [string]$PackageDirectoryName,

        [string]$EntryScriptName = 'Invoke-AppDeployToolkit.ps1',

        [string]$PsadtTemplateZipPath,

        [string]$WingetVersion,

        [string]$WingetSource,

        [ValidateSet('auto', 'native', 'x64', 'x86', 'arm64')]
        [string]$Architecture,

        [string]$InstallerType,

        [string]$Locale,

        [ValidateSet('user', 'machine')]
        [string]$Scope,

        [string]$ManifestPath,

        [string]$WingetPkgsPath,

        [switch]$SkipInstallerDownload,

        [switch]$Force
    )

    function Get-MetadataOptionalProperty {
        param([AllowNull()]$Object, [string]$PropertyName)
        if ($null -eq $Object) { return $null }
        $prop = $Object.PSObject.Properties[$PropertyName]
        if ($null -ne $prop) { return $prop.Value }
        return $null
    }

    function Add-StructuredInstallerFields {
        param(
            [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Target,
            [Parameter(Mandatory = $true)]$SourceMetadata
        )

        $metadataSource = Get-MetadataOptionalProperty -Object $SourceMetadata -PropertyName 'MetadataSource'
        if ($metadataSource) { $Target['MetadataSource'] = $metadataSource }

        $installerLocale = Get-MetadataOptionalProperty -Object $SourceMetadata -PropertyName 'InstallerLocale'
        if ($installerLocale) { $Target['InstallerLocale'] = $installerLocale }

        $releaseDate = Get-MetadataOptionalProperty -Object $SourceMetadata -PropertyName 'ReleaseDate'
        if ($releaseDate) { $Target['ReleaseDate'] = $releaseDate }

        foreach ($propName in @(
                'InstallerSwitches',
                'SilentSwitch',
                'CustomSwitch',
                'ProductCode',
                'UpgradeCode',
                'ArpDisplayName',
                'ArpDisplayVersion',
                'PackageFamilyName',
                'NestedInstallerType',
                'NestedInstallerRelativePath',
                'UpgradeBehavior',
                'ElevationRequirement'
            )) {
            $value = Get-MetadataOptionalProperty -Object $SourceMetadata -PropertyName $propName
            if ($null -ne $value -and (-not ($value -is [string]) -or -not [string]::IsNullOrWhiteSpace($value))) {
                $Target[$propName] = $value
            }
        }

        foreach ($arrayProp in @(
                'InstallerSuccessCodes',
                'ExpectedReturnCodes',
                'AppsAndFeaturesEntries',
                'NestedInstallerFiles',
                'PackageDependencies',
                'SilentSwitchWarnings'
            )) {
            $arr = @(Get-MetadataOptionalProperty -Object $SourceMetadata -PropertyName $arrayProp | Where-Object { $null -ne $_ })
            if ($arr.Count -gt 0) {
                $Target[$arrayProp] = $arr
            }
        }
    }

    $definition = Parse-PackageMd -Path $DefinitionPath
    if (-not $definition.winget_id) {
        throw "Definition '$DefinitionPath' does not contain a winget_id in YAML frontmatter."
    }

    $architecturePolicy = if ($PSBoundParameters.ContainsKey('Architecture') -and -not [string]::IsNullOrWhiteSpace($Architecture)) {
        $Architecture.Trim().ToLowerInvariant()
    }
    else {
        [string]$definition.architecture
    }

    $packageName = if ($PackageDirectoryName) {
        $PackageDirectoryName
    } else {
        ($definition.winget_id -replace '[<>:"/\\|?*]', '-')
    }

    $resolvedOutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
    $artifactDirectory = Join-Path $resolvedOutputDirectory $packageName

    if (Test-Path -LiteralPath $artifactDirectory) {
        if (-not $Force) {
            throw "Artifact directory '$artifactDirectory' already exists. Use -Force to overwrite it."
        }

        Remove-Item -LiteralPath $artifactDirectory -Recurse -Force
    }

    New-Item -ItemType Directory -Force -Path $artifactDirectory | Out-Null

    $tempDirectory = Join-Path $artifactDirectory '.powerpacker-temp'
    New-Item -ItemType Directory -Force -Path $tempDirectory | Out-Null

    $psadtMetadata = $null
    $wingetMetadata = $null
    $installerDownload = $null
    $wingetArchitectureJobs = @()

    try {
        $templateZipPath = $PsadtTemplateZipPath
        if (-not $templateZipPath) {
            $psadtMetadata = Get-PSADTTemplateAsset
            $downloadedTemplate = Save-PSADTTemplate -TagName $psadtMetadata.TagName -AssetName $psadtMetadata.AssetName -Directory $tempDirectory -Repository $psadtMetadata.Repository
            $templateZipPath = $downloadedTemplate.ZipPath
        } else {
            $templateZipPath = [System.IO.Path]::GetFullPath($templateZipPath)
            if (-not (Test-Path -LiteralPath $templateZipPath -PathType Leaf)) {
                throw "PSADT template zip '$templateZipPath' was not found."
            }
        }

        Expand-Archive -Path $templateZipPath -DestinationPath $artifactDirectory -Force

        foreach ($placeholder in @(
                (Join-Path $artifactDirectory 'Files\Add Setup Files Here.txt'),
                (Join-Path $artifactDirectory 'SupportFiles\Add Supporting Files Here.txt')
            )) {
            if (Test-Path -LiteralPath $placeholder) {
                Remove-Item -LiteralPath $placeholder -Force
            }
        }

        $entryScriptPath = Join-Path $artifactDirectory $EntryScriptName
        Copy-Item -LiteralPath $DeployScriptPath -Destination $entryScriptPath -Force

        $powerPackerSupportDirectory = Join-Path $artifactDirectory 'SupportFiles\PowerPacker'
        New-Item -ItemType Directory -Force -Path $powerPackerSupportDirectory | Out-Null

        if ((Split-Path -Leaf $DeployScriptPath) -ne $EntryScriptName) {
            Copy-Item -LiteralPath $DeployScriptPath -Destination (Join-Path $powerPackerSupportDirectory (Split-Path -Leaf $DeployScriptPath)) -Force
        }

        if (-not $SkipInstallerDownload) {
            $wingetMetadataParams = @{
                Id   = $definition.winget_id
                Name = $definition.name
            }
            if ($WingetVersion) {
                $wingetMetadataParams.Version = $WingetVersion
            }
            if ($WingetSource) {
                $wingetMetadataParams.Source = $WingetSource
            }
            if ($InstallerType) {
                $wingetMetadataParams.InstallerType = $InstallerType
            }
            if ($Locale) {
                $wingetMetadataParams.Locale = $Locale
            }
            if ($Scope) {
                $wingetMetadataParams.Scope = $Scope
            }
            if ($ManifestPath) {
                $wingetMetadataParams.ManifestPath = $ManifestPath
            }
            if ($WingetPkgsPath) {
                $wingetMetadataParams.WingetPkgsPath = $WingetPkgsPath
            }

            if ($architecturePolicy -in @('auto', 'native')) {
                $resolvedArchitectures = Resolve-WingetArchitectures @wingetMetadataParams
                if (-not $resolvedArchitectures.Items -or $resolvedArchitectures.Items.Count -eq 0) {
                    throw "No winget installers were discovered for '$($definition.winget_id)' across probed architectures. Check the package id, scope, and source."
                }

                $wingetArchitectureJobs = @($resolvedArchitectures.Items)
            }
            else {
                $lockedMetadata = Get-WingetPackageMetadata @wingetMetadataParams -Architecture $architecturePolicy
                $canonicalLabel = if (Get-Command -Name 'ConvertTo-CanonicalArchitectureLabel' -ErrorAction SilentlyContinue) {
                    ConvertTo-CanonicalArchitectureLabel -Architecture $architecturePolicy
                } else {
                    $architecturePolicy.ToUpperInvariant()
                }

                $wingetArchitectureJobs = @(
                    [pscustomobject]@{
                        CanonicalLabel     = $canonicalLabel
                        WingetArchitecture = $architecturePolicy
                        Metadata           = $lockedMetadata
                    }
                )
            }

            $wingetMetadata = $wingetArchitectureJobs[0].Metadata
        }

        $installerFilesByArchitecture = [ordered]@{}
        $installerMetadataByArchitecture = [ordered]@{}
        $availableArchitectures = [System.Collections.Generic.List[string]]::new()
        $aggregatedInstallerFiles = [System.Collections.Generic.List[string]]::new()
        $aggregatedManifestFiles = [System.Collections.Generic.List[string]]::new()
        $lastRawDownloadOutput = $null

        if (-not $SkipInstallerDownload) {
            $filesDirectory = Join-Path $artifactDirectory 'Files'
            $wroteManifestFiles = $false

            foreach ($job in $wingetArchitectureJobs) {
                $jobMetadata = $job.Metadata
                $archSupportLabel = $job.WingetArchitecture
                $jobMetadataSource = Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'MetadataSource'

                if ($jobMetadataSource -eq 'winget-manifest') {
                    if (-not $wroteManifestFiles) {
                        $rawInstallerYaml = Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'RawInstallerYaml'
                        if ($rawInstallerYaml) {
                            Set-Content -LiteralPath (Join-Path $powerPackerSupportDirectory 'winget-manifest.installer.yaml') -Value $rawInstallerYaml
                        }
                        $rawLocaleYaml = Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'RawLocaleYaml'
                        if ($rawLocaleYaml) {
                            Set-Content -LiteralPath (Join-Path $powerPackerSupportDirectory 'winget-manifest.locale.yaml') -Value $rawLocaleYaml
                        }
                        $wroteManifestFiles = $true
                    }
                }
                elseif (-not [string]::IsNullOrWhiteSpace([string]$jobMetadata.RawOutput)) {
                    Set-Content -LiteralPath (Join-Path $powerPackerSupportDirectory "winget-show-$archSupportLabel.txt") -Value $jobMetadata.RawOutput
                }

                if ([string]::IsNullOrWhiteSpace($jobMetadata.InstallerSha256)) {
                    throw "winget metadata for '$($definition.winget_id)' ($archSupportLabel) is missing Installer SHA256; cannot verify downloaded payloads."
                }

                $resolvedDownloadId = Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'ResolvedId'
                $idResolvedByWinget = [bool](Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'IdResolvedByWinget')
                if ($jobMetadataSource -eq 'winget-manifest' -and
                    -not $idResolvedByWinget -and
                    -not [string]::IsNullOrWhiteSpace([string]$resolvedDownloadId) -and
                    ([string]$resolvedDownloadId -ine $definition.winget_id.Trim())) {
                    throw "Resolved WinGet manifest PackageIdentifier '$resolvedDownloadId' does not match definition winget_id '$($definition.winget_id)'."
                }
                $effectiveDownloadId = if (-not [string]::IsNullOrWhiteSpace([string]$resolvedDownloadId)) {
                    [string]$resolvedDownloadId
                } else {
                    $definition.winget_id
                }

                $installerDownloadParams = @{
                    Id        = $effectiveDownloadId
                    Name      = $definition.name
                    Directory = $filesDirectory
                }
                if (-not [string]::IsNullOrWhiteSpace([string]$resolvedDownloadId)) {
                    $installerDownloadParams.SkipIdResolution = $true
                }
                if ($WingetVersion) {
                    $installerDownloadParams.Version = $WingetVersion
                }
                elseif ($jobMetadataSource -eq 'winget-manifest' -and -not [string]::IsNullOrWhiteSpace([string]$jobMetadata.Version)) {
                    $installerDownloadParams.Version = $jobMetadata.Version
                }
                if ($WingetSource) {
                    $installerDownloadParams.Source = $WingetSource
                }

                $hasMultipleArchEntries = [bool](Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'HasMultipleArchEntries')

                if ($InstallerType) {
                    $installerDownloadParams.InstallerType = $InstallerType
                }
                elseif ($jobMetadataSource -eq 'winget-manifest' -and $hasMultipleArchEntries -and -not [string]::IsNullOrWhiteSpace([string]$jobMetadata.InstallerType)) {
                    $installerDownloadParams.InstallerType = $jobMetadata.InstallerType
                }

                if ($Locale) {
                    $installerDownloadParams.Locale = $Locale
                }
                elseif ($jobMetadataSource -eq 'winget-manifest' -and $hasMultipleArchEntries -and -not [string]::IsNullOrWhiteSpace([string]$jobMetadata.InstallerLocale)) {
                    $installerDownloadParams.Locale = $jobMetadata.InstallerLocale
                }

                if ($Scope) {
                    $installerDownloadParams.Scope = $Scope
                }

                $installerDownloadParams.Architecture = $job.WingetArchitecture
                $installerDownloadParams.ExpectedSha256 = $jobMetadata.InstallerSha256

                $jobDownload = Save-WingetPackageInstaller @installerDownloadParams
                $lastRawDownloadOutput = $jobDownload.RawOutput
                Set-Content -LiteralPath (Join-Path $powerPackerSupportDirectory "winget-download-$archSupportLabel.txt") -Value $jobDownload.RawOutput

                # Enrich fallback winget-show metadata from the merged YAML manifest saved by winget download
                if ($jobMetadataSource -ne 'winget-manifest' -and
                    $jobDownload.ManifestFiles -and $jobDownload.ManifestFiles.Count -gt 0 -and
                    (Get-Command -Name 'ConvertFrom-WingetManifest' -ErrorAction SilentlyContinue) -and
                    (Get-Command -Name 'Select-WingetManifestInstaller' -ErrorAction SilentlyContinue)) {
                    try {
                        $downloadedManifest = ConvertFrom-WingetManifest -InstallerYamlPath $jobDownload.ManifestFiles[0]
                        $expectedEnrichmentId = if (-not [string]::IsNullOrWhiteSpace([string]$jobMetadata.ResolvedId)) {
                            [string]$jobMetadata.ResolvedId
                        } else {
                            [string]$definition.winget_id
                        }
                        $manifestPkgId = [string]$downloadedManifest.PackageIdentifier
                        $idMatches = (-not [string]::IsNullOrWhiteSpace($manifestPkgId)) -and
                            ($manifestPkgId.Trim() -ieq $expectedEnrichmentId.Trim())

                        $expectedVersion = [string]$jobMetadata.Version
                        $manifestVersion = [string]$downloadedManifest.PackageVersion
                        $versionMatches = [string]::IsNullOrWhiteSpace($expectedVersion) -or
                            [string]::IsNullOrWhiteSpace($manifestVersion) -or
                            ($manifestVersion.Trim() -ieq $expectedVersion.Trim())

                        if ($idMatches -and $versionMatches) {
                            $expectedShaLower = ([string]$jobMetadata.InstallerSha256).Trim().ToLowerInvariant()
                            $expectedUrl = [string]$jobMetadata.InstallerUrl
                            $resolvedJobScope = Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'Scope'
                            $enrichmentScope = if ($resolvedJobScope -in @('user', 'machine')) { $resolvedJobScope } else { $Scope }
                            $resolvedJobType = [string](Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'InstallerType')
                            $enrichmentType = if (-not [string]::IsNullOrWhiteSpace($resolvedJobType)) { $resolvedJobType } else { $InstallerType }
                            $resolvedJobLocale = [string](Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'InstallerLocale')
                            $enrichmentLocale = if (-not [string]::IsNullOrWhiteSpace($resolvedJobLocale)) { $resolvedJobLocale } else { $Locale }
                            $expectedArchNorm = if (Get-Command -Name 'Resolve-WingetNormalizedArchitecture' -ErrorAction SilentlyContinue) {
                                Resolve-WingetNormalizedArchitecture -Architecture $job.WingetArchitecture
                            } else {
                                $job.WingetArchitecture.ToLowerInvariant()
                            }

                            $matchingInstallers = @($downloadedManifest.Installers | Where-Object {
                                $instLocale = [string]$_.InstallerLocale
                                $localeMatches = [string]::IsNullOrWhiteSpace([string]$enrichmentLocale) -or
                                    [string]::IsNullOrWhiteSpace($instLocale) -or
                                    ($instLocale -ieq [string]$enrichmentLocale) -or
                                    ($instLocale -like "$enrichmentLocale-*")

                                (-not [string]::IsNullOrWhiteSpace($expectedShaLower)) -and
                                ([string]$_.InstallerSha256).Trim().ToLowerInvariant() -eq $expectedShaLower -and
                                ([string]::IsNullOrWhiteSpace($expectedUrl) -or [string]::Equals([string]$_.InstallerUrl, $expectedUrl, [System.StringComparison]::Ordinal)) -and
                                ([string]::IsNullOrWhiteSpace($expectedArchNorm) -or ([string]$_.Architecture -ieq $expectedArchNorm)) -and
                                ([string]::IsNullOrWhiteSpace([string]$enrichmentType) -or ([string]$_.InstallerType -ieq [string]$enrichmentType)) -and
                                $localeMatches -and
                                (
                                    $enrichmentScope -notin @('user', 'machine') -or
                                    ([string]$_.Scope -ieq $enrichmentScope) -or
                                    ([string]::IsNullOrWhiteSpace([string]$_.Scope) -and -not ($enrichmentScope -eq 'user' -and $_.InstallerType -in @('msi', 'wix', 'burn')))
                                )
                            })

                            if ($matchingInstallers.Count -gt 1 -and $enrichmentScope -in @('user', 'machine')) {
                                $explicitScopeMatches = @($matchingInstallers | Where-Object { [string]$_.Scope -ieq $enrichmentScope })
                                if ($explicitScopeMatches.Count -gt 0) {
                                    $matchingInstallers = $explicitScopeMatches
                                }
                            }
                            if ($matchingInstallers.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace([string]$enrichmentLocale)) {
                                $explicitLocaleMatches = @($matchingInstallers | Where-Object { [string]$_.InstallerLocale -ieq [string]$enrichmentLocale })
                                if ($explicitLocaleMatches.Count -eq 0) {
                                    $explicitLocaleMatches = @($matchingInstallers | Where-Object { [string]$_.InstallerLocale -like "$enrichmentLocale-*" })
                                }
                                if ($explicitLocaleMatches.Count -gt 0) {
                                    $matchingInstallers = $explicitLocaleMatches
                                }
                            }

                            if ($matchingInstallers.Count -eq 1) {
                                $matchedManifest = [pscustomobject]@{
                                    PackageIdentifier = $downloadedManifest.PackageIdentifier
                                    PackageVersion    = $downloadedManifest.PackageVersion
                                    PackageName       = $downloadedManifest.PackageName
                                    Publisher         = $downloadedManifest.Publisher
                                    Moniker           = $downloadedManifest.Moniker
                                    DefaultLocale     = $downloadedManifest.DefaultLocale
                                    ReleaseDate       = $downloadedManifest.ReleaseDate
                                    Installers        = @($matchingInstallers)
                                    RawInstallerYaml  = $downloadedManifest.RawInstallerYaml
                                    RawLocaleYaml     = $downloadedManifest.RawLocaleYaml
                                }

                                $enriched = Select-WingetManifestInstaller -Manifest $matchedManifest -RequestedId $definition.winget_id
                                if ($null -ne $enriched -and
                                    ([string]$enriched.InstallerSha256).Trim().ToLowerInvariant() -eq $expectedShaLower) {
                                    # Preserve verified winget-show identity/payload fields; merge only missing/structured fields.
                                    $mergedMetadata = [ordered]@{}
                                    foreach ($prop in $jobMetadata.PSObject.Properties) {
                                        $mergedMetadata[$prop.Name] = $prop.Value
                                    }
                                    $mergedMetadata['MetadataSource'] = 'winget-manifest'

                                    foreach ($fillIfMissing in @('Version', 'InstallerUrl', 'InstallerType', 'PackageName', 'Publisher', 'Moniker', 'ReleaseDate', 'InstallerLocale', 'Scope')) {
                                        $existingVal = if ($mergedMetadata.Contains($fillIfMissing)) { $mergedMetadata[$fillIfMissing] } else { $null }
                                        $candidateVal = Get-MetadataOptionalProperty -Object $enriched -PropertyName $fillIfMissing
                                        if (([string]::IsNullOrWhiteSpace([string]$existingVal)) -and (-not [string]::IsNullOrWhiteSpace([string]$candidateVal))) {
                                            $mergedMetadata[$fillIfMissing] = $candidateVal
                                        }
                                    }

                                    foreach ($structuredProp in @(
                                            'InstallerSwitches',
                                            'SilentSwitch',
                                            'SilentSwitchPlausible',
                                            'SilentSwitchWarnings',
                                            'CustomSwitch',
                                            'InstallerSuccessCodes',
                                            'ExpectedReturnCodes',
                                            'ProductCode',
                                            'UpgradeCode',
                                            'ArpDisplayName',
                                            'ArpDisplayVersion',
                                            'AppsAndFeaturesEntries',
                                            'PackageFamilyName',
                                            'NestedInstallerType',
                                            'NestedInstallerRelativePath',
                                            'NestedInstallerFiles',
                                            'PackageDependencies',
                                            'UpgradeBehavior',
                                            'ElevationRequirement',
                                            'RawInstallerYaml',
                                            'RawLocaleYaml'
                                        )) {
                                        $mergedMetadata[$structuredProp] = Get-MetadataOptionalProperty -Object $enriched -PropertyName $structuredProp
                                    }

                                    $jobMetadata = [pscustomobject]$mergedMetadata
                                    $job.Metadata = $jobMetadata
                                }
                            }
                            elseif ($matchingInstallers.Count -gt 1) {
                                Write-Verbose "Skipping fallback manifest enrichment for '$($definition.winget_id)' ($archSupportLabel): $($matchingInstallers.Count) ambiguous installer entries match."
                            }
                        }
                        elseif (-not $idMatches) {
                            Write-Verbose "Skipping fallback manifest enrichment: downloaded manifest PackageIdentifier '$manifestPkgId' does not match '$expectedEnrichmentId'."
                        }
                        else {
                            Write-Verbose "Skipping fallback manifest enrichment: downloaded manifest PackageVersion '$manifestVersion' does not match '$expectedVersion'."
                        }
                    }
                    catch {
                        Write-Verbose "Unable to enrich metadata from downloaded manifest '$($jobDownload.ManifestFiles[0])': $($_.Exception.Message)"
                    }
                }

                $primaryInstallerPath = $jobDownload.InstallerFiles | Select-Object -First 1
                if ([string]::IsNullOrWhiteSpace([string]$primaryInstallerPath)) {
                    throw "winget download for '$($definition.winget_id)' ($archSupportLabel) did not produce an installer file."
                }

                $artifactRootFull = [System.IO.Path]::GetFullPath($artifactDirectory).TrimEnd('\')
                $installerFullPath = [System.IO.Path]::GetFullPath([string]$primaryInstallerPath)
                if (-not $installerFullPath.StartsWith($artifactRootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw "Installer path '$installerFullPath' is not under artifact directory '$artifactRootFull'."
                }
                $relativeInstallerPath = $installerFullPath.Substring($artifactRootFull.Length + 1)

                $effectiveScope = if ($Scope) { $Scope } else { Get-MetadataOptionalProperty -Object $jobMetadata -PropertyName 'Scope' }
                $null = $availableArchitectures.Add($job.CanonicalLabel)
                $installerFilesByArchitecture[$job.CanonicalLabel] = $relativeInstallerPath
                $archMeta = [ordered]@{
                    InstallerUrl    = $jobMetadata.InstallerUrl
                    InstallerSha256 = $jobMetadata.InstallerSha256
                    InstallerType   = $jobMetadata.InstallerType
                    ResolvedVersion = $jobMetadata.Version
                    Scope           = $effectiveScope
                }
                Add-StructuredInstallerFields -Target $archMeta -SourceMetadata $jobMetadata
                $installerMetadataByArchitecture[$job.CanonicalLabel] = $archMeta

                foreach ($path in $jobDownload.InstallerFiles) {
                    if (-not $aggregatedInstallerFiles.Contains($path)) {
                        $null = $aggregatedInstallerFiles.Add($path)
                    }
                }

                foreach ($path in $jobDownload.ManifestFiles) {
                    if (-not $aggregatedManifestFiles.Contains($path)) {
                        $null = $aggregatedManifestFiles.Add($path)
                    }
                }
            }

            $installerDownload = [pscustomobject]@{
                InstallerFiles = @($aggregatedInstallerFiles)
                ManifestFiles  = @($aggregatedManifestFiles)
                RawOutput      = if ($lastRawDownloadOutput) { $lastRawDownloadOutput } else { '' }
            }

            $legacyPriority = @('X64', 'ARM64', 'X86', 'NEUTRAL')
            $legacyMetadata = $null
            foreach ($label in $legacyPriority) {
                $match = $wingetArchitectureJobs | Where-Object { $_.CanonicalLabel -eq $label } | Select-Object -First 1
                if ($match) {
                    $legacyMetadata = $match.Metadata
                    break
                }
            }

            if (-not $legacyMetadata) {
                $legacyMetadata = $wingetArchitectureJobs[0].Metadata
            }

            $wingetMetadata = $legacyMetadata
        }

        $metadata = [ordered]@{
            MetadataSchemaVersion           = 2
            ArchitecturePolicy              = $architecturePolicy
            AvailableArchitectures          = @($availableArchitectures)
            InstallerFilesByArchitecture    = $installerFilesByArchitecture
            InstallerMetadataByArchitecture = $installerMetadataByArchitecture
            CreatedAt                       = (Get-Date).ToString('o')
            ArtifactDirectory               = $artifactDirectory
            DefinitionPath                  = [System.IO.Path]::GetFullPath($DefinitionPath)
            DeployScriptPath                = [System.IO.Path]::GetFullPath($DeployScriptPath)
            EntryScriptName                 = $EntryScriptName
            Package                         = $definition
            Psadt                           = if ($psadtMetadata) {
                [ordered]@{
                    Repository  = $psadtMetadata.Repository
                    TagName     = $psadtMetadata.TagName
                    ReleaseName = $psadtMetadata.ReleaseName
                    AssetName   = $psadtMetadata.AssetName
                    Digest      = $psadtMetadata.Digest
                }
            }
            else {
                [ordered]@{
                    Source  = 'Local override'
                    ZipPath = $templateZipPath
                }
            }
            Installer                       = if ($SkipInstallerDownload) {
                [ordered]@{
                    Downloaded = $false
                }
            }
            else {
                $primaryInstallerSummary = [ordered]@{
                    Downloaded       = $true
                    WingetId         = $wingetMetadata.ResolvedId
                    RequestedId      = $definition.winget_id
                    RequestedVersion = $WingetVersion
                    RequestedScope   = $Scope
                    ResolvedScope    = if ($Scope) { $Scope } else { Get-MetadataOptionalProperty -Object $wingetMetadata -PropertyName 'Scope' }
                    ResolvedVersion  = $wingetMetadata.Version
                    InstallerType    = $wingetMetadata.InstallerType
                    InstallerUrl     = $wingetMetadata.InstallerUrl
                    InstallerSha256  = $wingetMetadata.InstallerSha256
                    InstallerFiles   = @($installerDownload.InstallerFiles)
                    ManifestFiles    = @($installerDownload.ManifestFiles)
                }
                Add-StructuredInstallerFields -Target $primaryInstallerSummary -SourceMetadata $wingetMetadata
                $primaryInstallerSummary
            }
        }

        $metadataPath = Join-Path $powerPackerSupportDirectory 'artifact-metadata.json'
        $metadata | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $metadataPath

        [pscustomobject]@{
            ArtifactDirectory = $artifactDirectory
            EntryScriptPath   = $entryScriptPath
            MetadataPath      = $metadataPath
            InstallerFiles    = if ($installerDownload) { $installerDownload.InstallerFiles } else { @() }
            ManifestFiles     = if ($installerDownload) { $installerDownload.ManifestFiles } else { @() }
        }
    }
    finally {
        if (Test-Path -LiteralPath $tempDirectory) {
            Remove-Item -LiteralPath $tempDirectory -Recurse -Force
        }
    }
}
