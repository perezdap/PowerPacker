function Get-WingetPackageMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$Name,
        [string]$Version,
        [string]$Source,
        [string]$Architecture,
        [string]$InstallerType,
        [string]$Locale,
        [ValidateSet('user', 'machine')]
        [string]$Scope,

        [string]$ManifestPath,
        [string]$WingetPkgsPath,
        [pscustomobject]$Manifest,
        [switch]$SkipManifestLookup
    )

    $hasExplicitManifestSource = (-not [string]::IsNullOrWhiteSpace($ManifestPath)) -or
        (-not [string]::IsNullOrWhiteSpace($WingetPkgsPath)) -or
        ($null -ne $Manifest)

    if (-not $SkipManifestLookup -and
        (Get-Command -Name 'Get-WingetManifest' -ErrorAction SilentlyContinue) -and
        (Get-Command -Name 'Select-WingetManifestInstaller' -ErrorAction SilentlyContinue)) {
        $loadedManifest = $Manifest
        if ($null -eq $loadedManifest) {
            $manifestParams = @{
                Id = $Id
            }
            if ($Name) { $manifestParams.Name = $Name }
            if ($Version) { $manifestParams.Version = $Version }
            if ($Source) { $manifestParams.Source = $Source }
            if ($ManifestPath) { $manifestParams.ManifestPath = $ManifestPath }
            if ($WingetPkgsPath) { $manifestParams.WingetPkgsPath = $WingetPkgsPath }

            try {
                $loadedManifest = Get-WingetManifest @manifestParams
            }
            catch {
                if ($hasExplicitManifestSource) {
                    throw
                }
                Write-Verbose "Structured WinGet manifest lookup failed for '$Id': $($_.Exception.Message). Falling back to winget show."
                $loadedManifest = $null
            }
        }

        if ($null -ne $loadedManifest) {
            $selectParams = @{
                Manifest    = $loadedManifest
                RequestedId = $Id
            }
            if ($Architecture) { $selectParams.Architecture = $Architecture }
            if ($Scope) { $selectParams.Scope = $Scope }
            if ($InstallerType) { $selectParams.InstallerType = $InstallerType }
            if ($Locale) { $selectParams.Locale = $Locale }
            if ($Version) { $selectParams.RequestedVersion = $Version }

            $selected = Select-WingetManifestInstaller @selectParams
            if ($null -eq $selected) {
                throw "No matching installer was found in the WinGet manifest for '$Id' (Architecture='$Architecture', Scope='$Scope', InstallerType='$InstallerType', Locale='$Locale')."
            }

            return $selected
        }
    }

    $resolvedId = Resolve-WingetPackageId -Id $Id -Name $Name -Source $Source

    $arguments = @('show', '--id', $resolvedId, '--exact', '--accept-source-agreements', '--disable-interactivity')

    if ($Version) {
        $arguments += @('--version', $Version)
    }
    if ($Source) {
        $arguments += @('--source', $Source)
    }
    if ($Architecture) {
        $arguments += @('--architecture', $Architecture)
    }
    if ($InstallerType) {
        $arguments += @('--installer-type', $InstallerType)
    }
    if ($Locale) {
        $arguments += @('--locale', $Locale)
    }
    if ($Scope) {
        $arguments += @('--scope', $Scope)
    }

    $output = & winget @arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to query winget metadata for '$Id'. $output".Trim()
    }

    $parsed = ConvertFrom-WingetShowOutput -Text $output
    [pscustomobject]@{
        MetadataSource        = 'winget-show'
        RawOutput             = $output.Trim()
        PackageName           = $parsed.Name
        WingetId              = $parsed.Id
        RequestedId           = $Id
        ResolvedId            = $resolvedId
        Version               = $parsed.Version
        Publisher             = $parsed.Publisher
        Moniker               = $parsed.Moniker
        InstallerType         = $parsed.Installer.Type
        InstallerLocale       = $parsed.Installer.Locale
        InstallerArchitecture = $parsed.Installer.Architecture
        InstallerUrl          = $parsed.Installer.Url
        InstallerSha256       = $parsed.Installer.Sha256
        ReleaseDate           = $parsed.Installer.ReleaseDate
        Scope                 = $Scope
        RequestedVersion      = $Version
        RequestedScope        = $Scope
        RequestedArchitecture = $Architecture
    }
}
