function Get-SPSWeatherSearchCrawlSetting {
    <#
        .SYNOPSIS
        Resolves the optional SearchCrawl block of the configuration: the checks of the Search crawl settings check that are turned off,
        the exceptions for one content source, the number of days after which a crawl is stale and the number of content sources of one type.

        .DESCRIPTION
        The only place that reads the SearchCrawl block, so that the values a run uses and the ones its journal shows cannot drift apart.
        The check is on by default and adds nothing for a farm that has no Search service application. Disabled lists the checks to turn
        off (NoCrawlSchedule, ContinuousCrawlOff, StaleCrawl, TooManyContentSources). Exceptions lists deliberate differences: a table with
        Check and Source (the name of a content source) and an optional Reason that is only for the people who read the configuration.
        StaleAfterDays (7 by default) is the age from which the last crawl of a source is stale; MaxContentSourcesPerType (1 by default)
        is the number of content sources of one type from which TooManyContentSources is raised.

        A bad value (a name that is not one of the checks, an exception without a source, a number that is not a whole number in its range)
        is reported in Messages and ignored: it never stops a run. SearchCrawlStatus in ExclusionRules turns the whole check off.

        Returns Checks (the names of the checks), Disabled, Exceptions (Check, Source, Reason), StaleAfterDays, MaxContentSourcesPerType,
        Record (what the run journal stores: the two thresholds with their origin, the number of exceptions and the checks that are off,
        never a content source or a reason) and Messages. See the wiki page Search-Crawl.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $searchCrawlSetting = Get-SPSWeatherSearchCrawlSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $known = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl', 'TooManyContentSources')
    $settingNames = @('Disabled', 'Exceptions', 'StaleAfterDays', 'MaxContentSourcesPerType')
    $exceptionKeys = @('Check', 'Source', 'Reason')
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }
    # A whole number: a boolean, a fraction and any text that is not a number give $null
    function ConvertTo-WholeNumber {
        param($Raw)
        if ($null -eq $Raw) { return $null }
        $number = 0
        if ($Raw -is [System.String]) {
            if ([int]::TryParse($Raw.Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $number }
            return $null
        }
        if ($Raw -is [System.Int32] -or $Raw -is [System.Int64]) {
            if ($Raw -ge [int]::MinValue -and $Raw -le [int]::MaxValue) { return [int]$Raw }
        }
        return $null
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('SearchCrawl')
    if ($present) {
        $block = $Config['SearchCrawl']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("SearchCrawl must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    $numbers = @{
        StaleAfterDays          = @{ Value = 7; Source = 'default'; Min = 1; Max = 365 }
        MaxContentSourcesPerType = @{ Value = 1; Source = 'default'; Min = 1; Max = 100 }
    }
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("SearchCrawl.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        foreach ($name in @('StaleAfterDays', 'MaxContentSourcesPerType')) {
            if (-not $block.Contains($name)) { continue }
            $raw = $block[$name]
            $number = ConvertTo-WholeNumber -Raw $raw
            $limit = $numbers[$name]
            if ($null -eq $number -or $number -lt $limit.Min -or $number -gt $limit.Max) {
                [void]$messages.Add("SearchCrawl.$name must be a whole number from $($limit.Min) to $($limit.Max) (got $(Get-ShownValue -Raw $raw)); the default $($limit.Value) is used.")
                continue
            }
            $limit.Value = $number
            $limit.Source = 'config'
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if ($rawDisabled -is [System.String]) { $rawDisabled = @($rawDisabled) }
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("SearchCrawl.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("SearchCrawl.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            # A single table is a list of one
            if ($rawExceptions -is [System.Collections.IDictionary]) { $rawExceptions = @($rawExceptions) }
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("SearchCrawl.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "SearchCrawl.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and Source (got $(Get-ShownValue -Raw $item)); it is ignored.")
                    continue
                }
                foreach ($key in @($item.Keys)) {
                    if ($exceptionKeys -notcontains "$key") {
                        [void]$messages.Add("$label.$key is not a known setting and is ignored ($($exceptionKeys -join ', ') are).")
                    }
                }
                $check = if ($item.Contains('Check') -and $item['Check'] -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item['Check'].Trim() })[0] } else { $null }
                if (-not $check) {
                    [void]$messages.Add("$label has no valid Check (one of: $($known -join ', ')); it is ignored.")
                    continue
                }

                $text = @{}
                $valid = $true
                foreach ($part in @('Source', 'Reason')) {
                    $text[$part] = ''
                    if (-not $item.Contains($part)) { continue }
                    $value = $item[$part]
                    if ($value -isnot [System.String]) {
                        [void]$messages.Add("$label.$part must be text (got $(Get-ShownValue -Raw $value)); the exception is ignored.")
                        $valid = $false
                    }
                    else { $text[$part] = $value.Trim() }
                }
                if (-not $valid) { continue }
                if ($text['Source'].Length -eq 0) {
                    [void]$messages.Add("$label has no Source (the name of a content source) to narrow it: use SearchCrawl.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{ Check = $check; Source = $text['Source']; Reason = $text['Reason'] })
            }
        }
    }

    return [PSCustomObject]@{
        Checks                   = @($known)
        Disabled                 = @($disabled)
        Exceptions               = @($exceptions)
        StaleAfterDays           = [int]$numbers['StaleAfterDays'].Value
        MaxContentSourcesPerType = [int]$numbers['MaxContentSourcesPerType'].Value
        Record                   = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{
                'SearchCrawl.StaleAfterDays'           = [ordered]@{ value = [int]$numbers['StaleAfterDays'].Value; source = $numbers['StaleAfterDays'].Source }
                'SearchCrawl.MaxContentSourcesPerType' = [ordered]@{ value = [int]$numbers['MaxContentSourcesPerType'].Value; source = $numbers['MaxContentSourcesPerType'].Source }
                'SearchCrawl.Exceptions'               = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) }
            }
            disabled   = @($disabled | ForEach-Object -Process { "SearchCrawl.$_" })
        }
        Messages                 = @($messages)
    }
}
