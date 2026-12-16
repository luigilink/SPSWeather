function Get-SPSWeatherAreaModel {
    <#
        .SYNOPSIS
        Counts and groups a report once, for every rendering: the dashboard, the emails and the cockpit.

        .DESCRIPTION
        The single definition of what the report says. Each row has a severity (Get-SPSWeatherRowSeverity); only a row that is a check (it has
        IsInfo or severity) counts toward OK.

        The percentage and the weather count one unit for each kind of check, that is each section, with its worst status: a section whose
        33 rows fail is one failure, as a section whose one row fails. A section that has no check (only information) is not a unit. Ok, Warn
        and Fail are those units. RowOk, RowWarn and RowFail are the rows, and Items is each row that is a warning or a failure: what needs
        attention stays listed by row.

        Areas are the nine areas of the report in order, each with the groups of its sections: the rows of a section that belong to the area
        (a section can be split between areas, see Get-SPSWeatherRowArea). A group has Count, Ok, Warn, Fail, Info and Verified (the rows
        that say what was verified, with the sentence that they carry). An area that has no row is left out. Sections that have no area
        are counted in the units and are not listed in an area.

        .PARAMETER Report
        The report object (sections as properties, rows as the values).

        .EXAMPLE
        $model = Get-SPSWeatherAreaModel -Report $snapshot
        $model.Fail
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Report
    )

    $rank = @{ ok = 0; warn = 1; fail = 2 }
    $unitOk = 0; $unitWarn = 0; $unitFail = 0
    $rowOk = 0; $rowWarn = 0; $rowFail = 0
    $items = New-Object -TypeName System.Collections.ArrayList
    $groups = [ordered]@{}

    if ($null -ne $Report) {
        foreach ($prop in $Report.PSObject.Properties) {
            $section = $prop.Name
            $worst = $null
            foreach ($row in @($prop.Value | Where-Object { $null -ne $_ })) {
                $severity = Get-SPSWeatherRowSeverity -Row $row
                $names = $row.PSObject.Properties.Name
                $isCheck = (($names -contains 'IsInfo') -or ($names -contains 'severity'))
                $area = Get-SPSWeatherRowArea -Section $section -Row $row
                $key = "$area|$section"
                if ($null -ne $area -and -not $groups.Contains($key)) {
                    $groups[$key] = [PSCustomObject]@{ Area = $area; Section = $section; Count = 0; Ok = 0; Warn = 0; Fail = 0; Info = 0; Verified = (New-Object -TypeName System.Collections.ArrayList); Rows = (New-Object -TypeName System.Collections.ArrayList) }
                }
                $group = if ($null -ne $area) { $groups[$key] } else { $null }
                if ($null -ne $group) { $group.Count++; [void]$group.Rows.Add($row) }

                if ($severity -eq 'ok') {
                    if ($isCheck) {
                        $rowOk++
                        if ($null -eq $worst) { $worst = 'ok' }
                        if ($null -ne $group) {
                            $group.Ok++
                            $kind = if ($names -contains 'Check') { "$($row.Check)" } elseif ($names -contains 'Status') { "$($row.Status)" } else { '' }
                            if ($kind -eq 'Verified') { [void]$group.Verified.Add($row) }
                        }
                    }
                    elseif ($null -ne $group) { $group.Info++ }
                    continue
                }
                if ($severity -eq 'fail') { $rowFail++ } else { $rowWarn++ }
                if ($null -eq $worst -or $rank[$severity] -gt $rank[$worst]) { $worst = $severity }
                if ($null -ne $group) { if ($severity -eq 'fail') { $group.Fail++ } else { $group.Warn++ } }
                [void]$items.Add([PSCustomObject]@{ Section = $section; Row = $row; Severity = $severity; Area = $area })
            }
            switch ($worst) {
                'ok' { $unitOk++ }
                'warn' { $unitWarn++ }
                'fail' { $unitFail++ }
            }
        }
    }

    $areas = New-Object -TypeName System.Collections.ArrayList
    $sectionOrder = @($script:SPSWeatherSectionArea.Keys)
    foreach ($definition in $script:SPSWeatherAreaOrder) {
        $mine = @($groups.Values | Where-Object -FilterScript { $_.Area -eq $definition.Id } | Sort-Object -Property @{ Expression = { $sectionOrder.IndexOf($_.Section) } })
        if ($mine.Count -eq 0) { continue }
        $status = 'ok'
        foreach ($group in $mine) {
            if ($group.Fail -gt 0) { $status = 'fail' }
            elseif ($group.Warn -gt 0 -and $status -ne 'fail') { $status = 'warn' }
        }
        [void]$areas.Add([PSCustomObject]@{
                Id       = $definition.Id
                Icon     = $definition.Icon
                Status   = $status
                Groups   = $mine
                Ok       = (@($mine | Measure-Object -Property Ok -Sum).Sum)
                Warn     = (@($mine | Measure-Object -Property Warn -Sum).Sum)
                Fail     = (@($mine | Measure-Object -Property Fail -Sum).Sum)
            })
    }

    return [PSCustomObject]@{
        Ok      = $unitOk
        Warn    = $unitWarn
        Fail    = $unitFail
        RowOk   = $rowOk
        RowWarn = $rowWarn
        RowFail = $rowFail
        Items   = $items.ToArray()
        Areas   = $areas.ToArray()
    }
}
