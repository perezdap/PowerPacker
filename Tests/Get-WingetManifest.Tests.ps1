Describe "Get-WingetManifest and Select-WingetManifestInstaller" {
    BeforeAll {
        . "$PSScriptRoot/../Private/ConvertFrom-SimpleYaml.ps1"
        . "$PSScriptRoot/../Private/Compare-WingetVersion.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetInstallerNormalization.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetManifest.ps1"
        . "$PSScriptRoot/../Private/Select-WingetManifestInstaller.ps1"
        . "$PSScriptRoot/../Private/Invoke-WingetManifestGitHubApi.ps1"
        . "$PSScriptRoot/../Private/Read-WingetManifestSource.ps1"
        . "$PSScriptRoot/../Public/Get-WingetManifest.ps1"
    }

    It "Should load the latest stable version from a local winget-pkgs directory tree" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        try {
            $pkgBase = Join-Path $root 'manifests\c\Contoso\Demo'
            $vOld = Join-Path $pkgBase '1.9.0'
            $vNew = Join-Path $pkgBase '1.10.0'
            $vPre = Join-Path $pkgBase '1.10.0-beta1'
            New-Item -ItemType Directory -Force -Path $vOld, $vNew, $vPre | Out-Null

            foreach ($pair in @(
                    @{ Dir = $vOld; Ver = '1.9.0' },
                    @{ Dir = $vNew; Ver = '1.10.0' },
                    @{ Dir = $vPre; Ver = '1.10.0-beta1' }
                )) {
                Set-Content -LiteralPath (Join-Path $pair.Dir 'Contoso.Demo.yaml') -Value @"
PackageIdentifier: Contoso.Demo
PackageVersion: $($pair.Ver)
DefaultLocale: en-US
ManifestType: version
"@
                Set-Content -LiteralPath (Join-Path $pair.Dir 'Contoso.Demo.locale.en-US.yaml') -Value @"
PackageIdentifier: Contoso.Demo
PackageVersion: $($pair.Ver)
PackageLocale: en-US
Publisher: Contoso
PackageName: Contoso Demo
"@
                Set-Content -LiteralPath (Join-Path $pair.Dir 'Contoso.Demo.installer.yaml') -Value @"
PackageIdentifier: Contoso.Demo
PackageVersion: $($pair.Ver)
InstallerType: msi
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/demo-$($pair.Ver)-x64.msi
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  ProductCode: "{AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}"
"@
            }

            $latest = Get-WingetManifest -Id 'Contoso.Demo' -WingetPkgsPath $root
            $latest.PackageVersion | Should -Be '1.10.0'
            $latest.ManifestSource | Should -Be 'local-winget-pkgs'
            $latest.PackageName | Should -Be 'Contoso Demo'

            $pinned = Get-WingetManifest -Id 'Contoso.Demo' -Version '1.9.0' -WingetPkgsPath $root
            $pinned.PackageVersion | Should -Be '1.9.0'
        }
        finally {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }

    It "Should load a manifest from GitHub via mocked gh api and skip sub-package directories" {
        Mock Invoke-WingetManifestGitHubApi {
            $installerYaml = @"
PackageIdentifier: Contoso.Cloud
PackageVersion: 4.2.0
InstallerType: inno
InstallerSwitches:
  Silent: /VERYSILENT
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/cloud-4.2.0-x64.exe
  InstallerSha256: dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
"@
            $localeYaml = @"
PackageIdentifier: Contoso.Cloud
PackageVersion: 4.2.0
PackageLocale: en-US
Publisher: Contoso Cloud
PackageName: Contoso Cloud Client
"@
            $versionYaml = @"
PackageIdentifier: Contoso.Cloud
PackageVersion: 4.2.0
DefaultLocale: en-US
"@
            switch ($Endpoint) {
                'repos/microsoft/winget-pkgs/contents/manifests/c/Contoso/Cloud' {
                    '[{"name":"Insiders","type":"dir"},{"name":"4.1.0","type":"dir"},{"name":"4.2.0","type":"dir"},{"name":"4.2.0-rc1","type":"dir"}]'
                }
                'repos/microsoft/winget-pkgs/contents/manifests/c/Contoso/Cloud/4.2.0' {
                    '[{"name":"Contoso.Cloud.yaml","path":"manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.yaml","type":"file"},{"name":"Contoso.Cloud.installer.yaml","path":"manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.installer.yaml","type":"file"},{"name":"Contoso.Cloud.locale.en-US.yaml","path":"manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.locale.en-US.yaml","type":"file"}]'
                }
                'repos/microsoft/winget-pkgs/contents/manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.yaml' {
                    @{ content = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($versionYaml)) } | ConvertTo-Json
                }
                'repos/microsoft/winget-pkgs/contents/manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.installer.yaml' {
                    @{ content = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($installerYaml)) } | ConvertTo-Json
                }
                'repos/microsoft/winget-pkgs/contents/manifests/c/Contoso/Cloud/4.2.0/Contoso.Cloud.locale.en-US.yaml' {
                    @{ content = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($localeYaml)) } | ConvertTo-Json
                }
                default {
                    throw "Unexpected endpoint: $Endpoint"
                }
            }
        }

        $manifest = Get-WingetManifest -Id 'Contoso.Cloud'
        $manifest.ManifestSource | Should -Be 'github-winget-pkgs'
        $manifest.PackageVersion | Should -Be '4.2.0'
        $manifest.PackageName | Should -Be 'Contoso Cloud Client'
        $manifest.Installers[0].SilentSwitch | Should -Be '/VERYSILENT'
    }

    It "Should filter and rank installers by scope, locale, and non-portable preference" {
        $yaml = @"
PackageIdentifier: Contoso.Multi
PackageVersion: 1.0.0
PackageName: Contoso Multi
Publisher: Contoso
Installers:
- Architecture: x64
  Scope: user
  InstallerType: inno
  InstallerLocale: de-DE
  InstallerUrl: https://contoso.test/user-de.exe
  InstallerSha256: 1111111111111111111111111111111111111111111111111111111111111111
- Architecture: x64
  Scope: machine
  InstallerType: portable
  InstallerLocale: en-US
  InstallerUrl: https://contoso.test/machine-portable.exe
  InstallerSha256: 2222222222222222222222222222222222222222222222222222222222222222
- Architecture: x64
  Scope: machine
  InstallerType: msi
  InstallerLocale: en-US
  InstallerUrl: https://contoso.test/machine-en.msi
  InstallerSha256: 3333333333333333333333333333333333333333333333333333333333333333
- Architecture: x64
  Scope: machine
  InstallerType: msi
  InstallerLocale: fr-FR
  InstallerUrl: https://contoso.test/machine-fr.msi
  InstallerSha256: 4444444444444444444444444444444444444444444444444444444444444444
"@

        $manifest = ConvertFrom-WingetManifest -InstallerYaml $yaml

        $machineDefault = Select-WingetManifestInstaller -Manifest $manifest -Architecture 'x64' -Scope 'machine'
        $machineDefault.InstallerUrl | Should -Be 'https://contoso.test/machine-en.msi'
        $machineDefault.InstallerType | Should -Be 'msi'
        $machineDefault.HasMultipleArchEntries | Should -Be $true

        $machineFr = Select-WingetManifestInstaller -Manifest $manifest -Architecture 'x64' -Scope 'machine' -Locale 'fr-FR'
        $machineFr.InstallerUrl | Should -Be 'https://contoso.test/machine-fr.msi'

        $userMatch = Select-WingetManifestInstaller -Manifest $manifest -Architecture 'x64' -Scope 'user'
        $userMatch.InstallerUrl | Should -Be 'https://contoso.test/user-de.exe'

        $missingArch = Select-WingetManifestInstaller -Manifest $manifest -Architecture 'arm64' -Scope 'machine'
        $missingArch | Should -BeNullOrEmpty
    }

    It "Should load a single merged manifest file via -ManifestPath and honor POWERPACKER_WINGET_PKGS_PATH except on custom -Source" {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().Guid)
        $previousEnv = $env:POWERPACKER_WINGET_PKGS_PATH
        try {
            $mergedPath = Join-Path $root 'Contoso.Single.yaml'
            $pkgDir = Join-Path $root 'manifests\c\Contoso\Single\2.0.0'
            New-Item -ItemType Directory -Force -Path $pkgDir | Out-Null

            $mergedYaml = @"
PackageIdentifier: Contoso.Single
PackageVersion: 2.0.0
PackageName: Contoso Single
Publisher: Contoso
InstallerType: msi
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://contoso.test/single-2.0.0.msi
  InstallerSha256: 5555555555555555555555555555555555555555555555555555555555555555
"@
            Set-Content -LiteralPath $mergedPath -Value $mergedYaml
            Set-Content -LiteralPath (Join-Path $pkgDir 'Contoso.Single.yaml') -Value $mergedYaml

            $fromFile = Get-WingetManifest -ManifestPath $mergedPath
            $fromFile.ManifestSource | Should -Be 'local-path'
            $fromFile.PackageIdentifier | Should -Be 'Contoso.Single'
            $fromFile.Installers.Count | Should -Be 1

            $env:POWERPACKER_WINGET_PKGS_PATH = $root
            $fromEnv = Get-WingetManifest -Id 'Contoso.Single'
            $fromEnv.ManifestSource | Should -Be 'local-winget-pkgs'
            $fromEnv.PackageVersion | Should -Be '2.0.0'

            { Get-WingetManifest -Id 'Contoso.Single' -Source 'private-corp' } | Should -Throw '*custom WinGet source*'
            { Get-WingetManifest -Id 'Contoso.DifferentApp' -ManifestPath $mergedPath } | Should -Throw '*does not match requested package id*'
        }
        finally {
            $env:POWERPACKER_WINGET_PKGS_PATH = $previousEnv
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }
}
