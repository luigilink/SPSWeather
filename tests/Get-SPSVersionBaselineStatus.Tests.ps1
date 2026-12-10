# Tests of the collector of the version baseline check (#172): Get-SPSVersionBaselineStatus. The baseline reader and the remote reader are mocked:
# what it reads and when (every check off reads nothing at all), the warnings about the baseline file, that a baseline or a version that cannot be
# read gives a NotChecked row (never nothing), and that it never stops a run.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:shipped = (Get-SPSVersionBaselineData -ConfigFolder (Join-Path -Path $repoRoot -ChildPath 'src/Config')).Baseline

    function script:New-Fact {
        param([string]$Server = 'WFE1', [string]$SystemWeb = '4.8.4805.0')
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 528449; DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = $SystemWeb }); SharePointBuild = '16.0.20326.20278'; WorkflowManagerClient = '' }
    }
    function script:Invoke-Status {
        param($Data = $null, $Facts = $null, $Setting = $null, [switch]$DataThrows, [switch]$FactThrows, [switch]$JudgeThrows, $Servers = @('WFE1', 'WFE2'), $SqlInstance = $null)
        if ($null -eq $Data) { $Data = [PSCustomObject]@{ Baseline = $script:shipped; Error = ''; Messages = @() } }
        if ($null -eq $Facts) { $Facts = @((New-Fact -Server 'WFE1'), (New-Fact -Server 'WFE2')) }
        $global:StatusTest = @{ Data = $Data; Facts = $Facts; DataThrows = [bool]$DataThrows; FactThrows = [bool]$FactThrows; DataCalls = 0; FactCalls = 0; FactArguments = $null; DataArguments = $null; Warnings = @() }
        $global:StatusSetting = $Setting
        $global:StatusSqlInstance = $SqlInstance
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; Servers = $Servers; Judge = [bool]$JudgeThrows } {
            param($Cred, $Servers, $Judge)
            Mock Get-SPSVersionBaselineData {
                $global:StatusTest.DataCalls++
                $global:StatusTest.DataArguments = @{ ConfigFolder = $ConfigFolder }
                if ($global:StatusTest.DataThrows) { throw 'the disk is gone' }
                $global:StatusTest.Data
            }
            Mock Get-SPSVersionBaselineFact {
                $global:StatusTest.FactCalls++
                $global:StatusTest.FactArguments = @{ Server = $Server; Farm = $Farm; Servers = @($Servers); DotNetFile = @($DotNetFile); ReadPrograms = [bool]$ReadPrograms }
                if ($global:StatusTest.FactThrows) { throw 'no CredSSP' }
                $global:StatusTest.Facts
            }
            if ($Judge) { Mock Get-SPSVersionBaselineRow { throw 'broken' } }
            Mock Write-Warning { $global:StatusTest.Warnings += @($Message) }
            $arguments = @{ Server = 'APP1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT'; Servers = $Servers; ConfigFolder = 'C:\SPSWeather\Config' }
            if ($null -ne $global:StatusSetting) { $arguments.Setting = $global:StatusSetting }
            if ($null -ne $global:StatusSqlInstance) { $arguments.SqlInstance = $global:StatusSqlInstance }
            @(Get-SPSVersionBaselineStatus @arguments)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
}

AfterAll {
    Remove-Variable -Name StatusTest, StatusSetting, StatusSqlInstance -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineStatus: what it reads' {
    It 'reads the baseline once, from the folder that it is given, and the versions once, of the servers that it is given' {
        $null = Invoke-Status
        $global:StatusTest.DataCalls | Should -Be 1
        $global:StatusTest.DataArguments.ConfigFolder | Should -Be 'C:\SPSWeather\Config'
        $global:StatusTest.FactCalls | Should -Be 1
        $global:StatusTest.FactArguments.Server | Should -Be 'APP1.contoso.com'
        $global:StatusTest.FactArguments.Farm | Should -Be 'CONTENT'
        @($global:StatusTest.FactArguments.Servers) | Should -Be @('WFE1', 'WFE2')
    }

    It 'asks for System.Web.dll and for the file of each CVE of .NET Framework of the baseline, each once' {
        $first = [PSCustomObject]@{ Id = 'CVE-1'; Title = ''; Severity = 'Critical'; Product = 'DotNetFramework'; File = 'System.Data.dll'; Fixed = [ordered]@{ '4.8' = '4.8.1.1' }; Kb = [ordered]@{}; Source = '' }
        $second = [PSCustomObject]@{ Id = 'CVE-2'; Title = ''; Severity = 'Critical'; Product = 'DotNetFramework'; File = 'SYSTEM.DATA.dll'; Fixed = [ordered]@{ '4.8' = '4.8.1.1' }; Kb = [ordered]@{}; Source = '' }
        $other = [PSCustomObject]@{ Id = 'CVE-3'; Title = ''; Severity = 'Critical'; Product = 'WindowsServer'; File = 'ntdll.dll'; Fixed = [ordered]@{ '20348' = '20348.1' }; Kb = [ordered]@{}; Source = '' }
        $baseline = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @($first, $second, $other); SharePointBuilds = @(); Minimums = @() }
        $null = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $baseline; Error = ''; Messages = @() })
        @($global:StatusTest.FactArguments.DotNetFile | Sort-Object) | Should -Be @('System.Data.dll', 'System.Web.dll')
    }

    It 'does not ask for the list of the programs when the baseline declares no application, and asks for it once when it declares one' {
        $none = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @(); SharePointBuilds = @(); Minimums = @(); Products = @() }
        $null = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $none; Error = ''; Messages = @() })
        $global:StatusTest.FactArguments.ReadPrograms | Should -BeFalse
        $app = [PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } }
        $some = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @(); SharePointBuilds = @(); Minimums = @(); Products = @($app) }
        $null = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $some; Error = ''; Messages = @() })
        $global:StatusTest.FactCalls | Should -Be 1
        $global:StatusTest.FactArguments.ReadPrograms | Should -BeTrue
    }

    It 'does not ask for the list of the programs for a baseline that has no Products at all, as the one of before' {
        $null = Invoke-Status
        $global:StatusTest.FactArguments.ReadPrograms | Should -BeFalse
    }

    It 'judges an application of the baseline from the list that the servers gave, and gives its rows under its name' {
        $app = [PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } }
        $minimum = [PSCustomObject]@{ Id = 'NPP-min'; Product = 'NotepadPlusPlus'; Minimum = '8.6.0'; Kb = ''; Severity = 'Warning'; Reason = ''; Source = '' }
        $baseline = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @(); SharePointBuilds = @(); Minimums = @($minimum); Products = @($app) }
        $fact = New-Fact -Server 'WFE1'
        $fact | Add-Member -MemberType NoteProperty -Name ProgramsState -Value 'Read'
        $fact | Add-Member -MemberType NoteProperty -Name Programs -Value @([PSCustomObject]@{ Name = 'Notepad++ (64-bit x64)'; Version = '8.5.1' })
        $rows = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $baseline; Error = ''; Messages = @() }) -Facts @($fact) -Servers @('WFE1')
        $found = @($rows | Where-Object { $_.Product -eq 'Notepad++' })
        $found.Count | Should -Be 1
        $found[0].Check | Should -Be 'BelowMinimum'
    }

    It 'asks for System.Web.dll alone when the baseline has no CVE of .NET Framework' {
        $baseline = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @(); SharePointBuilds = @(); Minimums = @() }
        $null = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $baseline; Error = ''; Messages = @() })
        @($global:StatusTest.FactArguments.DotNetFile) | Should -Be @('System.Web.dll')
    }

    It 'judges what it reads, with the shipped baseline: the CVE of .NET Framework is a failure, the rest of the lab is fine' {
        $rows = Invoke-Status -Facts @((New-Fact))
        $rows | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' } | Should -Not -BeNullOrEmpty
        $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Product -eq 'Windows Server' } | Should -Not -BeNullOrEmpty
        foreach ($row in $rows) { $row.Farm | Should -Be 'CONTENT' }
    }

    It 'reads nothing when every check is turned off' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding', 'BelowMinimum', 'NotInBaseline', 'BaselineStale') } }
        $rows = Invoke-Status -Setting $setting
        $rows.Count | Should -Be 0
        $global:StatusTest.DataCalls | Should -Be 0
        $global:StatusTest.FactCalls | Should -Be 0
    }

    It 'still reads when only some checks are turned off' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('BaselineStale') } }
        $null = Invoke-Status -Setting $setting
        $global:StatusTest.FactCalls | Should -Be 1
    }

    It 'gives nothing for a farm that has no server fact' {
        (Invoke-Status -Facts @()).Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineStatus: the baseline' {
    It 'writes each message about the baseline file as a warning, with the farm, and still judges' {
        $data = [PSCustomObject]@{ Baseline = $script:shipped; Error = ''; Messages = @('VersionBaseline.custom.json.Advisories[1] needs an Id: it is ignored.') }
        $rows = Invoke-Status -Data $data
        @($global:StatusTest.Warnings).Count | Should -Be 1
        $global:StatusTest.Warnings[0] | Should -Match "Version baseline of farm 'CONTENT': VersionBaseline\.custom\.json\.Advisories\[1\] needs an Id"
        $rows.Count | Should -BeGreaterThan 0
    }

    It 'gives one NotChecked row, and reads no version, when the baseline cannot be read' {
        $data = [PSCustomObject]@{ Baseline = $null; Error = "The version baseline file 'C:\x' does not exist"; Messages = @() }
        $rows = Invoke-Status -Data $data
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'The version baseline could not be read'
        $rows[0].Detail | Should -Match 'does not exist'
        $global:StatusTest.FactCalls | Should -Be 0
    }

    It 'gives a NotChecked row, and does not stop, when reading the baseline throws' {
        $rows = Invoke-Status -DataThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'the disk is gone'
    }
}

Describe 'Get-SPSVersionBaselineStatus: it never stops a run, and never takes a failure for a farm with no problem' {
    It 'gives a NotChecked row that says why, and warns, when the versions cannot be read' {
        $rows = Invoke-Status -FactThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Product | Should -Be 'Versions'
        $rows[0].Detail | Should -Match 'The versions of the servers could not be read \(no CredSSP\): the check was not done'
        $rows[0].Recommendation | Should -Match 'not a finding about the servers'
        $rows[0].IsInfo | Should -BeTrue
        @($global:StatusTest.Warnings | Where-Object -FilterScript { $_ -match 'could not be read' }).Count | Should -Be 1
    }

    It 'gives a NotChecked row that says why, and warns, when the judge breaks' {
        $rows = Invoke-Status -JudgeThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'could not be judged \(broken\)'
        $rows[0].Recommendation | Should -Match 'issues'
        @($global:StatusTest.Warnings | Where-Object -FilterScript { $_ -match 'could not be judged' }).Count | Should -Be 1
    }

    It 'keeps the other servers when one of them could not be read' {
        $failed = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'WFE2'; Error = 'Access is denied' }
        $rows = Invoke-Status -Facts @((New-Fact -Server 'WFE1'), $failed)
        @($rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' -and $_.Server -eq 'WFE2' }).Count | Should -Be 1
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Server -eq 'WFE1' }).Count | Should -BeGreaterThan 0
    }

    It 'works without a setting, with the defaults' {
        (Invoke-Status).Count | Should -BeGreaterThan 0
    }
}

Describe 'Get-SPSVersionBaselineStatus: the SQL servers, which are the instances that the SQL checks read' {
    BeforeAll {
        # What Get-SPSSqlStatus gives for an instance: the alias that SharePoint uses, the name that SQL Server says, and its version
        function script:New-Instance {
            param([string]$SqlServer = 'sqlalias', [string]$ServerName = 'SQL1', [string]$Version = '16.0.1000.6', [string]$Edition = 'Developer Edition (64-bit)', [string]$Level = 'RTM', [string]$Update = '', [string]$Recommendation = '')
            [PSCustomObject]@{ Farm = 'CONTENT'; SqlServer = $SqlServer; ServerName = $ServerName; Edition = $Edition; Version = $Version; ProductLevel = $Level; UpdateLevel = $Update; MaxDop = 1; Recommendation = $Recommendation; IsInfo = ($Edition -ne 'unreachable') }
        }
        $script:important = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ MinSeverity = 'Important' } }
    }

    It 'judges no SQL Server when it is given no instance' {
        $rows = Invoke-Status
        @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' }).Count | Should -Be 0
    }

    It 'judges the instances that it is given, by the name that SQL Server says and not by the alias that SharePoint uses' {
        $rows = Invoke-Status -Setting $script:important -SqlInstance @((New-Instance))
        $sql = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' })
        @($sql | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 1
        $sql | ForEach-Object -Process { $_.Server | Should -Be 'SQL1' }
        @($sql | Where-Object -FilterScript { $_.Check -eq 'Verified' })[0].Detail | Should -Match 'SQL Server 2022 is supported until 2033-01-11'
        @($sql | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' })[0].Target | Should -Be 'SQL2022-2026-12'
    }

    It 'does not read the SQL servers again: the versions come from the instances and the remote reader is not asked for them' {
        $null = Invoke-Status -SqlInstance @((New-Instance))
        $global:StatusTest.FactCalls | Should -Be 1
        @($global:StatusTest.FactArguments.Servers) | Should -Be @('WFE1', 'WFE2')
    }

    It 'takes the alias for the name of the server when the instance has no name' {
        $rows = Invoke-Status -SqlInstance @((New-Instance -SqlServer 'sqlalias' -ServerName ''))
        @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' })[0].Server | Should -Be 'sqlalias'
    }

    It 'keeps the instance that was read when a later query of the same endpoint failed, whatever the order (<Name>)' -ForEach @(
        @{ Name = 'the failure last'; FailureFirst = $false }
        @{ Name = 'the failure first'; FailureFirst = $true }
    ) {
        # Get-SPSSqlStatus adds the instance row first and, if a later query throws, an unreachable row named by the endpoint: both come from one connection
        $read = New-Instance -SqlServer 'sqlalias' -ServerName 'SQL1'
        $later = New-Instance -SqlServer 'sqlalias' -ServerName 'sqlalias' -Version '' -Edition 'unreachable' -Level '' -Recommendation 'Query failed: timeout on msdb'
        $instances = if ($FailureFirst) { @($later, $read) } else { @($read, $later) }
        $rows = Invoke-Status -Setting $script:important -SqlInstance $instances
        $sql = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' })
        @($sql | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Count | Should -Be 0
        @($sql | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 1
        @($sql | ForEach-Object -Process { $_.Server } | Select-Object -Unique) | Should -Be @('SQL1')
    }

    It 'does not take for the read of an endpoint a row that has no version, whatever its edition says' {
        $empty = New-Instance -SqlServer 'sqlalias' -ServerName 'sqlalias' -Version '' -Edition 'Developer Edition (64-bit)'
        $read = New-Instance -SqlServer 'sqlalias' -ServerName 'SQL1'
        $rows = Invoke-Status -Setting $script:important -SqlInstance @($empty, $read)
        $sql = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' })
        @($sql | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Count | Should -Be 0
        @($sql | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 1
    }

    It 'keeps one NotChecked row for an endpoint that failed twice, and one for each endpoint that failed' {
        $a1 = New-Instance -SqlServer 'sqlalias' -ServerName 'sqlalias' -Version '' -Edition 'unreachable' -Recommendation 'Query failed: first'
        $a2 = New-Instance -SqlServer 'SQLALIAS' -ServerName 'SQLALIAS' -Version '' -Edition 'unreachable' -Recommendation 'Query failed: second'
        $b = New-Instance -SqlServer 'other' -ServerName 'other' -Version '' -Edition 'unreachable' -Recommendation 'Query failed: third'
        $rows = Invoke-Status -SqlInstance @($a1, $a2, $b)
        $notChecked = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'NotChecked' })
        @($notChecked | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('other', 'sqlalias')
    }

    It 'judges an instance that two aliases reach once' {
        $rows = Invoke-Status -Setting $script:important -SqlInstance @((New-Instance -SqlServer 'alias1'), (New-Instance -SqlServer 'alias2'))
        @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 1
    }

    It 'gives a NotChecked row, with the reason, for an instance that could not be reached, and still judges the others' {
        $down = New-Instance -SqlServer 'SQL9' -ServerName 'SQL9' -Version '' -Edition 'unreachable' -Level '' -Recommendation 'Query failed: A network-related or instance-specific error occurred'
        $rows = Invoke-Status -SqlInstance @($down, (New-Instance))
        $notChecked = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'NotChecked' })
        $notChecked.Count | Should -Be 1
        $notChecked[0].Server | Should -Be 'SQL9'
        $notChecked[0].Detail | Should -Be 'The version of this SQL Server could not be read (A network-related or instance-specific error occurred): the check was not done.'
        @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'Verified' -and $_.Server -eq 'SQL1' }).Count | Should -Be 1
    }

    It 'says that the instance did not answer when the unreachable row gives no reason' {
        $down = New-Instance -SqlServer 'SQL9' -ServerName 'SQL9' -Version '' -Edition 'unreachable' -Recommendation ''
        $rows = Invoke-Status -SqlInstance @($down)
        @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'NotChecked' })[0].Detail | Should -Match 'could not be read \(the instance did not answer\)'
    }

    It 'gives a NotChecked row for an instance that answered with no version' {
        $rows = Invoke-Status -SqlInstance @((New-Instance -Version ''))
        $notChecked = @($rows | Where-Object -FilterScript { $_.Product -eq 'SQL Server' -and $_.Check -eq 'NotChecked' })
        $notChecked.Count | Should -Be 1
        $notChecked[0].Detail | Should -Match 'The version of this SQL Server could not be read: the check was not done'
    }

    It 'shows the level of the build that the instance gave (RTM, CU28) in the detail' {
        $rows = Invoke-Status -Setting $script:important -SqlInstance @((New-Instance -Version '16.0.4325.4' -Level 'RTM' -Update 'CU28'))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'AdvisoryNotFixed' -and $_.Product -eq 'SQL Server' })[0].Detail | Should -Match 'SQL Server build 16.0.4325.4 \(RTM, CU28\) is on the CU track'
    }

    It 'gives the NotChecked row of the baseline, and nothing of SQL Server, when the baseline cannot be read' {
        $rows = Invoke-Status -Data ([PSCustomObject]@{ Baseline = $null; Error = 'the file is gone'; Messages = @() }) -SqlInstance @((New-Instance))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Product | Should -Be 'Versions'
    }

    It 'does not stop the run when the judge breaks, with SQL servers too' {
        $rows = Invoke-Status -JudgeThrows -SqlInstance @((New-Instance))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'could not be judged \(broken\)'
    }
}
