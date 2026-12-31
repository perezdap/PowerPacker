function Get-WingetManifestRelativePackagePath {
    param([Parameter(Mandatory = $true)][string]$Id)

    $segments = @($Id.Trim() -split '\.' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($segments.Count -lt 2) {
        throw "Invalid WinGet package identifier '$Id'. Expected '<Publisher>.<Package>'."
    }

    $firstChar = $segments[0].Substring(0, 1).ToLowerInvariant()
    return (@('manifests', $firstChar) + $segments) -join '/'
}

function Get-SortedWingetVersionNames {
    param([Parameter(Mandatory = $true)][string[]]$Versions)

    $candidates = @($Versions | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_) -and ($_ -match '^(?:[A-Za-z])?\d')
    })

    if ($candidates.Count -eq 0) {
        return @()
    }

    # Insertion sort descending using Compare-WingetVersionSelection
    $sorted = [System.Collections.Generic.List[string]]::new()
    foreach ($candidate in $candidates) {
        $inserted = $false
        for ($i = 0; $i -lt $sorted.Count; $i++) {
            if ((Compare-WingetVersionSelection -A $candidate -B $sorted[$i]) -gt 0) {
                $sorted.Insert($i, $candidate)
                $inserted = $true
                break
            }
        }
        if (-not $inserted) {
            $sorted.Add($candidate)
        }
    }

    return @($sorted)
}

function Select-NewestWingetVersionName {
    param([Parameter(Mandatory = $true)][string[]]$Versions)

    $sorted = Get-SortedWingetVersionNames -Versions $Versions
    if ($sorted.Count -eq 0) {
        return $null
    }
    return $sorted[0]
}

function Read-WingetManifestFromDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$DirectoryPath,
        [string]$ManifestSource = 'local-path'
    )

    $yamlFiles = @(Get-ChildItem -LiteralPath $DirectoryPath -File | Where-Object { $_.Extension -in @('.yaml', '.yml') })
    if ($yamlFiles.Count -eq 0) {
        throw "No YAML manifest files found in '$DirectoryPath'."
    }

    $installerFile = $yamlFiles | Where-Object { $_.Name -match '\.installer\.ya?ml$' } | Select-Object -First 1
    $versionFile = $yamlFiles | Where-Object {
        $_.Name -notmatch '\.installer\.ya?ml$' -and $_.Name -notmatch '\.locale\.[^.]+\.ya?ml$'
    } | Select-Object -First 1

    $localeFiles = @($yamlFiles | Where-Object { $_.Name -match '\.locale\.[^.]+\.ya?ml$' })

    $defaultLocale = $null
    if ($versionFile) {
        $versionContent = Get-Content -LiteralPath $versionFile.FullName -Raw -Encoding UTF8
        $parsedVersion = ConvertFrom-SimpleYaml -Yaml $versionContent
        $defaultLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $parsedVersion -Name 'DefaultLocale')
    }

    $localeFile = $null
    if ($localeFiles.Count -gt 0) {
        if ($defaultLocale) {
            $escapedLocale = [regex]::Escape($defaultLocale)
            $localeFile = $localeFiles | Where-Object { $_.Name -match "\.locale\.$escapedLocale\.ya?ml$" } | Select-Object -First 1
        }
        if (-not $localeFile) {
            $localeFile = $localeFiles | Where-Object { $_.Name -match '\.locale\.en-US\.ya?ml$' } | Select-Object -First 1
        }
        if (-not $localeFile) {
            $localeFile = $localeFiles | Select-Object -First 1
        }
    }

    $convertParams = @{}
    if ($installerFile) {
        $convertParams.InstallerYamlPath = $installerFile.FullName
        if ($localeFile) {
            $convertParams.LocaleYamlPath = $localeFile.FullName
        }
        if ($versionFile) {
            $convertParams.VersionYamlPath = $versionFile.FullName
        }
    }
    elseif ($versionFile) {
        # Single merged manifest file (e.g., singleton manifest or winget download output)
        $convertParams.InstallerYamlPath = $versionFile.FullName
    }
    else {
        $convertParams.InstallerYamlPath = $yamlFiles[0].FullName
    }

    $parsed = ConvertFrom-WingetManifest @convertParams
    $parsed | Add-Member -NotePropertyName 'ManifestSource' -NotePropertyValue $ManifestSource -Force
    $parsed | Add-Member -NotePropertyName 'ManifestLocation' -NotePropertyValue ([System.IO.Path]::GetFullPath($DirectoryPath)) -Force
    return $parsed
}

function Read-WingetManifestFromGitHub {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [string]$Version
    )

    $relPath = Get-WingetManifestRelativePackagePath -Id $Id
    $resolvedVersion = $Version
    $files = @()

    if ([string]::IsNullOrWhiteSpace($resolvedVersion)) {
        $versionsJson = Invoke-WingetManifestGitHubApi -Endpoint "repos/microsoft/winget-pkgs/contents/$relPath"
        $entries = @($versionsJson | ConvertFrom-Json)
        $versionDirs = @($entries | Where-Object { $_.type -eq 'dir' } | Select-Object -ExpandProperty name)
        $orderedVersions = Get-SortedWingetVersionNames -Versions $versionDirs
        if ($orderedVersions.Count -eq 0) {
            throw "No version directories found for '$Id' in microsoft/winget-pkgs."
        }

        foreach ($candidateVersion in $orderedVersions) {
            $versionEndpoint = "repos/microsoft/winget-pkgs/contents/$relPath/$candidateVersion"
            $filesJson = Invoke-WingetManifestGitHubApi -Endpoint $versionEndpoint
            $candidateFiles = @($filesJson | ConvertFrom-Json | Where-Object { $_.type -eq 'file' -and $_.name -match '\.ya?ml$' })
            if ($candidateFiles.Count -gt 0) {
                $resolvedVersion = $candidateVersion
                $files = $candidateFiles
                break
            }
        }
    }
    else {
        $versionEndpoint = "repos/microsoft/winget-pkgs/contents/$relPath/$resolvedVersion"
        $filesJson = Invoke-WingetManifestGitHubApi -Endpoint $versionEndpoint
        $files = @($filesJson | ConvertFrom-Json | Where-Object { $_.type -eq 'file' -and $_.name -match '\.ya?ml$' })
    }

    if ($files.Count -eq 0) {
        throw "No YAML manifest files found for '$Id' version '$resolvedVersion' in microsoft/winget-pkgs."
    }

    $decodeContent = {
        param([string]$Endpoint)
        $fileJson = Invoke-WingetManifestGitHubApi -Endpoint $Endpoint
        $fileObj = $fileJson | ConvertFrom-Json
        if (-not $fileObj.content) {
            throw "GitHub API returned empty content for '$Endpoint'."
        }
        $cleanBase64 = ([string]$fileObj.content) -replace '\s', ''
        return [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($cleanBase64))
    }

    $installerEntry = $files | Where-Object { $_.name -match '\.installer\.ya?ml$' } | Select-Object -First 1
    $versionEntry = $files | Where-Object {
        $_.name -notmatch '\.installer\.ya?ml$' -and $_.name -notmatch '\.locale\.[^.]+\.ya?ml$'
    } | Select-Object -First 1
    $localeEntries = @($files | Where-Object { $_.name -match '\.locale\.[^.]+\.ya?ml$' })

    $versionYaml = $null
    $defaultLocale = $null
    if ($versionEntry) {
        $versionYaml = & $decodeContent "repos/microsoft/winget-pkgs/contents/$($versionEntry.path)"
        if ($installerEntry) {
            $parsedVer = ConvertFrom-SimpleYaml -Yaml $versionYaml
            $defaultLocale = Format-WingetManifestScalarString -Value (Get-WingetManifestProperty -Map $parsedVer -Name 'DefaultLocale')
        }
    }

    $convertParams = @{}
    if ($installerEntry) {
        $convertParams.InstallerYaml = & $decodeContent "repos/microsoft/winget-pkgs/contents/$($installerEntry.path)"
        if ($versionYaml) {
            $convertParams.VersionYaml = $versionYaml
        }

        $localeEntry = $null
        if ($localeEntries.Count -gt 0) {
            if ($defaultLocale) {
                $escapedLocale = [regex]::Escape($defaultLocale)
                $localeEntry = $localeEntries | Where-Object { $_.name -match "\.locale\.$escapedLocale\.ya?ml$" } | Select-Object -First 1
            }
            if (-not $localeEntry) {
                $localeEntry = $localeEntries | Where-Object { $_.name -match '\.locale\.en-US\.ya?ml$' } | Select-Object -First 1
            }
            if (-not $localeEntry) {
                $localeEntry = $localeEntries | Select-Object -First 1
            }
        }

        if ($localeEntry) {
            $convertParams.LocaleYaml = & $decodeContent "repos/microsoft/winget-pkgs/contents/$($localeEntry.path)"
        }
    }
    elseif ($versionYaml) {
        $convertParams.InstallerYaml = $versionYaml
    }
    else {
        $convertParams.InstallerYaml = & $decodeContent "repos/microsoft/winget-pkgs/contents/$($files[0].path)"
    }

    $parsed = ConvertFrom-WingetManifest @convertParams
    $parsed | Add-Member -NotePropertyName 'ManifestSource' -NotePropertyValue 'github-winget-pkgs' -Force
    $parsed | Add-Member -NotePropertyName 'ManifestLocation' -NotePropertyValue "microsoft/winget-pkgs/$relPath/$resolvedVersion" -Force
    return $parsed
}

function Get-WingetManifest {
    [CmdletBinding()]
    param(
        [string]$Id,

        [string]$Name,

        [string]$Version,

        [string]$Source,

        [string]$ManifestPath,

        [string]$WingetPkgsPath
    )

    if (-not [string]::IsNullOrWhiteSpace($ManifestPath)) {
        if (-not (Test-Path -LiteralPath $ManifestPath)) {
            throw "Manifest path '$ManifestPath' was not found."
        }

        if (Test-Path -LiteralPath $ManifestPath -PathType Leaf) {
            $parsed = ConvertFrom-WingetManifest -InstallerYamlPath $ManifestPath
            $parsed | Add-Member -NotePropertyName 'ManifestSource' -NotePropertyValue 'local-path' -Force
            $parsed | Add-Member -NotePropertyName 'ManifestLocation' -NotePropertyValue ([System.IO.Path]::GetFullPath($ManifestPath)) -Force
            return $parsed
        }

        return Read-WingetManifestFromDirectory -DirectoryPath $ManifestPath -ManifestSource 'local-path'
    }

    if ([string]::IsNullOrWhiteSpace($Id)) {
        throw 'Either -Id or -ManifestPath must be specified.'
    }

    $effectiveWingetPkgsPath = if (-not [string]::IsNullOrWhiteSpace($WingetPkgsPath)) {
        $WingetPkgsPath
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:POWERPACKER_WINGET_PKGS_PATH)) {
        $env:POWERPACKER_WINGET_PKGS_PATH
    }
    else {
        $null
    }

    if ($effectiveWingetPkgsPath) {
        $relPath = Get-WingetManifestRelativePackagePath -Id $Id
        $packageDir = Join-Path $effectiveWingetPkgsPath ($relPath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $packageDir -PathType Container)) {
            throw "WinGet manifest directory for '$Id' was not found under '$effectiveWingetPkgsPath'."
        }

        $targetVersionDir = $null
        if (-not [string]::IsNullOrWhiteSpace($Version)) {
            $candidateDir = Join-Path $packageDir $Version
            if (-not (Test-Path -LiteralPath $candidateDir -PathType Container)) {
                throw "WinGet manifest version '$Version' for '$Id' was not found under '$packageDir'."
            }
            $targetVersionDir = $candidateDir
        }
        else {
            $versionDirs = @(Get-ChildItem -LiteralPath $packageDir -Directory | Where-Object {
                (Get-ChildItem -LiteralPath $_.FullName -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.yaml', '.yml') } | Select-Object -First 1) -ne $null
            } | Select-Object -ExpandProperty Name)
            if ($versionDirs.Count -eq 0) {
                throw "No version directories found for '$Id' under '$packageDir'."
            }
            $latestVersion = Select-NewestWingetVersionName -Versions $versionDirs
            if (-not $latestVersion) {
                $latestVersion = $versionDirs | Sort-Object -Descending | Select-Object -First 1
            }
            $targetVersionDir = Join-Path $packageDir $latestVersion
        }

        return Read-WingetManifestFromDirectory -DirectoryPath $targetVersionDir -ManifestSource 'local-winget-pkgs'
    }

    if (-not [string]::IsNullOrWhiteSpace($Source) -and $Source -ine 'winget') {
        throw "Structured manifest lookup does not support custom WinGet source '$Source' without -ManifestPath or -WingetPkgsPath."
    }

    try {
        return Read-WingetManifestFromGitHub -Id $Id -Version $Version
    }
    catch {
        $firstError = $_
        if (Get-Command -Name 'Resolve-WingetPackageId' -ErrorAction SilentlyContinue) {
            try {
                $resolvedId = Resolve-WingetPackageId -Id $Id -Name $Name -Source $Source
                if ($resolvedId -and ($resolvedId -cne $Id)) {
                    return Read-WingetManifestFromGitHub -Id $resolvedId -Version $Version
                }
            }
            catch {
                # Fall through and rethrow original error
            }
        }
        throw $firstError
    }
}
