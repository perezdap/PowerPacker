Describe "Resolve-WingetArchitectures" {
    BeforeAll {
        function Get-WingetPackageMetadata {
            param(
                [string]$Id,
                [string]$Name,
                [string]$Version,
                [string]$Source,
                [string]$Architecture,
                [string]$InstallerType,
                [string]$Locale,
                [string]$Scope
            )

            if ($Architecture -eq 'x64') {
                return [pscustomobject]@{
                    RawOutput        = 'mock-x64'
                    InstallerUrl     = 'https://example.test/app-x64.exe'
                    InstallerSha256  = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
                    InstallerType    = 'exe'
                    Version          = '1.0.0'
                    ResolvedId       = $Id
                }
            }

            if ($Architecture -eq 'arm64') {
                return [pscustomobject]@{
                    RawOutput        = 'mock-arm64'
                    InstallerUrl     = 'https://example.test/app-arm64.exe'
                    InstallerSha256  = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
                    InstallerType    = 'exe'
                    Version          = '1.0.0'
                    ResolvedId       = $Id
                }
            }

            if ($Architecture -eq 'x86') {
                return [pscustomobject]@{
                    RawOutput        = 'mock-x86'
                    InstallerUrl     = 'https://example.test/app-x86.exe'
                    InstallerSha256  = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
                    InstallerType    = 'exe'
                    Version          = '1.0.0'
                    ResolvedId       = $Id
                }
            }

            throw "No metadata for architecture '$Architecture'"
        }

        . "$PSScriptRoot/../Private/Resolve-WingetArchitectures.ps1"
    }

    It "Should return unique installers per probed architecture" {
        $result = Resolve-WingetArchitectures -Id 'Example.Package'

        $result.Items.Count | Should -Be 3
        $result.Items[0].CanonicalLabel | Should -Be 'X64'
        $result.Items[1].CanonicalLabel | Should -Be 'ARM64'
        $result.Items[2].CanonicalLabel | Should -Be 'X86'
    }

    It "Should deduplicate installers that share the same download URL" {
        function Get-WingetPackageMetadata {
            param(
                [string]$Id,
                [string]$Architecture
            )

            return [pscustomobject]@{
                RawOutput       = "mock-$Architecture"
                InstallerUrl    = 'https://example.test/same.exe'
                InstallerSha256 = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd'
                InstallerType   = 'exe'
                Version         = '1.0.0'
                ResolvedId      = $Id
            }
        }

        . "$PSScriptRoot/../Private/Resolve-WingetArchitectures.ps1"

        $result = Resolve-WingetArchitectures -Id 'Example.Package'

        $result.Items.Count | Should -Be 1
        $result.Items[0].CanonicalLabel | Should -Be 'X64'
    }

    It "Should resolve all architectures in one pass from a structured manifest" {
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
            Set-Content -LiteralPath (Join-Path $root 'Contoso.Arch.installer.yaml') -Value @"
PackageIdentifier: Contoso.Arch
PackageVersion: 5.0.0
PackageName: Contoso Arch
Publisher: Contoso
InstallerType: msi
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/arch-x64.msi
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  ProductCode: "{11111111-1111-1111-1111-111111111111}"
- Architecture: arm64
  Scope: machine
  InstallerUrl: https://contoso.test/arch-arm64.msi
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  ProductCode: "{22222222-2222-2222-2222-222222222222}"
- Architecture: x86
  Scope: machine
  InstallerUrl: https://contoso.test/arch-x64.msi
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
"@

            $result = Resolve-WingetArchitectures -Id 'Contoso.Arch' -Scope 'machine' -ManifestPath $root

            $result.Items.Count | Should -Be 2
            $result.Items[0].CanonicalLabel | Should -Be 'X64'
            $result.Items[0].Metadata.MetadataSource | Should -Be 'winget-manifest'
            $result.Items[0].Metadata.ProductCode | Should -Be '{11111111-1111-1111-1111-111111111111}'
            $result.Items[1].CanonicalLabel | Should -Be 'ARM64'
            $result.Items[1].Metadata.ProductCode | Should -Be '{22222222-2222-2222-2222-222222222222}'
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should attempt structured manifest lookup only once when falling back to per-architecture probing" {
        . "$PSScriptRoot/../Private/Select-WingetManifestInstaller.ps1"
        $script:manifestCalls = 0
        $script:skipFlagSeen = @()

        function Get-WingetManifest {
            param([string]$Id, [string]$Source)
            $script:manifestCalls++
            throw "Unavailable"
        }

        function Get-WingetPackageMetadata {
            param([string]$Id, [string]$Architecture, [switch]$SkipManifestLookup)
            $script:skipFlagSeen += [bool]$SkipManifestLookup
            if ($Architecture -eq 'x64') {
                return [pscustomobject]@{
                    RawOutput       = 'mock-x64'
                    InstallerUrl    = 'https://example.test/fallback-x64.msi'
                    InstallerSha256 = '7777777777777777777777777777777777777777777777777777777777777777'
                    InstallerType   = 'msi'
                    Version         = '1.0.0'
                    ResolvedId      = $Id
                }
            }
            throw "No installer for $Architecture"
        }

        . "$PSScriptRoot/../Private/Resolve-WingetArchitectures.ps1"

        $result = Resolve-WingetArchitectures -Id 'Contoso.Fallback' -Source 'corp-private'
        $script:manifestCalls | Should -Be 1
        $script:skipFlagSeen | Should -Not -Contain $false
        $result.Items.Count | Should -Be 1
        $result.Items[0].CanonicalLabel | Should -Be 'X64'
    }
}
