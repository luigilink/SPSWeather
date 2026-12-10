function Get-SPSWeatherVersionBaselineSetting {
    <#
        .SYNOPSIS
        Resolves the optional VersionBaseline block of the configuration: the checks of the version baseline that are turned off, the
        exceptions, the warning time before an end of support, the age at which the baseline file is old, and the lowest severity of a CVE
        that is judged.

        .DESCRIPTION
        The only place that reads the VersionBaseline block, so that the values a run uses and the ones its journal shows cannot drift
        apart. The check is on by default. Disabled lists the checks to turn off (LifecycleEnded, LifecycleEnding, AdvisoryNotFixed,
        BuildOutOfSupport, BuildSupportEnding, BelowMinimum, NotInBaseline, BaselineStale). NotChecked, which says that a version could not
        be read, is not one of them: what could not be checked is never hidden. A check that is turned off also stops saying that its
        subject is fine. Exceptions lists deliberate differences: a table with Check, at least one of Target (the Id of a CVE, of a
        lifecycle entry or of a minimum), Product (Windows Server, .NET Framework, SharePoint Server, Workflow Manager client, SQL Server, or
        the Name of an application that the baseline file declares) and Server, and an optional Reason that is only for the people who read the configuration. An exception that holds a key that is not known (a
        misspelled Server, for instance) is ignored as a whole: kept without that key it would apply to every server.

        WarnBeforeEndDays (90 by default) is how many days before the end of support a warning starts. StaleAfterDays (60 by default) is
        the age of the baseline file after which a warning says that it may be out of date. MinSeverity (Critical by default, or
        Important, Moderate, Low) is the lowest severity of a CVE that is judged: below it a CVE is not reported and not said to be fixed.

        A bad value is reported in Messages and ignored: it never stops a run. VersionBaselineStatus in ExclusionRules turns the whole
        check off.

        Returns Checks, Disabled, Exceptions (Check, Target, Product, Server, Reason; '' for a part that is not given), WarnBeforeEndDays,
        StaleAfterDays, MinSeverity, Record (what the run journal stores: the number of exceptions and the two delays, never a server or a
        CVE) and Messages. See the wiki page Version-Baseline.

        .PARAMETER Config
        The environment configuration (hashtable loaded from the .psd1).

        .PARAMETER DeclaredProduct
        The applications that the baseline file declares (Products of Get-SPSVersionBaselineData, each with a Key and a Name), so that an exception
        can name one of them as its Product. Without it, and without ConfigFolder, only the products that SPSWeather judges by itself are known.

        .PARAMETER ConfigFolder
        The folder that holds the baseline files (the Config folder of SPSWeather): the applications that they declare are read from it, when
        DeclaredProduct is not given. Only their names are used here: what is wrong with the files is said when the versions are checked, and a
        file that cannot be read declares nothing.

        .EXAMPLE
        $versionBaselineSetting = Get-SPSWeatherVersionBaselineSetting -Config $envCfg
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
        $DeclaredProduct,

        [Parameter()]
        [AllowNull()]
        [System.String]
        $ConfigFolder
    )

    if (-not $PSBoundParameters.ContainsKey('DeclaredProduct') -and -not [string]::IsNullOrEmpty($ConfigFolder)) {
        try {
            $declared = Get-SPSVersionBaselineData -ConfigFolder $ConfigFolder
            if (-not $declared.Error) { $DeclaredProduct = @($declared.Baseline.Products) }
        }
        catch { $DeclaredProduct = $null }
    }

    $known = @('LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding', 'BelowMinimum', 'NotInBaseline', 'BaselineStale')
    $settingNames = @('Disabled', 'Exceptions', 'WarnBeforeEndDays', 'StaleAfterDays', 'MinSeverity')
    $exceptionKeys = @('Check', 'Target', 'Product', 'Server', 'Reason')
    $severities = @('Critical', 'Important', 'Moderate', 'Low')
    $products = @(
        [PSCustomObject]@{ Key = 'WindowsServer'; Name = 'Windows Server' }
        [PSCustomObject]@{ Key = 'DotNetFramework'; Name = '.NET Framework' }
        [PSCustomObject]@{ Key = 'SharePointServer'; Name = 'SharePoint Server' }
        [PSCustomObject]@{ Key = 'WorkflowManagerClient'; Name = 'Workflow Manager client' }
        [PSCustomObject]@{ Key = 'SqlServer'; Name = 'SQL Server' }
    )
    # The loader never lets an application take the key or the name of those: a name is the one of a single product
    $products += @($DeclaredProduct | Where-Object -FilterScript { $null -ne $_ -and $_.PSObject.Properties['Key'] -and $_.PSObject.Properties['Name'] -and "$($_.Key)".Trim() -and "$($_.Name)".Trim() } | ForEach-Object -Process { [PSCustomObject]@{ Key = "$($_.Key)".Trim(); Name = "$($_.Name)".Trim() } })
    $messages = New-Object -TypeName System.Collections.ArrayList

    function Get-ShownValue {
        param($Raw)
        if ($null -eq $Raw) { return '$null' }
        if ($Raw -is [System.String]) { return "'$Raw'" }
        if ($Raw -is [System.ValueType] -and $Raw.GetType().IsPrimitive) { return "$Raw" }
        return "a value of type $($Raw.GetType().Name)"
    }

    # A whole number from Minimum to Maximum, given as a number or as a text; $null when it is neither
    function ConvertTo-BoundedInteger {
        param($Raw, [int]$Minimum, [int]$Maximum)
        $number = $null
        if ($Raw -is [System.Int32] -or $Raw -is [System.Int64] -or $Raw -is [System.Int16] -or $Raw -is [System.Byte]) { $number = [System.Int64]$Raw }
        elseif (($Raw -is [System.Double] -or $Raw -is [System.Decimal]) -and $Raw -ge $Minimum -and $Raw -le $Maximum -and [System.Math]::Floor($Raw) -eq $Raw) { $number = [System.Int64]$Raw }
        elseif ($Raw -is [System.String]) {
            $parsed = [System.Int64]0
            if ([System.Int64]::TryParse($Raw.Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { $number = $parsed }
        }
        if ($null -ne $number -and $number -ge $Minimum -and $number -le $Maximum) { return [System.Int32]$number }
        return $null
    }

    $block = $null
    $present = ($null -ne $Config) -and ($Config -is [System.Collections.IDictionary]) -and $Config.Contains('VersionBaseline')
    if ($present) {
        $block = $Config['VersionBaseline']
        if ($block -isnot [System.Collections.IDictionary]) {
            [void]$messages.Add("VersionBaseline must be a table of settings (got $(Get-ShownValue -Raw $block)); the defaults are used.")
            $block = $null
        }
    }

    $disabled = New-Object -TypeName System.Collections.ArrayList
    $exceptions = New-Object -TypeName System.Collections.ArrayList
    $warnDays = 90
    $staleDays = 60
    $minSeverity = 'Critical'
    $warnFromConfig = $false
    $staleFromConfig = $false
    if ($null -ne $block) {
        foreach ($key in @($block.Keys)) {
            if ($settingNames -notcontains "$key") {
                [void]$messages.Add("VersionBaseline.$key is not a known setting and is ignored (the settings are: $($settingNames -join ', ')).")
            }
        }

        foreach ($delay in @(@{ Name = 'WarnBeforeEndDays'; Min = 0; Max = 3650 }, @{ Name = 'StaleAfterDays'; Min = 1; Max = 3650 })) {
            if (-not $block.Contains($delay.Name)) { continue }
            $number = ConvertTo-BoundedInteger -Raw $block[$delay.Name] -Minimum $delay.Min -Maximum $delay.Max
            if ($null -eq $number) {
                $default = if ($delay.Name -eq 'WarnBeforeEndDays') { $warnDays } else { $staleDays }
                [void]$messages.Add("VersionBaseline.$($delay.Name) must be a whole number of days from $($delay.Min) to $($delay.Max) (got $(Get-ShownValue -Raw $block[$delay.Name])); the default $default is used.")
            }
            elseif ($delay.Name -eq 'WarnBeforeEndDays') { $warnDays = $number; $warnFromConfig = $true }
            else { $staleDays = $number; $staleFromConfig = $true }
        }

        if ($block.Contains('MinSeverity')) {
            $rawSeverity = $block['MinSeverity']
            $name = if ($rawSeverity -is [System.String]) { @($severities | Where-Object -FilterScript { $_ -ieq $rawSeverity.Trim() })[0] } else { $null }
            if ($name) { $minSeverity = $name }
            else { [void]$messages.Add("VersionBaseline.MinSeverity must be one of $($severities -join ', ') (got $(Get-ShownValue -Raw $rawSeverity)); the default $minSeverity is used.") }
        }

        if ($block.Contains('Disabled')) {
            $rawDisabled = $block['Disabled']
            if ($rawDisabled -is [System.String]) { $rawDisabled = @($rawDisabled) }
            if (($null -eq $rawDisabled) -or ($rawDisabled -is [System.Collections.IDictionary]) -or ($rawDisabled -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("VersionBaseline.Disabled must be a list of check names (got $(Get-ShownValue -Raw $rawDisabled)); no check is turned off.")
                $rawDisabled = @()
            }
            foreach ($item in @($rawDisabled)) {
                $name = if ($item -is [System.String]) { @($known | Where-Object -FilterScript { $_ -ieq $item.Trim() })[0] } else { $null }
                if ($name) {
                    if ($disabled -notcontains $name) { [void]$disabled.Add($name) }
                }
                else { [void]$messages.Add("VersionBaseline.Disabled holds $(Get-ShownValue -Raw $item), which is not the name of a check that can be turned off ($($known -join ', ')); it is ignored.") }
            }
        }

        if ($block.Contains('Exceptions')) {
            $rawExceptions = $block['Exceptions']
            # A single table is a list of one
            if ($rawExceptions -is [System.Collections.IDictionary]) { $rawExceptions = @($rawExceptions) }
            if (($null -eq $rawExceptions) -or ($rawExceptions -is [System.String]) -or ($rawExceptions -isnot [System.Collections.IEnumerable])) {
                [void]$messages.Add("VersionBaseline.Exceptions must be a list of tables (got $(Get-ShownValue -Raw $rawExceptions)); there is no exception.")
                $rawExceptions = @()
            }
            $position = 0
            foreach ($item in @($rawExceptions)) {
                $position++
                $label = "VersionBaseline.Exceptions[$position]"
                if ($item -isnot [System.Collections.IDictionary]) {
                    [void]$messages.Add("$label must be a table with Check and Target, Product or Server (got $(Get-ShownValue -Raw $item)); it is ignored.")
                    continue
                }
                # A key that is not known is most often a misspelled one: the exception would lose the part that narrows it and apply to every server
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
                foreach ($part in @('Target', 'Product', 'Server', 'Reason')) {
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

                if ($text['Product'].Length -gt 0) {
                    # The name of an application can be the key of another one: an exception that fits two products would hide the findings of the wrong one
                    $matched = @($products | Where-Object -FilterScript { $_.Key -ieq $text['Product'] -or $_.Name -ieq $text['Product'] })
                    $distinct = @($matched | Group-Object -Property { $_.Key.ToLowerInvariant() } | Sort-Object -Property { $matched.IndexOf($_.Group[0]) })
                    if ($distinct.Count -gt 1) {
                        [void]$messages.Add("$label.Product '$($text['Product'])' is the key or the name of more than one product ($(($distinct | ForEach-Object -Process { "$($_.Group[0].Name) ($($_.Group[0].Key))" }) -join ', ')); the exception is ignored.")
                        continue
                    }
                    $product = $matched[0]
                    if ($null -eq $product) {
                        [void]$messages.Add("$label.Product must be one of $(($products | ForEach-Object -Process { $_.Name }) -join ', ') (got '$($text['Product'])'); the exception is ignored.")
                        continue
                    }
                    $text['Product'] = $product.Name
                }
                if ($text['Target'].Length -eq 0 -and $text['Product'].Length -eq 0 -and $text['Server'].Length -eq 0) {
                    [void]$messages.Add("$label has no Target, Product or Server to narrow it: use VersionBaseline.Disabled to turn the check $check off; the exception is ignored.")
                    continue
                }
                [void]$exceptions.Add([PSCustomObject][ordered]@{
                        Check   = $check
                        Target  = $text['Target']
                        Product = $text['Product']
                        Server  = $text['Server']
                        Reason  = $text['Reason']
                    })
            }
        }
    }

    return [PSCustomObject]@{
        Checks            = @($known)
        Disabled          = @($disabled)
        Exceptions        = @($exceptions)
        WarnBeforeEndDays = $warnDays
        StaleAfterDays    = $staleDays
        MinSeverity       = $minSeverity
        Record            = [PSCustomObject][ordered]@{
            thresholds = [PSCustomObject][ordered]@{
                'VersionBaseline.Exceptions'        = [ordered]@{ value = $exceptions.Count; source = $(if ($exceptions.Count -gt 0) { 'config' } else { 'default' }) }
                'VersionBaseline.WarnBeforeEndDays' = [ordered]@{ value = $warnDays; source = $(if ($warnFromConfig) { 'config' } else { 'default' }) }
                'VersionBaseline.StaleAfterDays'    = [ordered]@{ value = $staleDays; source = $(if ($staleFromConfig) { 'config' } else { 'default' }) }
            }
            disabled   = @($disabled | ForEach-Object -Process { "VersionBaseline.$_" })
        }
        Messages          = @($messages)
    }
}
