function Get-SPSWeatherSnapshotSummary {
    <#
        .SYNOPSIS
        Counts the OK, warning and failure units of one JSON snapshot.

        .DESCRIPTION
        The one way of counting a snapshot, shared by the bars of the dashboard and the multi-farm page (Get-SPSWeatherAreaModel). A unit is a
        kind of check, that is a section, with its worst status: a section whose 33 rows fail is one failure. Only an actual check (a row with
        IsInfo or severity) counts toward OK. Returns Ok, Warn and Fail (the units), RowOk, RowWarn and RowFail (the rows) and Items, one
        { Section; Row; Severity; Area } for each warning or failure row.

        .PARAMETER Snapshot
        The snapshot object (sections as properties, rows as the values).

        .EXAMPLE
        Get-SPSWeatherSnapshotSummary -Snapshot (Get-Content -Path $file -Raw | ConvertFrom-Json)
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Snapshot
    )

    $model = Get-SPSWeatherAreaModel -Report $Snapshot
    return [PSCustomObject]@{ Ok = $model.Ok; Warn = $model.Warn; Fail = $model.Fail; RowOk = $model.RowOk; RowWarn = $model.RowWarn; RowFail = $model.RowFail; Items = $model.Items }
}
