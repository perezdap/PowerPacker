function Invoke-WingetManifestGitHubApi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Endpoint
    )

    $ghCmd = Get-Command -Name 'gh' -ErrorAction SilentlyContinue
    if (-not $ghCmd) {
        throw 'GitHub CLI (gh) is not installed or not on PATH.'
    }

    $output = & gh api $Endpoint 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "GitHub API request failed for '$Endpoint'. $($output.Trim())"
    }

    return $output.Trim()
}
