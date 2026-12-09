function Get-SPSWeatherOfficeOnlineSetting {
    <#
        .SYNOPSIS
        Resolves the optional OfficeOnline block of the configuration: the checks of the Office Online Server check that are turned off,
        the exceptions for one server or one target, and whether the discovery is tested from every server.

        .DESCRIPTION
        The only place that reads the OfficeOnline block, so that the values a run uses and the ones its journal shows cannot drift apart.
        The check is on by default and only reports when SharePoint has WOPI bindings. Disabled lists the checks to turn off
        (DiscoveryUnreachable, ProofKeyMismatch, ZoneMismatch, OAuthOverHttp, ClassicAuthentication). Exceptions lists deliberate
        differences: a table with Check and at least one of Server (a SharePoint server, by its short name) and Target (the Office Online
        Server, or the web application that the row is about), and an optional Reason that is only for the people who read the
        configuration. AllServers asks for the discovery to be tested from every server of the farm and not only from the ones that
        should host the web application.

        A bad value (a name that is not one of the checks, an exception without anything to narrow it, an exception that holds a key that
        is not known such as a misspelled Server, a server with no name, AllServers that is not a boolean) is reported in Messages and
        ignored, the exception as a whole: kept without that key it would apply to more than it was written for. It never stops a run. OfficeOnlineStatus in ExclusionRules turns the
        whole check off.

        Returns Checks (the names of the checks), Disabled, Exceptions (Check, Server, Target, Reason; '' for a part that is not given,
        Server without its domain), AllServers, Record (what the run journal stores: the number of exceptions and the checks that are off,
        never a server, a target or a reason) and Messages. See the wiki page Office-Online.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $officeOnlineSetting = Get-SPSWeatherOfficeOnlineSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $known = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication')
    $settingNames = @('Disabled', 'Exceptions', 'AllServers')
    $exceptionKeys = @('Check', 'Server', 'Target', 'Reason')
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('OfficeOnline')
    if ($present) {
        $block = $Config['OfficeOnline']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("OfficeOnline must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    $allServers = $false
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("OfficeOnline.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        if ($block.Contains('AllServers')) {
            $rawAll = $block['AllServers']
            $parsed = $false
            if ($rawAll -is [System.Boolean]) { $allServers = $rawAll }
            elseif ($rawAll -is [System.String] -and [bool]::TryParse($rawAll.Trim(), [ref]$parsed)) { $allServers = $parsed }
            else { [void]$messages.Add("OfficeOnline.AllServers must be `$true or `$false (got $(Get-ShownValue -Raw $rawAll)); the default `$false is used.") }
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if ($rawDisabled -is [System.String]) { $rawDisabled = @($rawDisabled) }
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("OfficeOnline.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("OfficeOnline.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            # A single table is a list of one
            if ($rawExceptions -is [System.Collections.IDictionary]) { $rawExceptions = @($rawExceptions) }
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("OfficeOnline.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "OfficeOnline.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and Server or Target (got $(Get-ShownValue -Raw $item)); it is ignored.")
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
                foreach ($part in @('Server', 'Target', 'Reason')) {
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
                if ($text['Server'].Length -eq 0 -and $text['Target'].Length -eq 0) {
                    [void]$messages.Add("$label has no Server or Target to narrow it: use OfficeOnline.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{
                        Check  = $check
                        Server = ($text['Server'] -split '\.')[0]
                        Target = $text['Target']
                        Reason = $text['Reason']
                    })
            }
        }
    }

    return [PSCustomObject]@{
        Checks     = @($known)
        Disabled   = @($disabled)
        Exceptions = @($exceptions)
        AllServers = $allServers
        Record     = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{ 'OfficeOnline.Exceptions' = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) } }
            disabled   = @($disabled | ForEach-Object -Process { "OfficeOnline.$_" })
        }
        Messages   = @($messages)
    }
}
