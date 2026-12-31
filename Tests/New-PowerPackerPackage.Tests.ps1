Describe "New-PowerPackerPackage" {
    BeforeAll {
        . "$PSScriptRoot/../Private/Parse-PackageMd.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-SimpleYaml.ps1"
        . "$PSScriptRoot/../Private/Compare-WingetVersion.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetInstallerNormalization.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetManifest.ps1"
        . "$PSScriptRoot/../Private/Select-WingetManifestInstaller.ps1"
        . "$PSScriptRoot/../Private/Invoke-WingetManifestGitHubApi.ps1"
        . "$PSScriptRoot/../Private/Read-WingetManifestSource.ps1"
        . "$PSScriptRoot/../Public/Get-WingetManifest.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetShowOutput.ps1"
        . "$PSScriptRoot/../Private/Assert-InstallerSha256.ps1"
        . "$PSScriptRoot/../Private/Get-PSADTTemplateAsset.ps1"
        . "$PSScriptRoot/../Private/Save-PSADTTemplate.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetPackageId.ps1"
        . "$PSScriptRoot/../Private/Get-WingetPackageMetadata.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetArchitectures.ps1"
        . "$PSScriptRoot/../Private/Save-WingetPackageInstaller.ps1"
        . "$PSScriptRoot/../Public/New-PowerPackerPackage.ps1"
    }

    It "Should build an artifact folder from a local PSADT template zip" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $definitionPath = Join-Path $root 'golang-go.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files') | Out-Null
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'SupportFiles') | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Set-Content -LiteralPath (Join-Path $templateRoot 'Files\Add Setup Files Here.txt') -Value ''
            Set-Content -LiteralPath (Join-Path $templateRoot 'SupportFiles\Add Supporting Files Here.txt') -Value ''
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: Golang.Go
name: Go Programming Language
version: 1.26.2
---

# Install
Install silently.

# Uninstall
Uninstall silently.

# Detection
Detect installation.
"@

            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            $result = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -SkipInstallerDownload -Force

            Test-Path -LiteralPath $result.ArtifactDirectory | Should -Be $true
            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'Invoke-AppDeployToolkit.ps1') | Should -Be $true
            (Get-Content -LiteralPath (Join-Path $result.ArtifactDirectory 'Invoke-AppDeployToolkit.ps1') -Raw) | Should -Match "generated"
            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'Files\Add Setup Files Here.txt') | Should -Be $false
            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'SupportFiles\Add Supporting Files Here.txt') | Should -Be $false
            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'SupportFiles\PowerPacker\generated-script.ps1') | Should -Be $true
            Test-Path -LiteralPath $result.MetadataPath | Should -Be $true

            $metadata = Get-Content -LiteralPath $result.MetadataPath -Raw | ConvertFrom-Json
            $metadata.MetadataSchemaVersion | Should -Be 2
            $metadata.ArchitecturePolicy | Should -Be 'auto'
            $metadata.AvailableArchitectures.Count | Should -Be 0
            $metadata.Installer.Downloaded | Should -Be $false
            $metadata.Package.winget_id | Should -Be "Golang.Go"
        }
        finally {
            if (Test-Path -LiteralPath $root) {
                Remove-Item -LiteralPath $root -Recurse -Force
            }
        }
    }

    It "Should enrich artifact-metadata.json from structured WinGet manifests" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $manifestDir = Join-Path $root 'manifest'
        $definitionPath = Join-Path $root 'contoso-app.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles'), $manifestDir | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: Contoso.App
name: Contoso App
architecture: auto
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            $shaX64 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
            $shaArm64 = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'

            Set-Content -LiteralPath (Join-Path $manifestDir 'Contoso.App.installer.yaml') -Value @"
PackageIdentifier: Contoso.App
PackageVersion: 3.1.0
InstallerType: inno
InstallerSwitches:
  Silent: /VERYSILENT /NORESTART
  Custom: /SUPPRESSMSGBOXES
InstallerSuccessCodes:
- 3010
ExpectedReturnCodes:
- InstallerReturnCode: 1602
  ReturnResponse: cancelledByUser
Dependencies:
  PackageDependencies:
  - PackageIdentifier: Microsoft.VCRedist.2015+.x64
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/app-3.1.0-x64.exe
  InstallerSha256: $shaX64
  AppsAndFeaturesEntries:
  - DisplayName: Contoso App x64
    DisplayVersion: 3.1.0.0
    ProductCode: ContosoApp_is1
    UpgradeCode: "{11111111-2222-3333-4444-555555555555}"
- Architecture: arm64
  Scope: machine
  InstallerUrl: https://contoso.test/app-3.1.0-arm64.exe
  InstallerSha256: $shaArm64
"@
            Set-Content -LiteralPath (Join-Path $manifestDir 'Contoso.App.locale.en-US.yaml') -Value @"
PackageIdentifier: Contoso.App
PackageVersion: 3.1.0
PackageLocale: en-US
Publisher: Contoso
PackageName: Contoso App
"@

            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $fileName = "Contoso_App_3.1.0_$Architecture.exe"
                $destPath = Join-Path $Directory $fileName
                Set-Content -LiteralPath $destPath -Value "payload-$Architecture"
                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @()
                    RawOutput         = "mock download $Architecture"
                }
            }

            $result = New-PowerPackerPackage `
                -DefinitionPath $definitionPath `
                -DeployScriptPath $scriptPath `
                -OutputDirectory $artifactRoot `
                -PsadtTemplateZipPath $zipPath `
                -Scope 'machine' `
                -ManifestPath $manifestDir `
                -Force

            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'SupportFiles\PowerPacker\winget-manifest.installer.yaml') | Should -Be $true
            Test-Path -LiteralPath (Join-Path $result.ArtifactDirectory 'SupportFiles\PowerPacker\winget-manifest.locale.yaml') | Should -Be $true

            $metadata = Get-Content -LiteralPath $result.MetadataPath -Raw | ConvertFrom-Json
            $metadata.AvailableArchitectures | Should -Be @('X64', 'ARM64')
            $metadata.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-manifest'
            $metadata.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/VERYSILENT /NORESTART'
            $metadata.InstallerMetadataByArchitecture.X64.CustomSwitch | Should -Be '/SUPPRESSMSGBOXES'
            $metadata.InstallerMetadataByArchitecture.X64.ProductCode | Should -Be 'ContosoApp_is1'
            $metadata.InstallerMetadataByArchitecture.X64.UpgradeCode | Should -Be '{11111111-2222-3333-4444-555555555555}'
            $metadata.InstallerMetadataByArchitecture.X64.ArpDisplayName | Should -Be 'Contoso App x64'
            $metadata.InstallerMetadataByArchitecture.X64.InstallerSuccessCodes | Should -Be @(3010)
            $metadata.InstallerMetadataByArchitecture.X64.ExpectedReturnCodes[0].InstallerReturnCode | Should -Be 1602
            $metadata.InstallerMetadataByArchitecture.X64.PackageDependencies[0].PackageIdentifier | Should -Be 'Microsoft.VCRedist.2015+.x64'
            $metadata.Installer.SilentSwitch | Should -Be '/VERYSILENT /NORESTART'
            $metadata.Installer.ProductCode | Should -Be 'ContosoApp_is1'
        }
        finally {
            if (Test-Path -LiteralPath $root) {
                Remove-Item -LiteralPath $root -Recurse -Force
            }
        }
    }

    It "Should enrich fallback winget-show metadata from the downloaded YAML manifest only when SHA256 matches" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $definitionPath = Join-Path $root 'contoso-fallback.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles') | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: Contoso.Fallback
name: Contoso Fallback
architecture: x64
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Contoso Fallback'
                    WingetId              = 'Contoso.Fallback'
                    RequestedId           = 'Contoso.Fallback'
                    ResolvedId            = 'Contoso.Fallback'
                    Version               = '2.0.0'
                    Publisher             = 'Contoso'
                    InstallerType         = 'inno'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://contoso.test/fallback-machine-x64.exe'
                    InstallerSha256       = '9999999999999999999999999999999999999999999999999999999999999999'
                    Scope                 = 'machine'
                }
            }

            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'Contoso_Fallback_2.0.0_x64.exe'
                $manifestOut = Join-Path $Directory 'Contoso.Fallback.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'
                Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: Contoso.Fallback
PackageVersion: 2.0.0
PackageName: Contoso Fallback
Publisher: Contoso
InstallerType: inno
Installers:
- Architecture: x64
  Scope: user
  InstallerUrl: https://contoso.test/fallback-user-x64.exe
  InstallerSha256: 8888888888888888888888888888888888888888888888888888888888888888
  InstallerSwitches:
    Silent: /WRONGUSER
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/fallback-machine-x64.exe
  InstallerSha256: 9999999999999999999999999999999999999999999999999999999999999999
  InstallerSwitches:
    Silent: /VERYSILENT /ALLUSERS
  ProductCode: ContosoFallbackMachine_is1
"@
                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @($manifestOut)
                    RawOutput         = 'mock download'
                }
            }

            $result = New-PowerPackerPackage `
                -DefinitionPath $definitionPath `
                -DeployScriptPath $scriptPath `
                -OutputDirectory $artifactRoot `
                -PsadtTemplateZipPath $zipPath `
                -Force

            $metadata = Get-Content -LiteralPath $result.MetadataPath -Raw | ConvertFrom-Json
            $metadata.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-manifest'
            $metadata.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/VERYSILENT /ALLUSERS'
            $metadata.InstallerMetadataByArchitecture.X64.ProductCode | Should -Be 'ContosoFallbackMachine_is1'
            $metadata.Installer.SilentSwitch | Should -Be '/VERYSILENT /ALLUSERS'
        }
        finally {
            if (Test-Path -LiteralPath $root) {
                Remove-Item -LiteralPath $root -Recurse -Force
            }
        }
    }
}
