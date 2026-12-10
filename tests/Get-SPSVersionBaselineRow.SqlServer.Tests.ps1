# Tests of the judge of the version baseline for SQL Server (#177): Get-SPSVersionBaselineRow with the facts of the SQL servers. Pure: facts and a
# baseline in, rows out. What it must get right: the end of support of a SQL Server version found by its major version, a security update judged
# on the track of the build (GDR under the first cumulative update, CU from it) and never as a raw number across the tracks, a minimum build that
# applies to its own major version only, what is fine (only what was judged), and what could not be read (never a clean result).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-SqlLifecycle {
        param([string]$Id, [string]$Name, [int]$Major, [string]$CuStart, [string]$Main, [string]$Ext)
        $entry = [ordered]@{ Id = $Id; Product = 'SqlServer'; Name = $Name; SqlMajor = $Major }
        if ($CuStart) { $entry['CuStart'] = $CuStart }
        $entry['MainstreamEnd'] = [datetime]$Main; $entry['ExtendedEnd'] = [datetime]$Ext; $entry['Source'] = "https://learn.microsoft.com/lifecycle/$Id"
        [PSCustomObject]$entry
    }
    function script:New-SqlAdvisory {
        param([string]$Id = 'SQL2022-2026-12', [string]$Severity = 'Important', [string]$Line = '16.0', $Fixed = $null, $Kb = $null, $Cves = $null)
        if ($null -eq $Fixed) { $Fixed = [ordered]@{ $Line = [ordered]@{ GDR = '16.0.1230.4'; CU = '16.0.4335.5' } } }
        if ($null -eq $Kb) { $Kb = [ordered]@{ $Line = [ordered]@{ GDR = '5136059'; CU = '5133578' } } }
        $entry = [ordered]@{ Id = $Id; Title = 'SQL Server 2022 security update, December 8, 2026'; Severity = $Severity; Published = [datetime]'2026-12-08'; Product = 'SqlServer'; File = ''; Fixed = $Fixed; Kb = $Kb; Source = "https://support.microsoft.com/$Id" }
        if ($null -ne $Cves) { $entry['Cves'] = @($Cves) }
        [PSCustomObject]$entry
    }
    function script:New-SqlMinimum {
        param([string]$Id = 'Sql2016-SP3', [string]$Minimum = '13.0.6300.2', [string]$Severity = 'Critical')
        [PSCustomObject]@{ Id = $Id; Product = 'SqlServer'; Minimum = $Minimum; Kb = '5003279'; Severity = $Severity; Reason = 'Earlier builds are out of support.'; Source = 'https://learn.microsoft.com/lifecycle/sql-server-2016' }
    }
    function script:New-SqlBaseline {
        param($Lifecycle = $null, $Advisories = $null, $Minimums = $null, [string]$UpdatedOn = '2026-12-09')
        if ($null -eq $Lifecycle) {
            $Lifecycle = @(
                (New-SqlLifecycle -Id 'SqlServer2016' -Name 'SQL Server 2016' -Major 13 -CuStart '' -Main '2021-07-13' -Ext '2026-07-14'),
                (New-SqlLifecycle -Id 'SqlServer2019' -Name 'SQL Server 2019' -Major 15 -CuStart '15.0.4003.23' -Main '2025-02-28' -Ext '2030-01-08'),
                (New-SqlLifecycle -Id 'SqlServer2022' -Name 'SQL Server 2022' -Major 16 -CuStart '16.0.4003.1' -Main '2028-01-11' -Ext '2033-01-11'))
        }
        if ($null -eq $Advisories) { $Advisories = @((New-SqlAdvisory -Cves @('CVE-2026-116937', 'CVE-2026-116938', 'CVE-2026-116942'))) }
        if ($null -eq $Minimums) { $Minimums = @() }
        [PSCustomObject]@{ UpdatedOn = [datetime]$UpdatedOn; Lifecycle = @($Lifecycle); Advisories = @($Advisories); SharePointBuilds = @(); Minimums = @($Minimums) }
    }
    function script:New-SqlFact {
        param([string]$Server = 'SQL1', [string]$Version = '16.0.4335.5', [string]$Level = 'RTM', [string]$Update = 'CU28', [string]$Error = '')
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Version = $Version; ProductLevel = $Level; UpdateLevel = $Update; Edition = 'Standard Edition (64-bit)'; Error = $Error }
    }
    # The security update is judged from Important: the default (Critical) judges nothing below it
    function script:Invoke-SqlJudge {
        param($Facts = $null, $Baseline = $null, $Config = $null, [string]$Now = '2026-12-10', $ServerFacts = $null)
        if ($null -eq $Facts) { $Facts = @((New-SqlFact)) }
        if ($null -eq $Baseline) { $Baseline = New-SqlBaseline }
        if ($null -eq $Config) { $Config = @{ VersionBaseline = @{ MinSeverity = 'Important' } } }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config $Config
        $found = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $Baseline; Q = $Facts; F = $ServerFacts; N = [datetime]$Now } {
            param($S, $B, $Q, $F, $N)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact $F -SqlFact $Q -Now $N)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    function script:Select-Rows {
        param($Rows, [string]$Check = '', [string]$Product = '', [string]$Server = '')
        $found = @($Rows | Where-Object -FilterScript { ($Check -eq '' -or $_.Check -eq $Check) -and ($Product -eq '' -or $_.Product -eq $Product) -and ($Server -eq '' -or $_.Server -eq $Server) })
        , $found
    }
    function script:Get-RowSeverity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineRow: SQL Server that is fine' {
    It 'says what is fine in one Verified row that counts as OK: the lifecycle and the security update, on the track of the build' {
        $rows = Invoke-SqlJudge
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Product | Should -Be 'SQL Server'
        $rows[0].Server | Should -Be 'SQL1'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -BeNullOrEmpty
        $rows[0].Detail | Should -Be 'SQL Server 2022 is supported until 2033-01-11; build 16.0.4335.5 is on the CU track and has the fix for SQL2022-2026-12 (baseline of 2026-12-09)'
        Get-RowSeverity -Row $rows[0] | Should -Be 'ok'
    }

    It 'says the GDR track for a build of the GDR track, which is under the CU build but is the fixed build of its own track' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.1230.4' -Update ''))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Match 'build 16.0.1230.4 is on the GDR track and has the fix for SQL2022-2026-12'
    }

    It 'takes a build above the fixed build of its track as fine (<Name>)' -ForEach @(
        @{ Name = 'a later cumulative update'; Version = '16.0.4400.1'; Track = 'CU' }
        @{ Name = 'a later GDR'; Version = '16.0.1240.2'; Track = 'GDR' }
        @{ Name = 'the same revision'; Version = '16.0.4335.5'; Track = 'CU' }
    ) {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version $Version))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $rows[0].Detail | Should -Match "is on the $Track track and has the fix"
    }

    It 'gives one row for the servers that have the same statement, and one for each different statement' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'SQL1'), (New-SqlFact -Server 'SQL2'), (New-SqlFact -Server 'SQL3' -Version '16.0.1230.4' -Update ''))
        $verified = Select-Rows $rows -Check 'Verified'
        $verified.Count | Should -Be 2
        @($verified | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('SQL1, SQL2', 'SQL3')
    }

    It 'has the same columns as every row of the check' {
        $rows = Invoke-SqlJudge
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Product', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
        $rows[0].Farm | Should -Be 'CONTENT'
    }
}

Describe 'Get-SPSVersionBaselineRow: the security update of SQL Server, on the track of the build' {
    It 'finds the build of the lab, an RTM that no update touched, under the fix of the GDR track (16.0.1000.6 under 16.0.1230.4)' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        $found = Select-Rows $rows -Check 'AdvisoryNotFixed'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'SQL2022-2026-12'
        $found[0].Product | Should -Be 'SQL Server'
        $found[0].Detail | Should -Be 'SQL2022-2026-12 (Important): SQL Server 2022 security update, December 8, 2026. SQL Server build 16.0.1000.6 (RTM) is on the GDR track and is under the build that fixes it on that track, 16.0.1230.4. The update fixes 3 CVE.'
        $found[0].Recommendation | Should -Match 'Install the update KB5136059 on this SQL Server instance \(the GDR track keeps the instance on the security fixes only\)'
        $found[0].Recommendation | Should -Match 'Plan a restart of the SQL Server service'
        $found[0].Recommendation | Should -Match 'SPSWeather never installs an update'
        $found[0].Recommendation | Should -Match 'https://support.microsoft.com/SQL2022-2026-12'
    }

    It 'finds a cumulative update under the fix of the CU track, with the KB of that track (16.0.4325.4 under 16.0.4335.5)' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.4325.4'))
        $found = (Select-Rows $rows -Check 'AdvisoryNotFixed')[0]
        $found.Detail | Should -Match 'SQL Server build 16.0.4325.4 \(RTM, CU28\) is on the CU track and is under the build that fixes it on that track, 16.0.4335.5'
        $found.Recommendation | Should -Match 'Install the update KB5133578 on this SQL Server instance \(the CU track follows the cumulative updates\)'
    }

    It 'never compares a build with the fixed build of the other track: a GDR build is not under the CU build, and a CU build is not above the GDR build' {
        # 16.0.1230.4 is below 16.0.4335.5 as a number: judged across the tracks it would be a failure. 16.0.4003.1 is above 16.0.1230.4: judged across the tracks it would be fine.
        (Select-Rows (Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.1230.4'))) -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows (Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.4003.1' -Update 'CU1'))) -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'puts the first cumulative update, and every build from it, on the CU track, and the build just under it on the GDR track' {
        # A GDR build that is right under the first cumulative update (16.0.4003.1), so that the limit is the one that decides
        $advisory = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.4002.9'; CU = '16.0.4335.5' } })
        $baseline = New-SqlBaseline -Advisories @($advisory)
        $first = (Select-Rows (Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.4003.1'))) -Check 'AdvisoryNotFixed')[0]
        $first.Detail | Should -Match 'is on the CU track and is under the build that fixes it on that track, 16.0.4335.5'
        $below = (Select-Rows (Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.4002.5'))) -Check 'AdvisoryNotFixed')[0]
        $below.Detail | Should -Match 'is on the GDR track and is under the build that fixes it on that track, 16.0.4002.9'
    }

    It 'takes the track of each major version from its own first cumulative update (SQL Server 2019 starts its cumulative updates at 15.0.4003.23)' {
        $advisories = @((New-SqlAdvisory), (New-SqlAdvisory -Id 'SQL2019-2026-12' -Line '15.0' -Fixed ([ordered]@{ '15.0' = [ordered]@{ GDR = '15.0.2220.5'; CU = '15.0.4520.7' } }) -Kb ([ordered]@{ '15.0' = [ordered]@{ GDR = '5136061'; CU = '5136060' } })))
        $baseline = New-SqlBaseline -Advisories $advisories
        $gdr = Select-Rows (Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Server 'S19' -Version '15.0.2000.5' -Update ''))) -Check 'AdvisoryNotFixed'
        $gdr.Count | Should -Be 1
        $gdr[0].Target | Should -Be 'SQL2019-2026-12'
        $gdr[0].Detail | Should -Match 'is on the GDR track and is under the build that fixes it on that track, 15.0.2220.5'
        $cu = Select-Rows (Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Server 'S19' -Version '15.0.4430.1' -Update 'CU32'))) -Check 'AdvisoryNotFixed'
        $cu[0].Detail | Should -Match 'is on the CU track and is under the build that fixes it on that track, 15.0.4520.7'
    }

    It 'judges only the update of the major version of the server (a SQL Server 2019 is not judged by the update of SQL Server 2022)' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'S19' -Version '15.0.2000.5' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'SQL2022-2026-12'
    }

    It 'does not judge a track that the update does not give, and says nothing about it' {
        $advisory = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = [ordered]@{ CU = '16.0.4335.5' } })
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Advisories @($advisory)) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'SQL2022-2026-12'
    }

    It 'names the update without its KB when the baseline gives none for the track' {
        $advisory = New-SqlAdvisory -Kb ([ordered]@{ '16.0' = [ordered]@{ CU = '5133578' } })
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Advisories @($advisory)) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed')[0].Recommendation | Should -Match 'Install the update that fixes SQL2022-2026-12 for the GDR track of SQL Server 16.0 on this SQL Server instance'
    }

    It 'does not say how many CVE the update fixes when the baseline does not list them' {
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Advisories @((New-SqlAdvisory))) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed')[0].Detail | Should -Not -Match 'CVE\.'
    }

    It 'shows the level of the build when the instance says it, and the build alone when it does not' {
        $alone = Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.1000.6' -Level '' -Update ''))
        (Select-Rows $alone -Check 'AdvisoryNotFixed')[0].Detail | Should -Match 'SQL Server build 16.0.1000.6 is on the GDR track'
    }
}

Describe 'Get-SPSVersionBaselineRow: the severity of the update of SQL Server' {
    It 'is a warning for an Important update, a failure for a Critical one' {
        $important = (Select-Rows (Invoke-SqlJudge -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))) -Check 'AdvisoryNotFixed')[0]
        $important.IsInfo | Should -BeTrue
        Get-RowSeverity -Row $important | Should -Be 'warn'
        $baseline = New-SqlBaseline -Advisories @((New-SqlAdvisory -Severity 'Critical'))
        $critical = (Select-Rows (Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))) -Check 'AdvisoryNotFixed')[0]
        $critical.IsInfo | Should -BeFalse
        Get-RowSeverity -Row $critical | Should -Be 'fail'
        $critical.Detail | Should -Match '^SQL2022-2026-12 \(Critical\)'
    }

    It 'judges nothing below MinSeverity, which is Critical by default: the update is neither reported nor said to be fixed' {
        $rows = Invoke-SqlJudge -Config @{} -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Be 'SQL Server 2022 is supported until 2033-01-11 (baseline of 2026-12-09)'
        $fixed = Invoke-SqlJudge -Config @{} -Facts @((New-SqlFact -Version '16.0.4335.5'))
        $fixed[0].Detail | Should -Not -Match 'has the fix'
    }

    It 'judges an update of any severity when MinSeverity says so (<Severity>)' -ForEach @(
        @{ Severity = 'Moderate' }, @{ Severity = 'Low' }
    ) {
        $baseline = New-SqlBaseline -Advisories @((New-SqlAdvisory -Severity $Severity))
        $rows = Invoke-SqlJudge -Baseline $baseline -Config @{ VersionBaseline = @{ MinSeverity = 'Low' } } -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: the end of support of SQL Server' {
    It 'fails for a version past the end of its extended support (SQL Server 2016, the day after 2026-07-14), with the way out, and says nothing of it being fine' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.7095.1' -Level 'SP3' -Update ''))
        $found = Select-Rows $rows -Check 'LifecycleEnded'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'SqlServer2016'
        $found[0].IsInfo | Should -BeFalse
        Get-RowSeverity -Row $found[0] | Should -Be 'fail'
        $found[0].Detail | Should -Be 'SQL Server 2016 reached the end of its extended support on 2026-07-14: Microsoft no longer releases security updates for it.'
        $found[0].Recommendation | Should -Match 'Move the databases of the farm to a supported version of SQL Server'
        $found[0].Recommendation | Should -Match 'Extended Security Update subscription'
        $found[0].Recommendation | Should -Match 'https://learn.microsoft.com/lifecycle/SqlServer2016'
        (Select-Rows $rows -Check 'Verified').Count | Should -Be 0
    }

    It 'still supports the last day of the extended support (it only warns that it ends today), and fails from the day after' {
        $last = Invoke-SqlJudge -Facts @((New-SqlFact -Version '13.0.7095.1')) -Now '2026-07-14'
        (Select-Rows $last -Check 'LifecycleEnded').Count | Should -Be 0
        (Select-Rows $last -Check 'LifecycleEnding')[0].Detail | Should -Be 'SQL Server 2016 reaches the end of its extended support on 2026-07-14 (0 days from now).'
        $after = Invoke-SqlJudge -Facts @((New-SqlFact -Version '13.0.7095.1')) -Now '2026-07-15'
        (Select-Rows $after -Check 'LifecycleEnded').Count | Should -Be 1
        (Select-Rows $after -Check 'LifecycleEnding').Count | Should -Be 0
    }

    It 'warns within WarnBeforeEndDays of the end, with the days left' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version '13.0.7095.1')) -Now '2026-07-04'
        $found = Select-Rows $rows -Check 'LifecycleEnding'
        $found.Count | Should -Be 1
        $found[0].Detail | Should -Be 'SQL Server 2016 reaches the end of its extended support on 2026-07-14 (10 days from now).'
        $found[0].IsInfo | Should -BeTrue
        Get-RowSeverity -Row $found[0] | Should -Be 'warn'
    }

    It 'says that mainstream support has ended while extended support still runs, as a fact and not as a problem' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'S19' -Version '15.0.4520.7' -Update 'CU32'))
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Match 'SQL Server 2019 is supported until 2030-01-08; mainstream support ended on 2025-02-28'
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
    }

    It 'warns, without a failure, for a major version that the baseline does not know, and does not judge its updates' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'NEW1' -Version '18.0.1000.1' -Update ''))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotInBaseline'
        $rows[0].Target | Should -Be 'SQL Server 18.0'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Detail | Should -Match 'no lifecycle entry for SQL Server 18.0 \(build 18.0.1000.1\)'
        $rows[0].Recommendation | Should -Match 'VersionBaseline.custom.json'
    }

    It 'does not take a lifecycle entry of SQL Server for the one of a Windows build, even when a hand-written baseline gives it a build' {
        $sql = New-SqlLifecycle -Id 'SqlServer2022' -Name 'SQL Server 2022' -Major 16 -CuStart '16.0.4003.1' -Main '2020-01-01' -Ext '2020-01-02'
        $sql | Add-Member -MemberType NoteProperty -Name WindowsBuild -Value 20348
        $server = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'WFE1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' }
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Lifecycle @($sql)) -ServerFacts @($server) -Facts @()
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
        (Select-Rows $rows -Check 'NotInBaseline' -Product 'Windows Server')[0].Target | Should -Be 'build 20348'
    }

    It 'does not look a SQL Server up by the Windows build, nor Windows Server by the major version of SQL Server' {
        $lifecycle = @((New-SqlLifecycle -Id 'SqlServer2022' -Name 'SQL Server 2022' -Major 16 -CuStart '16.0.4003.1' -Main '2028-01-11' -Ext '2033-01-11'), [PSCustomObject]@{ Id = 'WindowsServer16'; Product = 'WindowsServer'; Name = 'Windows Server 16'; WindowsBuild = 16; MainstreamEnd = [datetime]'2020-01-01'; ExtendedEnd = [datetime]'2020-01-02'; Source = '' })
        $baseline = New-SqlBaseline -Lifecycle $lifecycle
        $rows = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact))
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
        $rows[0].Detail | Should -Match '^SQL Server 2022 is supported until 2033-01-11'
    }
}

Describe 'Get-SPSVersionBaselineRow: what the baseline cannot say about SQL Server' {
    It 'warns when a major version has no first cumulative update, since the track of the build is then not known, and judges no update' {
        $lifecycle = @((New-SqlLifecycle -Id 'SqlServer2022' -Name 'SQL Server 2022' -Major 16 -CuStart '' -Main '2028-01-11' -Ext '2033-01-11'))
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Lifecycle $lifecycle) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        $found = Select-Rows $rows -Check 'NotInBaseline'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'SQL Server 16.0'
        $found[0].Detail | Should -Match 'does not say where the cumulative updates of SQL Server 16.0 start \(CuStart\)'
        $found[0].Recommendation | Should -Match 'CuStart'
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
    }

    It 'does not warn about the first cumulative update when no update is judged for that version (no update for it, or an update under MinSeverity)' {
        $lifecycle = @((New-SqlLifecycle -Id 'SqlServer2022' -Name 'SQL Server 2022' -Major 16 -CuStart '' -Main '2028-01-11' -Ext '2033-01-11'))
        $none = Invoke-SqlJudge -Baseline (New-SqlBaseline -Lifecycle $lifecycle -Advisories @((New-SqlAdvisory -Id 'SQL2019-2026-12' -Line '15.0' -Fixed ([ordered]@{ '15.0' = [ordered]@{ CU = '15.0.4520.7' } }) -Kb ([ordered]@{})))) -Facts @((New-SqlFact))
        (Select-Rows $none -Check 'NotInBaseline').Count | Should -Be 0
        $low = Invoke-SqlJudge -Baseline (New-SqlBaseline -Lifecycle $lifecycle) -Config @{} -Facts @((New-SqlFact))
        (Select-Rows $low -Check 'NotInBaseline').Count | Should -Be 0
    }

    It 'does not judge an update whose fixed build is not on its track, and says so instead of switching it off in silence (<Name>)' -ForEach @(
        @{ Name = 'a GDR build from the first cumulative update on'; Fixed = @{ GDR = '16.0.4335.5'; CU = '16.0.4400.1' }; Version = '16.0.1000.6'; Update = '' }
        @{ Name = 'a CU build under the first cumulative update'; Fixed = @{ GDR = '16.0.1230.4'; CU = '16.0.1300.1' }; Version = '16.0.4325.4'; Update = 'CU28' }
    ) {
        $advisory = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = $Fixed })
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Advisories @($advisory)) -Facts @((New-SqlFact -Version $Version -Update $Update))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $found = Select-Rows $rows -Check 'NotInBaseline'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'SQL2022-2026-12'
        $found[0].Detail | Should -Match 'which is not a build of that track \(the first cumulative update is 16.0.4003.1\)'
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Not -Match 'has the fix'
    }
}

Describe 'Get-SPSVersionBaselineRow: the limit between the two tracks of SQL Server' {
    It 'does not take as the fix of the GDR track the build of the first cumulative update itself, which is on the CU track' {
        $advisory = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.4003.1'; CU = '16.0.4335.5' } })
        $rows = Invoke-SqlJudge -Baseline (New-SqlBaseline -Advisories @($advisory)) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Check 'NotInBaseline')[0].Target | Should -Be 'SQL2022-2026-12'
    }

    It 'takes as the fix of the CU track the build of the first cumulative update itself: it is the first build of that track' {
        $advisory = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.1230.4'; CU = '16.0.4003.1' } })
        $baseline = New-SqlBaseline -Advisories @($advisory)
        $fixed = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.4003.1' -Update 'CU1'))
        (Select-Rows $fixed -Check 'NotInBaseline').Count | Should -Be 0
        (Select-Rows $fixed -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $fixed -Check 'Verified')[0].Detail | Should -Match 'build 16.0.4003.1 is on the CU track and has the fix for SQL2022-2026-12'
        $below = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.4003.0' -Update ''))
        (Select-Rows $below -Check 'NotInBaseline').Count | Should -Be 0
        (Select-Rows $below -Check 'AdvisoryNotFixed').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: what is turned off, and what an exception hides, is never said to be fine (SQL Server)' {
    It 'says nothing of the update when AdvisoryNotFixed is turned off, and still judges the end of support' {
        $config = @{ VersionBaseline = @{ MinSeverity = 'Important'; Disabled = @('AdvisoryNotFixed') } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'SQL2' -Version '16.0.4335.5'), (New-SqlFact -Server 'OLD1' -Version '13.0.7095.1'))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 1
        foreach ($row in (Select-Rows $rows -Check 'Verified')) { $row.Detail | Should -Not -Match 'has the fix' }
    }

    It 'hides the row of an exception on the update, by its Id, and does not say that its subject is fine' {
        $config = @{ VersionBaseline = @{ MinSeverity = 'Important'; Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'SQL2022-2026-12'; Reason = 'Patched next week' }) } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'SQL2' -Version '16.0.4335.5'))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        foreach ($row in (Select-Rows $rows -Check 'Verified')) { $row.Detail | Should -Not -Match 'has the fix' }
    }

    It 'hides an exception that names the product SQL Server and one server, and keeps the others' {
        $config = @{ VersionBaseline = @{ MinSeverity = 'Important'; Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Product = 'SQL Server'; Server = 'SQL1'; Reason = 'Lab' }) } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'SQL2' -Version '16.0.1000.6' -Update ''))
        $found = Select-Rows $rows -Check 'AdvisoryNotFixed'
        $found.Count | Should -Be 1
        $found[0].Server | Should -Be 'SQL2'
    }

    It 'lets an Extended Security Update subscription cover SQL Server 2016 with an exception on its lifecycle entry' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'LifecycleEnded'; Target = 'SqlServer2016'; Reason = 'Extended Security Updates year 1' }) } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.7095.1'))
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
        (Select-Rows $rows -Check 'Verified').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: an exception and the instance of a SQL Server' {
    It 'matches the instance by its name too: an exception for <Exception> <Outcome> the row of <Row>' -ForEach @(
        @{ Exception = 'SQL1.contoso.com\INST2'; Row = 'SQL1'; Hidden = $false; Outcome = 'does not hide' }
        @{ Exception = 'SQL1.contoso.com\INST2'; Row = 'SQL1\INST2'; Hidden = $true; Outcome = 'hides' }
        @{ Exception = 'SQL1\INST2'; Row = 'SQL1\inst2'; Hidden = $true; Outcome = 'hides' }
        @{ Exception = 'SQL1\INST2'; Row = 'SQL1\INST3'; Hidden = $false; Outcome = 'does not hide' }
        @{ Exception = 'SQL1'; Row = 'SQL1\INST2'; Hidden = $false; Outcome = 'does not hide' }
        @{ Exception = 'SQL1'; Row = 'SQL1'; Hidden = $true; Outcome = 'hides' }
        @{ Exception = 'SQL1\INST2'; Row = 'SQL1'; Hidden = $false; Outcome = 'does not hide' }
        @{ Exception = 'SQL1.contoso.com\INST2'; Row = 'SQL1.fabrikam.com\INST2'; Hidden = $false; Outcome = 'does not hide' }
        @{ Exception = 'sql1\INST2'; Row = 'SQL1.contoso.com\INST2'; Hidden = $true; Outcome = 'hides' }
    ) {
        $config = @{ VersionBaseline = @{ MinSeverity = 'Important'; Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Server = $Exception; Reason = 'x' }) } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Server $Row -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be $(if ($Hidden) { 0 } else { 1 })
    }

    It 'still matches a Windows server by its short name or its name with a domain, which have no instance' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'LifecycleEnded'; Server = 'APP1.contoso.com' }) } }
        $facts = @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2016 Standard'; OsBuild = 14393; OsUbr = 5000; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' })
        $baseline = New-SqlBaseline -Lifecycle @([PSCustomObject]@{ Id = 'WindowsServer2016'; Product = 'WindowsServer'; Name = 'Windows Server 2016'; WindowsBuild = 14393; MainstreamEnd = [datetime]'2022-01-11'; ExtendedEnd = [datetime]'2026-01-12'; Source = '' })
        $rows = Invoke-SqlJudge -Baseline $baseline -Config $config -ServerFacts $facts -Facts @()
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: a minimum build of SQL Server' {
    It 'finds a SQL Server 2016 under its minimum build, with the severity of the entry and the KB' {
        $baseline = New-SqlBaseline -Minimums @((New-SqlMinimum))
        $rows = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.5026.0' -Level 'SP2' -Update ''))
        $found = Select-Rows $rows -Check 'BelowMinimum'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'Sql2016-SP3'
        $found[0].IsInfo | Should -BeFalse
        $found[0].Detail | Should -Be 'SQL Server build 13.0.5026.0 (SP2) is under the minimum 13.0.6300.2 (KB5003279). Earlier builds are out of support.'
        $found[0].Recommendation | Should -Match 'Install the update \(KB5003279\) on this SQL Server instance'
        $warning = New-SqlBaseline -Minimums @((New-SqlMinimum -Severity 'Warning'))
        (Select-Rows (Invoke-SqlJudge -Baseline $warning -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.5026.0' -Update ''))) -Check 'BelowMinimum')[0].IsInfo | Should -BeTrue
    }

    It 'compares a minimum with the servers of its own major version only (a SQL Server 2022 is not under the minimum of SQL Server 2016)' {
        $baseline = New-SqlBaseline -Minimums @((New-SqlMinimum))
        $rows = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'BelowMinimum').Count | Should -Be 0
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Not -Match 'minimum'
    }

    It 'says that a build at the minimum is fine' {
        $baseline = New-SqlBaseline -Minimums @((New-SqlMinimum))
        $rows = Invoke-SqlJudge -Baseline $baseline -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.6300.2' -Level 'SP3' -Update ''))
        (Select-Rows $rows -Check 'BelowMinimum').Count | Should -Be 0
        (Select-Rows $rows -Check 'Verified' | Where-Object -FilterScript { $_.Detail -match 'at least the minimum 13.0.6300.2 \(KB5003279\)' }).Count | Should -Be 1
    }

    It 'does not say that a build at the minimum is fine when BelowMinimum is turned off' {
        $baseline = New-SqlBaseline -Minimums @((New-SqlMinimum))
        $rows = Invoke-SqlJudge -Baseline $baseline -Config @{ VersionBaseline = @{ Disabled = @('BelowMinimum') } } -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.6300.2' -Update ''))
        (Select-Rows $rows -Check 'Verified').Count | Should -Be 0
        foreach ($row in $rows) { $row.Detail | Should -Not -Match 'minimum' }
    }

    It 'does not look at the minimum when BelowMinimum is turned off' {
        $baseline = New-SqlBaseline -Minimums @((New-SqlMinimum))
        $rows = Invoke-SqlJudge -Baseline $baseline -Config @{ VersionBaseline = @{ Disabled = @('BelowMinimum') } } -Facts @((New-SqlFact -Server 'OLD1' -Version '13.0.5026.0' -Update ''))
        (Select-Rows $rows -Check 'BelowMinimum').Count | Should -Be 0
        foreach ($row in (Select-Rows $rows -Check 'Verified')) { $row.Detail | Should -Not -Match 'minimum' }
    }
}

Describe 'Get-SPSVersionBaselineRow: what could not be read on a SQL Server' {
    It 'gives a NotChecked row for an instance that could not be read, says why, and still judges the others' {
        $facts = @((New-SqlFact -Server 'SQL9' -Version '' -Level '' -Update '' -Error 'A network-related error occurred'), (New-SqlFact -Server 'SQL2'))
        $rows = Invoke-SqlJudge -Facts $facts
        $found = Select-Rows $rows -Check 'NotChecked'
        $found.Count | Should -Be 1
        $found[0].Server | Should -Be 'SQL9'
        $found[0].Product | Should -Be 'SQL Server'
        $found[0].Detail | Should -Be 'The version of this SQL Server could not be read (A network-related error occurred): the check was not done.'
        $found[0].Recommendation | Should -Match 'not a finding about the database server'
        $found[0].Recommendation | Should -Match 'connect to the instance'
        (Select-Rows $rows -Check 'Verified' -Server 'SQL2').Count | Should -Be 1
    }

    It 'gives a NotChecked row for a version that is empty, or that is not a version, and judges nothing of it (<Name>)' -ForEach @(
        @{ Name = 'empty'; Version = ''; Match = 'The version of this SQL Server could not be read: the check was not done' }
        @{ Name = 'not a version'; Version = 'banana'; Match = "The SQL Server version of this server \('banana'\) is not a version" }
    ) {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Version $Version))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match $Match
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'cannot be turned off, nor made an exception: what could not be read is never hidden' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'NotChecked'; Server = 'SQL9'; Reason = 'x' }) } }
        $rows = Invoke-SqlJudge -Config $config -Facts @((New-SqlFact -Server 'SQL9' -Version '' -Error 'down'))
        (Select-Rows $rows -Check 'NotChecked').Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: the instances of SQL Server' {
    It 'judges an instance once, whatever the name or the case it was reached by' {
        $facts = @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'sql1' -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''))
        $rows = Invoke-SqlJudge -Facts $facts
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'judges two instances of one server apart, since their names differ (SQL1 and SQL1\INST2)' {
        $facts = @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'SQL1\INST2' -Version '16.0.4335.5'))
        $rows = Invoke-SqlJudge -Facts $facts
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
        (Select-Rows $rows -Check 'AdvisoryNotFixed')[0].Server | Should -Be 'SQL1'
        (Select-Rows $rows -Check 'Verified' -Server 'SQL1\INST2')[0].Detail | Should -Match 'has the fix for SQL2022-2026-12'
    }

    It 'judges the instance from the fact that was read when another fact of the same name failed, whatever the order (<Name>)' -ForEach @(
        @{ Name = 'the failure first'; Order = 'failed-first' }
        @{ Name = 'the failure last'; Order = 'failed-last' }
    ) {
        $failed = New-SqlFact -Server 'SQL1' -Version '' -Level '' -Update '' -Error 'timeout'
        $read = New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''
        $facts = if ($Order -eq 'failed-first') { @($failed, $read) } else { @($read, $failed) }
        $rows = Invoke-SqlJudge -Facts $facts
        (Select-Rows $rows -Check 'NotChecked').Count | Should -Be 0
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'judges the instance from the fact with a version that can be read, not from one whose version is not a version' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'SQL1' -Version 'banana'), (New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'NotChecked').Count | Should -Be 0
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'does not take for the read of an instance a fact that says it failed, even when it has a version' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Update '' -Error 'the read did not finish'), (New-SqlFact -Server 'SQL1' -Version '16.0.4335.5'))
        (Select-Rows $rows -Check 'NotChecked').Count | Should -Be 0
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Match 'build 16.0.4335.5 is on the CU track and has the fix'
    }

    It 'judges the first fact that can be used when two facts of the same name can, so that the result does not depend on the later ones' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'SQL1' -Version '16.0.4335.5'), (New-SqlFact -Server 'sql1' -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Match 'build 16.0.4335.5'
    }

    It 'keeps one NotChecked row for an instance when none of its facts can be used, with the reason of the first' {
        $rows = Invoke-SqlJudge -Facts @((New-SqlFact -Server 'SQL1' -Version '' -Error 'first reason'), (New-SqlFact -Server 'sql1' -Version '' -Error 'second reason'))
        $found = Select-Rows $rows -Check 'NotChecked'
        $found.Count | Should -Be 1
        $found[0].Detail | Should -Match 'first reason'
    }

    It 'gives no row for no instance, and ignores a null in the list' {
        (Invoke-SqlJudge -Facts @($null)).Count | Should -Be 0
        $rows = Invoke-SqlJudge -Facts @($null, (New-SqlFact), $null)
        $rows.Count | Should -Be 1
    }

    It 'gives a row for the SQL servers of a farm whose other servers were all read too, apart from the rows of those servers' {
        $server = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'WFE1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' }
        $baseline = New-SqlBaseline
        $baseline.Lifecycle = @($baseline.Lifecycle) + [PSCustomObject]@{ Id = 'WindowsServer2022'; Product = 'WindowsServer'; Name = 'Windows Server 2022'; WindowsBuild = 20348; MainstreamEnd = [datetime]'2026-10-13'; ExtendedEnd = [datetime]'2031-10-14'; Source = '' }
        $rows = Invoke-SqlJudge -Baseline $baseline -ServerFacts @($server) -Facts @((New-SqlFact -Version '16.0.1000.6' -Update ''))
        (Select-Rows $rows -Product 'Windows Server').Count | Should -BeGreaterThan 0
        (Select-Rows $rows -Product 'SQL Server' -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'sorts the failures first, then the warnings, then what is fine' {
        $facts = @((New-SqlFact -Server 'A' -Version '16.0.4335.5'), (New-SqlFact -Server 'B' -Version '16.0.1000.6' -Update ''), (New-SqlFact -Server 'C' -Version '13.0.7095.1'))
        $rows = Invoke-SqlJudge -Facts $facts
        $order = @($rows | ForEach-Object -Process { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } })
        $order | Should -Be @($order | Sort-Object)
        $rows[0].Check | Should -Be 'LifecycleEnded'
        $rows[-1].Check | Should -Be 'Verified'
    }
}

Describe 'Get-SPSVersionBaselineRow: SQL Server with the shipped baseline, on the lab of the 2026-12-10' {
    BeforeAll {
        $script:shipped = (Get-SPSVersionBaselineData -ConfigFolder (Join-Path -Path $repoRoot -ChildPath 'src/Config')).Baseline
    }

    It 'finds the lab SQL1, SQL Server 2022 RTM 16.0.1000.6 as the instance gave it, under the update of December 2026, with its KB' {
        $rows = Invoke-SqlJudge -Baseline $script:shipped -Facts @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Level 'RTM' -Update ''))
        $found = Select-Rows $rows -Check 'AdvisoryNotFixed'
        $found.Count | Should -Be 1
        $found[0].Target | Should -Be 'SQL2022-2026-12'
        $found[0].Detail | Should -Match 'is under the build that fixes it on that track, 16.0.1230.4. The update fixes 81 CVE.'
        $found[0].Recommendation | Should -Match 'KB5136059'
        (Select-Rows $rows -Check 'Verified')[0].Detail | Should -Match 'SQL Server 2022 is supported until 2033-01-11'
    }

    It 'judges nothing of the December update by default, since Microsoft rates it Important, and still says that the version is supported' {
        $rows = Invoke-SqlJudge -Baseline $script:shipped -Config @{} -Facts @((New-SqlFact -Server 'SQL1' -Version '16.0.1000.6' -Level 'RTM' -Update ''))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match '^SQL Server 2022 is supported until 2033-01-11'
    }

    It 'knows the fixed build of each track of SQL Server 2017, 2019, 2022 and 2025 (<Major>)' -ForEach @(
        @{ Major = 14; Line = '14.0'; Gdr = '14.0.2160.6'; Cu = '14.0.3580.5'; Rtm = '14.0.1000.169'; Latest = '14.0.3456.2' }
        @{ Major = 15; Line = '15.0'; Gdr = '15.0.2220.5'; Cu = '15.0.4520.7'; Rtm = '15.0.2000.5'; Latest = '15.0.4430.1' }
        @{ Major = 16; Line = '16.0'; Gdr = '16.0.1230.4'; Cu = '16.0.4335.5'; Rtm = '16.0.1000.6'; Latest = '16.0.4325.4' }
        @{ Major = 17; Line = '17.0'; Gdr = '17.0.1165.4'; Cu = '17.0.5075.4'; Rtm = '17.0.1000.7'; Latest = '17.0.5065.9' }
    ) {
        $judge = { param($Version) Invoke-SqlJudge -Baseline $script:shipped -Facts @((New-SqlFact -Version $Version -Update '')) }
        foreach ($case in @(@{ V = $Rtm; Fixed = $false }, @{ V = $Latest; Fixed = $false }, @{ V = $Gdr; Fixed = $true }, @{ V = $Cu; Fixed = $true })) {
            $rows = & $judge $case.V
            $count = (Select-Rows $rows -Check 'AdvisoryNotFixed').Count
            $count | Should -Be $(if ($case.Fixed) { 0 } else { 1 }) -Because "build $($case.V) of SQL Server $Major"
        }
    }
}
