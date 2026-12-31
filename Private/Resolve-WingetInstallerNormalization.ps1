function Resolve-WingetNormalizedArchitecture {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Architecture,

        [AllowNull()]
        [AllowEmptyString()]
        [string]$Url
    )

    $raw = [string]$Architecture
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $trimmed = $raw.Trim()
        if ($trimmed -match '(?i)^(?:neutral|any|none)$') { return 'neutral' }
        if ($trimmed -match '(?i)x64|x86_64|amd64') { return 'x64' }
        if ($trimmed -match '(?i)arm64|aarch64|winarm64') { return 'arm64' }
        if ($trimmed -match '(?i)^arm$|arm32|winarm') { return 'arm' }
        if ($trimmed -match '(?i)x86|i386|i686|32') { return 'x86' }
    }

    $urlText = [string]$Url
    if (-not [string]::IsNullOrWhiteSpace($urlText)) {
        if ($urlText -match '(?i)(arm64|aarch64|winarm64)') { return 'arm64' }
        if ($urlText -match '(?i)(?:^|[-_/\.])arm(?:[-_/\.]|$)') { return 'arm' }
        if ($urlText -match '(?i)(x64|x86_64|amd64)') { return 'x64' }
        if ($urlText -match '(?i)(x86|i386|i686|win32|32-bit)') { return 'x86' }
    }

    return $null
}

function ConvertTo-CanonicalArchitectureLabel {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Architecture
    )

    switch ($Architecture.Trim().ToLowerInvariant()) {
        'x64' { return 'X64' }
        'arm64' { return 'ARM64' }
        'x86' { return 'X86' }
        'neutral' { return 'NEUTRAL' }
        'arm' { return 'ARM' }
        default { return $Architecture.Trim().ToUpperInvariant() }
    }
}

function Resolve-WingetInstallerType {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$InstallerType,

        [AllowNull()]
        [AllowEmptyString()]
        [string]$Url
    )

    if (-not [string]::IsNullOrWhiteSpace($InstallerType)) {
        return $InstallerType.Trim().ToLowerInvariant()
    }

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return 'exe'
    }

    $localPath = try {
        ([System.Uri]$Url).LocalPath
    }
    catch {
        ($Url -split '\?')[0]
    }

    $ext = [System.IO.Path]::GetExtension($localPath).ToLowerInvariant()
    if ($ext -eq '.msi') { return 'msi' }
    if ($ext -eq '.zip') { return 'zip' }
    if ($ext -in @('.msix', '.msixbundle')) { return 'msix' }
    if ($ext -in @('.appx', '.appxbundle')) { return 'appx' }
    return 'exe'
}

function Resolve-WingetInstallScope {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Scope
    )

    if ([string]::IsNullOrWhiteSpace($Scope)) {
        return $null
    }

    $normalized = $Scope.Trim().ToLowerInvariant()
    if ($normalized -in @('user', 'machine')) {
        return $normalized
    }

    return $normalized
}

function Test-WingetSilentSwitchPlausible {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Switch,

        [Parameter(Mandatory = $true)]
        [string]$InstallerUrl,

        [Parameter(Mandatory = $true)]
        [string]$InstallerType,

        [string]$Architecture = ''
    )

    $msiInstallerTypes = @('msi', 'wix', 'burn')
    $reasons = [System.Collections.Generic.List[string]]::new()
    $type = $InstallerType.Trim().ToLowerInvariant()

    $installerFile = ''
    if (-not [string]::IsNullOrWhiteSpace($InstallerUrl)) {
        $localPath = try {
            ([System.Uri]$InstallerUrl).LocalPath
        }
        catch {
            ($InstallerUrl -split '\?')[0]
        }
        $installerFile = [System.Uri]::UnescapeDataString([System.IO.Path]::GetFileName($localPath))
    }

    $usesMsiExec = $Switch -match '(?i)\bmsiexec(?:\.exe)?\b'

    if ($usesMsiExec -and $msiInstallerTypes -notcontains $type) {
        $reasons.Add("Switch uses MsiExec but installer type is '$type'.")
    }

    if (-not $usesMsiExec -and $type -in $msiInstallerTypes -and $Switch -match '(?i)\.(exe)\b') {
        $reasons.Add("Switch references an EXE but installer type is '$type'.")
    }

    $usesPlaceholder = $Switch -match '(?i)(x\.y\.z|w\.x\.y\.z|\bXXX\b|xxxx|\{GUID\}|000build|\d{4}\.x\.x)'
    if (-not $usesPlaceholder -and -not [string]::IsNullOrWhiteSpace($installerFile)) {
        foreach ($match in [regex]::Matches($Switch, '(?i)([\w\-\+\.]+\.(?:msi|exe))')) {
            $refName = $match.Groups[1].Value
            if ($refName -match '(?i)^msiexec$') { continue }

            $switchBase = $refName.ToLowerInvariant()
            $installerBase = $installerFile.ToLowerInvariant()
            $compatible = ($switchBase -eq $installerBase) -or
                $installerBase.Contains($switchBase) -or
                $switchBase.Contains($installerBase)

            if (-not $compatible) {
                $switchStem = [System.IO.Path]::GetFileNameWithoutExtension($switchBase)
                $installerStem = [System.IO.Path]::GetFileNameWithoutExtension($installerBase)
                if ($switchStem.Length -ge 6 -and $installerStem.StartsWith($switchStem.Substring(0, [Math]::Min(6, $switchStem.Length)))) {
                    $compatible = $true
                }
            }

            if (-not $compatible) {
                $reasons.Add("Switch references '$refName' but installer file is '$installerFile'.")
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Architecture) -and -not $usesPlaceholder) {
        $arch = $Architecture.Trim().ToLowerInvariant()
        $switchLower = $Switch.ToLowerInvariant()
        if ($arch -eq 'arm64' -and $switchLower -match '(?<![a-z])x64(?![a-z])' -and $installerFile -notmatch '(?i)arm64|aarch64') {
            $reasons.Add('Switch references x64 but installer architecture is arm64.')
        }
        if ($arch -eq 'x86' -and $switchLower -match '(?<![a-z])x64(?![a-z])' -and $installerFile -notmatch '(?i)x64|amd64|64-bit') {
            $reasons.Add('Switch references x64 but installer architecture is x86.')
        }
    }

    [pscustomobject]@{
        Plausible = ($reasons.Count -eq 0)
        Reasons   = @($reasons)
    }
}
