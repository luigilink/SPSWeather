function Get-SPSWeatherWebApplicationSetting {
    <#
        .SYNOPSIS
        Resolves the optional WebApplications block of the configuration: the checks of the web application settings that are turned off,
        the exceptions for one web application or one setting, and the expected values of the SharePoint Designer settings.

        .DESCRIPTION
        The only place that reads the WebApplications block, so that the values a run uses and the ones its journal shows cannot drift apart.
        The check is on by default and only reads. Disabled lists the checks to turn off (ListViewThresholdRaised, ObjectCacheAccounts,
        DesignerPolicy). NotChecked, which says that a setting could not be read, is not one of them: what could not be checked is never
        hidden. Exceptions lists deliberate differences: a table with Check and at least one of WebApplication (its display name) and
        Setting (the name of the setting that the row is about), and an optional Reason that is only for the people who read the
        configuration. Designer is a table of the values that the SharePoint Designer settings of a web application are expected to have
        (AllowDesigner, AllowRevertFromTemplate, AllowMasterPageEditing, ShowURLStructure, AllowCreateDeclarativeWorkflow and
        AllowSavePublishDeclarativeWorkflow as $true or $false, RequiredDesignerVersion as a version such as 15.0.0.0). No expected value is
        assumed: without one the Designer settings are not judged.

        A bad value (a name that is not one of the checks, an exception without anything to narrow it, an exception that holds a key that is
        not known such as a misspelled WebApplication, a Designer setting that is not known or that has a value of another type) is
        reported in Messages and ignored, the exception as a whole: kept without that key it would apply to more than it was written for. It
        never stops a run. WebApplicationsStatus in ExclusionRules turns the whole check off.

        Returns Checks (the names of the checks), Disabled, Exceptions (Check, WebApplication, Setting, Reason; '' for a part that is not
        given), Designer (the expected values, in the order they were written), Record (what the run journal stores: the number of
        exceptions, the number of expected Designer values and the checks that are off, never a web application, an account or a reason)
        and Messages. See the wiki page Web-Applications.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .EXAMPLE
        $webApplicationSetting = Get-SPSWeatherWebApplicationSetting -Config $envCfg
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Config
    )

    $known = @('ListViewThresholdRaised', 'ObjectCacheAccounts', 'DesignerPolicy')
    $settingNames = @('Disabled', 'Exceptions', 'Designer')
    $exceptionKeys = @('Check', 'WebApplication', 'Setting', 'Reason')
    $designerBooleans = @('AllowDesigner', 'AllowRevertFromTemplate', 'AllowMasterPageEditing', 'ShowURLStructure', 'AllowCreateDeclarativeWorkflow', 'AllowSavePublishDeclarativeWorkflow')
    $designerTexts = @('RequiredDesignerVersion')
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        return "a value of type $($Raw.GetType().Name)"
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('WebApplications')
    if ($present) {
        $block = $Config['WebApplications']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("WebApplications must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    $designer = [ordered]@{}
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("WebApplications.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("WebApplications.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("WebApplications.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check that can be turned off ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Designer')) {
            $rawDesigner = $block['Designer']
            if ($rawDesigner -isnot [System.Collections.IDictionary]) {
                [void]$messages.Add("WebApplications.Designer must be a table of expected values (got $(Get-ShownValue -Raw $rawDesigner)); no Designer setting is judged.")
            }
            else {
                foreach ($key in @($rawDesigner.Keys)) {
                    $name = @(@($designerBooleans) + @($designerTexts) | Where-Object -FilterScript { $_ -ieq "$key" })[0]
                    $value = $rawDesigner[$key]
                    if (-not $name) {
                        [void]$messages.Add("WebApplications.Designer.$key is not a Designer setting that can be judged ($((@($designerBooleans) + @($designerTexts)) -join ', ')); it is ignored.")
                    }
                    elseif ($designerBooleans -contains $name) {
                        if ($value -is [System.Boolean]) { $designer[$name] = [System.Boolean]$value }
                        else { [void]$messages.Add("WebApplications.Designer.$name must be `$true or `$false (got $(Get-ShownValue -Raw $value)); it is ignored.") }
                    }
                    else {
                        $version = $null
                        if (($value -is [System.String]) -and ($value.Trim() -match '^[0-9]+(\.[0-9]+){1,3}$') -and [System.Version]::TryParse($value.Trim(), [ref]$version)) { $designer[$name] = $value.Trim() }
                        else { [void]$messages.Add("WebApplications.Designer.$name must be a version such as 15.0.0.0 (got $(Get-ShownValue -Raw $value)); it is ignored.") }
                    }
                }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("WebApplications.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            # @() makes a single table a list of one
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "WebApplications.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and WebApplication or Setting (got $(Get-ShownValue -Raw $item)); it is ignored.")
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
                foreach ($part in @('WebApplication', 'Setting', 'Reason')) {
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
                if ($text['WebApplication'].Length -eq 0 -and $text['Setting'].Length -eq 0) {
                    [void]$messages.Add("$label has no WebApplication or Setting to narrow it: use WebApplications.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{
                        Check          = $check
                        WebApplication = $text['WebApplication']
                        Setting        = $text['Setting']
                        Reason         = $text['Reason']
                    })
            }
        }
    }

    return [PSCustomObject]@{
        Checks     = @($known)
        Disabled   = @($disabled)
        Exceptions = @($exceptions)
        Designer   = $designer
        Record     = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{
                'WebApplications.Exceptions'     = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) }
                'WebApplications.DesignerValues' = [ordered]@{ value = $designer.Count; source = $(if ($designer.Count -gt 0) { 'config' } else { 'default' }) }
            }
            disabled   = @($disabled | ForEach-Object -Process { "WebApplications.$_" })
        }
        Messages   = @($messages)
    }
}
