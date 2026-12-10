function Get-SPSVersionBaselineProgramMatch {
    <#
        .SYNOPSIS
        Finds, in the list of the programs of a server, the version that an application declared by the version baseline has.

        .DESCRIPTION
        Pure: it reads nothing. The collector gives the list of the programs of each server (Programs: Name and Version, from the two uninstall
        keys), and the match and the choice of the highest version are done here, where they are tested, so that the file of the baseline is never
        sent to a server and never makes SPSWeather read another place of it.

        The programs whose name matches the DisplayName pattern of the product (Detect) are the entries of the application; the highest of their
        versions is its version, as the Workflow Manager client is read. The answer is one of three states:
        Absent: the list was read and no program matches. Nothing is said about an application that is not installed.
        Installed: Version is the highest version of the entries that have one.
        Unreadable: the list of the programs could not be read, the pattern is not valid or takes too long to match, or no entry that matches has a
        version that is a version. That is never taken for an application that is fine: Reason says what happened.

        .PARAMETER Product
        A product of the Products list of the baseline (Key, Name, Detect with the DisplayName pattern).

        .PARAMETER Fact
        The fact of a server of Get-SPSVersionBaselineFact (ProgramsState, Programs).

        .EXAMPLE
        Get-SPSVersionBaselineProgramMatch -Product $product -Fact $serverFact
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Product,

        [Parameter()]
        [AllowNull()]
        $Fact
    )

    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object -or $null -eq $Object.PSObject) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Get-Answer { param([string]$State, [string]$Version = '', [string]$Reason = '') return [PSCustomObject]@{ State = $State; Version = $Version; Reason = $Reason } }

    if ("$(Get-Value -Object $Fact -Name 'ProgramsState')" -ne 'Read') {
        return (Get-Answer -State 'Unreadable' -Reason 'the list of the programs of this server could not be read')
    }
    $pattern = "$(Get-Value -Object (Get-Value -Object $Product -Name 'Detect') -Name 'DisplayName')"
    $regex = ConvertTo-SPSVersionBaselineRegex -Pattern $pattern
    if ($null -eq $regex) { return (Get-Answer -State 'Unreadable' -Reason 'the DisplayName pattern of the product is not valid') }

    $matched = New-Object -TypeName System.Collections.ArrayList
    try {
        foreach ($program in @(Get-Value -Object $Fact -Name 'Programs')) {
            if ($regex.IsMatch("$(Get-Value -Object $program -Name 'Name')")) { [void]$matched.Add($program) }
        }
    }
    catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {
        return (Get-Answer -State 'Unreadable' -Reason 'the DisplayName pattern of the product took more than a second to match')
    }
    if ($matched.Count -eq 0) { return (Get-Answer -State 'Absent') }

    # Compared on four components: 8.6.9 and 8.6.9.0 are the same version
    $best = $null
    $bestText = ''
    $withoutVersion = 0
    foreach ($program in $matched) {
        $text = "$(Get-Value -Object $program -Name 'Version')".Trim()
        $parsed = $null
        if (-not $text) { $withoutVersion++; continue }
        if (-not [System.Version]::TryParse($text, [ref]$parsed)) { continue }
        $comparable = New-Object -TypeName System.Version -ArgumentList $parsed.Major, $parsed.Minor, ([System.Math]::Max($parsed.Build, 0)), ([System.Math]::Max($parsed.Revision, 0))
        if ($null -eq $best -or $comparable -gt $best) { $best = $comparable; $bestText = $text }
    }
    if ($null -eq $best) {
        $why = if ($withoutVersion -eq $matched.Count) { 'no entry of the application has a version' } else { 'no entry of the application has a version that is a version' }
        return (Get-Answer -State 'Unreadable' -Reason $why)
    }
    return (Get-Answer -State 'Installed' -Version $bestText)
}
