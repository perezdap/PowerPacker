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

    $sorted = @(Get-SortedWingetVersionNames -Versions $Versions)
    if ($sorted.Count -eq 0) {
        return $null
    }
    return $sorted[0]
}

function Select-WingetLocaleManifestItem {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$LocaleItems,
        [string]$DefaultLocale,
        [string]$NameProperty = 'Name'
    )

    if ($LocaleItems.Count -eq 0) {
        return $null
    }

    if ($DefaultLocale) {
        $escapedLocale = [regex]::Escape($DefaultLocale)
        $match = $LocaleItems | Where-Object { $_.$NameProperty -match "\.locale\.$escapedLocale\.ya?ml$" } | Select-Object -First 1
        if ($match) { return $match }
    }

    $enUs = $LocaleItems | Where-Object { $_.$NameProperty -match '\.locale\.en-US\.ya?ml$' } | Select-Object -First 1
    if ($enUs) { return $enUs }

    return ($LocaleItems | Select-Object -First 1)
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

    $localeFile = Select-WingetLocaleManifestItem -LocaleItems $localeFiles -DefaultLocale $defaultLocale -NameProperty 'Name'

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

function ConvertFrom-JsonArray {
    param([Parameter(Mandatory = $true)][string]$Json)

    $parsed = $Json | ConvertFrom-Json
    if ($null -eq $parsed) {
        return @()
    }

    # In Windows PowerShell 5.1, ConvertFrom-Json emits a JSON array as a single pipeline object.
    # Iterating $parsed directly flattens it identically across WinPS 5.1 and PowerShell 7+.
    $items = [System.Collections.Generic.List[object]]::new()
    foreach ($item in $parsed) {
        $items.Add($item)
    }
    return @($items)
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
        $entries = ConvertFrom-JsonArray -Json $versionsJson
        $versionDirs = @($entries | Where-Object { $_.type -eq 'dir' } | Select-Object -ExpandProperty name)
        $orderedVersions = @(Get-SortedWingetVersionNames -Versions $versionDirs)
        if ($orderedVersions.Count -eq 0) {
            throw "No version directories found for '$Id' in microsoft/winget-pkgs."
        }

        foreach ($candidateVersion in $orderedVersions) {
            $versionEndpoint = "repos/microsoft/winget-pkgs/contents/$relPath/$candidateVersion"
            $filesJson = Invoke-WingetManifestGitHubApi -Endpoint $versionEndpoint
            $candidateFiles = @(ConvertFrom-JsonArray -Json $filesJson | Where-Object { $_.type -eq 'file' -and $_.name -match '\.ya?ml$' })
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
        $files = @(ConvertFrom-JsonArray -Json $filesJson | Where-Object { $_.type -eq 'file' -and $_.name -match '\.ya?ml$' })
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

        $localeEntry = Select-WingetLocaleManifestItem -LocaleItems $localeEntries -DefaultLocale $defaultLocale -NameProperty 'name'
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
