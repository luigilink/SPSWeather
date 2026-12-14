function Get-SPSWeatherIisDriftSetting {
    <#
        .SYNOPSIS
        Resolves the optional IisDrift block of the configuration: the checks of the IIS drift check that are turned off and the
        exceptions for one site, one server or one binding.

        .DESCRIPTION
        The only place that reads the IisDrift block, so that the values a run uses and the ones its journal shows cannot drift apart.
        The check is on by default. Disabled lists the checks to turn off (MissingSite, MissingBinding, UnknownBinding, PoolMismatch,
        UnexpectedSite, AmbiguousBinding, ServerDifference, PoolIdentity, AuthenticationMismatch, CertificateCoverage, UrlNotBound,
        LoopbackCheck, ConfigurationHistory). ConfigurationHistory is not a finding: it adds the date of a change, read from the IIS
        configuration history of the server, to the findings that are about something that changed in IIS (UnknownBinding,
        MissingBinding, PoolMismatch, MissingSite, UnexpectedSite and PoolIdentity); turned off, nothing is read and no date is added.
        Exceptions lists deliberate differences (monitoring, warm-up, a dedicated crawl URL): a table with Check and at least one of Site, Server and Binding ('address:port:host', as IIS writes it, with an
        empty address or '*' for all of them), and an optional Reason that is only for the people who read the configuration. An
        exception with a Binding takes that binding out of the rows of the checks that list bindings (MissingBinding, UnknownBinding,
        AmbiguousBinding, ServerDifference, CertificateCoverage, UrlNotBound) and drops the row when none is left. The other checks are
        narrowed by Site and Server only (LoopbackCheck is a row of the server with no site, so an exception for it is given by Server;
        an exception for ConfigurationHistory keeps the dates off the findings of that site or server).

        A bad value (a name that is not one of the checks, an exception without anything to narrow it, an exception that holds a key that
        is not known such as a misspelled Server, a binding that is not 'address:port:host') is reported in Messages and ignored, the
        exception as a whole: kept without that key it would apply to more than it was written for. It never stops a run. IISDriftStatus in ExclusionRules turns the
        whole check off.

        Returns Checks (the names of the checks), Disabled (the names of the checks that are off), Exceptions (Check, Site, Server, Binding, Reason; '' for a part that is
        not given, Server without its domain, Binding in the text of Get-SPSIisBindingKey), Record (what the run journal stores: the
        checks that are off and the number of exceptions, never the name of a site, a server or a binding) and Messages. See the wiki
        page IIS-Drift.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $iisDriftSetting = Get-SPSWeatherIisDriftSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $known = @('MissingSite', 'MissingBinding', 'UnknownBinding', 'PoolMismatch', 'UnexpectedSite', 'AmbiguousBinding', 'ServerDifference', 'PoolIdentity', 'AuthenticationMismatch', 'CertificateCoverage', 'UrlNotBound', 'LoopbackCheck', 'ConfigurationHistory')
    $withBinding = @('MissingBinding', 'UnknownBinding', 'AmbiguousBinding', 'ServerDifference', 'CertificateCoverage', 'UrlNotBound')
    $settingNames = @('Disabled', 'Exceptions')
    $exceptionKeys = @('Check', 'Site', 'Server', 'Binding', 'Reason')
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('IisDrift')
    if ($present) {
        $block = $Config['IisDrift']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("IisDrift must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("IisDrift.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if ($rawDisabled -is [System.String]) { $rawDisabled = @($rawDisabled) }
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("IisDrift.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("IisDrift.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            # A single table is a list of one
            if ($rawExceptions -is [System.Collections.IDictionary]) { $rawExceptions = @($rawExceptions) }
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("IisDrift.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "IisDrift.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and Site, Server or Binding (got $(Get-ShownValue -Raw $item)); it is ignored.")
                    continue
                }
                # A key that is not known is most often a misspelled one: kept without it, the exception would apply to more than it was written for
                $unknownKeys = @($item.Keys | Where-Object -FilterScript { $exceptionKeys -notcontains "$_" })
                if ($unknownKeys.Count -gt 0) {
                    foreach ($key in $unknownKeys) {
                        [void]$messages.Add("$label.$key is not a known setting ($($exceptionKeys -join ', ') are): the exception is ignored, since without it the exception would apply more widely than written.")
                    }
                    continue
                }
                $check = if ($item.Contains('Check') -and $item['Check'] -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item['Check'].Trim() })[0] } else { $null }
                if (-not $check) {
                    [void]$messages.Add("$label has no valid Check (one of: $($known -join ', ')); it is ignored.")
                    continue
                }

                $text = @{}
                $valid = $true
                foreach ($part in @('Site', 'Server', 'Binding', 'Reason')) {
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

                # A server is matched by its short name: '.contoso.com' has none, and would lift the restriction instead of narrowing it
                if ($text['Server'].Length -gt 0 -and ($text['Server'] -split '\.')[0].Length -eq 0) {
                    [void]$messages.Add("$label.Server must be a server name, as text, with something before the first dot (got '$($text['Server'])'); the exception is ignored.")
                    continue
                }

                $binding = ''
                if ($text['Binding'].Length -gt 0) {
                    $match = [regex]::Match($text['Binding'], '^(?<ip>.*):(?<port>\d{1,5}):(?<host>[^:]*)$')
                    $port = 0
                    if (-not $match.Success -or -not [int]::TryParse($match.Groups['port'].Value, [ref]$port) -or $port -lt 1 -or $port -gt 65535) {
                        [void]$messages.Add("$label.Binding must be written as IIS writes a binding, address:port:host, with a port from 1 to 65535 (got '$($text['Binding'])'); the exception is ignored.")
                        continue
                    }
                    if ($withBinding -notcontains $check) {
                        [void]$messages.Add("$label.Binding is not used by the check $check (only $($withBinding -join ', ') list bindings); the exception is ignored.")
                        continue
                    }
                    $binding = Get-SPSIisBindingKey -Ip $match.Groups['ip'].Value -Port $port -HostName $match.Groups['host'].Value
                }
                if ($text['Site'].Length -eq 0 -and $text['Server'].Length -eq 0 -and $binding.Length -eq 0) {
                    [void]$messages.Add("$label has no Site, Server or Binding to narrow it: use IisDrift.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{
                        Check   = $check
                        Site    = $text['Site']
                        Server  = ($text['Server'] -split '\.')[0]
                        Binding = $binding
                        Reason  = $text['Reason']
                    })
            }
        }
    }

    return [PSCustomObject]@{
        Checks     = @($known)
        Disabled   = @($disabled)
        Exceptions = @($exceptions)
        Record     = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{ 'IisDrift.Exceptions' = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) } }
            disabled   = @($disabled | ForEach-Object -Process { "IisDrift.$_" })
        }
        Messages   = @($messages)
    }
}
