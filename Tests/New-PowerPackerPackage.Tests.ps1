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

    It "Should respect scope on shared-SHA256 fallback enrichment and reject conflicting manifest hashes" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $definitionPath = Join-Path $root 'contoso-shared.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles') | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: Contoso.Shared
name: Contoso Shared
architecture: x64
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            $verifiedSha = '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef'
            $script:mode = 'shared-sha'

            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Contoso Shared'
                    WingetId              = 'Contoso.Shared'
                    RequestedId           = 'Contoso.Shared'
                    ResolvedId            = 'Contoso.Shared'
                    Version               = '1.0.0'
                    Publisher             = 'Contoso'
                    InstallerType         = 'inno'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://contoso.test/shared-x64.exe'
                    InstallerSha256       = '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef'
                    Scope                 = 'machine'
                }
            }

            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'Contoso_Shared_1.0.0_x64.exe'
                $manifestOut = Join-Path $Directory 'Contoso.Shared.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'

                if ($script:mode -eq 'shared-sha') {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: Contoso.Shared
PackageVersion: 1.0.0
PackageName: Contoso Shared
Publisher: Contoso
InstallerType: inno
Installers:
- Architecture: x64
  Scope: user
  InstallerUrl: https://contoso.test/shared-x64.exe
  InstallerSha256: 1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef
  InstallerSwitches:
    Silent: /WRONGUSER
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/shared-x64.exe
  InstallerSha256: 1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef
  InstallerSwitches:
    Silent: /VERYSILENT /ALLUSERS
"@
                }
                else {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: Contoso.Shared
PackageVersion: 1.0.0
PackageName: Contoso Shared
Publisher: Contoso
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/shared-x64.exe
  InstallerSha256: ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
  InstallerSwitches:
    Silent: /CONFLICTINGHASH
"@
                }

                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @($manifestOut)
                    RawOutput         = 'mock download'
                }
            }

            $res1 = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Scope 'machine' -Force
            $meta1 = Get-Content -LiteralPath $res1.MetadataPath -Raw | ConvertFrom-Json
            $meta1.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/VERYSILENT /ALLUSERS'
            $meta1.InstallerMetadataByArchitecture.X64.InstallerSha256 | Should -Be $verifiedSha

            $script:mode = 'conflicting-sha'
            $res2 = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Scope 'machine' -Force
            $meta2 = Get-Content -LiteralPath $res2.MetadataPath -Raw | ConvertFrom-Json
            $meta2.InstallerMetadataByArchitecture.X64.InstallerSha256 | Should -Be $verifiedSha
            $meta2.InstallerMetadataByArchitecture.X64.PSObject.Properties['SilentSwitch'] | Should -BeNullOrEmpty
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should skip Resolve-WingetPackageId during download, pin version from POWERPACKER_WINGET_PKGS_PATH, and omit -Scope when caller omits it" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $pkgsRoot = Join-Path $root 'winget-pkgs'
        $manifestDir = Join-Path $pkgsRoot 'manifests\c\Contoso\EnvApp\4.5.6'
        $definitionPath = Join-Path $root 'contoso-env.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'
        $previousEnv = $env:POWERPACKER_WINGET_PKGS_PATH

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles'), $manifestDir | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: contoso.envapp
name: Contoso EnvApp
architecture: x64
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"
            Set-Content -LiteralPath (Join-Path $manifestDir 'Contoso.EnvApp.installer.yaml') -Value @"
PackageIdentifier: Contoso.EnvApp
PackageVersion: 4.5.6
PackageName: Contoso EnvApp
Publisher: Contoso
InstallerType: inno
Installers:
- Architecture: x64
  Scope: user
  InstallerUrl: https://contoso.test/env-user-x64.exe
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/env-machine-x64.exe
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
"@

            $env:POWERPACKER_WINGET_PKGS_PATH = $pkgsRoot
            $script:capturedDownloadCall = $null

            Mock Save-WingetPackageInstaller {
                $script:capturedDownloadCall = [pscustomobject]@{
                    Id               = $Id
                    Version          = $Version
                    Scope            = $Scope
                    SkipIdResolution = [bool]$SkipIdResolution
                }
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'Contoso_EnvApp_4.5.6_x64.exe'
                Set-Content -LiteralPath $destPath -Value 'payload'
                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @()
                    RawOutput         = 'mock download'
                }
            }

            $null = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force

            $script:capturedDownloadCall.Id | Should -Be 'Contoso.EnvApp'
            $script:capturedDownloadCall.Version | Should -Be '4.5.6'
            $script:capturedDownloadCall.Scope | Should -BeNullOrEmpty
            $script:capturedDownloadCall.SkipIdResolution | Should -Be $true
        }
        finally {
            $env:POWERPACKER_WINGET_PKGS_PATH = $previousEnv
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should skip Resolve-WingetPackageId in Save-WingetPackageInstaller when -SkipIdResolution is set" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        try {
            New-Item -ItemType Directory -Force -Path $root | Out-Null
            $payload = 'verified-installer-bytes'
            $tmpFile = Join-Path $root 'seed.bin'
            Set-Content -LiteralPath $tmpFile -Value $payload -NoNewline
            $expectedSha = (Get-FileHash -LiteralPath $tmpFile -Algorithm SHA256).Hash.ToLowerInvariant()
            Remove-Item -LiteralPath $tmpFile -Force

            $script:downloadDir = $root
            $script:payloadText = $payload
            function Resolve-WingetPackageId { throw 'Resolve-WingetPackageId must not be called when -SkipIdResolution is set.' }
            function winget {
                param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
                $global:LASTEXITCODE = 0
                Set-Content -LiteralPath (Join-Path $script:downloadDir 'App_1.0_x64.exe') -Value $script:payloadText -NoNewline
                'Downloaded'
            }

            $res = Save-WingetPackageInstaller -Id 'Contoso.Exact' -Directory $root -Version '1.0' -ExpectedSha256 $expectedSha -SkipIdResolution
            $res.ResolvedId | Should -Be 'Contoso.Exact'
            $res.InstallerFiles.Count | Should -Be 1
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should preserve locale and URL on shared-SHA256 fallback enrichment, reject mismatched manifest IDs, and serialize full NestedInstallerFiles" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $wrongManifestDir = Join-Path $root 'wrong-manifest'
        $zipManifestDir = Join-Path $root 'zip-manifest'
        $definitionPath = Join-Path $root 'contoso-app-a.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles'), $wrongManifestDir, $zipManifestDir | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: Contoso.AppA
name: Contoso App A
architecture: x64
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            # F9: Unrelated manifest for Contoso.AppB must be rejected before download
            Set-Content -LiteralPath (Join-Path $wrongManifestDir 'Contoso.AppB.installer.yaml') -Value @"
PackageIdentifier: Contoso.AppB
PackageVersion: 1.0.0
PackageName: Contoso App B
Publisher: Contoso
InstallerType: msi
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/app-b.msi
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
"@
            $script:downloadCalledForWrongApp = $false
            Mock Save-WingetPackageInstaller {
                $script:downloadCalledForWrongApp = $true
                throw 'Save-WingetPackageInstaller must not run for a mismatched manifest.'
            }

            { New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -ManifestPath $wrongManifestDir -Force } | Should -Throw '*does not match*'
            $script:downloadCalledForWrongApp | Should -Be $false

            # F11: ZIP manifest with multiple NestedInstallerFiles and PortableCommandAlias
            Set-Content -LiteralPath (Join-Path $zipManifestDir 'Contoso.AppA.installer.yaml') -Value @"
PackageIdentifier: Contoso.AppA
PackageVersion: 2.0.0
PackageName: Contoso App A
Publisher: Contoso
InstallerType: zip
NestedInstallerType: portable
NestedInstallerFiles:
- RelativeFilePath: bin/app-a.exe
  PortableCommandAlias: appa
- RelativeFilePath: bin/app-a-cli.exe
  PortableCommandAlias: appacli
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/app-a-2.0.0.zip
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
"@
            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'Contoso_AppA_2.0.0_x64.zip'
                Set-Content -LiteralPath $destPath -Value 'zip-payload'
                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @()
                    RawOutput         = 'mock download'
                }
            }

            $zipRes = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -ManifestPath $zipManifestDir -Force
            $zipMeta = Get-Content -LiteralPath $zipRes.MetadataPath -Raw | ConvertFrom-Json
            $zipMeta.InstallerMetadataByArchitecture.X64.NestedInstallerFiles.Count | Should -Be 2
            $zipMeta.InstallerMetadataByArchitecture.X64.NestedInstallerFiles[0].PortableCommandAlias | Should -Be 'appa'
            $zipMeta.InstallerMetadataByArchitecture.X64.NestedInstallerFiles[1].RelativeFilePath | Should -Be 'bin/app-a-cli.exe'
            $zipMeta.InstallerMetadataByArchitecture.X64.NestedInstallerFiles[1].PortableCommandAlias | Should -Be 'appacli'
            $zipMeta.Installer.NestedInstallerFiles.Count | Should -Be 2

            # F1: German winget-show metadata must not be replaced by English entry sharing the same SHA256
            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Contoso App A'
                    WingetId              = 'Contoso.AppA'
                    RequestedId           = 'Contoso.AppA'
                    ResolvedId            = 'Contoso.AppA'
                    Version               = '2.0.0'
                    Publisher             = 'Contoso'
                    InstallerType         = 'inno'
                    InstallerLocale       = 'de-DE'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://contoso.test/app-a-de.exe'
                    InstallerSha256       = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
                    Scope                 = 'machine'
                }
            }
            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'Contoso_AppA_de.exe'
                $manifestOut = Join-Path $Directory 'Contoso.AppA.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'
                Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: Contoso.AppA
PackageVersion: 2.0.0
PackageName: Contoso App A
Publisher: Contoso
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerLocale: en-US
  InstallerUrl: https://contoso.test/app-a-en.exe
  InstallerSha256: cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
  InstallerSwitches:
    Silent: /LANG=EN
- Architecture: x64
  Scope: machine
  InstallerLocale: de-DE
  InstallerUrl: https://contoso.test/app-a-de.exe
  InstallerSha256: cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
  InstallerSwitches:
    Silent: /LANG=DE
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

            $deRes = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $deMeta = Get-Content -LiteralPath $deRes.MetadataPath -Raw | ConvertFrom-Json
            $deMeta.InstallerMetadataByArchitecture.X64.InstallerLocale | Should -Be 'de-DE'
            $deMeta.InstallerMetadataByArchitecture.X64.InstallerUrl | Should -Be 'https://contoso.test/app-a-de.exe'
            $deMeta.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/LANG=DE'
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should skip ambiguous or mismatched-ID fallback enrichment, enforce case-sensitive URL matching, and allow renamed IDs from Resolve-WingetPackageId" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $templateRoot = Join-Path $root 'template'
        $artifactRoot = Join-Path $root 'artifacts'
        $definitionPath = Join-Path $root 'contoso-old.md'
        $scriptPath = Join-Path $root 'generated-script.ps1'
        $zipPath = Join-Path $root 'PSAppDeployToolkit_Template_v4.zip'

        try {
            New-Item -ItemType Directory -Force -Path (Join-Path $templateRoot 'Files'), (Join-Path $templateRoot 'SupportFiles') | Out-Null
            Set-Content -LiteralPath (Join-Path $templateRoot 'Invoke-AppDeployToolkit.ps1') -Value "Write-Host 'template'"
            Compress-Archive -Path (Join-Path $templateRoot '*') -DestinationPath $zipPath -Force

            Set-Content -LiteralPath $definitionPath -Value @"
---
winget_id: OldVendor.OldApp
name: Renamed App
architecture: x64
---

# Install
Install silently.
"@
            Set-Content -LiteralPath $scriptPath -Value "Write-Host 'generated'"

            $script:fallbackCase = 'ambiguous-scope'
            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Renamed App'
                    WingetId              = 'OldVendor.OldApp'
                    RequestedId           = 'OldVendor.OldApp'
                    ResolvedId            = 'OldVendor.OldApp'
                    Version               = '1.0.0'
                    Publisher             = 'OldVendor'
                    InstallerType         = 'inno'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://contoso.test/Setup-X64.exe'
                    InstallerSha256       = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
                    Scope                 = $null
                }
            }

            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'App_1.0.0_x64.exe'
                $manifestOut = Join-Path $Directory 'App.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'

                if ($script:fallbackCase -eq 'ambiguous-scope') {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: OldVendor.OldApp
PackageVersion: 1.0.0
PackageName: Renamed App
Publisher: OldVendor
InstallerType: inno
Installers:
- Architecture: x64
  Scope: user
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /USERONLY
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /ALLUSERS
"@
                }
                elseif ($script:fallbackCase -eq 'url-case-mismatch') {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: OldVendor.OldApp
PackageVersion: 1.0.0
PackageName: Renamed App
Publisher: OldVendor
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/setup-x64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /WRONGCASEURL
"@
                }
                elseif ($script:fallbackCase -eq 'wrong-package-id') {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: Unrelated.OtherApp
PackageVersion: 1.0.0
PackageName: Other App
Publisher: Unrelated
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /OTHERAPP
"@
                }

                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @($manifestOut)
                    RawOutput         = 'mock download'
                }
            }

            # F1 ambiguous scope: must skip enrichment and preserve winget-show metadata
            $resAmb = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $metaAmb = Get-Content -LiteralPath $resAmb.MetadataPath -Raw | ConvertFrom-Json
            $metaAmb.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-show'
            $metaAmb.InstallerMetadataByArchitecture.X64.PSObject.Properties['SilentSwitch'] | Should -BeNullOrEmpty

            # F1 URL path case mismatch: must skip enrichment
            $script:fallbackCase = 'url-case-mismatch'
            $resCase = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $metaCase = Get-Content -LiteralPath $resCase.MetadataPath -Raw | ConvertFrom-Json
            $metaCase.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-show'
            $metaCase.InstallerMetadataByArchitecture.X64.PSObject.Properties['SilentSwitch'] | Should -BeNullOrEmpty

            # F12 unrelated PackageIdentifier in downloaded manifest: must skip enrichment and keep OldVendor.OldApp
            $script:fallbackCase = 'wrong-package-id'
            $resId = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $metaId = Get-Content -LiteralPath $resId.MetadataPath -Raw | ConvertFrom-Json
            $metaId.Installer.WingetId | Should -Be 'OldVendor.OldApp'
            $metaId.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-show'
            $metaId.InstallerMetadataByArchitecture.X64.PSObject.Properties['SilentSwitch'] | Should -BeNullOrEmpty

            # F13 renamed package ID legitimately resolved by Resolve-WingetPackageId must succeed
            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-manifest'
                    ManifestSource        = 'github-winget-pkgs'
                    IdResolvedByWinget    = $true
                    RawOutput             = ''
                    RawInstallerYaml      = 'PackageIdentifier: NewVendor.NewApp'
                    PackageName           = 'Renamed App'
                    WingetId              = 'NewVendor.NewApp'
                    RequestedId           = 'OldVendor.OldApp'
                    ResolvedId            = 'NewVendor.NewApp'
                    Version               = '2.0.0'
                    Publisher             = 'NewVendor'
                    InstallerType         = 'msi'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://newvendor.test/app-2.0.0.msi'
                    InstallerSha256       = 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'
                    Scope                 = 'machine'
                }
            }
            $resRenamed = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $metaRenamed = Get-Content -LiteralPath $resRenamed.MetadataPath -Raw | ConvertFrom-Json
            $metaRenamed.Installer.WingetId | Should -Be 'NewVendor.NewApp'

            # F15: Downloaded manifest with conflicting PackageVersion must not overwrite resolved version
            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Renamed App'
                    WingetId              = 'OldVendor.OldApp'
                    RequestedId           = 'OldVendor.OldApp'
                    ResolvedId            = 'OldVendor.OldApp'
                    Version               = '2.0.0'
                    Publisher             = 'OldVendor'
                    InstallerType         = 'inno'
                    InstallerLocale       = 'de-DE'
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = 'https://contoso.test/Setup-X64.exe'
                    InstallerSha256       = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
                    Scope                 = 'machine'
                }
            }
            $script:fallbackCase = 'version-mismatch'
            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'App_2.0.0_x64.exe'
                $manifestOut = Join-Path $Directory 'App.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'

                if ($script:fallbackCase -eq 'version-mismatch') {
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: OldVendor.OldApp
PackageVersion: 1.0.0
PackageName: Renamed App
Publisher: OldVendor
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerLocale: de-DE
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /OLDVERSION
"@
                }
                else {
                    # F16: Caller passed -Locale de, winget show resolved de-DE; manifest has both neutral and de-DE
                    Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: OldVendor.OldApp
PackageVersion: 2.0.0
PackageName: Renamed App
Publisher: OldVendor
InstallerType: inno
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /NEUTRAL
- Architecture: x64
  Scope: machine
  InstallerLocale: de-DE
  InstallerUrl: https://contoso.test/Setup-X64.exe
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
  InstallerSwitches:
    Silent: /GERMAN
"@
                }

                [pscustomobject]@{
                    DownloadDirectory = $Directory
                    RequestedId       = $Id
                    ResolvedId        = $Id
                    InstallerFiles    = @($destPath)
                    ManifestFiles     = @($manifestOut)
                    RawOutput         = 'mock download'
                }
            }

            $resVer = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Locale 'de' -Force
            $metaVer = Get-Content -LiteralPath $resVer.MetadataPath -Raw | ConvertFrom-Json
            $metaVer.InstallerMetadataByArchitecture.X64.ResolvedVersion | Should -Be '2.0.0'
            $metaVer.InstallerMetadataByArchitecture.X64.MetadataSource | Should -Be 'winget-show'
            $metaVer.InstallerMetadataByArchitecture.X64.PSObject.Properties['SilentSwitch'] | Should -BeNullOrEmpty

            # F16: Resolved de-DE must outrank requested 'de' and pick /GERMAN over /NEUTRAL
            $script:fallbackCase = 'locale-prefix'
            $resLoc = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Locale 'de' -Force
            $metaLoc = Get-Content -LiteralPath $resLoc.MetadataPath -Raw | ConvertFrom-Json
            $metaLoc.InstallerMetadataByArchitecture.X64.ResolvedVersion | Should -Be '2.0.0'
            $metaLoc.InstallerMetadataByArchitecture.X64.InstallerLocale | Should -Be 'de-DE'
            $metaLoc.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/GERMAN'

            # F17 & F18: Fill missing Version/InstallerUrl/InstallerType from downloaded manifest and preserve unquoted 2.0
            Mock Get-WingetPackageMetadata {
                [pscustomobject]@{
                    MetadataSource        = 'winget-show'
                    RawOutput             = 'mock winget show output'
                    PackageName           = 'Renamed App'
                    WingetId              = 'OldVendor.OldApp'
                    RequestedId           = 'OldVendor.OldApp'
                    ResolvedId            = 'OldVendor.OldApp'
                    Version               = $null
                    Publisher             = 'OldVendor'
                    InstallerType         = $null
                    InstallerLocale       = $null
                    InstallerArchitecture = 'x64'
                    InstallerUrl          = $null
                    InstallerSha256       = '1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff'
                    Scope                 = 'machine'
                }
            }
            Mock Save-WingetPackageInstaller {
                New-Item -ItemType Directory -Force -Path $Directory | Out-Null
                $destPath = Join-Path $Directory 'App_2.0_x64.msi'
                $manifestOut = Join-Path $Directory 'App.yaml'
                Set-Content -LiteralPath $destPath -Value 'payload'
                Set-Content -LiteralPath $manifestOut -Value @"
PackageIdentifier: OldVendor.OldApp
PackageVersion: 2.0
PackageName: Renamed App
Publisher: OldVendor
InstallerType: msi
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/app-2.0-x64.msi
  InstallerSha256: 1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff
  InstallerSwitches:
    Silent: /qn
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

            $resFill = New-PowerPackerPackage -DefinitionPath $definitionPath -DeployScriptPath $scriptPath -OutputDirectory $artifactRoot -PsadtTemplateZipPath $zipPath -Force
            $metaFill = Get-Content -LiteralPath $resFill.MetadataPath -Raw | ConvertFrom-Json
            $metaFill.InstallerMetadataByArchitecture.X64.ResolvedVersion | Should -Be '2.0'
            $metaFill.InstallerMetadataByArchitecture.X64.InstallerUrl | Should -Be 'https://contoso.test/app-2.0-x64.msi'
            $metaFill.InstallerMetadataByArchitecture.X64.InstallerType | Should -Be 'msi'
            $metaFill.InstallerMetadataByArchitecture.X64.SilentSwitch | Should -Be '/qn'
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }
}
