# Tests of the collector of the Kerberos SPN check (#156): Get-SPSKerberosSpnStatus. The readers are mocked: what it reads and when (a farm with
# no Kerberos zone reads nothing from the directory, no check to run reads nothing at all), which names and accounts it asks about, that a
# directory that cannot be read gives a NotChecked row, and that it never stops a run.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:sidPool = 'S-1-5-21-1111111111-2222222222-3333333333-1101'

    function script:New-Zone {
        param([string]$Zone = 'Default', [bool]$Kerberos = $true, $Names = @('portal.contoso.com'))
        [PSCustomObject]@{ Zone = $Zone; Kerberos = $Kerberos; Names = @($Names) }
    }
    function script:New-WebApp {
        param([string]$Name = 'Intranet', [string]$Account = 'CONTOSO\svcpool', $Zones = $null)
        if ($null -eq $Zones) { $Zones = @((New-Zone)) }
        [PSCustomObject]@{ Name = $Name; Account = $Account; Zones = @($Zones) }
    }
    function script:New-Fact {
        param($WebApplications = $null, $FarmAccounts = $null, [string]$Error = '')
        if ($null -eq $WebApplications) { $WebApplications = @((New-WebApp)) }
        if ($null -eq $FarmAccounts) { $FarmAccounts = @('CONTOSO\svcpool', 'CONTOSO\svcfarm') }
        [PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @($WebApplications); FarmAccounts = @($FarmAccounts); Error = $Error }
    }
    function script:New-Dir {
        param($Spn = $null, $Accounts = $null, $Others = @(), [bool]$Truncated = $false, [string]$Error = '')
        if ($null -eq $Spn) { $Spn = @([PSCustomObject]@{ Spn = 'HTTP/portal.contoso.com'; Holders = @([PSCustomObject]@{ Sam = 'svcpool'; Domain = 'contoso.com'; Sid = $script:sidPool; Class = 'user' }); Error = '' }) }
        if ($null -eq $Accounts) { $Accounts = @([PSCustomObject]@{ Account = 'CONTOSO\svcpool'; Sid = $script:sidPool; Found = $true; Spns = @(); Error = '' }) }
        [PSCustomObject]@{ Spn = @($Spn); Accounts = @($Accounts); Others = @($Others); Queries = 2; Truncated = $Truncated; Error = $Error }
    }
    function script:Invoke-Status {
        param($Fact = (New-Fact), $Directory = (New-Dir), $Setting = $null, [switch]$FactThrows, [switch]$DirectoryThrows, [switch]$JudgeThrows)
        $global:SpnStatusTest = @{ Fact = $Fact; Directory = $Directory; FactThrows = [bool]$FactThrows; DirectoryThrows = [bool]$DirectoryThrows; JudgeThrows = [bool]$JudgeThrows; FactCalls = 0; DirectoryCalls = New-Object -TypeName System.Collections.ArrayList; Warnings = @() }
        $global:SpnStatusSetting = $Setting
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Get-SPSKerberosSpnFact { $global:SpnStatusTest.FactCalls++; if ($global:SpnStatusTest.FactThrows) { throw 'no CredSSP' }; $global:SpnStatusTest.Fact }
            Mock Get-SPSKerberosSpnDirectory {
                [void]$global:SpnStatusTest.DirectoryCalls.Add(@{ Server = $Server; Name = @($Name); Account = @($Account); MaxQueries = $MaxQueries; NoOthers = [bool]$NoOthers })
                if ($global:SpnStatusTest.DirectoryThrows) { throw 'the session broke' }
                $global:SpnStatusTest.Directory
            }
            if ($global:SpnStatusTest.JudgeThrows) { Mock Get-SPSKerberosSpnRow { throw 'broken' } }
            Mock Write-Warning { $global:SpnStatusTest.Warnings += @($Message) }
            $arguments = @{ Server = 'APP1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT' }
            if ($null -ne $global:SpnStatusSetting) { $arguments.Setting = $global:SpnStatusSetting }
            @(Get-SPSKerberosSpnStatus @arguments)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
}

AfterAll {
    Remove-Variable -Name SpnStatusTest, SpnStatusSetting -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSKerberosSpnStatus: what it reads' {
    It 'gives only a verified row when the name is registered on the account of the application pool, and no finding' {
        $rows = @(Invoke-Status)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $global:SpnStatusTest.FactCalls | Should -Be 1
        $global:SpnStatusTest.DirectoryCalls.Count | Should -Be 1
    }

    It 'asks the directory, from the entry point, for the names of the Kerberos zones once each, in lower case, and the accounts: the pools first, then the others' {
        $zones = @((New-Zone -Zone 'Default' -Names @('Portal.contoso.com', 'alias.contoso.com')), (New-Zone -Zone 'Intranet' -Names @('portal.contoso.com')), (New-Zone -Zone 'Extranet' -Kerberos $false -Names @('ext.contoso.com')))
        $fact = New-Fact -WebApplications @((New-WebApp -Zones $zones), (New-WebApp -Name 'NTLM' -Account 'CONTOSO\svcntlm' -Zones @((New-Zone -Kerberos $false)))) -FarmAccounts @('CONTOSO\svcfarm', 'CONTOSO\svcpool', 'CONTOSO\svcntlm')
        $null = Invoke-Status -Fact $fact
        $call = $global:SpnStatusTest.DirectoryCalls[0]
        $call.Server | Should -Be 'APP1.contoso.com'
        @($call.Name | Sort-Object) | Should -BeExactly @('HTTP/alias.contoso.com', 'HTTP/portal.contoso.com')
        @($call.Account) | Should -Be @('CONTOSO\svcpool', 'CONTOSO\svcfarm', 'CONTOSO\svcntlm')
        $call.MaxQueries | Should -Be 200
        $call.NoOthers | Should -BeFalse
    }

    It 'does not look up an account that is not a domain account' {
        $fact = New-Fact -WebApplications @((New-WebApp -Account 'NT AUTHORITY\NETWORK SERVICE')) -FarmAccounts @('NT AUTHORITY\NETWORK SERVICE', 'CONTOSO\svcfarm', 'svclocal')
        $null = Invoke-Status -Fact $fact
        @($global:SpnStatusTest.DirectoryCalls[0].Account) | Should -Be @('CONTOSO\svcfarm')
    }

    It 'gives the number of queries of the configuration to the directory' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ MaxQueries = 40 } }
        $null = Invoke-Status -Setting $setting
        $global:SpnStatusTest.DirectoryCalls[0].MaxQueries | Should -Be 40
    }

    It 'asks for no other SPN when the check of the duplicates that SharePoint does not serve is turned off' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = @('SpnDuplicateUnused') } }
        $null = Invoke-Status -Setting $setting
        $global:SpnStatusTest.DirectoryCalls[0].NoOthers | Should -BeTrue
    }

    It 'reads the directory for nothing when no zone uses Kerberos, and gives no row' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Kerberos $false))), (New-WebApp -Name 'Empty' -Zones @()))
        (Invoke-Status -Fact $fact).Count | Should -Be 0
        $global:SpnStatusTest.FactCalls | Should -Be 1
        $global:SpnStatusTest.DirectoryCalls.Count | Should -Be 0
    }

    It 'reads nothing when every check is turned off' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = @('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate', 'SpnDuplicateUnused') } }
        (Invoke-Status -Setting $setting).Count | Should -Be 0
        $global:SpnStatusTest.FactCalls | Should -Be 0
        $global:SpnStatusTest.DirectoryCalls.Count | Should -Be 0
    }

    It 'works with its defaults when it is given no setting' {
        { Invoke-Status } | Should -Not -Throw
        $global:SpnStatusTest.DirectoryCalls[0].MaxQueries | Should -Be 200
    }
}

Describe 'Get-SPSKerberosSpnStatus: what it reports' {
    It 'reports what differs, with the farm and the columns of the section' {
        $dir = New-Dir -Spn @([PSCustomObject]@{ Spn = 'HTTP/portal.contoso.com'; Holders = @(); Error = '' })
        $rows = Invoke-Status -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'SpnMissing'
        $rows[0].Farm | Should -Be 'CONTENT'
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'WebApplication', 'Spn', 'Check', 'Account', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'gives a NotChecked warning when the directory could not be read, and no other row' {
        $rows = Invoke-Status -Directory (New-Dir -Spn @() -Accounts @() -Error 'the global catalog does not answer')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'global catalog does not answer'
    }

    It 'gives a NotChecked warning when the read of the directory throws, and never stops the run' {
        $rows = Invoke-Status -DirectoryThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'the session broke'
        $global:SpnStatusTest.Warnings[0] | Should -Match 'the directory could not be read \(the session broke\)'
    }

    It 'applies the configuration: an exception' {
        $dir = New-Dir -Spn @([PSCustomObject]@{ Spn = 'HTTP/portal.contoso.com'; Holders = @(); Error = '' })
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; WebApplication = 'Intranet' }) } }
        (Invoke-Status -Directory $dir -Setting $setting).Count | Should -Be 0
    }
}

Describe 'Get-SPSKerberosSpnStatus: when it cannot read, it never stops the run' {
    It 'leaves the check out, with a warning, when SharePoint cannot be read (<Name>)' -ForEach @(
        @{ Name = 'an error'; Fact = [PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @(); FarmAccounts = @(); Error = 'the web applications cannot be read' } }
        @{ Name = 'no answer'; Fact = $null }
    ) {
        (Invoke-Status -Fact $Fact).Count | Should -Be 0
        $global:SpnStatusTest.Warnings.Count | Should -Be 1
        $global:SpnStatusTest.Warnings[0] | Should -Match "Kerberos SPNs of farm 'CONTENT'"
        $global:SpnStatusTest.DirectoryCalls.Count | Should -Be 0
    }

    It 'leaves the check out, with a warning, when the read of SharePoint throws' {
        (Invoke-Status -FactThrows).Count | Should -Be 0
        $global:SpnStatusTest.Warnings[0] | Should -Match 'no CredSSP'
    }

    It 'never stops the run when the judgement fails' {
        (Invoke-Status -JudgeThrows).Count | Should -Be 0
        $global:SpnStatusTest.Warnings[0] | Should -Match 'could not be judged'
    }
}
