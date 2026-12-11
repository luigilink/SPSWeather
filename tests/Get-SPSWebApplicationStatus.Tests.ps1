# Tests of the collector of the web applications check (#166): Get-SPSWebApplicationStatus. The reader is mocked: what it reads and when (every check off reads
# nothing, the Designer check alone with nothing expected reads nothing), that a read that fails gives a NotChecked row (never nothing), and that it never stops
# a run.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    function script:New-WebApp {
        param([string]$Name = 'SharePoint', [int]$Threshold = 5000)
        [PSCustomObject]@{
            Name = $Name; IsCentralAdministration = $false; Claims = $true
            Throttle = [PSCustomObject]@{ Threshold = $Threshold; WarningLevel = 3000 }; ThrottleError = ''
            ObjectCache = [PSCustomObject]@{ SuperUser = 'u'; SuperReader = 'r'; SuperUserPolicy = @('FullControl'); SuperReaderPolicy = @('FullRead') }; ObjectCacheError = ''
            Designer = [PSCustomObject]@{ AllowDesigner = $true; AllowRevertFromTemplate = $false; AllowMasterPageEditing = $false; ShowURLStructure = $false; AllowCreateDeclarativeWorkflow = $false; AllowSavePublishDeclarativeWorkflow = $false; RequiredDesignerVersion = '15.0.0.0' }; DesignerError = ''
        }
    }
    function script:New-Fact {
        param($WebApplications = $null, [string]$Error = '')
        if ($null -eq $WebApplications) { $WebApplications = @((New-WebApp)) }
        [PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @($WebApplications); Error = $Error }
    }
    function script:Invoke-Status {
        param($Fact = (New-Fact), $Setting = $null, [switch]$FactThrows, [switch]$FactNull, [switch]$JudgeThrows, [switch]$IncludeVerified)
        $global:WebAppStatusTest = @{ Fact = $Fact; FactThrows = [bool]$FactThrows; FactNull = [bool]$FactNull; FactCalls = 0; FactArguments = $null; Warnings = @() }
        $global:WebAppStatusSetting = $Setting
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; Judge = [bool]$JudgeThrows } {
            param($Cred, $Judge)
            Mock Get-SPSWebApplicationFact {
                $global:WebAppStatusTest.FactCalls++
                $global:WebAppStatusTest.FactArguments = @{ Server = $Server; Farm = $Farm; InstallAccount = $InstallAccount }
                if ($global:WebAppStatusTest.FactThrows) { throw 'no CredSSP' }
                if ($global:WebAppStatusTest.FactNull) { return $null }
                $global:WebAppStatusTest.Fact
            }
            if ($Judge) { Mock Get-SPSWebApplicationRow { throw 'broken' } }
            Mock Write-Warning { $global:WebAppStatusTest.Warnings += @($Message) }
            $arguments = @{ Server = 'APP1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT' }
            if ($null -ne $global:WebAppStatusSetting) { $arguments.Setting = $global:WebAppStatusSetting }
            @(Get-SPSWebApplicationStatus @arguments)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        if (-not $IncludeVerified) { $list = @($list | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
        , $list
    }
}

AfterAll {
    Remove-Variable -Name WebAppStatusTest, WebAppStatusSetting -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWebApplicationStatus: what it reads' {
    It 'reads the web applications once, from the entry point, with the account of the run, and gives the rows that the judge finds' {
        $rows = Invoke-Status -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000)))
        $global:WebAppStatusTest.FactCalls | Should -Be 1
        $global:WebAppStatusTest.FactArguments.Server | Should -Be 'APP1.contoso.com'
        $global:WebAppStatusTest.FactArguments.Farm | Should -Be 'CONTENT'
        $global:WebAppStatusTest.FactArguments.InstallAccount.UserName | Should -Be 'CONTOSO\svc'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ListViewThresholdRaised'
        $rows[0].Farm | Should -Be 'CONTENT'
    }

    It 'adds nothing for a farm with nothing to say, and warns of nothing' {
        $rows = Invoke-Status
        $rows.Count | Should -Be 0
        $global:WebAppStatusTest.Warnings.Count | Should -Be 0
    }

    It 'gives the Verified rows of a farm with nothing to report, so that what passed is counted, and warns of nothing' {
        $rows = Invoke-Status -IncludeVerified
        $rows.Count | Should -Be 2
        @($rows | Where-Object { $_.Check -eq 'Verified' }).Count | Should -Be 2
        @($rows | ForEach-Object { $_.Setting } | Sort-Object) | Should -Be @('ObjectCache', 'Throttling')
        $global:WebAppStatusTest.Warnings.Count | Should -Be 0
    }

    It 'reads nothing when every check is off' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts', 'DesignerPolicy') } }
        (Invoke-Status -Setting $setting).Count | Should -Be 0
        $global:WebAppStatusTest.FactCalls | Should -Be 0
    }

    It 'reads nothing when the only check left is the Designer one and the configuration expects nothing' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts') } }
        (Invoke-Status -Setting $setting).Count | Should -Be 0
        $global:WebAppStatusTest.FactCalls | Should -Be 0
    }

    It 'reads when the Designer check is the only one left and the configuration expects a value, and judges it' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts'); Designer = @{ AllowDesigner = $false } } }
        $rows = Invoke-Status -Setting $setting
        $global:WebAppStatusTest.FactCalls | Should -Be 1
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'DesignerPolicy'
    }

    It 'reads when only one of the two other checks is left, with or without an expected value' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Disabled = @('ListViewThresholdRaised', 'DesignerPolicy') } }
        $null = Invoke-Status -Setting $setting
        $global:WebAppStatusTest.FactCalls | Should -Be 1
    }

    It 'works with the defaults when it is given no setting' {
        $rows = Invoke-Status -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000)))
        $rows.Count | Should -Be 1
    }

    It 'applies the exceptions of the setting' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'ListViewThresholdRaised'; WebApplication = 'SharePoint' }) } }
        (Invoke-Status -Fact (New-Fact -WebApplications @((New-WebApp -Threshold 9000))) -Setting $setting).Count | Should -Be 0
    }
}

Describe 'Get-SPSWebApplicationStatus: what goes wrong' {
    It 'gives one NotChecked row, never nothing, when SharePoint could not be read, and writes a warning with the reason' {
        $rows = Invoke-Status -Fact (New-Fact -WebApplications @() -Error 'the farm cannot be read')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'the farm cannot be read'
        $global:WebAppStatusTest.Warnings.Count | Should -Be 1
        $global:WebAppStatusTest.Warnings[0] | Should -Match "Web applications of farm 'CONTENT': SharePoint could not be read \(the farm cannot be read\)"
    }

    It 'gives a NotChecked row when the reader throws or gives nothing (<Name>)' -ForEach @(
        @{ Name = 'it throws'; Throws = $true; Nothing = $false; Match = 'no CredSSP' }
        @{ Name = 'it gives nothing'; Throws = $false; Nothing = $true; Match = 'no answer' }
    ) {
        $arguments = @{}
        if ($Throws) { $arguments.FactThrows = $true }
        if ($Nothing) { $arguments.FactNull = $true }
        $rows = Invoke-Status @arguments
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match $Match
        $rows[0].IsInfo | Should -BeTrue
        $global:WebAppStatusTest.Warnings.Count | Should -Be 1
    }

    It 'does not stop the run when the judge breaks: one NotChecked row, with the columns of every row, and a warning' {
        $rows = Invoke-Status -JudgeThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'could not be judged \(broken\)'
        $rows[0].Recommendation | Should -Match 'Please report it with the log of the run'
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'WebApplication', 'Check', 'Setting', 'Detail', 'Recommendation', 'IsInfo')
        $global:WebAppStatusTest.Warnings[0] | Should -Match "Web applications of farm 'CONTENT': the settings could not be judged \(broken\)"
    }
}
