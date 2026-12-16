function Get-SPSWeatherRunSetting {
    <#
        .SYNOPSIS
        Resolves the thresholds of a run and the part of them that the run journal records.

        .DESCRIPTION
        The only place that resolves the optional thresholds, so that the values a run uses and the ones its
        journal shows cannot drift apart. Returns Value (the numbers to use), Record (what the journal stores:
        no server, address, credential key, URL or path) and Messages (warnings to display). See the wiki page
        Cockpit-Data.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .PARAMETER ConfigFile
        The configuration file given to the entry script; only its file name is kept.

        .PARAMETER LimitSetting
        The result of Get-SPSWeatherLimitSetting. Its thresholds join the ones of the record (Limits.<Check>.Warning and
        Limits.<Check>.Failure), with the number of valid exceptions (Limits.Exceptions, never an object name), and the checks that are
        turned off join the excluded names (Limits.<Check>), so that the run journal and the Settings tab of the cockpit show them.
        Without it the record is exactly the one of 3.5.0.

        .PARAMETER EventLogSetting
        The result of Get-SPSWeatherEventLogSetting. Its window, its threshold and the number of IDs of each list join the thresholds of
        the record (EventLog.LookbackHours, EventLog.AlertFromCount, EventLog.AlertIds, EventLog.WarningIds, EventLog.ExcludedIds), never an
        ID or a provider. Without it the record has none of them.

        .PARAMETER IisDriftSetting
        The result of Get-SPSWeatherIisDriftSetting. The number of its exceptions joins the thresholds of the record (IisDrift.Exceptions, never
        a site, a server or a binding), and the checks that are turned off join the excluded names (IisDrift.<Check>). Without it the record has
        none of them.

        .PARAMETER OfficeOnlineSetting
        The result of Get-SPSWeatherOfficeOnlineSetting. The number of its exceptions joins the thresholds of the record (OfficeOnline.Exceptions,
        never a server, a web application or an Office Online Server), and the checks that are turned off join the excluded names
        (OfficeOnline.<Check>). Without it the record has none of them.

        .PARAMETER SearchCrawlSetting
        The result of Get-SPSWeatherSearchCrawlSetting. Its two thresholds (SearchCrawl.StaleAfterDays, SearchCrawl.MaxContentSourcesPerType) and the
        number of its exceptions (SearchCrawl.Exceptions, never a content source) join the thresholds of the record, and the checks that are turned
        off join the excluded names (SearchCrawl.<Check>). Without it the record has none of them.

        .PARAMETER KerberosSpnSetting
        The result of Get-SPSWeatherKerberosSpnSetting. The number of its exceptions and of the directory queries join the thresholds of the
        record (KerberosSpn.Exceptions, KerberosSpn.MaxQueries, never an SPN, a web application or an account), and the checks that are turned
        off join the excluded names (KerberosSpn.<Check>). Without it the record has none of them.

        .PARAMETER WebApplicationSetting
        The result of Get-SPSWeatherWebApplicationSetting. The number of its exceptions and of the expected Designer values join the thresholds of the
        record (WebApplications.Exceptions, WebApplications.DesignerValues, never a web application, an account or a value), and the checks that
        are turned off join the excluded names (WebApplications.<Check>). Without it the record has none of them.

        .PARAMETER VersionBaselineSetting
        The result of Get-SPSWeatherVersionBaselineSetting. The number of its exceptions and its two delays join the thresholds of the record
        (VersionBaseline.Exceptions, VersionBaseline.WarnBeforeEndDays, VersionBaseline.StaleAfterDays, never a server or a CVE), and the checks
        that are turned off join the excluded names (VersionBaseline.<Check>). Without it the record has none of them.

        .EXAMPLE
        $runSetting = Get-SPSWeatherRunSetting -Config $envCfg -ConfigFile $ConfigFile
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config,

        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [System.String]
        $ConfigFile,

        [Parameter()]
        [AllowNull()]
        $LimitSetting,

        [Parameter()]
        [AllowNull()]
        $EventLogSetting,

        [Parameter()]
        [AllowNull()]
        $IisDriftSetting,

        [Parameter()]
        [AllowNull()]
        $OfficeOnlineSetting,

        [Parameter()]
        [AllowNull()]
        $SearchCrawlSetting,

        [Parameter()]
        [AllowNull()]
        $KerberosSpnSetting,

        [Parameter()]
        [AllowNull()]
        $WebApplicationSetting,

        [Parameter()]
        [AllowNull()]
        $VersionBaselineSetting
    )

    $definitions = @(
        @{ Name = 'SQLDiskFreeThresholdPercent'; Default = 15; ClampNegative = $false }
        @{ Name = 'SQLBackupMaxAgeDays'; Default = 3; ClampNegative = $false }
        @{ Name = 'JsonHistoryRetentionDays'; Default = 30; ClampNegative = $false }
        @{ Name = 'EmailMaxItemsPerArea'; Default = 10; ClampNegative = $true }
        @{ Name = 'LogRetentionDays'; Default = 180; ClampNegative = $false }
    )

    # The values that the entry script tests (a test keeps this list in step)
    $knownExclusions = @(
        'None', 'APIHttpStatus', 'SPSiteHttpStatus', 'EvtViewerStatus', 'IISW3WPStatus', 'HealthStatus', 'WSPStatus',
        'FailedTimerJob', 'TimerServiceStatus', 'SQLInstanceStatus', 'SQLDatabaseStatus', 'SQLDiskStatus',
        'SQLAvailabilityStatus', 'SQLAliasStatus', 'SQLMaxDopStatus', 'LimitStatus', 'IISDriftStatus', 'OfficeOnlineStatus', 'KerberosSpnStatus', 'WebApplicationsStatus', 'SearchCrawlStatus', 'VersionBaselineStatus'
    )

    $messages = New-Object -TypeName System.Collections.ArrayList
    $value = [ordered]@{}
    $thresholds = [ordered]@{}

    foreach ($definition in $definitions) {
        $name = $definition.Name
        $raw = $null
        if (($null -ne $Config) -and $Config.Contains($name)) { $raw = $Config[$name] }

        $entry = [ordered]@{ value = $definition.Default; source = 'default' }
        if ($null -ne $raw) {
            $number = $null
            # A blank string casts to 0: treat it as invalid
            if (-not ($raw -is [System.String] -and [string]::IsNullOrWhiteSpace($raw))) {
                try { $number = [int]$raw } catch { $number = $null }
            }
            if ($null -ne $number -and $number -lt 0 -and $definition.ClampNegative) { $number = 0 }

            if ($null -ne $number -and $number -ge 0) {
                $entry = [ordered]@{ value = $number; source = 'config' }
            }
            else {
                $entry['invalid'] = $true
                [void]$messages.Add("$name must be a whole number of 0 or more (got '$raw'); using the default $($definition.Default).")
            }
        }
        $value[$name] = $entry.value
        $thresholds[$name] = $entry
    }

    # Same question as the entry script: $ExclusionRules.Contains('Name')
    $rawExclusions = $null
    if ($null -ne $Config -and $Config.Contains('ExclusionRules')) { $rawExclusions = $Config['ExclusionRules'] }
    $names = New-Object -TypeName System.Collections.ArrayList
    foreach ($known in $knownExclusions) {
        $excluded = $false
        if ($null -ne $rawExclusions) {
            try { $excluded = [bool]$rawExclusions.Contains($known) } catch { $excluded = $false }
        }
        if ($excluded) { [void]$names.Add($known) }
    }

    $leaf = $null
    if (-not [string]::IsNullOrWhiteSpace($ConfigFile)) {
        $leaf = @($ConfigFile -split '[\\/]' | Where-Object -FilterScript { $_ })[-1]
    }

    if ($null -ne $LimitSetting -and $null -ne $LimitSetting.Record) {
        foreach ($property in $LimitSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        # The number of exceptions, never their names: two configurations that differ only there must not give the same record
        $exceptionCount = [int]$LimitSetting.Record.exceptions
        $thresholds['Limits.Exceptions'] = [ordered]@{ value = $exceptionCount; source = $(if ($exceptionCount -gt 0) { 'config' } else { 'default' }) }
        foreach ($off in @($LimitSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $EventLogSetting -and $null -ne $EventLogSetting.Record) {
        foreach ($property in $EventLogSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
    }

    # The number of exceptions, never their names, and the checks that are off
    if ($null -ne $IisDriftSetting -and $null -ne $IisDriftSetting.Record) {
        foreach ($property in $IisDriftSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($IisDriftSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $OfficeOnlineSetting -and $null -ne $OfficeOnlineSetting.Record) {
        foreach ($property in $OfficeOnlineSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($OfficeOnlineSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $SearchCrawlSetting -and $null -ne $SearchCrawlSetting.Record) {
        foreach ($property in $SearchCrawlSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($SearchCrawlSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $KerberosSpnSetting -and $null -ne $KerberosSpnSetting.Record) {
        foreach ($property in $KerberosSpnSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($KerberosSpnSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $WebApplicationSetting -and $null -ne $WebApplicationSetting.Record) {
        foreach ($property in $WebApplicationSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($WebApplicationSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    if ($null -ne $VersionBaselineSetting -and $null -ne $VersionBaselineSetting.Record) {
        foreach ($property in $VersionBaselineSetting.Record.thresholds.PSObject.Properties) { $thresholds[$property.Name] = $property.Value }
        foreach ($off in @($VersionBaselineSetting.Record.disabled)) { [void]$names.Add("$off") }
    }

    return [PSCustomObject]@{
        Value    = [PSCustomObject]$value
        Record   = [PSCustomObject][ordered]@{
            configFile     = $leaf
            thresholds     = [PSCustomObject]$thresholds
            exclusionRules = @($names)
        }
        Messages = @($messages)
    }
}
