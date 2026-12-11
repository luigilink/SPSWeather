# Tests of the Verified rows of the web applications check (Get-SPSWebApplicationRow): what a web application passes is a row of its own, so that a check that finds nothing
# is still counted. A check that is turned off says nothing, and a finding, a hidden finding or something that could not be read is never a pass.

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
    function script:Invoke-Judge {
        param($Fact = $null, $Config = $null)
        if ($null -eq $Fact) { $Fact = New-Fact }
        $setting = Get-SPSWeatherWebApplicationSetting -Config $Config
        $found = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; F = $Fact } {
            param($S, $F)
            @(Get-SPSWebApplicationRow -Farm 'CONTENT' -Setting $S -Fact $F)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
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

Describe 'Get-SPSWebApplicationRow: the Verified rows' {
    It 'says what passed, for each web application and check: the throttling, the object cache accounts and, when the configuration expects values, Designer' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Portal'), (New-WebApp -Name 'Team'))) -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } })
        $rows.Count | Should -Be 6
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @($rows | ForEach-Object { "$($_.WebApplication)|$($_.Setting)" } | Sort-Object) | Should -Be @('Portal|Designer', 'Portal|ObjectCache', 'Portal|Throttling', 'Team|Designer', 'Team|ObjectCache', 'Team|Throttling')
    }

    It 'gives a row with the columns of every other row, no recommendation, and is a fine row for the report' {
        $rows = Invoke-Judge -Fact (New-Fact)
        $row = (Select-Rows -Rows $rows -Setting 'Throttling')[0]
        @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'WebApplication', 'Check', 'Setting', 'Detail', 'Recommendation', 'IsInfo')
        $row.Farm | Should -Be 'CONTENT'
        $row.Check | Should -Be 'Verified'
        $row.Recommendation | Should -Be ''
        $row.IsInfo | Should -BeTrue
        $row.Detail | Should -Be "The list view threshold of 'SharePoint' is 5000, not above the 5000 that Microsoft documents, and its warning level of 3000 is not above the threshold."
        foreach ($item in $rows) { (InModuleScope SPSWeather.Common -Parameters @{ R = $item } { param($R) Get-SPSWeatherRowSeverity -Row $R }) | Should -Be 'ok' }
    }

    It 'names the accounts that it judged, and never says that an account that is not set is fine for a claims web application' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Portal')))
        (Select-Rows -Rows $rows -Setting 'ObjectCache')[0].Detail | Should -Be "The object cache accounts of 'Portal' are set as Microsoft asks: the Portal Super User i:0#.w|contoso\svcsuper has a Full Control user policy, and the Portal Super Reader i:0#.w|contoso\svcreader has a Full Read user policy and is not the Portal Super User."
        $none = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Claims' -User '' -Reader '' -UserPolicy @() -ReaderPolicy @())))
        (Select-Rows -Rows $none -Check 'ObjectCacheAccounts').Count | Should -Be 1
        (Select-Rows -Rows $none -Check 'Verified' -Setting 'ObjectCache').Count | Should -Be 0
    }

    It 'says that no account is set for a web application that does not use claims authentication, where the defaults apply' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Classic' -Claims $false -User '' -Reader '' -UserPolicy @() -ReaderPolicy @())))
        $row = (Select-Rows -Rows $rows -Check 'Verified' -Setting 'ObjectCache')[0]
        $row.Detail | Should -Match 'no object cache account is set'
    }

    It 'says nothing about Designer when the configuration expects no value, and nothing about Central Administration' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'SharePoint Central Administration v4' -Claims $false -CentralAdministration $true -User '' -Reader '' -UserPolicy @() -ReaderPolicy @())))
        @($rows | Where-Object { $_.Setting -eq 'Designer' }).Count | Should -Be 0
        $withValues = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'SharePoint Central Administration v4' -Claims $false -CentralAdministration $true -User '' -Reader '' -UserPolicy @() -ReaderPolicy @()))) -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } })
        @($withValues | Where-Object { $_.Setting -eq 'Designer' }).Count | Should -Be 0
    }

    It 'gives no Verified row for a check that has a finding, and keeps the one of the other checks (<Name>)' -ForEach @(
        @{ Name = 'throttling'; App = { New-WebApp -Threshold 9000 }; Missing = 'Throttling'; Kept = @('ObjectCache') }
        @{ Name = 'object cache'; App = { New-WebApp -UserPolicy @() }; Missing = 'ObjectCache'; Kept = @('Throttling') }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((& $App)))
        (Select-Rows -Rows $rows -Check 'Verified' -Setting $Missing).Count | Should -Be 0
        foreach ($setting in $Kept) { (Select-Rows -Rows $rows -Check 'Verified' -Setting $setting).Count | Should -Be 1 }
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -BeGreaterThan 0
    }

    It 'gives no Verified row for Designer when a value differs' {
        $app = New-WebApp -Designer (New-Designer -Overrides @{ AllowDesigner = $true })
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @($app)) -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } })
        (Select-Rows -Rows $rows -Check 'Verified' -Setting 'Designer').Count | Should -Be 0
        (Select-Rows -Rows $rows -Check 'DesignerPolicy').Count | Should -Be 1
    }

    It 'gives no Verified row for what could not be read, and says it in a NotChecked row instead (<Name>)' -ForEach @(
        @{ Name = 'throttling error'; App = { New-WebApp -ThrottleError 'access denied' }; Setting = 'Throttling' }
        @{ Name = 'no throttling'; App = { New-WebApp -NoThrottle }; Setting = 'Throttling' }
        @{ Name = 'throttling that is not a number'; App = { New-WebApp -Threshold 'many' }; Setting = 'Throttling' }
        @{ Name = 'object cache error'; App = { New-WebApp -ObjectCacheError 'access denied' }; Setting = 'ObjectCache' }
        @{ Name = 'no object cache'; App = { New-WebApp -NoObjectCache }; Setting = 'ObjectCache' }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((& $App)))
        (Select-Rows -Rows $rows -Check 'Verified' -Setting $Setting).Count | Should -Be 0
        (Select-Rows -Rows $rows -Check 'NotChecked' -Setting $Setting).Count | Should -Be 1
    }

    It 'gives no Verified row for Designer when the Designer settings could not be read' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -DesignerError 'access denied'))) -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } })
        (Select-Rows -Rows $rows -Check 'Verified' -Setting 'Designer').Count | Should -Be 0
        (Select-Rows -Rows $rows -Check 'NotChecked' -Setting 'Designer').Count | Should -Be 1
    }

    It 'gives no Verified row at all when the farm could not be read, and none for no web application or no fact' {
        $rows = Invoke-Judge -Fact (New-Fact -Error 'the farm cannot be read')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        (Invoke-Judge -Fact (New-Fact -WebApplications @(New-WebApp | Select-Object -First 0))).Count | Should -Be 0
        $none = InModuleScope SPSWeather.Common { @(Get-SPSWebApplicationRow -Farm 'C' -Setting (Get-SPSWeatherWebApplicationSetting -Config $null) -Fact $null) }
        $none.Count | Should -Be 0
    }

    It 'says nothing for a check that is turned off, whatever its web applications hold (<Disabled>)' -ForEach @(
        @{ Disabled = 'ListViewThresholdRaised'; Setting = 'Throttling' }
        @{ Disabled = 'ObjectCacheAccounts'; Setting = 'ObjectCache' }
        @{ Disabled = 'DesignerPolicy'; Setting = 'Designer' }
    ) {
        $rows = Invoke-Judge -Fact (New-Fact) -Config (Get-Config @{ Disabled = @($Disabled); Designer = @{ AllowDesigner = $false } })
        (Select-Rows -Rows $rows -Setting $Setting).Count | Should -Be 0
        @($rows | Where-Object { $_.Check -eq 'Verified' }).Count | Should -Be 2
    }

    It 'says nothing at all when every check is turned off' {
        $rows = Invoke-Judge -Fact (New-Fact) -Config (Get-Config @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts', 'DesignerPolicy') })
        $rows.Count | Should -Be 0
    }

    It 'never turns a finding that an exception hides into a pass: the check has no Verified row' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ListViewThresholdRaised'; WebApplication = 'Portal'; Reason = 'deliberate' }) }
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Portal' -Threshold 9000), (New-WebApp -Name 'Team' -Threshold 9000))) -Config $config
        (Select-Rows -Rows $rows -Check 'ListViewThresholdRaised' -WebApplication 'Portal').Count | Should -Be 0
        (Select-Rows -Rows $rows -Check 'Verified' -WebApplication 'Portal' -Setting 'Throttling').Count | Should -Be 0
        (Select-Rows -Rows $rows -Check 'Verified' -WebApplication 'Portal' -Setting 'ObjectCache').Count | Should -Be 1
        (Select-Rows -Rows $rows -Check 'ListViewThresholdRaised' -WebApplication 'Team').Count | Should -Be 1
    }

    It 'is not dropped by an exception that names its setting or its web application: only findings are' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'Portal' }) }
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Portal'))) -Config $config
        (Select-Rows -Rows $rows -Check 'Verified' -WebApplication 'Portal' -Setting 'ObjectCache').Count | Should -Be 1
    }

    It 'gives one row for each web application and setting, so that the cockpit tells them apart' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'A'), (New-WebApp -Name 'B'))) -Config (Get-Config @{ Designer = @{ AllowDesigner = $false } })
        $identities = @($rows | ForEach-Object { "$($_.Check)|$($_.WebApplication)|$($_.Setting)" })
        @($identities | Select-Object -Unique).Count | Should -Be $identities.Count
    }

    It 'puts the Verified rows after the findings, and sorts them by web application and setting' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -Name 'B'), (New-WebApp -Name 'A' -Threshold 9000)))
        $checks = @($rows | ForEach-Object { $_.Check })
        $firstVerified = [array]::IndexOf($checks, 'Verified')
        $firstVerified | Should -BeGreaterThan 0
        @($checks[0..($firstVerified - 1)] | Where-Object { $_ -eq 'Verified' }).Count | Should -Be 0
        @($checks[$firstVerified..($checks.Count - 1)] | Where-Object { $_ -ne 'Verified' }).Count | Should -Be 0
        @($rows | Where-Object { $_.Check -eq 'Verified' } | ForEach-Object { "$($_.WebApplication)|$($_.Setting)" }) | Should -Be @('A|ObjectCache', 'B|ObjectCache', 'B|Throttling')
    }
}

Describe 'Get-SPSWebApplicationRow: the Verified row says the policy that was found' {
    It 'says Full Read when the Portal Super Reader has a Full Read policy' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -ReaderPolicy @('FullRead'))))
        (Select-Rows -Rows $rows -Check 'Verified' -Setting 'ObjectCache')[0].Detail | Should -Match 'has a Full Read user policy and is not the Portal Super User'
    }

    It 'says Full Control, and that it is enough, when the Portal Super Reader only has a Full Control policy' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -ReaderPolicy @('FullControl'))))
        $detail = (Select-Rows -Rows $rows -Check 'Verified' -Setting 'ObjectCache')[0].Detail
        $detail | Should -Match 'has a Full Control user policy, which is enough for a reader and is not the Portal Super User'
        $detail | Should -Not -Match 'Full Read'
    }

    It 'says Full Read when the Portal Super Reader has both policies' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -ReaderPolicy @('FullControl', 'FullRead'))))
        (Select-Rows -Rows $rows -Check 'Verified' -Setting 'ObjectCache')[0].Detail | Should -Match 'has a Full Read user policy'
    }

    It 'does not say that the reader is not the Super User when there is no Super User' {
        $rows = Invoke-Judge -Fact (New-Fact -WebApplications @((New-WebApp -User '' -UserPolicy @())))
        $detail = (Select-Rows -Rows $rows -Check 'Verified' -Setting 'ObjectCache')[0].Detail
        $detail | Should -Match 'the Portal Super Reader'
        $detail | Should -Not -Match 'is not the Portal Super User'
    }
}
