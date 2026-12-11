function Get-SPSWebApplicationRow {
    <#
        .SYNOPSIS
        Judges the settings of the web applications against what Microsoft documents, and returns the rows of the web applications section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSWebApplicationFact. A
        web application with nothing to report gives a Verified row for each check that passed, and none for a check that was not judged.

        The checks (see the wiki page Web-Applications):
        ListViewThresholdRaised (warning): the list view threshold of a web application (MaxItemsPerThrottledOperation) is above the 5,000 that
        Microsoft documents, or its warning level is above the threshold. The row gives the value and the default.
        ObjectCacheAccounts (warning): the object cache accounts of a web application are not set as Microsoft asks: the Portal Super Reader is
        not set on a claims web application (the default account is not resolved there), the Super User and the Super Reader are the same
        account, or one of them has no user policy on the web application (Full Control for the Super User, Full Read, or Full Control, for the
        Super Reader). SPSWeather cannot tell whether a site uses a feature that needs the object cache, nor whether an account is used to log
        in: an exception covers a web application that does not use publishing. Each cause is a row of its own: the same account is the setting
        'portalsuperuseraccount and portalsuperreaderaccount', so that no two rows of a web application have the same check and setting, which
        is what the cockpit tells an item by.
        DesignerPolicy (information): a SharePoint Designer setting of a web application differs from the expected value that the configuration
        declares. No expected value is assumed. Central Administration is not judged: nobody customizes it with Designer.
        NotChecked (warning): the web applications, or a part of one, could not be read. It says what was not checked and cannot be turned off:
        what could not be read is never reported as having no problem.

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by web application and setting). Every row has the same
        columns. The rows are sorted by severity, then by check, web application and setting.

        Verified (information): what was judged and found fine, one row for each web application and check that passed (Throttling, ObjectCache,
        Designer, the setting of the row), so that a check that finds nothing is still counted. A check that is turned off says nothing, and a
        web application that has a finding for a check, or that could not be read for it, gets no Verified row for that check: an exception
        that drops a finding is a deliberate difference, not a pass.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherWebApplicationSetting.

        .PARAMETER Fact
        The result of Get-SPSWebApplicationFact.

        .EXAMPLE
        Get-SPSWebApplicationRow -Farm 'CONTENT' -Setting $webApplicationSetting -Fact $fact
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Setting,

        [Parameter()]
        [AllowNull()]
        $Fact
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherWebApplicationSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })
    $expected = $Setting.Designer
    $defaultThreshold = 5000
    $unreadAdvice = 'This is not a finding about the web application. Check that the account of the run can read it (a farm administrator can); the check is done again at the next run.'

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Test-SameText { param($Left, $Right) return ("$Left".Trim() -ieq "$Right".Trim()) }
    function Test-Enabled { param([string]$Check) return ($disabled -notcontains $Check) }
    function ConvertTo-Count {
        param($Raw)
        $number = [System.Int64]0
        if ($null -eq $Raw) { return $null }
        if ([System.Int64]::TryParse("$Raw".Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $number }
        return $null
    }

    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$WebApplication, [string]$SettingName, [string]$Detail, [string]$Recommendation)
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; WebApplication = $WebApplication; Setting = $SettingName; Detail = $Detail; Recommendation = $Recommendation })
    }
    $verified = New-Object -TypeName System.Collections.ArrayList
    function Add-Verified {
        param([string]$WebApplication, [string]$SettingName, [string]$Detail)
        [void]$verified.Add([PSCustomObject]@{ WebApplication = $WebApplication; Setting = $SettingName; Detail = $Detail })
    }
    function Add-NotChecked {
        param([string]$WebApplication, [string]$SettingName, [string]$Detail)
        Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication $WebApplication -SettingName $SettingName -Detail "$Detail`: the check was not done." -Recommendation $unreadAdvice
    }

    if ($null -eq $Fact) { return @() }
    $factError = "$(Get-Value -Object $Fact -Name 'Error')".Trim()
    if ($factError) {
        Add-NotChecked -WebApplication '' -SettingName '' -Detail "The web applications of the farm could not be read ($factError)"
    }
    else {
        foreach ($app in @(Get-Value -Object $Fact -Name 'WebApplications' | Where-Object -FilterScript { $null -ne $_ })) {
            $name = "$(Get-Value -Object $app -Name 'Name')"
            $isCentralAdministration = (Get-Value -Object $app -Name 'IsCentralAdministration') -eq $true
            $claims = (Get-Value -Object $app -Name 'Claims') -eq $true

            # The list view threshold
            if (Test-Enabled -Check 'ListViewThresholdRaised') {
                $before = $findings.Count
                $judged = $false
                $throttleError = "$(Get-Value -Object $app -Name 'ThrottleError')".Trim()
                $throttle = Get-Value -Object $app -Name 'Throttle'
                $threshold = ConvertTo-Count -Raw (Get-Value -Object $throttle -Name 'Threshold')
                $warning = ConvertTo-Count -Raw (Get-Value -Object $throttle -Name 'WarningLevel')
                if ($throttleError) { Add-NotChecked -WebApplication $name -SettingName 'Throttling' -Detail "The throttling settings of '$name' could not be read ($throttleError)" }
                elseif ($null -eq $threshold -or $null -eq $warning) { Add-NotChecked -WebApplication $name -SettingName 'Throttling' -Detail "The list view threshold or its warning level of '$name' is not a number" }
                else {
                    $judged = $true
                    if ($threshold -gt $defaultThreshold) {
                        Add-Finding -Check 'ListViewThresholdRaised' -Severity 'warn' -WebApplication $name -SettingName 'MaxItemsPerThrottledOperation' `
                            -Detail "The list view threshold of '$name' is $threshold, above the $defaultThreshold that Microsoft documents (MaxItemsPerThrottledOperation)." `
                            -Recommendation 'Microsoft says that a threshold can be exceeded to meet a need, and that exceeding it might affect the performance of the farm and the effective value of other limits. Keep the value if the raise is deliberate and add an exception for this web application. SPSWeather never changes a setting.'
                    }
                    if ($warning -gt $threshold) {
                        Add-Finding -Check 'ListViewThresholdRaised' -Severity 'warn' -WebApplication $name -SettingName 'MaxItemsPerThrottledOperationWarningLevel' `
                            -Detail "The warning level of '$name' is $warning, above its list view threshold of $threshold (MaxItemsPerThrottledOperationWarningLevel)." `
                            -Recommendation 'By default the warning level is under the threshold (3000 and 5000). Set it under the threshold, or add an exception for this web application if it is deliberate. SPSWeather never changes a setting.'
                    }
                }
                if ($judged -and $findings.Count -eq $before) {
                    Add-Verified -WebApplication $name -SettingName 'Throttling' -Detail "The list view threshold of '$name' is $threshold, not above the $defaultThreshold that Microsoft documents, and its warning level of $warning is not above the threshold."
                }
            }

            # The object cache accounts
            if (Test-Enabled -Check 'ObjectCacheAccounts') {
                $before = $findings.Count
                $judged = $false
                $statements = New-Object -TypeName System.Collections.ArrayList
                $cacheError = "$(Get-Value -Object $app -Name 'ObjectCacheError')".Trim()
                $cache = Get-Value -Object $app -Name 'ObjectCache'
                if ($cacheError) { Add-NotChecked -WebApplication $name -SettingName 'ObjectCache' -Detail "The object cache accounts of '$name' could not be read ($cacheError)" }
                elseif ($null -eq $cache) { Add-NotChecked -WebApplication $name -SettingName 'ObjectCache' -Detail "The object cache accounts of '$name' could not be read" }
                else {
                    $judged = $true
                    $user = "$(Get-Value -Object $cache -Name 'SuperUser')".Trim()
                    $reader = "$(Get-Value -Object $cache -Name 'SuperReader')".Trim()
                    $userPolicy = @(Get-Value -Object $cache -Name 'SuperUserPolicy' | Where-Object -FilterScript { $_ } | ForEach-Object -Process { "$_" })
                    $readerPolicy = @(Get-Value -Object $cache -Name 'SuperReaderPolicy' | Where-Object -FilterScript { $_ } | ForEach-Object -Process { "$_" })
                    $source = 'See the Microsoft page Configure object cache user accounts in SharePoint Server.'
                    $notSure = 'SPSWeather cannot tell whether a site of this web application uses a feature that needs the object cache: add an exception if none does.'
                    if ($claims -and $reader.Length -eq 0) {
                        Add-Finding -Check 'ObjectCacheAccounts' -Severity 'warn' -WebApplication $name -SettingName 'portalsuperreaderaccount' `
                            -Detail "'$name' uses claims authentication and its Portal Super Reader is not set. The default account, NT Authority\Local Service, is not correctly resolved in claims authentication (portalsuperreaderaccount)." `
                            -Recommendation "Set the property portalsuperreaderaccount of the web application to a Portal Super Reader account that has a Full Read user policy; without it, a site that uses the publishing infrastructure, metadata navigation, the Content Query Web Part or navigation gets Access Denied, even for the site administrator. $notSure $source"
                    }
                    if ($reader.Length -gt 0 -and (Test-SameText -Left $user -Right $reader)) {
                        Add-Finding -Check 'ObjectCacheAccounts' -Severity 'warn' -WebApplication $name -SettingName 'portalsuperuseraccount and portalsuperreaderaccount' `
                            -Detail "The Portal Super User and the Portal Super Reader of '$name' are the same account ($user)." `
                            -Recommendation "Microsoft asks for two separate accounts, which are never used to log in to the site. Give the web application a Portal Super Reader of its own. $source"
                    }
                    if ($user.Length -gt 0 -and $userPolicy -notcontains 'FullControl') {
                        Add-Finding -Check 'ObjectCacheAccounts' -Severity 'warn' -WebApplication $name -SettingName 'portalsuperuseraccount' `
                            -Detail "The Portal Super User of '$name' ($user) has no Full Control user policy on the web application." `
                            -Recommendation "Add the account to the user policy of the web application, for all zones, with Full Control, written as the User Name column of the policy shows it. $source"
                    }
                    if ($reader.Length -gt 0 -and $readerPolicy -notcontains 'FullRead' -and $readerPolicy -notcontains 'FullControl') {
                        Add-Finding -Check 'ObjectCacheAccounts' -Severity 'warn' -WebApplication $name -SettingName 'portalsuperreaderaccount' `
                            -Detail "The Portal Super Reader of '$name' ($reader) has no Full Read user policy on the web application." `
                            -Recommendation "Add the account to the user policy of the web application, for all zones, with Full Read, written as the User Name column of the policy shows it. $source"
                    }
                    if ($user.Length -gt 0) { [void]$statements.Add("the Portal Super User $user has a Full Control user policy") }
                    if ($reader.Length -gt 0) {
                        $readerRight = if ($readerPolicy -contains 'FullRead') { 'a Full Read user policy' } else { 'a Full Control user policy, which is enough for a reader' }
                        $apart = if ($user.Length -gt 0) { ' and is not the Portal Super User' } else { '' }
                        [void]$statements.Add("the Portal Super Reader $reader has $readerRight$apart")
                    }
                    if ($user.Length -eq 0 -and $reader.Length -eq 0) { [void]$statements.Add('no object cache account is set, which is fine for a web application that does not use claims authentication (the defaults apply)') }
                }
                if ($judged -and $findings.Count -eq $before) {
                    Add-Verified -WebApplication $name -SettingName 'ObjectCache' -Detail "The object cache accounts of '$name' are set as Microsoft asks: $($statements -join ', and ')."
                }
            }

            # The SharePoint Designer settings, against the values that the configuration expects
            if ((Test-Enabled -Check 'DesignerPolicy') -and $null -ne $expected -and @($expected.Keys).Count -gt 0 -and -not $isCentralAdministration) {
                $before = $findings.Count
                $judged = $false
                $designerError = "$(Get-Value -Object $app -Name 'DesignerError')".Trim()
                $designer = Get-Value -Object $app -Name 'Designer'
                if ($designerError) { Add-NotChecked -WebApplication $name -SettingName 'Designer' -Detail "The SharePoint Designer settings of '$name' could not be read ($designerError)" }
                elseif ($null -eq $designer) { Add-NotChecked -WebApplication $name -SettingName 'Designer' -Detail "The SharePoint Designer settings of '$name' could not be read" }
                else {
                    $judged = $true
                    foreach ($key in @($expected.Keys)) {
                        $want = $expected[$key]
                        $have = Get-Value -Object $designer -Name $key
                        if ($null -eq $have -or "$have".Trim().Length -eq 0) { Add-NotChecked -WebApplication $name -SettingName $key -Detail "The SharePoint Designer setting $key of '$name' could not be read"; continue }
                        if ($want -is [System.Boolean]) {
                            # A text such as 'False' is not turned into a Boolean by a cast ('False' is a text that is not empty): it is read as what it says
                            $haveBoolean = $null
                            if ($have -is [System.Boolean]) { $haveBoolean = $have }
                            elseif ("$have".Trim() -match '^(?i:true|false)$') { $haveBoolean = ("$have".Trim() -ieq 'true') }
                            if ($null -eq $haveBoolean) { Add-NotChecked -WebApplication $name -SettingName $key -Detail "The SharePoint Designer setting $key of '$name' ('$have') is not true or false"; continue }
                            $different = ($haveBoolean -ne $want)
                        }
                        else {
                            $haveVersion = $null
                            $wantVersion = $null
                            if ([System.Version]::TryParse("$have".Trim(), [ref]$haveVersion) -and [System.Version]::TryParse("$want".Trim(), [ref]$wantVersion)) {
                                $different = ((New-Object -TypeName System.Version -ArgumentList $haveVersion.Major, ($haveVersion.Minor), ([System.Math]::Max($haveVersion.Build, 0)), ([System.Math]::Max($haveVersion.Revision, 0))) -ne (New-Object -TypeName System.Version -ArgumentList $wantVersion.Major, ($wantVersion.Minor), ([System.Math]::Max($wantVersion.Build, 0)), ([System.Math]::Max($wantVersion.Revision, 0))))
                            }
                            else { $different = -not (Test-SameText -Left $have -Right $want) }
                        }
                        if ($different) {
                            Add-Finding -Check 'DesignerPolicy' -Severity 'info' -WebApplication $name -SettingName $key `
                                -Detail "The SharePoint Designer setting $key of '$name' is $have, and the configuration expects $want (WebApplications.Designer)." -Recommendation ''
                        }
                    }
                }
                if ($judged -and $findings.Count -eq $before) {
                    Add-Verified -WebApplication $name -SettingName 'Designer' -Detail "The SharePoint Designer settings of '$name' are the ones that the configuration expects ($(@($expected.Keys | Sort-Object) -join ', '))."
                }
            }
        }
    }

    # The exceptions: by web application and by setting. What could not be checked is never hidden
    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        $drop = $false
        if ($finding.Check -ne 'NotChecked') {
            foreach ($exception in @($exceptions | Where-Object -FilterScript { $_.Check -ieq $finding.Check })) {
                if ($exception.WebApplication.Length -gt 0 -and -not (Test-SameText -Left $exception.WebApplication -Right $finding.WebApplication)) { continue }
                if ($exception.Setting.Length -gt 0 -and -not (Test-SameText -Left $exception.Setting -Right $finding.Setting)) { continue }
                $drop = $true
                break
            }
        }
        if ($drop) { continue }
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                WebApplication = $finding.WebApplication
                Check          = $finding.Check
                Setting        = $finding.Setting
                Detail         = $finding.Detail
                Recommendation = $finding.Recommendation
                IsInfo         = $true
            })
    }
    foreach ($item in $verified) {
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                WebApplication = $item.WebApplication
                Check          = 'Verified'
                Setting        = $item.Setting
                Detail         = $item.Detail
                Recommendation = ''
                IsInfo         = $true
            })
    }
    $rank = { if ($_.Recommendation) { 0 } else { 1 } }
    return @($rows | Sort-Object -Property @{ Expression = $rank }, @{ Expression = { $_.Check } }, @{ Expression = { $_.WebApplication } }, @{ Expression = { $_.Setting } })
}
