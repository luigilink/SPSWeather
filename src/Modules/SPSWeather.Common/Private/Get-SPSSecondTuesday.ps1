function Get-SPSSecondTuesday {
    <#
        .SYNOPSIS
        Returns the second Tuesday of a month.

        .DESCRIPTION
        The support of a SharePoint Server Subscription Edition Public Update ends on the second Tuesday of the month of its release, one
        year later (Microsoft servicing policy). The date is computed here, never typed in the baseline file.

        .PARAMETER Year
        The year.

        .PARAMETER Month
        The month, from 1 to 12.

        .EXAMPLE
        Get-SPSSecondTuesday -Year 2026 -Month 12
    #>
    [CmdletBinding()]
    [OutputType([System.DateTime])]
    param
    (
        [Parameter(Mandatory = $true)]
        [ValidateRange(1, 9998)]
        [System.Int32]
        $Year,

        [Parameter(Mandatory = $true)]
        [ValidateRange(1, 12)]
        [System.Int32]
        $Month
    )

    $day = New-Object -TypeName System.DateTime -ArgumentList $Year, $Month, 1
    while ($day.DayOfWeek -ne [System.DayOfWeek]::Tuesday) { $day = $day.AddDays(1) }
    return $day.AddDays(7)
}
