function Get-SYSEvtAppErrors {
    <#
        .SYNOPSIS
        Reads the Application event log of each server of a farm and returns the rows of the Event Log section.

        .DESCRIPTION
        Without the EventLog block of the configuration (or with Alert and Warning empty): the Error events of the window (24 hours by
        default), one row for each event ID, minus the IDs of Exclude, as before. With Alert or Warning (Mode Listed of
        Get-SPSWeatherEventLogSetting): each server is asked only for the listed IDs, of any level, with a limit of 500 events; the
        events come back as compact facts (the ID, the provider, the level, the time, the insertion strings and the first line of the
        message) and are judged here by Get-SPSEventLogRow, so that no threshold reaches the servers.

        A server that cannot be reached, or whose log cannot be read, gives an Unreachable row and never stops the run; only a log in which
        nothing was found is an empty result, with or without the block.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Servers
        The servers to read (the entry point when omitted).

        .PARAMETER Setting
        The result of Get-SPSWeatherEventLogSetting. Without it the check reads the Error events, as before the EventLog block.

        .EXAMPLE
        $tbSYSEventViewerAppErrors += Get-SYSEvtAppErrors -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers -Setting $eventLogSetting
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Hashtable])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter()]
        [System.String]
        $Farm = 'SPS',

        [Parameter()]
        [System.String[]]
        $Servers,

        [Parameter()]
        [AllowNull()]
        $Setting
    )

    if (-not $Servers) { $Servers = @($Server) }
    if ($null -eq $Setting) { $Setting = Get-SPSWeatherEventLogSetting -Config $null }
    $listed = $Setting.Mode -eq 'Listed'
    $readLimit = 500

    # The log can only be filtered on the ID: the providers of the entries are matched when the events are judged. An ID that is
    # excluded whatever its provider is not read
    $idsToRead = @()
    if ($listed) {
        $excludedEverywhere = @($Setting.Exclude | Where-Object -FilterScript { [string]::IsNullOrEmpty($_.Provider) } | ForEach-Object -Process { $_.Id })
        $idsToRead = @(@($Setting.Alert) + @($Setting.Warning) | ForEach-Object -Process { $_.Id } | Where-Object -FilterScript { $excludedEverywhere -notcontains $_ } | Sort-Object -Unique)
    }
    # An exclusion that names a provider is sent as 'Id|Provider', one that does not as 'Id|'
    $excludedForRead = @($Setting.Exclude | ForEach-Object -Process { "$($_.Id)|$($_.Provider)" })

    # One direct CredSSP session per server (single hop) so each node is reached
    # without a second hop from the entry server.
    $tbSYSEventViewerAppErrors = New-Object -TypeName System.Collections.ArrayList
    foreach ($spServer in $Servers) {
        try {
            if ($listed -and $idsToRead.Count -eq 0) {
                foreach ($r in @(Get-SPSEventLogRow -Farm $Farm -Server $spServer -Setting $Setting -EventFact @())) { [void]$tbSYSEventViewerAppErrors.Add($r) }
                continue
            }
            [System.String]$remoteServer = [System.Net.Dns]::GetHostByName($spServer).HostName
            if ($remoteServer -notmatch "\.") {
                # DNS returned short name; rebuild FQDN from $spServer to keep its original casing.
                $suffix = if ($Server -match "\.") { $Server.Substring($Server.IndexOf(".") + 1) } else { "" }
                if ($suffix) { $remoteServer = "$spServer.$suffix" }
            }
            if ($listed) {
                $remote = Invoke-SPSCommand -Credential $InstallAccount `
                    -Arguments @($idsToRead, $Setting.LookbackHours, $readLimit) `
                    -Server $remoteServer `
                    -ErrorAction Stop `
                    -ScriptBlock {
                    $cfgIds = [int[]]@($args[0]); $cfgHours = [int]$args[1]; $cfgLimit = [int]$args[2]
                    # Only 'nothing found' is an empty result: a log that cannot be read must not look like a healthy one, so any other
                    # error stops the read and the server is reported as Unreachable
                    try {
                        $found = @(Get-WinEvent -FilterHashTable @{LogName = 'Application'; Id = $cfgIds; StartTime = ((Get-Date).AddHours(-$cfgHours)) } -MaxEvents $cfgLimit -ErrorAction Stop)
                    }
                    catch {
                        if ("$($_.FullyQualifiedErrorId)" -like 'NoMatchingEventsFound*') { $found = @() } else { throw }
                    }
                    $facts = New-Object -TypeName System.Collections.ArrayList
                    foreach ($evt in $found) {
                        $strings = @($evt.Properties | Select-Object -First 12 | ForEach-Object -Process {
                                $text = "$($_.Value)"
                                if ($text.Length -gt 300) { $text.Substring(0, 300) } else { $text }
                            })
                        $line = ''
                        foreach ($candidate in ("$($evt.Message)" -split '[\r\n]+')) { if ($candidate.Trim()) { $line = $candidate.Trim(); break } }
                        if ($line.Length -gt 300) { $line = $line.Substring(0, 300) }
                        [void]$facts.Add([PSCustomObject]@{
                                Id = [int]$evt.Id; Provider = "$($evt.ProviderName)"; Level = "$($evt.LevelDisplayName)"
                                Time = [datetime]$evt.TimeCreated; Strings = $strings; Message = $line
                            })
                    }
                    return [PSCustomObject]@{ Truncated = ($found.Count -ge $cfgLimit); Events = @($facts) }
                }
                $truncatedAt = if ($remote.Truncated) { $readLimit } else { 0 }
                foreach ($r in @(Get-SPSEventLogRow -Farm $Farm -Server $spServer -Setting $Setting -EventFact @($remote.Events) -TruncatedAt $truncatedAt)) { [void]$tbSYSEventViewerAppErrors.Add($r) }
                continue
            }
            $rows = Invoke-SPSCommand -Credential $InstallAccount `
                -Arguments @($Farm, $spServer, $Setting.LookbackHours, $excludedForRead) `
                -Server $remoteServer `
                -ErrorAction Stop `
                -ScriptBlock {
                $cfgFarm = $args[0]; $cfgServer = $args[1]; $cfgHours = [int]$args[2]; $cfgExcluded = @($args[3])
                $errs = New-Object -TypeName System.Collections.ArrayList
                # Only 'nothing found' is an empty result: a log that cannot be read stops the read and the server is reported as Unreachable
                try {
                    $appErrors = Get-WinEvent -FilterHashTable @{LogName = 'Application'; Level = 2; StartTime = ((Get-Date) - (New-TimeSpan -Hours $cfgHours)) } -ErrorAction Stop
                }
                catch {
                    if ("$($_.FullyQualifiedErrorId)" -like 'NoMatchingEventsFound*') { $appErrors = $null } else { throw }
                }
                if ($cfgExcluded.Count -gt 0 -and $null -ne $appErrors) {
                    $skip = @($cfgExcluded | ForEach-Object -Process { $part = "$_" -split '\|', 2; [PSCustomObject]@{ Id = [int]$part[0]; Provider = "$($part[1])" } })
                    $appErrors = @($appErrors | Where-Object -FilterScript {
                            $evt = $_
                            -not (@($skip | Where-Object -FilterScript { $_.Id -eq $evt.Id -and ([string]::IsNullOrEmpty($_.Provider) -or $_.Provider -eq $evt.ProviderName) }).Count -gt 0)
                        })
                }
                if ($null -eq $appErrors -or @($appErrors).Count -eq 0) {
                    [void]$errs.Add([PSCustomObject]@{
                            Farm = $cfgFarm; Server = $cfgServer; ID = 'Non Applicable';
                            Severity = 'Non Applicable'; Name = "No error found the last ${cfgHours}h"; Count = '0';
                        })
                }
                else {
                    $grpAppErrors = $appErrors | Group-Object Id | Select-Object -Property Count, Name
                    foreach ($grpAppError in $grpAppErrors) {
                        $currentAppError = $appErrors | Where-Object -FilterScript { $_.ID -eq $grpAppError.Name } | Get-Unique
                        [void]$errs.Add([PSCustomObject]@{
                                Farm = $cfgFarm; Server = $cfgServer; ID = $currentAppError.Id;
                                Severity = $currentAppError.LevelDisplayName; Name = $currentAppError.ProviderName; Count = $grpAppError.Count;
                            })
                    }
                }
                return $errs
            }
            foreach ($r in $rows) { [void]$tbSYSEventViewerAppErrors.Add($r) }
        }
        catch {
            $unreachable = [ordered]@{ Farm = $Farm; Server = $spServer; ID = 'Non Applicable'; Severity = 'Error'; Name = 'Unreachable'; Count = '0' }
            if ($listed) { $unreachable['Detail'] = ''; $unreachable['LastSeen'] = ''; $unreachable['FindingKey'] = '' }
            $unreachable['IsInfo'] = $false
            [void]$tbSYSEventViewerAppErrors.Add([PSCustomObject]$unreachable)
        }
    }
    return $tbSYSEventViewerAppErrors
}
