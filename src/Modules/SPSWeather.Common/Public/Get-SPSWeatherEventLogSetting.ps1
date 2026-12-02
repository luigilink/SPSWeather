function Get-SPSWeatherEventLogSetting {
    <#
        .SYNOPSIS
        Resolves the optional EventLog block of the configuration: the event IDs to watch as alerts or as warnings, the IDs to leave
        out, the window and the number of events from which an alert is an alert.

        .DESCRIPTION
        The only place that reads the EventLog block, so that the values a run uses and the ones its journal shows cannot drift apart.
        Alert and Warning list the event IDs to watch; Exclude lists the IDs never reported. An entry is a whole number from 1 to 65535,
        or a table with Id and Provider for an ID that several providers use. LookbackHours is the window (1 to 168, 24 by default)
        and AlertFromCount the number of events of one kind from which an ID of Alert is reported as an alert instead of a warning
        (1 by default).

        EvtViewerStatus in ExclusionRules turns the whole check off, and Messages says so when IDs are listed next to it.

        Without Alert and Warning the check keeps its behaviour of before (Mode All: the Error events, one row for each ID, minus
        Exclude). With one of them it reports only the listed IDs, whatever their level (Mode Listed). An ID that is in two lists is
        reported in Messages and the order Exclude, Alert, Warning decides. A bad value is reported in Messages and ignored: it never
        stops a run.

        Returns Mode, LookbackHours, AlertFromCount (with their source, default or config), Alert, Warning and Exclude (entries with
        Id and Provider, '' for any provider), Record (what the run journal stores: the window, the threshold and the number of IDs of
        each list, never an ID or a provider) and Messages. See the wiki page Event-Log.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $eventLogSetting = Get-SPSWeatherEventLogSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $defaultHours = 24
    $maxHours = 168
    $settingNames = @('LookbackHours', 'AlertFromCount', 'Alert', 'Warning', 'Exclude')
    $messages = New-Object -TypeName System.Collections.ArrayList

    # A whole number in a range. A boolean, a blank and any text that is not a whole number give $null: only the types below are read
    function ConvertTo-WholeNumber {
        param($Raw, [long]$Minimum, [long]$Maximum)
        if ($null -eq $Raw) { return $null }
        $number = [long]0
        if ($Raw -is [System.String]) {
            if (-not [long]::TryParse($Raw.Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $null }
        }
        elseif ($Raw -is [System.Int32] -or $Raw -is [System.Int64] -or $Raw -is [System.Int16] -or $Raw -is [System.Byte]) {
            $number = [long]$Raw
        }
        elseif ($Raw -is [System.Double] -or $Raw -is [System.Single] -or $Raw -is [System.Decimal]) {
            $double = [double]$Raw
            # The range is checked before the cast: a value such as 1e20 does not fit in a long, and the cast would throw
            if ([double]::IsNaN($double) -or [double]::IsInfinity($double) -or $double -lt $Minimum -or $double -gt $Maximum -or $double -ne [math]::Floor($double)) { return $null }
            $number = [long]$double
        }
        else { return $null }
        if ($number -lt $Minimum -or $number -gt $Maximum) { return $null }
        return [int]$number
    }
    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }
    function ConvertTo-EntryList {
        param([string]$Name, $Raw)
        $entries = New-Object -TypeName System.Collections.ArrayList
        if ($null -eq $Raw) {
            [void]$messages.Add("EventLog.$Name must be a list of event IDs (got `$null); it is ignored.")
            return , $entries
        }
        # A single value or a single table is a list of one
        # (assigned in each branch: an if expression would unroll the list and lose a lone $null)
        if ($Raw -is [System.Collections.IDictionary] -or $Raw -is [System.String] -or $Raw -isnot [System.Collections.IEnumerable]) { $items = @(, $Raw) }
        else { $items = @($Raw) }
        $seen = @{}
        $position = 0
        foreach ($item in $items) {
            $position++
            $label = "EventLog.$Name[$position]"
            $id = $null
            $provider = ''
            $valid = $true
            if ($item -is [System.Collections.IDictionary]) {
                foreach ($key in @($item.Keys)) {
                    if (@('Id', 'Provider') -notcontains "$key") {
                        [void]$messages.Add("$label.$key is not a known setting and is ignored (Id and Provider are).")
                    }
                }
                $id = if ($item.Contains('Id')) { ConvertTo-WholeNumber -Raw $item['Id'] -Minimum 1 -Maximum 65535 } else { $null }
                if ($null -eq $id) {
                    [void]$messages.Add("$label has no valid Id (a whole number from 1 to 65535); it is ignored.")
                    $valid = $false
                }
                elseif ($item.Contains('Provider')) {
                    $rawProvider = $item['Provider']
                    if ($rawProvider -is [System.String] -and -not [string]::IsNullOrWhiteSpace($rawProvider)) { $provider = $rawProvider.Trim() }
                    else {
                        [void]$messages.Add("$label.Provider must be the name of a provider, as text (got $(Get-ShownValue -Raw $rawProvider)); it is ignored.")
                        $valid = $false
                    }
                }
            }
            elseif ($item -is [System.Collections.IEnumerable] -and $item -isnot [System.String]) {
                [void]$messages.Add("$label must be an event ID or a table with Id and Provider, not a list; it is ignored.")
                $valid = $false
            }
            else {
                $id = ConvertTo-WholeNumber -Raw $item -Minimum 1 -Maximum 65535
                if ($null -eq $id) {
                    [void]$messages.Add("$label must be an event ID (a whole number from 1 to 65535) or a table with Id and Provider (got $(Get-ShownValue -Raw $item)); it is ignored.")
                    $valid = $false
                }
            }
            if (-not $valid) { continue }
            # The keys of a hashtable ignore the case, as the name of a provider does here
            $key = "$id|$provider"
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            [void]$entries.Add([PSCustomObject]@{ Id = [int]$id; Provider = $provider })
        }
        return , $entries
    }
    function Test-SameEntry {
        param($Entry, $List)
        foreach ($other in @($List)) {
            if ($other.Id -eq $Entry.Id -and $other.Provider.ToLowerInvariant() -eq $Entry.Provider.ToLowerInvariant()) { return $true }
        }
        return $false
    }
    function Get-ShownEntry {
        param($Entry)
        if ([string]::IsNullOrEmpty($Entry.Provider)) { return "$($Entry.Id)" }
        return "$($Entry.Id) of '$($Entry.Provider)'"
    }

    $hours = $defaultHours; $hoursSource = 'default'
    $count = 1; $countSource = 'default'
    $alert = New-Object -TypeName System.Collections.ArrayList
    $warning = New-Object -TypeName System.Collections.ArrayList
    $exclude = New-Object -TypeName System.Collections.ArrayList
    $listed = $false

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('EventLog')
    if ($present) {
        $block = $Config['EventLog']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("EventLog must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("EventLog.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }
        if ($block.Contains('LookbackHours')) {
            $number = ConvertTo-WholeNumber -Raw $block['LookbackHours'] -Minimum 1 -Maximum $maxHours
            if ($null -eq $number) {
                [void]$messages.Add("EventLog.LookbackHours must be a whole number of hours from 1 to $maxHours (got $(Get-ShownValue -Raw $block['LookbackHours'])); the default $defaultHours is used.")
            }
            else { $hours = $number; $hoursSource = 'config' }
        }
        if ($block.Contains('AlertFromCount')) {
            $number = ConvertTo-WholeNumber -Raw $block['AlertFromCount'] -Minimum 1 -Maximum ([int]::MaxValue)
            if ($null -eq $number) {
                [void]$messages.Add("EventLog.AlertFromCount must be a whole number of 1 or more (got $(Get-ShownValue -Raw $block['AlertFromCount'])); the default 1 is used.")
            }
            else { $count = $number; $countSource = 'config' }
        }
        if ($block.Contains('Alert')) { foreach ($entry in (ConvertTo-EntryList -Name 'Alert' -Raw $block['Alert'])) { [void]$alert.Add($entry) } }
        if ($block.Contains('Warning')) { foreach ($entry in (ConvertTo-EntryList -Name 'Warning' -Raw $block['Warning'])) { [void]$warning.Add($entry) } }
        if ($block.Contains('Exclude')) { foreach ($entry in (ConvertTo-EntryList -Name 'Exclude' -Raw $block['Exclude'])) { [void]$exclude.Add($entry) } }

        # The mode depends on what the administrator asked to watch, before an ID is lost to another list
        $listed = ($alert.Count + $warning.Count) -gt 0

        # An ID in two lists: the order Exclude, Alert, Warning decides
        foreach ($entry in @($alert)) {
            if (Test-SameEntry -Entry $entry -List $exclude) {
                [void]$messages.Add("EventLog.Alert: the event ID $(Get-ShownEntry -Entry $entry) is also in Exclude, which wins; it is left out of Alert.")
                [void]$alert.Remove($entry)
            }
        }
        foreach ($entry in @($warning)) {
            if (Test-SameEntry -Entry $entry -List $exclude) {
                [void]$messages.Add("EventLog.Warning: the event ID $(Get-ShownEntry -Entry $entry) is also in Exclude, which wins; it is left out of Warning.")
                [void]$warning.Remove($entry)
            }
            elseif (Test-SameEntry -Entry $entry -List $alert) {
                [void]$messages.Add("EventLog.Warning: the event ID $(Get-ShownEntry -Entry $entry) is also in Alert, which wins; it is left out of Warning.")
                [void]$warning.Remove($entry)
            }
        }
    }

    # The sample configuration turns the check off with EvtViewerStatus: IDs that are listed next to it would never be read
    if ($listed) {
        $turnedOff = $false
        if ($Config -is [System.Collections.IDictionary] -and $Config.Contains('ExclusionRules') -and $null -ne $Config['ExclusionRules']) {
            try { $turnedOff = [bool]$Config['ExclusionRules'].Contains('EvtViewerStatus') } catch { $turnedOff = $false }
        }
        if ($turnedOff) {
            [void]$messages.Add('EventLog lists event IDs to watch, but EvtViewerStatus is in ExclusionRules, which turns the event log check off: nothing is read or reported. Remove EvtViewerStatus from ExclusionRules.')
        }
    }

    $thresholds = [ordered]@{
        'EventLog.LookbackHours'  = [ordered]@{ value = $hours; source = $hoursSource }
        'EventLog.AlertFromCount' = [ordered]@{ value = $count; source = $countSource }
        'EventLog.AlertIds'       = [ordered]@{ value = $alert.Count; source = $(if ($alert.Count -gt 0) { 'config' } else { 'default' }) }
        'EventLog.WarningIds'     = [ordered]@{ value = $warning.Count; source = $(if ($warning.Count -gt 0) { 'config' } else { 'default' }) }
        'EventLog.ExcludedIds'    = [ordered]@{ value = $exclude.Count; source = $(if ($exclude.Count -gt 0) { 'config' } else { 'default' }) }
    }

    return [PSCustomObject]@{
        Mode                 = $(if ($listed) { 'Listed' } else { 'All' })
        LookbackHours        = $hours
        LookbackHoursSource  = $hoursSource
        AlertFromCount       = $count
        AlertFromCountSource = $countSource
        Alert                = @($alert)
        Warning              = @($warning)
        Exclude              = @($exclude)
        Record               = [PSCustomObject][ordered]@{ thresholds = [PSCustomObject]$thresholds }
        Messages             = @($messages)
    }
}
