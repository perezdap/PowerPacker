function Compare-WingetDottedVersion {
    param(
        [string]$A,
        [string]$B
    )

    $segmentsA = @($A -split '[._]')
    $segmentsB = @($B -split '[._]')
    $count = [Math]::Max($segmentsA.Count, $segmentsB.Count)
    $suffixTieBreak = 0

    for ($i = 0; $i -lt $count; $i++) {
        $segA = if ($i -lt $segmentsA.Count) { $segmentsA[$i] } else { '0' }
        $segB = if ($i -lt $segmentsB.Count) { $segmentsB[$i] } else { '0' }
        $leadA = [regex]::Match($segA, '^(\d+)(.*)$')
        $leadB = [regex]::Match($segB, '^(\d+)(.*)$')
        $numA = [long]0
        $numB = [long]0
        $hasNumA = $leadA.Success -and [long]::TryParse($leadA.Groups[1].Value, [ref]$numA)
        $hasNumB = $leadB.Success -and [long]::TryParse($leadB.Groups[1].Value, [ref]$numB)

        if ($hasNumA -and $hasNumB) {
            if ($numA -ne $numB) {
                return [Math]::Sign($numA - $numB)
            }

            if ($suffixTieBreak -eq 0) {
                $suffixA = $leadA.Groups[2].Value
                $suffixB = $leadB.Groups[2].Value
                if ($suffixA.Length -eq 0 -and $suffixB.Length -gt 0) {
                    $suffixTieBreak = -1
                }
                elseif ($suffixB.Length -eq 0 -and $suffixA.Length -gt 0) {
                    $suffixTieBreak = 1
                }
                else {
                    $suffixTieBreak = [Math]::Sign([string]::Compare($suffixA, $suffixB, [System.StringComparison]::OrdinalIgnoreCase))
                }
            }
        }
        elseif ($hasNumA) {
            return -1
        }
        elseif ($hasNumB) {
            return 1
        }
        else {
            $cmp = [string]::Compare($segA, $segB, [System.StringComparison]::OrdinalIgnoreCase)
            if ($cmp -ne 0) {
                return [Math]::Sign($cmp)
            }
        }
    }

    return $suffixTieBreak
}

function Compare-WingetVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$A,

        [Parameter(Mandatory = $true)]
        [string]$B
    )

    $normalizedA = $A -replace '^[A-Za-z](?=\d)', ''
    $normalizedB = $B -replace '^[A-Za-z](?=\d)', ''

    $aBaseFull = ($normalizedA -split '\+', 2)[0]
    $bBaseFull = ($normalizedB -split '\+', 2)[0]
    $aParts = $aBaseFull -split '-', 2
    $bParts = $bBaseFull -split '-', 2
    $aBase = $aParts[0]
    $aPre = if ($aParts.Count -gt 1) { $aParts[1] } else { '' }
    $bBase = $bParts[0]
    $bPre = if ($bParts.Count -gt 1) { $bParts[1] } else { '' }

    $cmp = Compare-WingetDottedVersion -A $aBase -B $bBase
    if ($cmp -ne 0) {
        return $cmp
    }

    $aHasPre = -not [string]::IsNullOrEmpty($aPre)
    $bHasPre = -not [string]::IsNullOrEmpty($bPre)
    if (-not $aHasPre -and $bHasPre) { return 1 }
    if ($aHasPre -and -not $bHasPre) { return -1 }
    if (-not $aHasPre -and -not $bHasPre) { return 0 }

    return Compare-WingetDottedVersion -A $aPre -B $bPre
}

function Compare-WingetVersionSpecificity {
    param(
        [string]$A,
        [string]$B
    )

    $aParts = @($A -split '[.+]').Count
    $bParts = @($B -split '[.+]').Count
    if ($aParts -ne $bParts) {
        return [Math]::Sign($aParts - $bParts)
    }
    if ($A.Length -ne $B.Length) {
        return [Math]::Sign($A.Length - $B.Length)
    }
    return [Math]::Sign([string]::CompareOrdinal($B, $A))
}

function Compare-WingetVersionSelection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$A,

        [Parameter(Mandatory = $true)]
        [string]$B
    )

    $order = Compare-WingetVersion -A $A -B $B
    if ($order -eq 0) {
        return Compare-WingetVersionSpecificity -A $A -B $B
    }
    return $order
}
