# Tests of the judge of the web applications check (#166): Get-SPSWebApplicationRow. Pure: a fact and a setting in, rows out. What it must get right: the list
# view threshold against the 5,000 that Microsoft documents, a warning level above the threshold, the object cache accounts of a claims web application and the
# policy of each account (found by the type of its role), the Designer values that the configuration expects and never one that it does not, Central
# Administration left out of the Designer check, and what could not be read (never a clean result).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Designer {
        param($Overrides = @{})
        $values = [ordered]@{ AllowDesigner = $false; AllowRevertFromTemplate = $false; AllowMasterPageEditing = $false; ShowURLStructure = $false; AllowCreateDeclarativeWorkflow = $false; AllowSavePublishDeclarativeWorkflow = $false; RequiredDesignerVersion = '15.0.0.0' }
        foreach ($key in $Overrides.Keys) { $values[$key] = $Overrides[$key] }
        [PSCustomObject]$values
    }
    # A web application as it is on the lab: claims, the default throttling, both object cache accounts set and with their policy, Designer off
    function script:New-WebApp {
        param([string]$Name = 'SharePoint', [bool]$Claims = $true, [bool]$CentralAdministration = $false, $Threshold = 5000, $WarningLevel = 3000,
            [string]$User = 'i:0#.w|contoso\svcsuper', [string]$Reader = 'i:0#.w|contoso\svcreader', $UserPolicy = @('FullControl'), $ReaderPolicy = @('FullRead'), $Designer = $null,
            [string]$ThrottleError = '', [string]$ObjectCacheError = '', [string]$DesignerError = '', [switch]$NoThrottle, [switch]$NoObjectCache, [switch]$NoDesigner)
        [PSCustomObject]@{
            Name                    = $Name
            IsCentralAdministration = $CentralAdministration
            Claims                  = $Claims
            Throttle                = $(if ($NoThrottle) { $null } else { [PSCustomObject]@{ Threshold = $Threshold; WarningLevel = $WarningLevel } })
            ThrottleError           = $ThrottleError
            ObjectCache             = $(if ($NoObjectCache) { $null } else { [PSCustomObject]@{ SuperUser = $User; SuperReader = $Reader; SuperUserPolicy = @($UserPolicy); SuperReaderPolicy = @($ReaderPolicy) } })
            ObjectCacheError        = $ObjectCacheError
            Designer                = $(if ($NoDesigner) { $null } elseif ($null -ne $Designer) { $Designer } else { New-Designer })
            DesignerError           = $DesignerError
        }
    }
    function script:New-Fact {
        param($WebApplications = $null, [string]$Error = '')
        if ($null -eq $WebApplications) { $WebApplications = @((New-WebApp)) }
        [PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @($WebApplications); Error = $Error }
    }
    # The findings, as the other tests count them: the Verified rows (what passed) are asked for with -IncludeVerified
    function script:Invoke-Judge {
        param($Fact = $null, $Config = $null, [switch]$IncludeVerified)
        if ($null -eq $Fact) { $Fact = New-Fact }
        $setting = Get-SPSWeatherWebApplicationSetting -Config $Config
        $found = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; F = $Fact } {
            param($S, $F)
            @(Get-SPSWebApplicationRow -Farm 'CONTENT' -Setting $S -Fact $F)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        if (-not $IncludeVerified) { $list = @($list | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
        , $list
    }
    function script:Select-Rows {
        param($Rows, [string]$Check = '', [string]$WebApplication = '', [string]$Setting = '')
        $found = @($Rows | Where-Object -FilterScript { ($Check -eq '' -or $_.Check -eq $Check) -and ($WebApplication -eq '' -or $_.WebApplication -eq $WebApplication) -and ($Setting -eq '' -or $_.Setting -eq $Setting) })
        , $found
    }
    function script:Get-Config { param($Block) @{ WebApplications = $Block } }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWebApplicationRow: a web application with nothing to say' {
    It 'adds no finding: the lab, a claims web application with the defaults and both accounts set, and Central Administration' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'SharePoint Central Administration v4' -Claims $false -CentralAdministration $true -User '' -Reader '' -UserPolicy @() -ReaderPolicy @()), (New-WebApp)))
        $rows.Count | Should -Be 0
    }

    It 'adds no row for no web application, no fact, or a fact with nothing in it' {
        (Invoke-Judge -Fact (New-Fact -WebApplications @(New-WebApp | Select-Object -First 0))).Count | Should -Be 0
        $rows = InModuleScope SPSWeather.Common { @(Get-SPSWebApplicationRow -Farm 'C' -Setting (Get-SPSWeatherWebApplicationSetting -Config $null) -Fact $null) }
        $rows.Count | Should -Be 0
        $rows = InModuleScope SPSWeather.Common { @(Get-SPSWebApplicationRow -Farm 'C' -Setting $null -Fact ([PSCustomObject]@{ WebApplications = @() })) }
        $rows.Count | Should -Be 0
    }
}

Describe 'Get-SPSWebApplicationRow: the list view threshold' {
    It 'is not reported at the 5,000 that Microsoft documents, and is reported from 5,001 with the value and the default' {
        (Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 5000)))).Count | Should -Be 0
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 5001 -WarningLevel 3000)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ListViewThresholdRaised'
        $rows[0].Setting | Should -Be 'MaxItemsPerThrottledOperation'
        $rows[0].WebApplication | Should -Be 'SharePoint'
        $rows[0].Detail | Should -Be "The list view threshold of 'SharePoint' is 5001, above the 5000 that Microsoft documents (MaxItemsPerThrottledOperation)."
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'says what Microsoft says of exceeding a threshold, and that a deliberate raise is an exception, and that no setting is ever changed' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 20000 -WarningLevel 15000)))
        $rows[0].Recommendation | Should -Match 'exceeding it might affect the performance of the farm and the effective value of other limits'
        $rows[0].Recommendation | Should -Match 'add an exception for this web application'
        $rows[0].Recommendation | Should -Match 'SPSWeather never changes a setting'
    }

    It 'reports a warning level above the threshold of its own web application, with the threshold' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 5000 -WarningLevel 6000)))
        $rows.Count | Should -Be 1
        $rows[0].Setting | Should -Be 'MaxItemsPerThrottledOperationWarningLevel'
        $rows[0].Detail | Should -Be "The warning level of 'SharePoint' is 6000, above its list view threshold of 5000 (MaxItemsPerThrottledOperationWarningLevel)."
        $rows[0].Recommendation | Should -Match 'the warning level is under the threshold \(3000 and 5000\)'
    }

    It 'does not report a warning level at or under its threshold, whatever the threshold (<Name>)' -ForEach @(
        @{ Name = 'equal'; Threshold = 5000; Warning = 5000 }
        @{ Name = 'under'; Threshold = 5000; Warning = 1 }
        @{ Name = 'a raised threshold with a warning level under it'; Threshold = 20000; Warning = 15000 }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold $Threshold -WarningLevel $Warning)))
        (Select-Rows $rows -Setting 'MaxItemsPerThrottledOperationWarningLevel').Count | Should -Be 0
    }

    It 'reports both, in two rows, when the threshold is raised and the warning level is above it' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 20000 -WarningLevel 25000)))
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.Setting } | Sort-Object) | Should -Be @('MaxItemsPerThrottledOperation', 'MaxItemsPerThrottledOperationWarningLevel')
    }

    It 'judges Central Administration too, and each web application on its own' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'CA' -CentralAdministration $true -Claims $false -User '' -Reader '' -Threshold 9000), (New-WebApp -Name 'Intranet'), (New-WebApp -Name 'Archive' -Threshold 30000)))
        @($rows | ForEach-Object -Process { $_.WebApplication } | Sort-Object) | Should -Be @('Archive', 'CA')
    }

    It 'reads a threshold that is a text of a number, and says it is not a number when it is not (<Name>)' -ForEach @(
        @{ Name = 'a text of a number'; Threshold = '20000'; Count = 1; Check = 'ListViewThresholdRaised' }
        @{ Name = 'a text that is not a number'; Threshold = 'many'; Count = 1; Check = 'NotChecked' }
        @{ Name = 'a text with a thousands separator'; Threshold = '20,000'; Count = 1; Check = 'NotChecked' }
        @{ Name = 'a null'; Threshold = $null; Count = 1; Check = 'NotChecked' }
        @{ Name = 'a Boolean'; Threshold = $true; Count = 1; Check = 'NotChecked' }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Threshold $Threshold)))
        $rows.Count | Should -Be $Count
        $rows[0].Check | Should -Be $Check
    }

    It 'gives a NotChecked row, with the reason, when the throttling settings could not be read, and judges the other parts' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -ThrottleError 'access denied' -NoThrottle -User 'x' -Reader 'x')))
        $notChecked = Select-Rows $rows -Check 'NotChecked'
        $notChecked.Count | Should -Be 1
        $notChecked[0].Setting | Should -Be 'Throttling'
        $notChecked[0].Detail | Should -Be "The throttling settings of 'SharePoint' could not be read (access denied): the check was not done."
        $notChecked[0].Recommendation | Should -Match 'not a finding about the web application'
        (Select-Rows $rows -Check 'ObjectCacheAccounts').Count | Should -BeGreaterThan 0
    }

    It 'is not judged, and not told as unread, when ListViewThresholdRaised is turned off' {
        $config = Get-Config @{ Disabled = @('ListViewThresholdRaised') }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 99999), (New-WebApp -Name 'B' -ThrottleError 'denied' -NoThrottle)))
        $rows.Count | Should -Be 0
    }
}

Describe 'Get-SPSWebApplicationRow: the object cache accounts' {
    It 'reports a claims web application whose Portal Super Reader is not set, and says why it matters and that it cannot tell whether a site uses the object cache' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Reader '' -ReaderPolicy @())))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ObjectCacheAccounts'
        $rows[0].Setting | Should -Be 'portalsuperreaderaccount'
        $rows[0].Detail | Should -Match "'SharePoint' uses claims authentication and its Portal Super Reader is not set"
        $rows[0].Detail | Should -Match 'NT Authority\\Local Service, is not correctly resolved in claims authentication'
        $rows[0].Recommendation | Should -Match 'Access Denied, even for the site administrator'
        $rows[0].Recommendation | Should -Match 'cannot tell whether a site of this web application uses a feature that needs the object cache'
        $rows[0].Recommendation | Should -Match 'Configure object cache user accounts in SharePoint Server'
    }

    It 'does not report a classic web application whose Portal Super Reader is not set: the default account resolves there, and its Super User and Reader that are not set are not judged' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Claims $false -User '' -Reader '' -UserPolicy @() -ReaderPolicy @())))
        $rows.Count | Should -Be 0
    }

    It 'does not report a Super User that is not set, on a claims web application: the default account is the one of the system' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -User '' -UserPolicy @())))
        $rows.Count | Should -Be 0
    }

    It 'reports the same account for the Super User and the Super Reader, whatever the case' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -User 'i:0#.w|contoso\svc' -Reader 'I:0#.W|CONTOSO\SVC' -UserPolicy @('FullControl') -ReaderPolicy @('FullRead'))))
        $rows.Count | Should -Be 1
        $rows[0].Setting | Should -Be 'portalsuperuseraccount and portalsuperreaderaccount'
        $rows[0].Detail | Should -Be "The Portal Super User and the Portal Super Reader of 'SharePoint' are the same account (i:0#.w|contoso\svc)."
        $rows[0].Recommendation | Should -Match 'two separate accounts, which are never used to log in to the site'
    }

    It 'reports a Super User that has no Full Control user policy (<Name>)' -ForEach @(
        @{ Name = 'no policy'; Policy = @() }
        @{ Name = 'a Full Read policy only'; Policy = @('FullRead') }
        @{ Name = 'a deny policy'; Policy = @('DenyWrite') }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -UserPolicy $Policy)))
        $rows.Count | Should -Be 1
        $rows[0].Setting | Should -Be 'portalsuperuseraccount'
        $rows[0].Detail | Should -Be "The Portal Super User of 'SharePoint' (i:0#.w|contoso\svcsuper) has no Full Control user policy on the web application."
        $rows[0].Recommendation | Should -Match 'with Full Control, written as the User Name column of the policy shows it'
    }

    It 'reports a Super Reader that has neither a Full Read nor a Full Control policy, and accepts either (<Name>)' -ForEach @(
        @{ Name = 'no policy'; Policy = @(); Count = 1 }
        @{ Name = 'a deny policy'; Policy = @('DenyAll'); Count = 1 }
        @{ Name = 'a Full Read policy'; Policy = @('FullRead'); Count = 0 }
        @{ Name = 'a Full Control policy, which can read'; Policy = @('FullControl'); Count = 0 }
        @{ Name = 'both'; Policy = @('FullRead', 'FullControl'); Count = 0 }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -ReaderPolicy $Policy)))
        $rows.Count | Should -Be $Count
        if ($Count -gt 0) {
            $rows[0].Setting | Should -Be 'portalsuperreaderaccount'
            $rows[0].Detail | Should -Be "The Portal Super Reader of 'SharePoint' (i:0#.w|contoso\svcreader) has no Full Read user policy on the web application."
        }
    }

    It 'reports every cause in its own row, with the setting that it is about' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -User 'x' -Reader 'x' -UserPolicy @() -ReaderPolicy @())))
        $rows.Count | Should -Be 3
        @($rows | ForEach-Object -Process { $_.Setting } | Sort-Object) | Should -Be @('portalsuperreaderaccount', 'portalsuperuseraccount', 'portalsuperuseraccount and portalsuperreaderaccount')
    }

    It 'gives a NotChecked row when the accounts could not be read, or when there is nothing to judge from (<Name>)' -ForEach @(
        @{ Name = 'an error'; Web = @{ ObjectCacheError = 'denied'; NoObjectCache = $true }; Match = 'could not be read \(denied\)' }
        @{ Name = 'no answer'; Web = @{ NoObjectCache = $true }; Match = 'could not be read: the check was not done' }
    ) {
        $web = New-WebApp @Web
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @($web))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Setting | Should -Be 'ObjectCache'
        $rows[0].Detail | Should -Match "The object cache accounts of 'SharePoint'"
        $rows[0].Detail | Should -Match $Match
    }

    It 'is not judged when ObjectCacheAccounts is turned off' {
        $config = Get-Config @{ Disabled = @('ObjectCacheAccounts') }
        (Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Reader '' -ReaderPolicy @()), (New-WebApp -Name 'B' -ObjectCacheError 'denied' -NoObjectCache)))).Count | Should -Be 0
    }
}

Describe 'Get-SPSWebApplicationRow: the SharePoint Designer settings' {
    It 'says nothing when the configuration expects no value, whatever Designer allows' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $true; AllowMasterPageEditing = $true }))))
        $rows.Count | Should -Be 0
    }

    It 'reports, for information and with no recommendation, a setting that differs from the value that the configuration expects' {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $false; ShowURLStructure = $false } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $true }))))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'DesignerPolicy'
        $rows[0].Setting | Should -Be 'AllowDesigner'
        $rows[0].Detail | Should -Be "The SharePoint Designer setting AllowDesigner of 'SharePoint' is True, and the configuration expects False (WebApplications.Designer)."
        $rows[0].Recommendation | Should -BeNullOrEmpty
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'judges only the settings that the configuration expects' {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $false } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ AllowMasterPageEditing = $true; ShowURLStructure = $true; AllowDesigner = $false }))))
        $rows.Count | Should -Be 0
    }

    It 'reports a difference in a Boolean that is a text, read as what it says, and a text that is not true or false is NotChecked (<Name>)' -ForEach @(
        @{ Name = 'the text False, that a cast would turn into true'; Have = 'False'; Expect = 0; Check = $null }
        @{ Name = 'the text True'; Have = 'True'; Expect = 1; Check = 'DesignerPolicy' }
        @{ Name = 'a text that is not a Boolean'; Have = 'maybe'; Expect = 1; Check = 'NotChecked' }
    ) {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $false } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $Have }))))
        $rows.Count | Should -Be $Expect
        if ($Expect -gt 0) { $rows[0].Check | Should -Be $Check }
    }

    It 'compares the version of Designer as a version, so that 15.0 and 15.0.0.0 are the same, and 16.0.0.0 differs (<Have> against <Want>)' -ForEach @(
        @{ Have = '15.0.0.0'; Want = '15.0.0.0'; Expect = 0 }
        @{ Have = '15.0'; Want = '15.0.0.0'; Expect = 0 }
        @{ Have = '15.0.0.0'; Want = '15.0'; Expect = 0 }
        @{ Have = '16.0.0.0'; Want = '15.0.0.0'; Expect = 1 }
        @{ Have = 'next'; Want = '15.0.0.0'; Expect = 1 }
    ) {
        $config = Get-Config @{ Designer = @{ RequiredDesignerVersion = $Want } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ RequiredDesignerVersion = $Have }))))
        $rows.Count | Should -Be $Expect
    }

    It 'does not judge Central Administration, which nobody customizes with Designer, and judges the others' {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $false } }
        $on = New-Designer -Overrides @{ AllowDesigner = $true }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Name 'CA' -CentralAdministration $true -Claims $false -User '' -Reader '' -Designer $on), (New-WebApp -Name 'Intranet' -Designer $on)))
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'Intranet'
    }

    It 'gives a NotChecked row when the Designer settings could not be read, or one of the expected values cannot be (<Name>)' -ForEach @(
        @{ Name = 'an error'; Web = @{ DesignerError = 'no cmdlet'; NoDesigner = $true }; Setting = 'Designer'; Match = 'could not be read \(no cmdlet\)' }
        @{ Name = 'no answer'; Web = @{ NoDesigner = $true }; Setting = 'Designer'; Match = 'could not be read: the check was not done' }
        @{ Name = 'a value that is empty'; Web = @{ EmptyValue = $true }; Setting = 'AllowDesigner'; Match = 'The SharePoint Designer setting AllowDesigner of ''SharePoint'' could not be read' }
    ) {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $false } }
        $web = if ($Web.EmptyValue) { New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $null }) } else { New-WebApp @Web }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @($web))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Setting | Should -Be $Setting
        $rows[0].Detail | Should -Match $Match
    }

    It 'gives a NotChecked row for a version of Designer that is empty, and not a difference' {
        $config = Get-Config @{ Designer = @{ RequiredDesignerVersion = '15.0.0.0' } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ RequiredDesignerVersion = '' }))))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'RequiredDesignerVersion of ''SharePoint'' could not be read'
    }

    It 'does not tell a Designer part that could not be read when the configuration expects no value' {
        $rows = Invoke-Judge -Config (Get-Config @{ Designer = @{} }) -Fact (New-Fact -WebApplications @((New-WebApp -DesignerError 'x' -NoDesigner), (New-WebApp -Name 'B' -NoDesigner)))
        $rows.Count | Should -Be 0
    }

    It 'is not judged, and not told as unread, when DesignerPolicy is turned off' {
        $config = Get-Config @{ Disabled = @('DesignerPolicy'); Designer = @{ AllowDesigner = $false } }
        (Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $true })), (New-WebApp -Name 'B' -DesignerError 'x' -NoDesigner)))).Count | Should -Be 0
    }
}

Describe 'Get-SPSWebApplicationRow: what could not be read' {
    It 'gives one NotChecked row for a farm whose web applications could not be read, with the reason, and nothing else' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @() -Error 'the farm cannot be read')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].WebApplication | Should -Be ''
        $rows[0].Setting | Should -Be ''
        $rows[0].Detail | Should -Be 'The web applications of the farm could not be read (the farm cannot be read): the check was not done.'
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'cannot be turned off, and cannot be an exception: what could not be read is never hidden' {
        $config = Get-Config @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts', 'DesignerPolicy', 'NotChecked'); Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'SharePoint' }, @{ Check = 'NotChecked'; WebApplication = 'SharePoint' }) }
        (Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @() -Error 'x')).Count | Should -Be 1
    }

    It 'keeps a NotChecked row even when the setting handed to the judge carries a NotChecked exception' {
        $found = InModuleScope SPSWeather.Common {
            $setting = [PSCustomObject]@{ Disabled = @('NotChecked'); Exceptions = @(@{ Check = 'NotChecked' }); Designer = @{}; Messages = @() }
            @(Get-SPSWebApplicationRow -Farm 'C' -Setting $setting -Fact ([PSCustomObject]@{ Farm = 'C'; WebApplications = @(); Error = 'x' }))
        }
        @($found).Count | Should -Be 1
        $found[0].Check | Should -Be 'NotChecked'
    }

    It 'gives a row for each part that could not be read, in each web application, and judges the rest' {
        $facts = @((New-WebApp -Name 'A' -ThrottleError 'e1' -NoThrottle -ObjectCacheError 'e2' -NoObjectCache), (New-WebApp -Name 'B' -Threshold 9000))
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications $facts)
        (Select-Rows $rows -Check 'NotChecked' -WebApplication 'A').Count | Should -Be 2
        (Select-Rows $rows -Check 'ListViewThresholdRaised' -WebApplication 'B').Count | Should -Be 1
    }

    It 'does not fail for a fact that is not what it should be (<Name>)' -ForEach @(
        @{ Name = 'a web application that is an empty object'; Web = @([PSCustomObject]@{}) }
        @{ Name = 'a null in the list'; Web = @($null, 'app') }
    ) {
        $list = @($Web | ForEach-Object -Process { if ($_ -eq 'app') { New-WebApp } else { $_ } })
        { Invoke-Judge -Fact ([PSCustomObject]@{ Farm = 'C'; WebApplications = $list; Error = '' }) } | Should -Not -Throw
    }
}

Describe 'Get-SPSWebApplicationRow: the exceptions' {
    It 'hides the row of a web application that an exception names, without regard to case, and only that one' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'team SITES'; Reason = 'no publishing' }) }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Team sites' -Reader '' -ReaderPolicy @()), (New-WebApp -Name 'Intranet' -Reader '' -ReaderPolicy @())))
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'Intranet'
    }

    It 'ignores the spaces around the name of a web application when it matches an exception' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'Team sites' }) }
        (Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Name ' Team sites ' -Reader '' -ReaderPolicy @())))).Count | Should -Be 0
    }

    It 'hides the row of a setting that an exception names, in every web application, and not the other settings' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ListViewThresholdRaised'; Setting = 'maxitemsperthrottledoperation' }) }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Name 'A' -Threshold 9000 -WarningLevel 9500), (New-WebApp -Name 'B' -Threshold 8000)))
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'A'
        $rows[0].Setting | Should -Be 'MaxItemsPerThrottledOperationWarningLevel'
    }

    It 'needs the web application and the setting when both are given' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ListViewThresholdRaised'; WebApplication = 'A'; Setting = 'MaxItemsPerThrottledOperation' }) }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Name 'A' -Threshold 9000), (New-WebApp -Name 'B' -Threshold 9000)))
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'B'
    }

    It 'applies to its own check only' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'DesignerPolicy'; WebApplication = 'SharePoint' }) }
        (Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000)))).Count | Should -Be 1
    }
}

Describe 'Get-SPSWebApplicationRow: the rows' {
    It 'have the same columns, with the farm, and are all information or warnings (no failure: a changed setting is a choice)' {
        $rows = Invoke-Judge -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } }) -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000 -Reader '' -ReaderPolicy @() -Designer (New-Designer -Overrides @{ AllowDesigner = $true })), (New-WebApp -Name 'B' -ThrottleError 'x' -NoThrottle)))
        $rows.Count | Should -BeGreaterThan 3
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'WebApplication', 'Check', 'Setting', 'Detail', 'Recommendation', 'IsInfo')
            $row.Farm | Should -Be 'CONTENT'
            $row.IsInfo | Should -BeTrue
        }
    }

    It 'are sorted: what has a recommendation first, then the information, then by check, web application and setting' {
        $rows = Invoke-Judge -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } }) -Fact (New-Fact -WebApplications @(
                (New-WebApp -Name 'Z' -Threshold 9000 -Designer (New-Designer -Overrides @{ AllowDesigner = $true })),
                (New-WebApp -Name 'A' -Reader '' -ReaderPolicy @() -Designer (New-Designer -Overrides @{ AllowDesigner = $true }))))
        $order = @($rows | ForEach-Object -Process { if ($_.Recommendation) { 0 } else { 1 } })
        $order | Should -Be @($order | Sort-Object)
        @($rows | Where-Object -FilterScript { $_.Recommendation } | ForEach-Object -Process { "$($_.Check)/$($_.WebApplication)" }) | Should -Be @('ListViewThresholdRaised/Z', 'ObjectCacheAccounts/A')
    }

    It 'of one check are sorted by web application, whatever the order of the web applications' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'B' -Threshold 9000), (New-WebApp -Name 'A' -Threshold 9000)))
        @($rows | ForEach-Object -Process { $_.WebApplication }) | Should -Be @('A', 'B')
    }

    It 'never give two rows of a web application the same check and setting: the cockpit tells an item by them and keeps only the first detail' {
        $config = Get-Config @{ Designer = @{ AllowDesigner = $true; AllowRevertFromTemplate = $true; AllowMasterPageEditing = $true; ShowURLStructure = $true; AllowCreateDeclarativeWorkflow = $true; AllowSavePublishDeclarativeWorkflow = $true; RequiredDesignerVersion = '16.0.0.0' } }
        $rows = Invoke-Judge -Config $config -Fact (New-Fact -WebApplications @(
                (New-WebApp -Name 'A' -Threshold 9000 -WarningLevel 9500 -User 'x' -Reader 'x' -UserPolicy @() -ReaderPolicy @()),
                (New-WebApp -Name 'B' -User 'x' -Reader '' -UserPolicy @() -ReaderPolicy @()),
                (New-WebApp -Name 'C' -NoThrottle -ThrottleError 'x' -NoObjectCache -ObjectCacheError 'x' -NoDesigner -DesignerError 'x')))
        $keys = @($rows | ForEach-Object -Process { "$($_.Check)|$($_.WebApplication)|$($_.Setting)" })
        $keys.Count | Should -BeGreaterThan 10
        @($keys | Select-Object -Unique).Count | Should -Be $keys.Count
    }

    It 'count in the severity model as a warning with a recommendation and as healthy for information, and NotChecked is a warning' {
        $rows = Invoke-Judge -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } }) -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000 -Designer (New-Designer -Overrides @{ AllowDesigner = $true })), (New-WebApp -Name 'B' -ObjectCacheError 'x' -NoObjectCache)))
        $severity = { param($Row) InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R } }
        & $severity (Select-Rows $rows -Check 'ListViewThresholdRaised')[0] | Should -Be 'warn'
        & $severity (Select-Rows $rows -Check 'NotChecked')[0] | Should -Be 'warn'
        & $severity (Select-Rows $rows -Check 'DesignerPolicy')[0] | Should -Be 'ok'
    }
}
