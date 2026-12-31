function Protect-YamlFlowVersionScalars {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Line,
        [Parameter(Mandatory = $true)][string[]]$VersionKeys,
        [Parameter(Mandatory = $true)]$FlowState
    )

    if ([string]::IsNullOrEmpty($Line)) {
        return $Line
    }

    if ($FlowState.BraceDepth -eq 0 -and -not $FlowState.InSingle -and -not $FlowState.InDouble -and -not $Line.Contains('{')) {
        return $Line
    }

    $sb = [System.Text.StringBuilder]::new($Line.Length + 16)
    $keyGroup = ($VersionKeys -join '|')
    $i = 0

    while ($i -lt $Line.Length) {
        $ch = $Line[$i]

        if ($FlowState.InDouble) {
            [void]$sb.Append($ch)
            if ($FlowState.Escaped) { $FlowState.Escaped = $false }
            elseif ($ch -eq '\') { $FlowState.Escaped = $true }
            elseif ($ch -eq '"') { $FlowState.InDouble = $false }
            $i++
            continue
        }

        if ($FlowState.InSingle) {
            [void]$sb.Append($ch)
            if ($ch -eq "'") {
                if ($i + 1 -lt $Line.Length -and $Line[$i + 1] -eq "'") {
                    [void]$sb.Append($Line[$i + 1])
                    $i += 2
                    continue
                }
                $FlowState.InSingle = $false
            }
            $i++
            continue
        }

        if ($ch -eq '#') {
            if ($i -eq 0 -or [char]::IsWhiteSpace($Line[$i - 1])) {
                [void]$sb.Append($Line.Substring($i))
                break
            }
        }

        if ($ch -eq '{') {
            $FlowState.BraceDepth++
            $FlowState.ExpectFlowKey = $true
            [void]$sb.Append($ch)
            $i++
            continue
        }

        if ($ch -eq '}') {
            if ($FlowState.BraceDepth -gt 0) { $FlowState.BraceDepth-- }
            $FlowState.ExpectFlowKey = $false
            [void]$sb.Append($ch)
            $i++
            continue
        }

        if ($ch -eq ',' -and $FlowState.BraceDepth -gt 0) {
            $FlowState.ExpectFlowKey = $true
            [void]$sb.Append($ch)
            $i++
            continue
        }

        if ($FlowState.ExpectFlowKey -and $FlowState.BraceDepth -gt 0) {
            if ([char]::IsWhiteSpace($ch)) {
                [void]$sb.Append($ch)
                $i++
                continue
            }

            $rest = $Line.Substring($i)
            $flowMatch = [regex]::Match(
                $rest,
                "^(?i)((?:`"(?:$keyGroup)`"|'(?:$keyGroup)'|(?:$keyGroup))\s*:\s+)([0-9][0-9A-Za-z._+-]*)(?=\s*(?:,|\}|#|$))"
            )
            if ($flowMatch.Success) {
                [void]$sb.Append($flowMatch.Groups[1].Value)
                [void]$sb.Append('"')
                [void]$sb.Append($flowMatch.Groups[2].Value)
                [void]$sb.Append('"')
                $i += $flowMatch.Length
                $FlowState.ExpectFlowKey = $false
                continue
            }

            $FlowState.ExpectFlowKey = $false
        }

        if ($ch -eq '"') {
            $FlowState.InDouble = $true
            [void]$sb.Append($ch)
            $i++
            continue
        }

        if ($ch -eq "'") {
            $FlowState.InSingle = $true
            [void]$sb.Append($ch)
            $i++
            continue
        }

        [void]$sb.Append($ch)
        $i++
    }

    return $sb.ToString()
}

function Protect-YamlVersionScalars {
    param([Parameter(Mandatory = $true)][string]$Yaml)

    $versionKeys = @('PackageVersion', 'DisplayVersion', 'MinimumVersion', 'MinimumOSVersion', 'ManifestVersion')
    $keyGroup = ($versionKeys -join '|')
    $blockPattern = "^(?i)(\s*(?:-\s+)*(?:`"(?:$keyGroup)`"|'(?:$keyGroup)'|(?:$keyGroup))\s*:\s+)([0-9][0-9A-Za-z._+-]*)(\s*(?:#.*)?)$"

    $lines = @($Yaml -split '\r?\n')
    $out = [System.Collections.Generic.List[string]]::new($lines.Count)
    $inBlockScalar = $false
    $blockParentIndent = -1
    $flowState = [pscustomobject]@{
        BraceDepth    = 0
        ExpectFlowKey = $false
        InSingle      = $false
        InDouble      = $false
        Escaped       = $false
    }

    foreach ($line in $lines) {
        if ($inBlockScalar) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                $out.Add($line)
                continue
            }
            $indent = 0
            while ($indent -lt $line.Length -and $line[$indent] -eq ' ') { $indent++ }
            if ($indent -gt $blockParentIndent) {
                $out.Add($line)
                continue
            }
            $inBlockScalar = $false
            $blockParentIndent = -1
        }

        if ($flowState.BraceDepth -gt 0 -or $flowState.InSingle -or $flowState.InDouble) {
            $out.Add((Protect-YamlFlowVersionScalars -Line $line -VersionKeys $versionKeys -FlowState $flowState))
            continue
        }

        $trimmed = $line.TrimStart()
        if ($trimmed.StartsWith('#')) {
            $out.Add($line)
            continue
        }

        $lineIndent = $line.Length - $trimmed.Length
        $withoutComment = (Remove-YamlInlineComment -Text $trimmed).TrimEnd()
        if ($withoutComment -match ':\s+[|>](?:[1-9][+-]?|[+-]?[1-9]?)$') {
            $inBlockScalar = $true
            $blockParentIndent = $lineIndent
            $out.Add($line)
            continue
        }

        $blockMatch = [regex]::Match($line, $blockPattern)
        if ($blockMatch.Success) {
            $out.Add($blockMatch.Groups[1].Value + '"' + $blockMatch.Groups[2].Value + '"' + $blockMatch.Groups[3].Value)
            continue
        }

        $out.Add((Protect-YamlFlowVersionScalars -Line $line -VersionKeys $versionKeys -FlowState $flowState))
    }

    return ($out -join "`n")
}

function ConvertFrom-SimpleYaml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Yaml,

        [switch]$ForceBuiltIn
    )

    if ([string]::IsNullOrWhiteSpace($Yaml)) {
        return $null
    }

    $cleanYaml = $Yaml.TrimStart([char]0xFEFF)

    if (-not $ForceBuiltIn) {
        $yamlCmd = Get-Command -Name 'ConvertFrom-Yaml' -ErrorAction SilentlyContinue
        if (-not $yamlCmd) {
            try {
                Import-Module -Name 'powershell-yaml' -ErrorAction Stop | Out-Null
                $yamlCmd = Get-Command -Name 'ConvertFrom-Yaml' -ErrorAction SilentlyContinue
            }
            catch {
                $yamlCmd = $null
            }
        }

        if ($yamlCmd) {
            $protectedYaml = Protect-YamlVersionScalars -Yaml $cleanYaml
            return ConvertFrom-Yaml -Yaml $protectedYaml -Ordered
        }
    }

    return ConvertFrom-SimpleYamlFallback -Yaml $cleanYaml
}

function ConvertFrom-SimpleYamlFallback {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Yaml
    )

    $rawLines = @($Yaml -split '\r?\n')
    $entries = [System.Collections.Generic.List[object]]::new()

    for ($idx = 0; $idx -lt $rawLines.Count; $idx++) {
        $line = $rawLines[$idx]
        $trimmed = $line.Trim()
        if ([string]::IsNullOrEmpty($trimmed)) { continue }
        if ($trimmed.StartsWith('#')) { continue }
        if ($trimmed -eq '---' -or $trimmed -eq '...') { continue }

        $indent = 0
        while ($indent -lt $line.Length -and $line[$indent] -eq ' ') {
            $indent++
        }

        $entries.Add([pscustomobject]@{
            Indent  = $indent
            Raw     = $line
            Content = $line.Substring($indent)
            LineNo  = $idx
        })
    }

    if ($entries.Count -eq 0) {
        return $null
    }

    $state = [pscustomobject]@{
        Entries  = $entries
        RawLines = $rawLines
        Pos      = 0
    }

    $result = Read-SimpleYamlNode -State $state -MinIndent 0
    if ($state.Pos -lt $state.Entries.Count) {
        $unparsed = $state.Entries[$state.Pos]
        throw "Built-in YAML parser could not parse line $($unparsed.LineNo + 1): '$($unparsed.Content)'."
    }

    return $result
}

function Remove-YamlInlineComment {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return ''
    }

    $inSingle = $false
    $inDouble = $false
    $escaped = $false

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inDouble) {
            if ($escaped) {
                $escaped = $false
                continue
            }
            if ($ch -eq '\') {
                $escaped = $true
                continue
            }
            if ($ch -eq '"') {
                $inDouble = $false
            }
            continue
        }

        if ($inSingle) {
            if ($ch -eq "'") {
                if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq "'") {
                    $i++
                    continue
                }
                $inSingle = $false
            }
            continue
        }

        if ($ch -eq "'") {
            $inSingle = $true
            continue
        }
        if ($ch -eq '"') {
            $inDouble = $true
            continue
        }
        if ($ch -eq '#' -and ($i -eq 0 -or [char]::IsWhiteSpace($Text[$i - 1]))) {
            return $Text.Substring(0, $i).TrimEnd()
        }
    }

    return $Text.TrimEnd()
}

function Split-YamlKeyValue {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return [pscustomobject]@{
            IsKeyValue = $false
            Key        = $null
            RawValue   = $null
        }
    }

    $trimmedStart = $Text.TrimStart()
    if ($trimmedStart.StartsWith('{') -or $trimmedStart.StartsWith('[')) {
        return [pscustomobject]@{
            IsKeyValue = $false
            Key        = $null
            RawValue   = $null
        }
    }

    $inSingle = $false
    $inDouble = $false
    $escaped = $false
    $depth = 0

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inDouble) {
            if ($escaped) { $escaped = $false; continue }
            if ($ch -eq '\') { $escaped = $true; continue }
            if ($ch -eq '"') { $inDouble = $false }
            continue
        }
        if ($inSingle) {
            if ($ch -eq "'") {
                if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq "'") { $i++; continue }
                $inSingle = $false
            }
            continue
        }
        if ($ch -eq "'") { $inSingle = $true; continue }
        if ($ch -eq '"') { $inDouble = $true; continue }
        if ($ch -in @('[', '{')) { $depth++; continue }
        if ($ch -in @(']', '}')) { if ($depth -gt 0) { $depth-- }; continue }

        if ($ch -eq ':' -and $depth -eq 0) {
            $isBoundary = ($i + 1 -eq $Text.Length) -or [char]::IsWhiteSpace($Text[$i + 1])
            if ($isBoundary) {
                $rawKey = $Text.Substring(0, $i).Trim()
                $rawVal = if ($i + 1 -lt $Text.Length) { $Text.Substring($i + 1).Trim() } else { '' }
                return [pscustomobject]@{
                    IsKeyValue = $true
                    Key        = [string](ConvertFrom-YamlScalar -Text $rawKey)
                    RawValue   = $rawVal
                }
            }
        }
    }

    return [pscustomobject]@{
        IsKeyValue = $false
        Key        = $null
        RawValue   = $null
    }
}

function Split-YamlFlowElements {
    param([Parameter(Mandatory = $true)][string]$Inner)

    $items = [System.Collections.Generic.List[string]]::new()
    $current = [System.Text.StringBuilder]::new()
    $inSingle = $false
    $inDouble = $false
    $escaped = $false
    $depth = 0

    for ($i = 0; $i -lt $Inner.Length; $i++) {
        $ch = $Inner[$i]
        if ($inDouble) {
            [void]$current.Append($ch)
            if ($escaped) { $escaped = $false; continue }
            if ($ch -eq '\') { $escaped = $true; continue }
            if ($ch -eq '"') { $inDouble = $false }
            continue
        }
        if ($inSingle) {
            [void]$current.Append($ch)
            if ($ch -eq "'") {
                if ($i + 1 -lt $Inner.Length -and $Inner[$i + 1] -eq "'") {
                    [void]$current.Append($Inner[$i + 1])
                    $i++
                    continue
                }
                $inSingle = $false
            }
            continue
        }
        if ($ch -eq "'") { $inSingle = $true; [void]$current.Append($ch); continue }
        if ($ch -eq '"') { $inDouble = $true; [void]$current.Append($ch); continue }
        if ($ch -in @('[', '{')) { $depth++; [void]$current.Append($ch); continue }
        if ($ch -in @(']', '}')) { $depth--; [void]$current.Append($ch); continue }

        if ($ch -eq ',' -and $depth -eq 0) {
            $items.Add($current.ToString().Trim())
            $null = $current.Clear()
            continue
        }

        [void]$current.Append($ch)
    }

    $tail = $current.ToString().Trim()
    if ($tail.Length -gt 0) {
        $items.Add($tail)
    }

    return @($items)
}

function ConvertFrom-YamlScalar {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    $cleaned = (Remove-YamlInlineComment -Text $Text).Trim()
    if ([string]::IsNullOrEmpty($cleaned)) {
        return ''
    }

    if ($cleaned.Length -ge 2 -and $cleaned.StartsWith("'") -and $cleaned.EndsWith("'")) {
        return $cleaned.Substring(1, $cleaned.Length - 2).Replace("''", "'")
    }

    if ($cleaned.Length -ge 2 -and $cleaned.StartsWith('"') -and $cleaned.EndsWith('"')) {
        $inner = $cleaned.Substring(1, $cleaned.Length - 2)
        $sb = [System.Text.StringBuilder]::new()
        for ($i = 0; $i -lt $inner.Length; $i++) {
            $ch = $inner[$i]
            if ($ch -eq '\' -and $i + 1 -lt $inner.Length) {
                $next = $inner[$i + 1]
                switch ($next) {
                    'n' { [void]$sb.Append("`n") }
                    'r' { [void]$sb.Append("`r") }
                    't' { [void]$sb.Append("`t") }
                    '"' { [void]$sb.Append('"') }
                    '\' { [void]$sb.Append('\') }
                    default { [void]$sb.Append($next) }
                }
                $i++
            }
            else {
                [void]$sb.Append($ch)
            }
        }
        return $sb.ToString()
    }

    if ($cleaned.StartsWith('[') -and $cleaned.EndsWith(']')) {
        $inner = $cleaned.Substring(1, $cleaned.Length - 2).Trim()
        if ([string]::IsNullOrEmpty($inner)) { return , @() }
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($part in (Split-YamlFlowElements -Inner $inner)) {
            $list.Add((ConvertFrom-YamlScalar -Text $part))
        }
        return , @($list)
    }

    if ($cleaned.StartsWith('{') -and $cleaned.EndsWith('}')) {
        $inner = $cleaned.Substring(1, $cleaned.Length - 2).Trim()
        $map = [ordered]@{}
        if ([string]::IsNullOrEmpty($inner)) { return $map }
        foreach ($part in (Split-YamlFlowElements -Inner $inner)) {
            $kv = Split-YamlKeyValue -Text $part
            if ($kv.IsKeyValue) {
                $map[$kv.Key] = ConvertFrom-YamlScalar -Text $kv.RawValue
            }
        }
        return $map
    }

    if ($cleaned -ceq 'null' -or $cleaned -ceq 'Null' -or $cleaned -ceq 'NULL' -or $cleaned -eq '~') {
        return $null
    }

    if ($cleaned -ceq 'true' -or $cleaned -ceq 'True' -or $cleaned -ceq 'TRUE') {
        return $true
    }

    if ($cleaned -ceq 'false' -or $cleaned -ceq 'False' -or $cleaned -ceq 'FALSE') {
        return $false
    }

    if ($cleaned -match '^-?(?:0|[1-9][0-9]*)$') {
        $intVal = [long]0
        if ([long]::TryParse($cleaned, [ref]$intVal)) {
            if ($intVal -ge [int]::MinValue -and $intVal -le [int]::MaxValue) {
                return [int]$intVal
            }
            return $intVal
        }
    }

    return $cleaned
}

function Read-YamlBlockScalar {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][int]$ParentIndent,
        [Parameter(Mandatory = $true)][string]$Indicator
    )

    $folded = $Indicator.StartsWith('>')
    $chomp = if ($Indicator.Contains('-')) { 'strip' } elseif ($Indicator.Contains('+')) { 'keep' } else { 'clip' }

    $explicitIndent = $null
    $indentMatch = [regex]::Match($Indicator, '([1-9])')
    if ($indentMatch.Success) {
        $explicitIndent = $ParentIndent + [int]$indentMatch.Groups[1].Value
    }

    $startEntry = $State.Entries[$State.Pos - 1]
    $blockIndent = $explicitIndent
    $collected = [System.Collections.Generic.List[string]]::new()
    $lineIdx = $startEntry.LineNo + 1
    $lastConsumedLineNo = $startEntry.LineNo

    while ($lineIdx -lt $State.RawLines.Count) {
        $rawLine = $State.RawLines[$lineIdx]
        if ([string]::IsNullOrWhiteSpace($rawLine)) {
            $collected.Add('')
            $lastConsumedLineNo = $lineIdx
            $lineIdx++
            continue
        }

        $lineIndent = 0
        while ($lineIndent -lt $rawLine.Length -and $rawLine[$lineIndent] -eq ' ') {
            $lineIndent++
        }

        if ($lineIndent -le $ParentIndent) {
            break
        }

        if ($null -eq $blockIndent) {
            $blockIndent = $lineIndent
        }

        $sliceStart = [Math]::Min($blockIndent, $rawLine.Length)
        $collected.Add($rawLine.Substring($sliceStart))
        $lastConsumedLineNo = $lineIdx
        $lineIdx++
    }

    while ($State.Pos -lt $State.Entries.Count -and $State.Entries[$State.Pos].LineNo -le $lastConsumedLineNo) {
        $State.Pos++
    }

    while ($collected.Count -gt 0 -and $collected[$collected.Count - 1] -eq '' -and $chomp -ne 'keep') {
        $collected.RemoveAt($collected.Count - 1)
    }

    $text = if ($folded) {
        ($collected -join ' ').Trim()
    }
    else {
        $collected -join "`n"
    }

    if ($chomp -eq 'strip') {
        return $text.TrimEnd("`r", "`n")
    }
    if ($chomp -eq 'clip' -and $text.Length -gt 0) {
        return $text.TrimEnd("`r", "`n") + "`n"
    }
    return $text
}

function Get-YamlFlowNetDepth {
    param([Parameter(Mandatory = $true)][string]$Text)

    $inSingle = $false
    $inDouble = $false
    $escaped = $false
    $depth = 0

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inDouble) {
            if ($escaped) { $escaped = $false; continue }
            if ($ch -eq '\') { $escaped = $true; continue }
            if ($ch -eq '"') { $inDouble = $false }
            continue
        }
        if ($inSingle) {
            if ($ch -eq "'") {
                if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq "'") { $i++; continue }
                $inSingle = $false
            }
            continue
        }
        if ($ch -eq "'") { $inSingle = $true; continue }
        if ($ch -eq '"') { $inDouble = $true; continue }
        if ($ch -in @('[', '{')) { $depth++; continue }
        if ($ch -in @(']', '}')) { $depth--; continue }
    }

    return $depth
}

function Read-YamlContinuedScalar {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][int]$ParentIndent,
        [Parameter(Mandatory = $true)][string]$InitialText
    )

    $combined = (Remove-YamlInlineComment -Text $InitialText).Trim()
    $isFlow = $combined.StartsWith('{') -or $combined.StartsWith('[')

    if ($isFlow) {
        $depth = Get-YamlFlowNetDepth -Text $combined
        while ($depth -gt 0 -and $State.Pos -lt $State.Entries.Count) {
            $next = $State.Entries[$State.Pos]
            $part = (Remove-YamlInlineComment -Text $next.Content).Trim()
            $combined = "$combined $part"
            $State.Pos++
            $depth = Get-YamlFlowNetDepth -Text $combined
        }
        return ConvertFrom-YamlScalar -Text $combined
    }

    $isQuoted = $combined.StartsWith('"') -or $combined.StartsWith("'")
    if ($isQuoted) {
        $quoteChar = $combined[0]
        $closed = ($combined.Length -ge 2) -and $combined.EndsWith($quoteChar)
        while (-not $closed -and $State.Pos -lt $State.Entries.Count -and $State.Entries[$State.Pos].Indent -gt $ParentIndent) {
            $next = $State.Entries[$State.Pos]
            $combined = "$combined $($next.Content.Trim())"
            $State.Pos++
            $closed = $combined.TrimEnd().EndsWith($quoteChar)
        }
        return ConvertFrom-YamlScalar -Text $combined
    }

    # Plain scalar: fold continuation lines indented deeper than the parent key,
    # but never swallow mapping key-value lines (': ' is invalid in YAML plain scalars).
    while ($State.Pos -lt $State.Entries.Count) {
        $next = $State.Entries[$State.Pos]
        if ($next.Indent -le $ParentIndent) {
            break
        }
        if ((Split-YamlKeyValue -Text $next.Content).IsKeyValue) {
            break
        }
        $part = (Remove-YamlInlineComment -Text $next.Content).Trim()
        if (-not [string]::IsNullOrEmpty($part)) {
            $combined = "$combined $part"
        }
        $State.Pos++
    }

    return ConvertFrom-YamlScalar -Text $combined
}

function Test-YamlSequenceLine {
    param([Parameter(Mandatory = $true)][string]$Content)
    return ($Content -eq '-') -or $Content.StartsWith('- ')
}

function Read-SimpleYamlNode {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][int]$MinIndent
    )

    if ($State.Pos -ge $State.Entries.Count) {
        return $null
    }

    $first = $State.Entries[$State.Pos]
    if ($first.Indent -lt $MinIndent) {
        return $null
    }

    if (Test-YamlSequenceLine -Content $first.Content) {
        $seq = Read-SimpleYamlSequence -State $State -SeqIndent $first.Indent
        return , @($seq)
    }

    $kvCheck = Split-YamlKeyValue -Text $first.Content
    if ($kvCheck.IsKeyValue) {
        return Read-SimpleYamlMapping -State $State -MapIndent $first.Indent
    }

    $State.Pos++
    return Read-YamlContinuedScalar -State $State -ParentIndent ($MinIndent - 1) -InitialText $first.Content
}

function Read-SimpleYamlSequence {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][int]$SeqIndent
    )

    $items = [System.Collections.Generic.List[object]]::new()

    while ($State.Pos -lt $State.Entries.Count) {
        $entry = $State.Entries[$State.Pos]
        if ($entry.Indent -ne $SeqIndent -or -not (Test-YamlSequenceLine -Content $entry.Content)) {
            break
        }

        $State.Pos++
        $afterDash = if ($entry.Content.Length -gt 1) { $entry.Content.Substring(1).TrimStart() } else { '' }
        $afterDashClean = (Remove-YamlInlineComment -Text $afterDash).Trim()

        if ([string]::IsNullOrEmpty($afterDashClean)) {
            if ($State.Pos -lt $State.Entries.Count -and $State.Entries[$State.Pos].Indent -gt $SeqIndent) {
                $items.Add((Read-SimpleYamlNode -State $State -MinIndent ($SeqIndent + 1)))
            }
            else {
                $items.Add($null)
            }
            continue
        }

        $kv = Split-YamlKeyValue -Text $afterDash
        if ($kv.IsKeyValue) {
            $itemMap = [ordered]@{}
            $leadingSpacesAfterDash = 0
            while ((1 + $leadingSpacesAfterDash) -lt $entry.Content.Length -and $entry.Content[1 + $leadingSpacesAfterDash] -eq ' ') {
                $leadingSpacesAfterDash++
            }
            $itemIndent = $SeqIndent + 1 + $leadingSpacesAfterDash
            $rawValClean = (Remove-YamlInlineComment -Text $kv.RawValue).Trim()

            if ($rawValClean -match '^[|>](?:[1-9][+-]?|[+-]?[1-9]?)$') {
                $itemMap[$kv.Key] = Read-YamlBlockScalar -State $State -ParentIndent $itemIndent -Indicator $rawValClean
            }
            elseif ([string]::IsNullOrEmpty($rawValClean)) {
                if ($State.Pos -lt $State.Entries.Count) {
                    $peek = $State.Entries[$State.Pos]
                    if ($peek.Indent -gt $itemIndent -or ($peek.Indent -eq $itemIndent -and (Test-YamlSequenceLine -Content $peek.Content))) {
                        $itemMap[$kv.Key] = Read-SimpleYamlNode -State $State -MinIndent $itemIndent
                    }
                    else {
                        $itemMap[$kv.Key] = $null
                    }
                }
                else {
                    $itemMap[$kv.Key] = $null
                }
            }
            else {
                $itemMap[$kv.Key] = Read-YamlContinuedScalar -State $State -ParentIndent $itemIndent -InitialText $kv.RawValue
            }

            if ($State.Pos -lt $State.Entries.Count -and $State.Entries[$State.Pos].Indent -eq $itemIndent) {
                $restMap = Read-SimpleYamlMapping -State $State -MapIndent $itemIndent
                if ($restMap -is [System.Collections.IDictionary]) {
                    foreach ($k in $restMap.Keys) {
                        $itemMap[$k] = $restMap[$k]
                    }
                }
            }

            $items.Add($itemMap)
            continue
        }

        $items.Add((Read-YamlContinuedScalar -State $State -ParentIndent $SeqIndent -InitialText $afterDash))
    }

    return , @($items)
}

function Read-SimpleYamlMapping {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][int]$MapIndent
    )

    $map = [ordered]@{}

    while ($State.Pos -lt $State.Entries.Count) {
        $entry = $State.Entries[$State.Pos]
        if ($entry.Indent -ne $MapIndent) {
            break
        }
        if (Test-YamlSequenceLine -Content $entry.Content) {
            break
        }

        $kv = Split-YamlKeyValue -Text $entry.Content
        if (-not $kv.IsKeyValue) {
            break
        }

        $State.Pos++
        $rawValClean = (Remove-YamlInlineComment -Text $kv.RawValue).Trim()

        if ($rawValClean -match '^[|>](?:[1-9][+-]?|[+-]?[1-9]?)$') {
            $map[$kv.Key] = Read-YamlBlockScalar -State $State -ParentIndent $MapIndent -Indicator $rawValClean
            continue
        }

        if ([string]::IsNullOrEmpty($rawValClean)) {
            if ($State.Pos -lt $State.Entries.Count) {
                $peek = $State.Entries[$State.Pos]
                if ($peek.Indent -gt $MapIndent -or ($peek.Indent -eq $MapIndent -and (Test-YamlSequenceLine -Content $peek.Content))) {
                    $map[$kv.Key] = Read-SimpleYamlNode -State $State -MinIndent $MapIndent
                }
                else {
                    $map[$kv.Key] = $null
                }
            }
            else {
                $map[$kv.Key] = $null
            }
            continue
        }

        $map[$kv.Key] = Read-YamlContinuedScalar -State $State -ParentIndent $MapIndent -InitialText $kv.RawValue
    }

    return $map
}
