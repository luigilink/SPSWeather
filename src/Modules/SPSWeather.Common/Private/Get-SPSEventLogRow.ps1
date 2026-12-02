function Get-SPSEventLogRow {
    <#
        .SYNOPSIS
        Judges the events that one server read and returns the rows of the Event Log section (Mode Listed of the EventLog block).

        .DESCRIPTION
        Pure: the events are read first (Get-SYSEvtAppErrors, which sends no threshold to the servers) and judged here. An event is
        reported when its ID, and its provider when the entry has one, is in Alert or in Warning and not in Exclude (the order Exclude,
        Alert, Warning decides). The events of one provider, one ID and one finding (Get-SPSEventDetail: for the event 8313 the service
        and the server of the endpoint) make one row, with their count, the time of the last one and what it reports.

        An ID of Alert is an alert (Severity Error) from AlertFromCount events in the row, otherwise a warning; an ID of Warning is
        always a warning. The rows are sorted by severity, then by count, then by ID. Every row has the same columns, because the
        report takes them from the first row (FindingKey, the last one, is the stable name of the finding: the cockpit follows an item
        by it, and the report does not show it). Nothing to report gives one row that says so; TruncatedAt, the number of events the
        read stopped at, adds a row that says that the count may be higher, which is information and never an alert.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Server
        The server that logged the events.

        .PARAMETER Setting
        The result of Get-SPSWeatherEventLogSetting.

        .PARAMETER EventFact
        The events of the server, as the collector hands them over: Id, Provider, Level, Time, Strings and Message.

        .PARAMETER TruncatedAt
        The number of events at which the read stopped, 0 when it did not.

        .EXAMPLE
        Get-SPSEventLogRow -Farm 'CONTENT' -Server 'SRVAPP1' -Setting $eventLogSetting -EventFact $facts
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter(Mandatory = $true)]
        $Setting,

        [Parameter()]
        [AllowNull()]
        [System.Object[]]
        $EventFact,

        [Parameter()]
        [System.Int32]
        $TruncatedAt = 0
    )

    function Test-Listed {
        param($List, $Item)
        foreach ($entry in @($List)) {
            if ($entry.Id -eq [int]$Item.Id -and ([string]::IsNullOrEmpty($entry.Provider) -or "$($Item.Provider)".Equals($entry.Provider, [System.StringComparison]::OrdinalIgnoreCase))) { return $true }
        }
        return $false
    }
    function Format-Row {
        param($Id, $Severity, $Name, $Count, $Detail, $LastSeen, $FarmName, $ServerName, $FindingKey = '')
        [PSCustomObject][ordered]@{ Farm = $FarmName; Server = $ServerName; ID = $Id; Severity = $Severity; Name = $Name; Count = $Count; Detail = $Detail; LastSeen = $LastSeen; FindingKey = $FindingKey }
    }
    $minimum = [datetime]::MinValue

    $groups = [ordered]@{}
    foreach ($item in @($EventFact | Where-Object -FilterScript { $null -ne $_ })) {
        if (Test-Listed -List $Setting.Exclude -Item $item) { continue }
        $class = if (Test-Listed -List $Setting.Alert -Item $item) { 'Alert' } elseif (Test-Listed -List $Setting.Warning -Item $item) { 'Warning' } else { continue }
        $detail = Get-SPSEventDetail -EventFact $item
        $key = "$("$($item.Provider)".ToLowerInvariant())|$([int]$item.Id)|$($detail.Key)"
        if (-not $groups.Contains($key)) { $groups[$key] = [PSCustomObject]@{ Class = $class; Items = New-Object -TypeName System.Collections.ArrayList } }
        [void]$groups[$key].Items.Add([PSCustomObject]@{ Event = $item; Detail = $detail; Time = $(if ($null -ne $item.Time) { [datetime]$item.Time } else { $minimum }) })
    }

    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($group in $groups.Values) {
        $items = @($group.Items)
        $latest = @($items | Sort-Object -Property Time -Descending)[0]
        $count = $items.Count
        $severity = if ($group.Class -eq 'Alert' -and $count -ge $Setting.AlertFromCount) { 'Error' } else { 'Warning' }
        $text = $latest.Detail.Text
        if ($latest.Detail.Kind -eq 'EndpointFailure') {
            $processes = @($items | ForEach-Object -Process { $_.Detail.Process } | Where-Object -FilterScript { $_ } | Sort-Object -Unique)
            $text = "$($latest.Detail.Service) on $($latest.Detail.EndpointHost)"
            if ($processes.Count -gt 0) { $text = "$($processes -join '/'): $text" }
            if ($null -ne $latest.Detail.Active -and $null -ne $latest.Detail.Failed) { $text += " (active $($latest.Detail.Active), failed $($latest.Detail.Failed))" }
        }
        $lastSeen = if ($latest.Time -gt $minimum) { $latest.Time.ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { '' }
        [void]$rows.Add((Format-Row -Id ([int]$items[0].Event.Id) -Severity $severity -Name "$($items[0].Event.Provider)" -Count $count -Detail $text -LastSeen $lastSeen -FarmName $Farm -ServerName $Server -FindingKey $items[0].Detail.Key))
    }

    $sorted = @($rows | Sort-Object -Property @{ Expression = { if ($_.Severity -eq 'Error') { 0 } else { 1 } } }, @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { $_.ID } }, @{ Expression = { $_.Detail } })
    if ($sorted.Count -eq 0) {
        $sorted = @(Format-Row -Id 'Non Applicable' -Severity 'Non Applicable' -Name "No watched event found the last $($Setting.LookbackHours)h" -Count '0' -Detail '' -LastSeen '' -FarmName $Farm -ServerName $Server)
    }
    if ($TruncatedAt -gt 0) {
        $sorted += Format-Row -Id 'Non Applicable' -Severity 'Non Applicable' -Name "Only the $TruncatedAt most recent events were read on this server: the counts may be higher" -Count $TruncatedAt -Detail '' -LastSeen '' -FarmName $Farm -ServerName $Server
    }
    return $sorted
}
