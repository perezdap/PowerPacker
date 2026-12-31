Describe "ConvertFrom-WingetManifest and helpers" {
    BeforeAll {
        . "$PSScriptRoot/../Private/ConvertFrom-SimpleYaml.ps1"
        . "$PSScriptRoot/../Private/Compare-WingetVersion.ps1"
        . "$PSScriptRoot/../Private/Resolve-WingetInstallerNormalization.ps1"
        . "$PSScriptRoot/../Private/ConvertFrom-WingetManifest.ps1"
    }

    It "Should parse multi-file manifests with root inheritance and per-entry overrides" {
        $installerYaml = @"
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.installer.1.6.0.schema.json
PackageIdentifier: Contoso.App
PackageVersion: 2.10
InstallerType: inno
Scope: machine
InstallerLocale: en-US
ReleaseDate: 2026-04-07
InstallerSwitches:
  Silent: /VERYSILENT /NORESTART
  Custom: /MERGETASKS=!runcode
InstallerSuccessCodes:
- 3010
- 1641
ExpectedReturnCodes:
- InstallerReturnCode: 1602
  ReturnResponse: cancelledByUser
Dependencies:
  PackageDependencies:
  - PackageIdentifier: Microsoft.VCRedist.2015+.x64
    MinimumVersion: 14.38.33135.0
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/app-2.10-x64.exe
  InstallerSha256: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
  AppsAndFeaturesEntries:
  - DisplayName: Contoso App (x64)
    DisplayVersion: 2.10.0.1
    ProductCode: ContosoApp_is1
    UpgradeCode: "{11111111-2222-3333-4444-555555555555}"
- Architecture: x64
  Scope: user
  InstallerUrl: https://downloads.contoso.test/app-2.10-user-x64.exe
  InstallerSha256: BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
  InstallerSwitches:
    Silent: /CURRENTUSER /VERYSILENT
  AppsAndFeaturesEntries:
  - DisplayName: Contoso App (User)
    ProductCode: ContosoAppUser_is1
- Architecture: arm64
  InstallerUrl: https://downloads.contoso.test/app-2.10-arm64.exe
  InstallerSha256: CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC
"@

        $localeYaml = @"
PackageIdentifier: Contoso.App
PackageVersion: 2.10
PackageLocale: en-US
Publisher: Contoso Corp
PackageName: Contoso App
Moniker: contoso
Description: |-
  Line one of description.
  Line two with: colon.
"@

        $versionYaml = @"
PackageIdentifier: Contoso.App
PackageVersion: 2.10
DefaultLocale: en-US
ManifestType: version
ManifestVersion: 1.6.0
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $result = ConvertFrom-WingetManifest `
                -InstallerYaml $installerYaml `
                -LocaleYaml $localeYaml `
                -VersionYaml $versionYaml `
                -ForceBuiltInYamlParser:$forceBuiltIn

            $result.PackageIdentifier | Should -Be 'Contoso.App'
            $result.PackageVersion | Should -Be '2.10'
            $result.PackageName | Should -Be 'Contoso App'
            $result.Publisher | Should -Be 'Contoso Corp'
            $result.Moniker | Should -Be 'contoso'
            $result.DefaultLocale | Should -Be 'en-US'
            $result.ReleaseDate | Should -Be '2026-04-07'
            $result.Installers.Count | Should -Be 3

            $x64Machine = $result.Installers[0]
            $x64Machine.Architecture | Should -Be 'x64'
            $x64Machine.CanonicalArchitecture | Should -Be 'X64'
            $x64Machine.Scope | Should -Be 'machine'
            $x64Machine.InstallerType | Should -Be 'inno'
            $x64Machine.InstallerSha256 | Should -Be 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
            $x64Machine.SilentSwitch | Should -Be '/VERYSILENT /NORESTART'
            $x64Machine.CustomSwitch | Should -Be '/MERGETASKS=!runcode'
            $x64Machine.InstallerSuccessCodes | Should -Be @(3010, 1641)
            $x64Machine.ExpectedReturnCodes.Count | Should -Be 1
            $x64Machine.ExpectedReturnCodes[0].InstallerReturnCode | Should -Be 1602
            $x64Machine.ExpectedReturnCodes[0].ReturnResponse | Should -Be 'cancelledByUser'
            $x64Machine.ProductCode | Should -Be 'ContosoApp_is1'
            $x64Machine.UpgradeCode | Should -Be '{11111111-2222-3333-4444-555555555555}'
            $x64Machine.ArpDisplayName | Should -Be 'Contoso App (x64)'
            $x64Machine.ArpDisplayVersion | Should -Be '2.10.0.1'
            $x64Machine.PackageDependencies.Count | Should -Be 1
            $x64Machine.PackageDependencies[0].PackageIdentifier | Should -Be 'Microsoft.VCRedist.2015+.x64'
            $x64Machine.PackageDependencies[0].MinimumVersion | Should -Be '14.38.33135.0'

            $x64User = $result.Installers[1]
            $x64User.Scope | Should -Be 'user'
            $x64User.SilentSwitch | Should -Be '/CURRENTUSER /VERYSILENT'
            $x64User.CustomSwitch | Should -Be '/MERGETASKS=!runcode'
            $x64User.ProductCode | Should -Be 'ContosoAppUser_is1'
            $x64User.ArpDisplayName | Should -Be 'Contoso App (User)'

            $arm64Machine = $result.Installers[2]
            $arm64Machine.Architecture | Should -Be 'arm64'
            $arm64Machine.CanonicalArchitecture | Should -Be 'ARM64'
            $arm64Machine.Scope | Should -Be 'machine'
            $arm64Machine.SilentSwitch | Should -Be '/VERYSILENT /NORESTART'
        }
    }

    It "Should parse ZIP nested installer metadata and MSIX PackageFamilyName" {
        $zipYaml = @"
PackageIdentifier: Contoso.ZipTool
PackageVersion: 1.0.0
PackageName: Contoso Zip Tool
Publisher: Contoso
InstallerType: zip
NestedInstallerType: msi
NestedInstallerFiles:
- RelativeFilePath: Setup/ContosoTool.msi
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/tool.zip
  InstallerSha256: 1111111111111111111111111111111111111111111111111111111111111111
"@

        $msixYaml = @"
PackageIdentifier: Contoso.StoreApp
PackageVersion: 3.4.5
PackageName: Contoso Store App
Publisher: Contoso
PackageFamilyName: Contoso.StoreApp_8wekyb3d8bbwe
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/StoreApp.msixbundle
  InstallerSha256: 2222222222222222222222222222222222222222222222222222222222222222
"@

        $zipResult = ConvertFrom-WingetManifest -InstallerYaml $zipYaml -ForceBuiltInYamlParser
        $zipResult.Installers[0].InstallerType | Should -Be 'zip'
        $zipResult.Installers[0].NestedInstallerType | Should -Be 'msi'
        $zipResult.Installers[0].NestedInstallerRelativePath | Should -Be 'Setup/ContosoTool.msi'

        $msixResult = ConvertFrom-WingetManifest -InstallerYaml $msixYaml -ForceBuiltInYamlParser
        $msixResult.Installers[0].InstallerType | Should -Be 'msix'
        $msixResult.Installers[0].PackageFamilyName | Should -Be 'Contoso.StoreApp_8wekyb3d8bbwe'
    }

    It "Should handle flow sequences and inline comments in the built-in YAML parser" {
        $yaml = @"
PackageIdentifier: Contoso.Flow # inline comment
PackageVersion: "1.10"
InstallerSuccessCodes: [0, 3010]
Installers:
  - Architecture: x64
    InstallerUrl: https://downloads.contoso.test/setup.msi # trailing comment
    InstallerSha256: 3333333333333333333333333333333333333333333333333333333333333333
"@

        $result = ConvertFrom-WingetManifest -InstallerYaml $yaml -ForceBuiltInYamlParser
        $result.PackageIdentifier | Should -Be 'Contoso.Flow'
        $result.PackageVersion | Should -Be '1.10'
        $result.Installers[0].InstallerType | Should -Be 'msi'
        $result.Installers[0].InstallerUrl | Should -Be 'https://downloads.contoso.test/setup.msi'
        $result.Installers[0].InstallerSuccessCodes | Should -Be @(0, 3010)
    }

    It "Should order WinGet versions deterministically" {
        (Compare-WingetVersionSelection -A '2.0.0' -B '2.0.0-rc1') | Should -Be 1
        (Compare-WingetVersionSelection -A '2.1.0' -B 'v2.0.9') | Should -Be 1
        (Compare-WingetVersionSelection -A '1.0.0' -B '1.0') | Should -Be 1
        (Compare-WingetVersionSelection -A '8.0.504' -B '8u472') | Should -Be 1
        (Compare-WingetVersionSelection -A '10.0' -B '2.0') | Should -Be 1
    }

    It "Should validate silent switch plausibility against installer type and architecture" {
        $badMsiExec = Test-WingetSilentSwitchPlausible -Switch 'msiexec /i setup.msi /qn' -InstallerUrl 'https://example.test/setup.exe' -InstallerType 'exe'
        $badMsiExec.Plausible | Should -Be $false

        $goodMsiExec = Test-WingetSilentSwitchPlausible -Switch 'msiexec.exe /i setup.msi /qn' -InstallerUrl 'https://example.test/setup.msi' -InstallerType 'msi'
        $goodMsiExec.Plausible | Should -Be $true

        $badArch = Test-WingetSilentSwitchPlausible -Switch 'app-x64.exe /S' -InstallerUrl 'https://example.test/app-arm64.exe' -InstallerType 'exe' -Architecture 'arm64'
        $badArch.Plausible | Should -Be $false

        $badArchFlag = Test-WingetSilentSwitchPlausible -Switch '/S /arch=x64' -InstallerUrl 'https://example.test/app-arm64.exe' -InstallerType 'exe' -Architecture 'arm64'
        $badArchFlag.Plausible | Should -Be $false

        $goodInno = Test-WingetSilentSwitchPlausible -Switch '/VERYSILENT /NORESTART' -InstallerUrl 'https://example.test/setup-x64.exe' -InstallerType 'inno' -Architecture 'x64'
        $goodInno.Plausible | Should -Be $true
    }

    It "Should preserve empty list overrides, block scalar headings, and root PackageDependencies when entry sets WindowsFeatures" {
        $installerYaml = @"
PackageIdentifier: Contoso.EdgeCases
PackageVersion: 1.0.0
PackageName: Contoso Edge Cases
Publisher: Contoso
InstallerType: msi
InstallerSuccessCodes: [3010, 1641]
Dependencies:
  PackageDependencies:
  - PackageIdentifier: Microsoft.DotNet.Runtime.8
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/edge-x64.msi
  InstallerSha256: 4444444444444444444444444444444444444444444444444444444444444444
  InstallerSuccessCodes: []
  Dependencies:
    WindowsFeatures:
    - NetFx3
"@

        $localeYaml = @"
PackageIdentifier: Contoso.EdgeCases
PackageVersion: 1.0.0
PackageLocale: en-US
Publisher: Contoso
PackageName: Contoso Edge Cases
ReleaseNotes: |
  # Release Highlights
  ---
  Fixed parser edge case.
"@

        $parsed = ConvertFrom-WingetManifest -InstallerYaml $installerYaml -LocaleYaml $localeYaml -ForceBuiltInYamlParser
        $parsed.Installers[0].InstallerSuccessCodes.Count | Should -Be 0
        $parsed.Installers[0].PackageDependencies.Count | Should -Be 1
        $parsed.Installers[0].PackageDependencies[0].PackageIdentifier | Should -Be 'Microsoft.DotNet.Runtime.8'

        $localeMap = ConvertFrom-SimpleYaml -Yaml $localeYaml -ForceBuiltIn
        $localeMap['ReleaseNotes'] | Should -Match '# Release Highlights'
        $localeMap['ReleaseNotes'] | Should -Match '---'
    }

    It "Should parse inline flow mappings and wrapped plain text in the built-in YAML parser" {
        $inlineYaml = @"
PackageIdentifier: Contoso.Inline
PackageVersion: 1.0.0
PackageName: Contoso Inline
Publisher: Contoso
Description: First line of wrapped plain text
  continued on second line
Installers:
- { Architecture: x64, Scope: machine, InstallerType: msi, InstallerUrl: https://downloads.contoso.test/inline-x64.msi, InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa }
"@

        $parsedInline = ConvertFrom-WingetManifest -InstallerYaml $inlineYaml -ForceBuiltInYamlParser
        $parsedInline.Installers.Count | Should -Be 1
        $parsedInline.Installers[0].Architecture | Should -Be 'x64'
        $parsedInline.Installers[0].Scope | Should -Be 'machine'
        $parsedInline.Installers[0].InstallerUrl | Should -Be 'https://downloads.contoso.test/inline-x64.msi'

        $rawMap = ConvertFrom-SimpleYaml -Yaml $inlineYaml -ForceBuiltIn
        $rawMap['Description'] | Should -Be 'First line of wrapped plain text continued on second line'

        $flowListYaml = @"
PackageIdentifier: Contoso.FlowList
PackageVersion: 2.0.0
Installers: [{ Architecture: arm64, InstallerUrl: https://downloads.contoso.test/flow-arm64.exe, InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb }]
"@

        $parsedFlowList = ConvertFrom-WingetManifest -InstallerYaml $flowListYaml -ForceBuiltInYamlParser
        $parsedFlowList.Installers.Count | Should -Be 1
        $parsedFlowList.Installers[0].Architecture | Should -Be 'arm64'
        $parsedFlowList.Installers[0].InstallerUrl | Should -Be 'https://downloads.contoso.test/flow-arm64.exe'
    }

    It "Should handle multi-space sequence indentation and reject mis-indented sibling keys instead of combining or discarding them" {
        $multiSpaceYaml = @"
PackageIdentifier: Contoso.MultiSpace
PackageVersion: 1.0.0
Installers:
-   Architecture: x64
    InstallerUrl: https://downloads.contoso.test/multi-x64.msi
    InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
"@

        $parsedMulti = ConvertFrom-WingetManifest -InstallerYaml $multiSpaceYaml -ForceBuiltInYamlParser
        $parsedMulti.Installers.Count | Should -Be 1
        $parsedMulti.Installers[0].InstallerUrl | Should -Be 'https://downloads.contoso.test/multi-x64.msi'

        $badSwitchIndentYaml = @"
PackageIdentifier: Contoso.BadSwitches
PackageVersion: 1.0.0
InstallerSwitches:
  Silent: /S
    Custom: /ALLUSERS
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/bad-x64.exe
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
"@

        { ConvertFrom-WingetManifest -InstallerYaml $badSwitchIndentYaml -ForceBuiltInYamlParser } | Should -Throw '*Built-in YAML parser*'

        $badInstallerIndentYaml = @"
PackageIdentifier: Contoso.BadInstallerIndent
PackageVersion: 1.0.0
Installers:
- Architecture: x64
    InstallerUrl: https://downloads.contoso.test/bad-x64.msi
    InstallerSha256: cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
"@

        { ConvertFrom-WingetManifest -InstallerYaml $badInstallerIndentYaml -ForceBuiltInYamlParser } | Should -Throw '*Built-in YAML parser*'

        $wrappedDashYaml = @"
PackageIdentifier: Contoso.WrappedDash
PackageVersion: 1.0.0
Description: Supports multiple modes
  - fast mode and safe mode
Installers:
- Architecture: x64
  InstallerUrl: https://downloads.contoso.test/dash-x64.msi
  InstallerSha256: dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
"@

        $parsedWrappedDash = ConvertFrom-WingetManifest -InstallerYaml $wrappedDashYaml -ForceBuiltInYamlParser
        $parsedWrappedDash.Installers.Count | Should -Be 1
        $wrappedMap = ConvertFrom-SimpleYaml -Yaml $wrappedDashYaml -ForceBuiltIn
        $wrappedMap['Description'] | Should -Be 'Supports multiple modes - fast mode and safe mode'
    }

    It "Should preserve unquoted dotted version strings like 2.0 across both powershell-yaml and the built-in parser" {
        $yaml = @"
PackageIdentifier: Contoso.VersionZero
"PackageVersion": 2.0
PackageName: Contoso VersionZero
Publisher: Contoso
Description: "PackageVersion: 2.0, stable"
InstallerType: exe
InstallerSwitches:
  Silent: /S /PackageVersion:2.0
Dependencies:
  PackageDependencies:
  - { 'PackageIdentifier': Microsoft.DotNet.Runtime.8, "MinimumVersion": 8.0 }
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://downloads.contoso.test/v2.0-x64.exe
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  AppsAndFeaturesEntries:
  - { DisplayName: Contoso VersionZero, DisplayVersion: 2.0 }
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $parsed = ConvertFrom-WingetManifest -InstallerYaml $yaml -ForceBuiltInYamlParser:$forceBuiltIn
            $parsed.PackageVersion | Should -Be '2.0'
            $parsed.Installers[0].SilentSwitch | Should -Be '/S /PackageVersion:2.0'
            $parsed.Installers[0].ArpDisplayVersion | Should -Be '2.0'
            $parsed.Installers[0].PackageDependencies[0].MinimumVersion | Should -Be '8.0'

            $rawMap = ConvertFrom-SimpleYaml -Yaml $yaml -ForceBuiltIn:$forceBuiltIn
            $rawMap['Description'] | Should -Be 'PackageVersion: 2.0, stable'
        }

        $multilineFlowYaml = @"
{ PackageIdentifier: Contoso.MultilineFlow,
  PackageVersion: 2.0,
  InstallerType: exe,
  Dependencies: {
    PackageDependencies: [
      { PackageIdentifier: Microsoft.DotNet.Runtime.8,
        MinimumVersion: 8.0 }
    ]
  },
  Installers: [
    { Architecture: x64,
      InstallerUrl: https://downloads.contoso.test/flow-2.0.exe,
      InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb,
      AppsAndFeaturesEntries: [
        { DisplayName: Contoso MultilineFlow,
          DisplayVersion: 2.0 }
      ] }
  ] }
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $parsedFlow = ConvertFrom-WingetManifest -InstallerYaml $multilineFlowYaml -ForceBuiltInYamlParser:$forceBuiltIn
            $parsedFlow.PackageVersion | Should -Be '2.0'
            $parsedFlow.Installers[0].ArpDisplayVersion | Should -Be '2.0'
            $parsedFlow.Installers[0].PackageDependencies[0].MinimumVersion | Should -Be '8.0'
        }
    }

    It "Should not treat apostrophes, quotes, or braces in plain YAML text as quote or flow openers" {
        $plainTextYaml = @"
PackageIdentifier: Contoso.BobsTools
PackageName: Bob's Tools {x64}
PackageVersion: 2.0
Publisher: Contoso '98 "Pro" {x64} # trailing comment
Description: Uses {unmatched brace in plain text
  {continued brace and '98 on wrapped line
Notes: "multiline quoted
  PackageVersion: 2.0
  end of note"
SingleNotes: 'Bob''s multiline
  PackageVersion: 2.0
  end of single note'
InstallerType: exe
Installers:
- Architecture: x64
  Scope: machine
  InstallerUrl: https://downloads.contoso.test/bobs-2.0.exe
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  AppsAndFeaturesEntries:
  - { DisplayName: Bob's Tools '98, DisplayVersion: 2.0 }
  - { DisplayName: Bob's Helper, DisplayVersion: 3.0 }
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $parsed = ConvertFrom-WingetManifest -InstallerYaml $plainTextYaml -ForceBuiltInYamlParser:$forceBuiltIn
            $parsed.PackageName | Should -Be "Bob's Tools {x64}"
            $parsed.PackageVersion | Should -Be '2.0'
            $parsed.Publisher | Should -Be 'Contoso ''98 "Pro" {x64}'
            $parsed.Installers[0].ArpDisplayName | Should -Be "Bob's Tools '98"
            $parsed.Installers[0].ArpDisplayVersion | Should -Be '2.0'

            $rawMap = ConvertFrom-SimpleYaml -Yaml $plainTextYaml -ForceBuiltIn:$forceBuiltIn
            $rawMap['PackageVersion'] | Should -Be '2.0'
            $rawMap['PackageVersion'] | Should -BeOfType [string]
            $rawMap['Description'] | Should -Be "Uses {unmatched brace in plain text {continued brace and '98 on wrapped line"
            $rawMap['Notes'] | Should -Be 'multiline quoted PackageVersion: 2.0 end of note'
            $rawMap['SingleNotes'] | Should -Be "Bob's multiline PackageVersion: 2.0 end of single note"
            $rawMap['Installers'][0]['AppsAndFeaturesEntries'][1]['DisplayVersion'] | Should -Be '3.0'
            $rawMap['Installers'][0]['AppsAndFeaturesEntries'][1]['DisplayVersion'] | Should -BeOfType [string]
        }

        $protected = Protect-YamlVersionScalars -Yaml $plainTextYaml
        $protected | Should -Match '(?m)^PackageVersion: "2\.0"$'
        $protected | Should -Match '(?m)^\s+- \{ DisplayName: Bob''s Tools ''98, DisplayVersion: "2\.0" \}$'
        $protected | Should -Match '(?m)^\s+- \{ DisplayName: Bob''s Helper, DisplayVersion: "3\.0" \}$'
        $protected | Should -Match '(?m)^  PackageVersion: 2\.0$'

        $seqPlainYaml = @"
Tags:
- Bob's Tool {x64}
  wrapped '98 {unmatched
- { DisplayName: Bob's Other Tool, DisplayVersion: 3.0 }
PackageVersion: 4.0
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $seqMap = ConvertFrom-SimpleYaml -Yaml $seqPlainYaml -ForceBuiltIn:$forceBuiltIn
            $seqMap['PackageVersion'] | Should -Be '4.0'
            $seqMap['PackageVersion'] | Should -BeOfType [string]
            $seqMap['Tags'][0] | Should -Be "Bob's Tool {x64} wrapped '98 {unmatched"
            $seqMap['Tags'][1]['DisplayVersion'] | Should -Be '3.0'
            $seqMap['Tags'][1]['DisplayVersion'] | Should -BeOfType [string]
        }

        $nestedSeqYaml = @"
Matrix:
- - Bob's Tool {x64}
  - DisplayVersion: 2.0
PackageVersion: 4.0
"@
        $protectedNested = Protect-YamlVersionScalars -Yaml $nestedSeqYaml
        $protectedNested | Should -Match '(?m)^  - DisplayVersion: "2\.0"$'
        $protectedNested | Should -Match '(?m)^PackageVersion: "4\.0"$'

        $nextLinePlainYaml = @"
Description:
  First line
  '98 and {unmatched on next-line plain scalar
PackageVersion: 5.0
Tags: [
  "a", "b # keep"
]
Installers:
- { DisplayName: Bob's Tools,
    Publisher: Contoso, Note: "c # keep", DisplayVersion: 6.0 }
"@

        foreach ($forceBuiltIn in @($false, $true)) {
            $nextLineMap = ConvertFrom-SimpleYaml -Yaml $nextLinePlainYaml -ForceBuiltIn:$forceBuiltIn
            $nextLineMap['Description'] | Should -Be "First line '98 and {unmatched on next-line plain scalar"
            $nextLineMap['PackageVersion'] | Should -Be '5.0'
            $nextLineMap['PackageVersion'] | Should -BeOfType [string]
            $nextLineMap['Tags'] | Should -Be @('a', 'b # keep')
            $nextLineMap['Installers'][0]['Note'] | Should -Be 'c # keep'
            $nextLineMap['Installers'][0]['DisplayVersion'] | Should -Be '6.0'
            $nextLineMap['Installers'][0]['DisplayVersion'] | Should -BeOfType [string]
        }

        $multilineKeyYaml = @"
"Multi
  Key": Bob's
  {unmatched
PackageVersion: 7.0
"@
        $protectedMultilineKey = Protect-YamlVersionScalars -Yaml $multilineKeyYaml
        $protectedMultilineKey | Should -Match '(?m)^PackageVersion: "7\.0"$'
    }
}
