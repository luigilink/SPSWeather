function Get-SPSWeatherKerberosSpnSetting {
    <#
        .SYNOPSIS
        Resolves the optional KerberosSpn block of the configuration: the checks of the Kerberos SPN check that are turned off, the
        exceptions for one SPN or one web application, and the number of directory queries that a run may make.

        .DESCRIPTION
        The only place that reads the KerberosSpn block, so that the values a run uses and the ones its journal shows cannot drift apart.
        The check is on by default and only reports for web applications that use Kerberos. Disabled lists the checks to turn off
        (SpnMissing, SpnOnOtherAccount, SpnDuplicate, SpnDuplicateUnused). NotChecked, which says that the directory could not be read, is
        not one of them: what could not be checked is never hidden. Exceptions lists deliberate differences: a table with Check and at
        least one of Spn (HTTP/<host name>; the HTTP/ prefix may be left out) and WebApplication (its display name), and an optional
        Reason that is only for the people who read the configuration. MaxQueries is the number of directory queries that a run may make
        (a whole number from 10 to 1000, 200 by default); what is left over is said in a NotChecked row.

        A bad value (a name that is not one of the checks, an exception without anything to narrow it, an exception that holds a key that
        is not known such as a misspelled WebApplication, an SPN that is not one, a MaxQueries out of range) is reported in Messages and
        ignored, the exception as a whole: kept without that key it would apply to more than it was written for. It never stops a run. KerberosSpnStatus in ExclusionRules turns the
        whole check off.

        Returns Checks (the names of the checks), Disabled, Exceptions (Check, Spn, WebApplication, Reason; '' for a part that is not
        given), MaxQueries, Record (what the run journal stores: the number of exceptions, the number of queries and the checks that are
        off, never an SPN, a web application or a reason) and Messages. See the wiki page Kerberos-Spn.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $kerberosSpnSetting = Get-SPSWeatherKerberosSpnSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $known = @('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate', 'SpnDuplicateUnused')
    $settingNames = @('Disabled', 'Exceptions', 'MaxQueries')
    $exceptionKeys = @('Check', 'Spn', 'WebApplication', 'Reason')
    $defaultQueries = 200
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('KerberosSpn')
    if ($present) {
        $block = $Config['KerberosSpn']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("KerberosSpn must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    $maxQueries = $defaultQueries
    $queriesFromConfig = $false
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("KerberosSpn.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        if ($block.Contains('MaxQueries')) {
            $rawQueries = $block['MaxQueries']
            $number = $null
            if ($rawQueries -is [System.Int32] -or $rawQueries -is [System.Int64] -or $rawQueries -is [System.Int16] -or $rawQueries -is [System.Byte]) { $number = [System.Int64]$rawQueries }
            elseif (($rawQueries -is [System.Double] -or $rawQueries -is [System.Decimal]) -and $rawQueries -ge 10 -and $rawQueries -le 1000 -and [System.Math]::Floor($rawQueries) -eq $rawQueries) { $number = [System.Int64]$rawQueries }
            elseif ($rawQueries -is [System.String]) {
                $parsed = [System.Int64]0
                if ([System.Int64]::TryParse($rawQueries.Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { $number = $parsed }
            }
            if ($null -ne $number -and $number -ge 10 -and $number -le 1000) {
                $maxQueries = [System.Int32]$number
                $queriesFromConfig = $true
            }
            else { [void]$messages.Add("KerberosSpn.MaxQueries must be a whole number from 10 to 1000 (got $(Get-ShownValue -Raw $rawQueries)); the default $defaultQueries is used.") }
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if ($rawDisabled -is [System.String]) { $rawDisabled = @($rawDisabled) }
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("KerberosSpn.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("KerberosSpn.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check that can be turned off ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            # A single table is a list of one
            if ($rawExceptions -is [System.Collections.IDictionary]) { $rawExceptions = @($rawExceptions) }
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("KerberosSpn.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "KerberosSpn.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and Spn or WebApplication (got $(Get-ShownValue -Raw $item)); it is ignored.")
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
                foreach ($part in @('Spn', 'WebApplication', 'Reason')) {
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

                # HTTP/<host name> is what a web application serves: a host name alone is taken as that
                if ($text['Spn'].Length -gt 0) {
                    if ($text['Spn'].IndexOf('/') -lt 0) { $text['Spn'] = "HTTP/$($text['Spn'])" }
                    $slash = $text['Spn'].IndexOf('/')
                    if ($slash -lt 1 -or $slash -ge ($text['Spn'].Length - 1)) {
                        [void]$messages.Add("$label.Spn must be a service principal name such as HTTP/portal.contoso.com, or a host name (got '$($text['Spn'])'); the exception is ignored.")
                        continue
                    }
                }
                if ($text['Spn'].Length -eq 0 -and $text['WebApplication'].Length -eq 0) {
                    [void]$messages.Add("$label has no Spn or WebApplication to narrow it: use KerberosSpn.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{
                        Check          = $check
                        Spn            = $text['Spn']
                        WebApplication = $text['WebApplication']
                        Reason         = $text['Reason']
                    })
            }
        }
    }

    return [PSCustomObject]@{
        Checks     = @($known)
        Disabled   = @($disabled)
        Exceptions = @($exceptions)
        MaxQueries = $maxQueries
        Record     = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{
                'KerberosSpn.Exceptions' = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) }
                'KerberosSpn.MaxQueries' = [ordered]@{ value = $maxQueries; source = $(if ($queriesFromConfig) { 'config' } else { 'default' }) }
            }
            disabled   = @($disabled | ForEach-Object -Process { "KerberosSpn.$_" })
        }
        Messages   = @($messages)
    }
}
