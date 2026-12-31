Describe "Get-WingetPackageMetadata" {
    BeforeAll {
        . "$PSScriptRoot/../Private/ConvertFrom-WingetShowOutput.ps1"
        . "$PSScriptRoot/../Private/Get-WingetPackageMetadata.ps1"
    }

    It "Should pass scope to winget show and return the scoped metadata" {
        function Resolve-WingetPackageId {
            param(
                [string]$Id
            )

            return $Id
        }

        $script:capturedWingetArgs = $null
        function winget {
            param(
                [Parameter(ValueFromRemainingArguments = $true)]
                [string[]]$Arguments
            )

            $script:capturedWingetArgs = $Arguments
            $global:LASTEXITCODE = 0

@"
Found Microsoft Visual Studio Code [Microsoft.VisualStudioCode]
Version: 1.115.0
Publisher: Microsoft Corporation
Moniker: vscode
Installer:
  Installer Type: inno
  Installer Url: https://example.test/VSCodeSetup-x64-1.115.0.exe
  Installer SHA256: deadbeef
"@
        }

        $result = Get-WingetPackageMetadata -Id 'Microsoft.VisualStudioCode' -Scope machine

        $script:capturedWingetArgs | Should -Contain '--scope'
        $scopeIndex = [Array]::IndexOf($script:capturedWingetArgs, '--scope')
        $scopeIndex | Should -BeGreaterThan -1
        $script:capturedWingetArgs[$scopeIndex + 1] | Should -Be 'machine'
        $result.InstallerUrl | Should -Be 'https://example.test/VSCodeSetup-x64-1.115.0.exe'
        $result.RequestedScope | Should -Be 'machine'
        $result.RequestedArchitecture | Should -BeNullOrEmpty
    }

    It "Should prefer structured manifest metadata when -ManifestPath is provided" {
        . "$PSScriptRoot/../Private/ConvertFrom-SimpleYaml.ps1"
        . "$PSScriptRoot/../Private/Compare-WingetVersion.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetInstallerNormalization.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetManifest.ps1"
        . "$PSScriptRoot/../Private/Select-WingetManifestInstaller.ps1"
        . "$PSScriptRoot/../Private/Invoke-WingetManifestGitHubApi.ps1"
        . "$PSScriptRoot/../Private/Read-WingetManifestSource.ps1"
        . "$PSScriptRoot/../Public/Get-WingetManifest.ps1"

        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        try {
            New-Item -ItemType Directory -Force -Path $root | Out-Null
            Set-Content -LiteralPath (Join-Path $root 'Contoso.Test.installer.yaml') -Value @"
PackageIdentifier: Contoso.Test
PackageVersion: 1.2.3
PackageName: Contoso Test
Publisher: Contoso
InstallerType: inno
InstallerSwitches:
  Silent: /VERYSILENT /NORESTART
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/setup-x64.exe
  InstallerSha256: abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789
  ProductCode: ContosoTest_is1
"@

            $result = Get-WingetPackageMetadata -Id 'Contoso.Test' -Architecture 'x64' -Scope 'machine' -ManifestPath $root
            $result.MetadataSource | Should -Be 'winget-manifest'
            $result.InstallerUrl | Should -Be 'https://contoso.test/setup-x64.exe'
            $result.SilentSwitch | Should -Be '/VERYSILENT /NORESTART'
            $result.ProductCode | Should -Be 'ContosoTest_is1'
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should fall back to winget show when structured manifest lookup fails for a custom source" {
        . "$PSScriptRoot/../Private/ConvertFrom-SimpleYaml.ps1"
        . "$PSScriptRoot/../Private/Compare-WingetVersion.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetInstallerNormalization.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetManifest.ps1"
        . "$PSScriptRoot/../Private/Select-WingetManifestInstaller.ps1"
        . "$PSScriptRoot/../Private/Invoke-WingetManifestGitHubApi.ps1"
        . "$PSScriptRoot/../Private/Read-WingetManifestSource.ps1"
        . "$PSScriptRoot/../Public/Get-WingetManifest.ps1"

        function Resolve-WingetPackageId { param([string]$Id) return $Id }
        function winget {
            param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
            $global:LASTEXITCODE = 0
@"
Found Contoso Private [Contoso.Private]
Version: 1.0.0
Publisher: Contoso
Installer:
  Installer Type: msi
  Installer Url: https://internal.contoso.test/private.msi
  Installer SHA256: 6666666666666666666666666666666666666666666666666666666666666666
"@
        }

        $result = Get-WingetPackageMetadata -Id 'Contoso.Private' -Source 'corp-private' -Scope 'machine'
        $result.MetadataSource | Should -Be 'winget-show'
        $result.InstallerUrl | Should -Be 'https://internal.contoso.test/private.msi'
    }
}
