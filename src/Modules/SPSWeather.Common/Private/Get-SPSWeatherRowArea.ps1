function Get-SPSWeatherRowArea {
    <#
        .SYNOPSIS
        Gives the area of a row of the report: the card of the dashboard, the group of the emails and of the cockpit that it belongs to.

        .DESCRIPTION
        The area of a section, except for the sections whose rows are about different things: a limit goes to the area of the object it
        judges, the pool of a web application (and of Central Administration) goes to Web applications while the other pools stay in IIS, and
        a check of the version baseline about the end of support or a CVE goes to Security. Returns $null for a section that has no area.

        .PARAMETER Section
        The name of the section.

        .PARAMETER Row
        The row of the section.

        .EXAMPLE
        Get-SPSWeatherRowArea -Section 'SPSLimitStatus' -Row $row
    #>
    [CmdletBinding()]
    [OutputType([System.String])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Section,

        [Parameter()]
        [AllowNull()]
        $Row
    )

    if (-not $script:SPSWeatherSectionArea.Contains($Section)) { return $null }
    $names = if ($null -ne $Row) { $Row.PSObject.Properties.Name } else { @() }

    if ($Section -eq 'SPSLimitStatus') {
        if ($names -contains 'Limit' -and $script:SPSWeatherLimitArea.ContainsKey("$($Row.Limit)")) { return $script:SPSWeatherLimitArea["$($Row.Limit)"] }
        return $script:SPSWeatherSectionArea[$Section]
    }
    if ($Section -eq 'IISApplicationPoolStatus') {
        if ($names -contains 'Kind' -and "$($Row.Kind)" -in @('WebApplication', 'CentralAdministration')) { return 'WebApplications' }
        return $script:SPSWeatherSectionArea[$Section]
    }
    if ($Section -like 'Version*Status') {
        if ($names -contains 'Check' -and $script:SPSWeatherSecurityChecks -contains "$($Row.Check)") { return 'Security' }
        return $script:SPSWeatherSectionArea[$Section]
    }
    return $script:SPSWeatherSectionArea[$Section]
}
