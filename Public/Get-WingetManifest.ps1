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

    $assertManifestIdMatches = {
        param([pscustomobject]$ParsedManifest, [string]$ExpectedId)
        if (-not [string]::IsNullOrWhiteSpace($ExpectedId) -and
            -not [string]::IsNullOrWhiteSpace([string]$ParsedManifest.PackageIdentifier) -and
            ($ParsedManifest.PackageIdentifier -ine $ExpectedId.Trim())) {
            throw "WinGet manifest PackageIdentifier '$($ParsedManifest.PackageIdentifier)' does not match requested package id '$ExpectedId'."
        }
        return $ParsedManifest
    }

    if (-not [string]::IsNullOrWhiteSpace($ManifestPath)) {
        if (-not (Test-Path -LiteralPath $ManifestPath)) {
            throw "Manifest path '$ManifestPath' was not found."
        }

        if (Test-Path -LiteralPath $ManifestPath -PathType Leaf) {
            $parsed = ConvertFrom-WingetManifest -InstallerYamlPath $ManifestPath
            $parsed | Add-Member -NotePropertyName 'ManifestSource' -NotePropertyValue 'local-path' -Force
            $parsed | Add-Member -NotePropertyName 'ManifestLocation' -NotePropertyValue ([System.IO.Path]::GetFullPath($ManifestPath)) -Force
            return (& $assertManifestIdMatches $parsed $Id)
        }

        $parsedDir = Read-WingetManifestFromDirectory -DirectoryPath $ManifestPath -ManifestSource 'local-path'
        return (& $assertManifestIdMatches $parsedDir $Id)
    }

    if ([string]::IsNullOrWhiteSpace($Id)) {
        throw 'Either -Id or -ManifestPath must be specified.'
    }

    $hasCustomSource = (-not [string]::IsNullOrWhiteSpace($Source)) -and ($Source -ine 'winget')
    if ($hasCustomSource -and [string]::IsNullOrWhiteSpace($WingetPkgsPath)) {
        throw "Structured manifest lookup does not support custom WinGet source '$Source' without -ManifestPath or -WingetPkgsPath."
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

        $parsedLocal = Read-WingetManifestFromDirectory -DirectoryPath $targetVersionDir -ManifestSource 'local-winget-pkgs'
        return (& $assertManifestIdMatches $parsedLocal $Id)
    }

    try {
        $parsedGitHub = Read-WingetManifestFromGitHub -Id $Id -Version $Version
        return (& $assertManifestIdMatches $parsedGitHub $Id)
    }
    catch {
        $firstError = $_
        if (Get-Command -Name 'Resolve-WingetPackageId' -ErrorAction SilentlyContinue) {
            try {
                $resolvedId = Resolve-WingetPackageId -Id $Id -Name $Name -Source $Source
                if ($resolvedId -and ($resolvedId -cne $Id)) {
                    $parsedResolved = Read-WingetManifestFromGitHub -Id $resolvedId -Version $Version
                    $validatedResolved = & $assertManifestIdMatches $parsedResolved $resolvedId
                    $validatedResolved | Add-Member -NotePropertyName 'IdResolvedByWinget' -NotePropertyValue $true -Force
                    return $validatedResolved
                }
            }
            catch {
                # Fall through and rethrow original error
            }
        }
        throw $firstError
    }
}
