# Tests of the judge of the version baseline check (#172): Get-SPSVersionBaselineRow. Pure: facts and a baseline in, rows out. What it must get
# right: the end of support of Windows Server and of a SharePoint Public Update (and the day it ends), the CVE of .NET Framework judged on the
# line of the installed version (4.8 or 4.8.1) and never as a raw number across the lines, a Workflow Manager client under its minimum, what is
# said to be fine (only what was judged), and what could not be read (never a clean result).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:today = [datetime]'2026-12-09'
    $script:checks = @('LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding', 'BelowMinimum', 'NotInBaseline', 'BaselineStale')

    function script:New-Lifecycle {
        param([string]$Id, [string]$Name, [int]$Build, [string]$Main, [string]$Ext)
        [PSCustomObject]@{ Id = $Id; Product = 'WindowsServer'; Name = $Name; WindowsBuild = $Build; MainstreamEnd = [datetime]$Main; ExtendedEnd = [datetime]$Ext; Source = "https://learn.microsoft.com/$Id" }
    }
    function script:New-Advisory {
        param([string]$Id = 'CVE-2026-142748', [string]$Severity = 'Critical', [string]$Product = 'DotNetFramework', $Fixed = $null, $Kb = $null)
        if ($null -eq $Fixed) { $Fixed = [ordered]@{ '4.8' = '4.8.4813.0'; '4.8.1' = '4.8.9366.0' } }
        if ($null -eq $Kb) { $Kb = [ordered]@{ '20348' = [ordered]@{ '4.8' = '5137287'; '4.8.1' = '5137284' } } }
        [PSCustomObject]@{ Id = $Id; Title = '.NET Framework Remote Code Execution Vulnerability'; Severity = $Severity; Published = [datetime]'2026-12-08'; Product = $Product; File = 'System.Web.dll'; Fixed = $Fixed; Kb = $Kb; Source = "https://msrc.microsoft.com/$Id" }
    }
    function script:New-Build {
        param([string]$Version, [string]$Released, [string]$Kb = '1')
        $date = [datetime]$Released
        $end = [datetime]'2000-01-01'
        $day = New-Object -TypeName System.DateTime -ArgumentList ($date.Year + 1), $date.Month, 1
        while ($day.DayOfWeek -ne [System.DayOfWeek]::Tuesday) { $day = $day.AddDays(1) }
        [PSCustomObject]@{ Version = $Version; Kb = $Kb; Released = $date; SupportEnd = $day.AddDays(7) }
    }
    function script:New-Minimum {
        param([string]$Id = 'WorkflowManagerClient-KB5002799', [string]$Minimum = '16.0.19127.20336', [string]$Severity = 'Warning')
        [PSCustomObject]@{ Id = $Id; Product = 'WorkflowManagerClient'; Minimum = $Minimum; Kb = '5002799'; Severity = $Severity; Reason = 'It fixes a bug that prevents workflows from loading.'; Source = 'https://support.microsoft.com/kb5002799' }
    }
    function script:New-Baseline {
        param($Lifecycle = $null, $Advisories = $null, $Builds = $null, $Minimums = $null, [string]$UpdatedOn = '2026-12-09')
        if ($null -eq $Lifecycle) {
            $Lifecycle = @(
                (New-Lifecycle -Id 'WindowsServer2016' -Name 'Windows Server 2016' -Build 14393 -Main '2022-01-11' -Ext '2027-01-12'),
                (New-Lifecycle -Id 'WindowsServer2019' -Name 'Windows Server 2019' -Build 17763 -Main '2024-01-09' -Ext '2029-01-09'),
                (New-Lifecycle -Id 'WindowsServer2022' -Name 'Windows Server 2022' -Build 20348 -Main '2026-10-13' -Ext '2031-10-14'))
        }
        if ($null -eq $Advisories) { $Advisories = @((New-Advisory)) }
        if ($null -eq $Builds) {
            $Builds = @(
                (New-Build -Version '16.0.19127.20338' -Released '2025-11-11' -Kb '5002800'),
                (New-Build -Version '16.0.19127.20378' -Released '2025-12-09' -Kb '5002815'),
                (New-Build -Version '16.0.19127.20442' -Released '2026-01-13' -Kb '5002822'),
                (New-Build -Version '16.0.20326.20190' -Released '2026-10-13' -Kb '5002927'),
                (New-Build -Version '16.0.20326.20278' -Released '2026-11-10' -Kb '5002945'),
                (New-Build -Version '16.0.20326.20440' -Released '2026-12-08' -Kb '5002953'))
        }
        if ($null -eq $Minimums) { $Minimums = @((New-Minimum)) }
        [PSCustomObject]@{ UpdatedOn = [datetime]$UpdatedOn; Lifecycle = @($Lifecycle); Advisories = @($Advisories); SharePointBuilds = @($Builds); Minimums = @($Minimums) }
    }
    # A server that is fine for everything: Windows Server 2022, .NET Framework 4.8 with the fix, SharePoint of November 2026, no Workflow Manager client
    function script:New-Fact {
        param([string]$Server = 'WFE1', [string]$OsName = 'Windows Server 2022 Datacenter', $OsBuild = 20348, $OsUbr = 5870, $Release = 528449, [string]$SystemWeb = '4.8.4813.0', [string]$SharePoint = '16.0.20326.20278', [string]$Wfm = '', [string]$Error = '', $Files = $null, [string]$DotNetVersion = '')
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = $Error; OsName = $OsName; OsBuild = $OsBuild; OsUbr = $OsUbr; DotNetRelease = $Release; DotNetVersion = $DotNetVersion; DotNetFiles = $(if ($null -ne $Files) { @($Files) } else { @(if ($SystemWeb) { [PSCustomObject]@{ Name = 'System.Web.dll'; Version = $SystemWeb } }) }); SharePointBuild = $SharePoint; WorkflowManagerClient = $Wfm }
    }
    function script:Get-Setting {
        param($Config = $null)
        Get-SPSWeatherVersionBaselineSetting -Config $Config
    }
    function script:Invoke-Judge {
        param($Facts = $null, $Baseline = $null, $Config = $null, [string]$Now = '2026-12-09', [string]$BaselineError = '', [switch]$NoBaseline)
        if ($null -eq $Facts) { $Facts = @((New-Fact)) }
        if ($null -eq $Baseline -and -not $NoBaseline) { $Baseline = New-Baseline }
        $setting = Get-Setting -Config $Config
        $found = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $Baseline; F = $Facts; N = [datetime]$Now; E = $BaselineError } {
            param($S, $B, $F, $N, $E)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact $F -BaselineError $E -Now $N)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    # Get-SPSWeatherRowSeverity is private: the severity that the report gives to a row, reached from the module
    function script:Get-RowSeverity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    function script:Select-Rows {
        param($Rows, [string]$Check = '', [string]$Product = '', [string]$Server = '')
        # One row is not an array on Windows PowerShell 5.1 (no Count): hand back a real array
        $found = @($Rows | Where-Object -FilterScript { ($Check -eq '' -or $_.Check -eq $Check) -and ($Product -eq '' -or $_.Product -eq $Product) -and ($Server -eq '' -or $_.Server -eq $Server) })
        , $found
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineRow: a server that is fine' {
    It 'says what is fine, in three Verified rows that count as OK, and nothing else' {
        $rows = Invoke-Judge
        $rows.Count | Should -Be 3
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('Verified')
        @($rows | ForEach-Object -Process { $_.Product } | Sort-Object) | Should -Be @('.NET Framework', 'SharePoint Server', 'Windows Server')
        foreach ($row in $rows) {
            $row.IsInfo | Should -BeTrue
            $row.Recommendation | Should -BeNullOrEmpty
            Get-RowSeverity -Row $row | Should -Be 'ok'
        }
    }

    It 'says to what date the verdict holds, in every Verified row' {
        foreach ($row in (Invoke-Judge)) { $row.Detail | Should -Match '\(baseline of 2026-12-09\)$' }
    }

    It 'says what was judged for each product' {
        $rows = Invoke-Judge
        (Select-Rows $rows -Product 'Windows Server')[0].Detail | Should -Match 'Windows Server 2022 is supported until 2031-10-14; mainstream support ended on 2026-10-13'
        (Select-Rows $rows -Product '.NET Framework')[0].Detail | Should -Match '\.NET Framework 4\.8: System\.Web\.dll 4\.8\.4813\.0 has the fix for CVE-2026-142748'
        (Select-Rows $rows -Product 'SharePoint Server')[0].Detail | Should -Match 'build 16\.0\.20326\.20278 \(the November 2026 Public Update, KB5002945\) is supported until 2027-11-09'
    }

    It 'has the same columns in every row, in the same order' {
        $rows = Invoke-Judge -Facts @((New-Fact), (New-Fact -Server 'WFE2' -SystemWeb '4.8.4805.0'))
        foreach ($row in $rows) { @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Product', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo') }
        foreach ($row in $rows) { $row.Farm | Should -Be 'CONTENT' }
    }

    It 'gives the servers that have the same verdict one Verified row, which lists them in order' {
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE2'), (New-Fact -Server 'APP1'), (New-Fact -Server 'WFE1'))
        $rows.Count | Should -Be 3
        (Select-Rows $rows -Product 'Windows Server')[0].Server | Should -Be 'APP1, WFE1, WFE2'
    }

    It 'gives a server that does not have the same verdict its own row' {
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE1'), (New-Fact -Server 'WFE2' -SharePoint '16.0.20326.20190'))
        $sharePoint = Select-Rows $rows -Product 'SharePoint Server'
        $sharePoint.Count | Should -Be 2
        @($sharePoint | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('WFE1', 'WFE2')
    }

    It 'gives nothing for a farm with no server, a baseline that is null, or a fact that is null' {
        (Invoke-Judge -Facts @(@())).Count | Should -Be 0
        (Invoke-Judge -NoBaseline).Count | Should -Be 0
        $rows = InModuleScope SPSWeather.Common { @(Get-SPSVersionBaselineRow -Farm 'C' -Setting $null -Baseline $null -Fact $null) }
        $rows.Count | Should -Be 0
    }

    It 'works without a setting, with the defaults' {
        $rows = InModuleScope SPSWeather.Common -Parameters @{ B = (New-Baseline); F = @((New-Fact)) } { param($B, $F) @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $null -Baseline $B -Fact $F -Now ([datetime]'2026-12-09')) }
        $rows.Count | Should -Be 3
    }
}

Describe 'Get-SPSVersionBaselineRow: Windows Server' {
    It 'is a failure past the end of the extended support (WS2016 on 2027-01-13), with the date, never as a warning' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393 -OsName 'Windows Server 2016 Datacenter')) -Now '2027-01-13'
        $row = (Select-Rows $rows -Check 'LifecycleEnded')[0]
        $row.IsInfo | Should -BeFalse
        $row.Target | Should -Be 'WindowsServer2016'
        $row.Detail | Should -Match 'Windows Server 2016 reached the end of its extended support on 2027-01-12'
        $row.Recommendation | Should -Match 'Extended Security Update'
        $row.Recommendation | Should -Match 'learn\.microsoft\.com'
        Get-RowSeverity -Row $row | Should -Be 'fail'
        (Select-Rows $rows -Product 'Windows Server' -Check 'Verified').Count | Should -Be 0
        (Select-Rows $rows -Check 'LifecycleEnding').Count | Should -Be 0
    }

    It 'warns during the last day of the support, which is still supported (WS2016 on 2027-01-12)' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now '2027-01-12'
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
        $row = (Select-Rows $rows -Check 'LifecycleEnding')[0]
        $row.Detail | Should -Match '0 days from now'
    }

    It 'warns before the end of the extended support, with the days that are left (WS2016 on 2026-12-09, 34 days)' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now '2026-12-09'
        $row = (Select-Rows $rows -Check 'LifecycleEnding')[0]
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Not -BeNullOrEmpty
        $row.Detail | Should -Match 'reaches the end of its extended support on 2027-01-12 \(34 days from now\)'
        Get-RowSeverity -Row $row | Should -Be 'warn'
    }

    It 'says "1 day", not "1 days"' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now '2027-01-11'
        (Select-Rows $rows -Check 'LifecycleEnding')[0].Detail | Should -Match '\(1 day from now\)'
    }

    It 'starts to warn exactly WarnBeforeEndDays days before the end: day 90 warns, day 91 does not' {
        $end = [datetime]'2027-01-12'
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now $end.AddDays(-90).ToString('yyyy-MM-dd')) -Check 'LifecycleEnding').Count | Should -Be 1
        $before = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now $end.AddDays(-91).ToString('yyyy-MM-dd')
        (Select-Rows $before -Check 'LifecycleEnding').Count | Should -Be 0
        (Select-Rows $before -Product 'Windows Server' -Check 'Verified').Count | Should -Be 1
    }

    It 'takes WarnBeforeEndDays of the configuration' {
        $config = @{ VersionBaseline = @{ WarnBeforeEndDays = 400 } }
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -OsBuild 17763)) -Config $config -Now '2028-06-01') -Check 'LifecycleEnding').Count | Should -Be 1
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -OsBuild 17763)) -Now '2028-06-01') -Check 'LifecycleEnding').Count | Should -Be 0
    }

    It 'does not say that the mainstream support ended when it has not' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 20348)) -Now '2026-09-01'
        $detail = (Select-Rows $rows -Product 'Windows Server' -Check 'Verified')[0].Detail
        $detail | Should -Match 'is supported until 2031-10-14'
        $detail | Should -Not -Match 'mainstream'
    }

    It 'warns that the baseline has no entry for a Windows build that it does not know, and does not judge it (<Name>)' -ForEach @(
        @{ Name = 'Windows Server 2012 R2'; OsBuild = 9600; OsName = 'Windows Server 2012 R2 Datacenter' }
        @{ Name = 'a build of the future'; OsBuild = 30000; OsName = 'Windows Server 2028 Datacenter' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild $OsBuild -OsName $OsName))
        $row = (Select-Rows $rows -Check 'NotInBaseline')[0]
        $row.Product | Should -Be 'Windows Server'
        $row.Target | Should -Be "build $OsBuild"
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Match 'VersionBaseline\.custom\.json'
        (Select-Rows $rows -Product 'Windows Server' -Check 'Verified').Count | Should -Be 0
    }

    It 'does not judge a Windows that is not a server' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 22631 -OsName 'Windows 11 Enterprise'))
        (Select-Rows $rows -Product 'Windows Server').Count | Should -Be 0
    }

    It 'says that the Windows version could not be read, and is not fooled by a build of 0 (<Value>)' -ForEach @(
        @{ Value = 0 }, @{ Value = $null }, @{ Value = '' }, @{ Value = 'x' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild $Value))
        $row = (Select-Rows $rows -Check 'NotChecked' -Product 'Windows Server')[0]
        $row.Detail | Should -Match 'could not be read'
        $row.IsInfo | Should -BeTrue
        (Select-Rows $rows -Product 'Windows Server' -Check 'Verified').Count | Should -Be 0
    }

    It 'takes a build that is a text, as the registry gives it' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild '20348'))
        (Select-Rows $rows -Product 'Windows Server' -Check 'Verified').Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: the CVE of .NET Framework' {
    It 'is a failure under the fixed build of the line 4.8, with the KB of the Windows of the server, the file and the source' {
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0'))
        $row = (Select-Rows $rows -Check 'AdvisoryNotFixed')[0]
        $row.IsInfo | Should -BeFalse
        $row.Product | Should -Be '.NET Framework'
        $row.Target | Should -Be 'CVE-2026-142748'
        $row.Detail | Should -Match 'CVE-2026-142748 \(Critical\): \.NET Framework Remote Code Execution Vulnerability'
        $row.Detail | Should -Match 'On \.NET Framework 4\.8, System\.Web\.dll is 4\.8\.4805\.0, under the build that fixes it, 4\.8\.4813\.0'
        $row.Recommendation | Should -Match 'KB5137287'
        $row.Recommendation | Should -Match 'restart'
        $row.Recommendation | Should -Match 'msrc\.microsoft\.com'
        $row.Recommendation | Should -Match 'never installs'
        Get-RowSeverity -Row $row | Should -Be 'fail'
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified').Count | Should -Be 0
    }

    It 'is fine at the fixed build, and above it (<Version>)' -ForEach @(
        @{ Version = '4.8.4813.0' }, @{ Version = '4.8.4814.0' }, @{ Version = '4.8.5000.1' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb $Version))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified').Count | Should -Be 1
    }

    It 'is a failure one revision under the fixed build' {
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4812.9999'))) -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'compares the line 4.8.1 with its own fixed build and never with the one of 4.8 (a raw number would let 4.8.4813 pass)' {
        $failing = Invoke-Judge -Facts @((New-Fact -Release 533325 -SystemWeb '4.8.4813.0'))
        $row = (Select-Rows $failing -Check 'AdvisoryNotFixed')[0]
        $row.Detail | Should -Match 'On \.NET Framework 4\.8\.1, System\.Web\.dll is 4\.8\.4813\.0, under the build that fixes it, 4\.8\.9366\.0'
        $row.Recommendation | Should -Match 'KB5137284'
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -Release 533325 -SystemWeb '4.8.9366.0'))) -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -Release 533325 -SystemWeb '4.8.9365.0'))) -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'tells the lines apart by the Release key, at the edges (<Release> is <Line>)' -ForEach @(
        @{ Release = 528040; Line = '4.8' }, @{ Release = 528449; Line = '4.8' }, @{ Release = 533319; Line = '4.8' }
        @{ Release = 533320; Line = '4.8.1' }, @{ Release = 533325; Line = '4.8.1' }, @{ Release = 533509; Line = '4.8.1' }
    ) {
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -Release $Release -SystemWeb '4.8.1.0')) -Now '2026-12-09') -Check 'AdvisoryNotFixed')[0]
        $row.Detail | Should -Match "On \.NET Framework $([regex]::Escape($Line)),"
    }

    It 'says that a .NET Framework older than 4.8 is not judged, instead of saying nothing: a critical CVE would pass unseen' {
        $rows = Invoke-Judge -Facts @((New-Fact -Release 461814 -SystemWeb '4.7.4000.0'))
        $row = (Select-Rows $rows -Product '.NET Framework' -Check 'NotInBaseline')[0]
        $row.Target | Should -Be '.NET Framework older than 4.8'
        $row.Detail | Should -Match 'Release 461814 is older than 4\.8'
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Match '4\.8 or later'
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified').Count | Should -Be 0
        (Select-Rows $rows -Product '.NET Framework' -Check 'AdvisoryNotFixed').Count | Should -Be 0
    }

    It 'says nothing about a .NET Framework older than 4.8 when the check of the CVE is turned off: nothing is judged' {
        $rows = Invoke-Judge -Facts @((New-Fact -Release 461814)) -Config @{ VersionBaseline = @{ Disabled = @('AdvisoryNotFixed') } }
        (Select-Rows $rows -Product '.NET Framework').Count | Should -Be 0
    }

    It 'says nothing about a .NET Framework older than 4.8 when no CVE of the baseline is judged' {
        $rows = Invoke-Judge -Facts @((New-Fact -Release 461814)) -Baseline (New-Baseline -Advisories @((New-Advisory -Severity 'Low')))
        (Select-Rows $rows -Product '.NET Framework').Count | Should -Be 0
    }

    It 'reads the file that the CVE names, not always System.Web.dll (<Name>)' -ForEach @(
        @{ Name = 'a file that is old'; Version = '4.8.1.0'; Expected = 1 }
        @{ Name = 'a file that is fixed'; Version = '4.8.4900.0'; Expected = 0 }
    ) {
        $advisory = New-Advisory -Id 'CVE-2026-77'
        $advisory.File = 'mscorlib.dll'
        $files = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4000.0' }, [PSCustomObject]@{ Name = 'MSCORLIB.dll'; Version = $Version })
        $rows = Invoke-Judge -Facts @((New-Fact -Files $files)) -Baseline (New-Baseline -Advisories @($advisory))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be $Expected
        if ($Expected -eq 1) { (Select-Rows $rows -Check 'AdvisoryNotFixed')[0].Detail | Should -Match 'mscorlib\.dll is 4\.8\.1\.0' }
    }

    It 'judges two CVE on two different files, each on its own' {
        $first = New-Advisory -Id 'CVE-2026-A'
        $second = New-Advisory -Id 'CVE-2026-B'
        $second.File = 'mscorlib.dll'
        $files = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }, [PSCustomObject]@{ Name = 'mscorlib.dll'; Version = '4.8.1.0' })
        $rows = Invoke-Judge -Facts @((New-Fact -Files $files)) -Baseline (New-Baseline -Advisories @($first, $second))
        @(Select-Rows $rows -Check 'AdvisoryNotFixed' | ForEach-Object -Process { $_.Target }) | Should -Be @('CVE-2026-B')
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified')[0].Detail | Should -Match 'CVE-2026-A'
    }

    It 'says that the file that the CVE names could not be read, when the facts hold another file' {
        $advisory = New-Advisory
        $advisory.File = 'mscorlib.dll'
        $rows = Invoke-Judge -Facts @((New-Fact -Files @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }))) -Baseline (New-Baseline -Advisories @($advisory))
        (Select-Rows $rows -Check 'NotChecked' -Product '.NET Framework')[0].Detail | Should -Match 'The version of mscorlib\.dll on this server could not be read'
    }

    It 'says that the version could not be read, once, however many CVE there are (<Name>)' -ForEach @(
        @{ Name = 'no Release key'; Release = 0; SystemWeb = '4.8.4813.0'; Expected = 'The \.NET Framework version of this server could not be read' }
        @{ Name = 'no System.Web.dll'; Release = 528449; SystemWeb = ''; Expected = 'The version of System\.Web\.dll on this server could not be read' }
        @{ Name = 'a file version that is not a version'; Release = 528449; SystemWeb = 'n/a'; Expected = 'The version of System\.Web\.dll on this server could not be read' }
    ) {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-1'), (New-Advisory -Id 'CVE-2026-2'))
        $rows = Invoke-Judge -Facts @((New-Fact -Release $Release -SystemWeb $SystemWeb)) -Baseline $baseline
        $unread = Select-Rows $rows -Check 'NotChecked' -Product '.NET Framework'
        $unread.Count | Should -Be 1
        $unread[0].Detail | Should -Match $Expected
        $unread[0].Detail | Should -Match 'the check was not done'
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified').Count | Should -Be 0
    }

    It 'judges each CVE apart, and says fine only for the ones that are fixed' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-1'), (New-Advisory -Id 'CVE-2026-2' -Fixed ([ordered]@{ '4.8' = '4.8.9000.0' })))
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4813.0')) -Baseline $baseline
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
        (Select-Rows $rows -Check 'AdvisoryNotFixed')[0].Target | Should -Be 'CVE-2026-2'
        $fine = (Select-Rows $rows -Product '.NET Framework' -Check 'Verified')[0].Detail
        $fine | Should -Match 'CVE-2026-1'
        $fine | Should -Not -Match 'CVE-2026-2'
    }

    It 'does not judge a CVE that has no fixed build for the line of the server, and does not say it is fixed' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-1' -Fixed ([ordered]@{ '4.8.1' = '4.8.9366.0' })))
        $rows = Invoke-Judge -Facts @((New-Fact -Release 528449 -SystemWeb '4.8.4000.0')) -Baseline $baseline
        (Select-Rows $rows -Product '.NET Framework').Count | Should -Be 0
    }

    It 'says that KB is not known when the baseline has no KB for this Windows, and still gives the fixed build' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Kb ([ordered]@{ '14393' = [ordered]@{ '4.8' = '5137295' } })))
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0')) -Baseline $baseline) -Check 'AdvisoryNotFixed')[0]
        $row.Recommendation | Should -Not -Match 'KB5137'
        $row.Recommendation | Should -Match 'the update that fixes CVE-2026-142748 for this version'
        $row.Detail | Should -Match '4\.8\.4813\.0'
    }

    It 'works for an advisory that has no KB table at all' {
        $advisory = New-Advisory
        $advisory.Kb = $null
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0')) -Baseline (New-Baseline -Advisories @($advisory))
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'judges the CVE of Windows on the build and the revision, and the CVE of SharePoint on the build (<Product>)' -ForEach @(
        @{ Product = 'WindowsServer'; Line = '20348'; Fixed = '20348.5900'; Fact = @{ OsUbr = 5870 }; GoodFact = @{ OsUbr = 5900 } }
        @{ Product = 'SharePointServer'; Line = 'SE'; Fixed = '16.0.20326.20440'; Fact = @{ SharePoint = '16.0.20326.20278' }; GoodFact = @{ SharePoint = '16.0.20326.20440' } }
    ) {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-9' -Product $Product -Fixed ([ordered]@{ $Line = $Fixed }) -Kb ([ordered]@{})))
        $bad = Invoke-Judge -Facts @((New-Fact @Fact)) -Baseline $baseline
        (Select-Rows $bad -Check 'AdvisoryNotFixed')[0].Target | Should -Be 'CVE-2026-9'
        $good = Invoke-Judge -Facts @((New-Fact @GoodFact)) -Baseline $baseline
        (Select-Rows $good -Check 'AdvisoryNotFixed').Count | Should -Be 0
        @($good | Where-Object -FilterScript { $_.Detail -match 'has the fix for CVE-2026-9' }).Count | Should -Be 1
    }

    It 'gives the KB of a CVE of Windows, under the build of the server, and of SharePoint, under SE (<Product>)' -ForEach @(
        @{ Product = 'WindowsServer'; Line = '20348'; Fixed = '20348.5900'; Kb = [ordered]@{ '20348' = '5041234' }; Fact = @{ OsUbr = 5870 }; Expected = 'KB5041234' }
        @{ Product = 'SharePointServer'; Line = 'SE'; Fixed = '16.0.20326.20440'; Kb = [ordered]@{ 'SE' = '5002953' }; Fact = @{ SharePoint = '16.0.20326.20278' }; Expected = 'KB5002953' }
    ) {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-9' -Product $Product -Fixed ([ordered]@{ $Line = $Fixed }) -Kb $Kb))
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact @Fact)) -Baseline $baseline) -Check 'AdvisoryNotFixed')[0]
        $row.Recommendation | Should -Match $Expected
    }

    It 'says that the baseline holds no SharePoint Public Update, instead of saying nothing' {
        $rows = Invoke-Judge -Baseline (New-Baseline -Builds @() -Advisories @())
        $rows = @($rows)
        $row = (Select-Rows $rows -Check 'NotInBaseline' -Product 'SharePoint Server')[0]
        $row.Detail | Should -Match 'holds no Public Update'
        (Select-Rows $rows -Check 'Verified' -Product 'SharePoint Server').Count | Should -Be 0
    }

    It 'says that the revision of the Windows build could not be read, when a CVE of Windows needs it' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-9' -Product 'WindowsServer' -Fixed ([ordered]@{ '20348' = '20348.5900' })))
        $rows = Invoke-Judge -Facts @((New-Fact -OsUbr -1)) -Baseline $baseline
        (Select-Rows $rows -Check 'NotChecked' -Product 'Windows Server')[0].Detail | Should -Match 'revision of the Windows build'
    }
}

Describe 'Get-SPSVersionBaselineRow: the .NET Framework version, which its section shows' {
    It 'says the installed version of the .NET Framework in what is fine, and in what is not' {
        $fine = Invoke-Judge -Facts @((New-Fact -DotNetVersion '4.8.04161'))
        (Select-Rows $fine -Product '.NET Framework' -Check 'Verified')[0].Detail | Should -Match '^\.NET Framework 4\.8 \(4\.8\.04161\): System\.Web\.dll 4\.8\.4813\.0 has the fix for CVE-2026-142748'
        $bad = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0' -DotNetVersion '4.8.04161'))
        (Select-Rows $bad -Check 'AdvisoryNotFixed')[0].Detail | Should -Match 'On \.NET Framework 4\.8 \(4\.8\.04161\), System\.Web\.dll is 4\.8\.4805\.0'
    }

    It 'says nothing about the version text when the fact has none, and groups the servers that have the same version only' {
        $without = Invoke-Judge -Facts @((New-Fact))
        (Select-Rows $without -Product '.NET Framework' -Check 'Verified')[0].Detail | Should -Match '^\.NET Framework 4\.8: System\.Web\.dll'
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'APP1' -DotNetVersion '4.8.04161'), (New-Fact -Server 'WFE1' -DotNetVersion '4.8.04161'), (New-Fact -Server 'WFE2' -DotNetVersion '4.8.09032'))
        $net = Select-Rows $rows -Product '.NET Framework' -Check 'Verified'
        $net.Count | Should -Be 2
        ($net | Where-Object { $_.Detail -match '04161' }).Server | Should -Be 'APP1, WFE1'
        ($net | Where-Object { $_.Detail -match '09032' }).Server | Should -Be 'WFE2'
    }
}

Describe 'Get-SPSVersionBaselineRow: what the review of the pull request found' {
    It 'gives each unreadable DLL its own NotChecked row, with the name of the file as its target, so that the cockpit follows each apart' {
        $first = New-Advisory -Id 'CVE-2026-A'
        $first.File = 'System.Data.dll'
        $second = New-Advisory -Id 'CVE-2026-B'
        $second.File = 'System.Xml.dll'
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4813.0')) -Baseline (New-Baseline -Advisories @($first, $second))
        $unread = Select-Rows $rows -Check 'NotChecked' -Product '.NET Framework'
        $unread.Count | Should -Be 2
        @($unread | ForEach-Object -Process { $_.Target } | Sort-Object) | Should -Be @('System.Data.dll', 'System.Xml.dll')
        $identities = @($unread | ForEach-Object -Process { InModuleScope SPSWeather.Common -Parameters @{ R = $_ } { param($R) (Get-SPSWeatherItemIdentity -Section 'VersionDotNetFrameworkStatus' -Row $R).Id } })
        @($identities | Select-Object -Unique).Count | Should -Be 2
    }

    It 'warns that the baseline is dated in the future, as the readiness script does, instead of saying what is fine without a warning (<Days> days ahead)' -ForEach @(
        @{ Days = 1 }, @{ Days = 365 }
    ) {
        $future = $today.AddDays($Days).ToString('yyyy-MM-dd')
        $rows = Invoke-Judge -Baseline (New-Baseline -UpdatedOn $future)
        $row = (Select-Rows $rows -Check 'BaselineStale')[0]
        $row.Detail | Should -Match "dated $future, which is in the future"
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Match 'UpdatedOn'
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $future) -Config @{ VersionBaseline = @{ Disabled = @('BaselineStale') } }) -Check 'BaselineStale').Count | Should -Be 0
    }

    It 'does not warn for a baseline dated today' {
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $today.ToString('yyyy-MM-dd'))) -Check 'BaselineStale').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: what a review found' {
    It 'judges the other CVE of .NET Framework when the file of one of them cannot be read, and says it once (<Order>)' -ForEach @(
        @{ Order = 'the unreadable one first'; Unreadable = 0 }
        @{ Order = 'the unreadable one last'; Unreadable = 1 }
    ) {
        $bad = New-Advisory -Id 'CVE-2026-A'
        $bad.File = 'System.Data.dll'
        $second = New-Advisory -Id 'CVE-2026-B'
        $third = New-Advisory -Id 'CVE-2026-C'
        $third.File = 'System.Data.dll'
        $advisories = if ($Unreadable -eq 0) { @($bad, $second, $third) } else { @($second, $bad, $third) }
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0')) -Baseline (New-Baseline -Advisories $advisories)
        @(Select-Rows $rows -Check 'AdvisoryNotFixed' | ForEach-Object -Process { $_.Target }) | Should -Be @('CVE-2026-B')
        $unread = Select-Rows $rows -Check 'NotChecked' -Product '.NET Framework'
        $unread.Count | Should -Be 1
        $unread[0].Detail | Should -Match 'System\.Data\.dll'
    }

    It 'does not take a revision of Windows that is not a number for 0, and keeps 0 for a real revision (<Name>)' -ForEach @(
        @{ Name = 'null'; Ubr = $null; Expected = 'NotChecked' }
        @{ Name = 'a text'; Ubr = 'abc'; Expected = 'NotChecked' }
        @{ Name = 'an empty text'; Ubr = ''; Expected = 'NotChecked' }
        @{ Name = 'zero, which is a revision'; Ubr = 0; Expected = 'AdvisoryNotFixed' }
        @{ Name = 'a revision as a text'; Ubr = '5870'; Expected = 'AdvisoryNotFixed' }
    ) {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-9' -Product 'WindowsServer' -Fixed ([ordered]@{ '20348' = '20348.5900' }) -Kb ([ordered]@{})))
        $rows = Invoke-Judge -Facts @((New-Fact -OsUbr $Ubr)) -Baseline $baseline
        (Select-Rows $rows -Check $Expected -Product 'Windows Server').Count | Should -Be 1
    }

    It 'judges a Windows whose name is empty when its build is known' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsName '' -OsBuild 14393)) -Now '2027-02-01'
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 1
    }

    It 'keeps the last day of the support for a date that has a time, as the run gives it (<Now>)' -ForEach @(
        @{ Now = '2027-01-12T00:00:00' }, @{ Now = '2027-01-12T15:30:00' }, @{ Now = '2027-01-12T23:59:59' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now $Now
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 0
        (Select-Rows $rows -Check 'LifecycleEnding').Count | Should -Be 1
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Now '2027-01-13T00:00:01') -Check 'LifecycleEnded').Count | Should -Be 1
    }

    It 'judges an advisory that has no File on System.Web.dll, and says so' {
        $advisory = New-Advisory -Id 'CVE-2026-NOFILE'
        $advisory.File = ''
        $files = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.1.0' }, [PSCustomObject]@{ Name = 'System.Data.dll'; Version = '9.9.9.9' })
        $rows = Invoke-Judge -Facts @((New-Fact -Files $files)) -Baseline (New-Baseline -Advisories @($advisory))
        $row = (Select-Rows $rows -Check 'AdvisoryNotFixed')[0]
        $row.Detail | Should -Match 'System\.Web\.dll is 4\.8\.1\.0'
        (Select-Rows $rows -Product '.NET Framework' -Check 'Verified').Count | Should -Be 0
    }

    It 'keeps the same order inside a severity: the check, then the server, then the product, then the target' {
        $facts = @((New-Fact -Server 'WFE2' -SystemWeb '4.8.4805.0' -OsBuild 14393), (New-Fact -Server 'WFE1' -SystemWeb '4.8.4805.0' -OsBuild 14393))
        $rows = Invoke-Judge -Facts $facts -Now '2027-02-01'
        $failures = @($rows | Where-Object -FilterScript { -not $_.IsInfo })
        $failures.Count | Should -Be 4
        @($failures | ForEach-Object -Process { "$($_.Check)|$($_.Server)" }) | Should -Be @('AdvisoryNotFixed|WFE1', 'AdvisoryNotFixed|WFE2', 'LifecycleEnded|WFE1', 'LifecycleEnded|WFE2')
    }

    It 'does not say that a Windows or a SharePoint build is fine when an exception covers it, though it has no finding (<Name>)' -ForEach @(
        @{ Name = 'Windows, the end of the support'; Product = 'Windows Server'; Exceptions = @(@{ Check = 'LifecycleEnded'; Product = 'Windows Server' }, @{ Check = 'LifecycleEnding'; Product = 'Windows Server' }) }
        @{ Name = 'Windows, one of the two checks'; Product = 'Windows Server'; Exceptions = @(@{ Check = 'LifecycleEnding'; Product = 'Windows Server' }) }
        @{ Name = 'SharePoint, a build of the table'; Product = 'SharePoint Server'; Exceptions = @(@{ Check = 'BuildOutOfSupport'; Product = 'SharePoint Server' }, @{ Check = 'BuildSupportEnding'; Product = 'SharePoint Server' }) }
        @{ Name = 'SharePoint, one of the two checks'; Product = 'SharePoint Server'; Exceptions = @(@{ Check = 'BuildSupportEnding'; Product = 'SharePoint Server' }) }
        @{ Name = 'SharePoint, a build newer than the table'; Product = 'SharePoint Server'; Newer = $true; Exceptions = @(@{ Check = 'BuildOutOfSupport'; Product = 'SharePoint Server' }, @{ Check = 'BuildSupportEnding'; Product = 'SharePoint Server' }) }
        @{ Name = 'SharePoint, a build newer than the table, one check'; Product = 'SharePoint Server'; Newer = $true; Exceptions = @(@{ Check = 'BuildSupportEnding'; Product = 'SharePoint Server' }) }
    ) {
        $fact = if ($Newer) { New-Fact -SharePoint '16.0.20400.20001' } else { New-Fact }
        $rows = Invoke-Judge -Facts @($fact) -Config @{ VersionBaseline = @{ Exceptions = $Exceptions } }
        (Select-Rows $rows -Product $Product).Count | Should -Be 0
    }

    It 'does not say that a build newer than the last update is fine when one of the two checks of the build is turned off (<Check>)' -ForEach @(
        @{ Check = 'BuildOutOfSupport' }, @{ Check = 'BuildSupportEnding' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20400.20001')) -Config @{ VersionBaseline = @{ Disabled = @($Check) } }
        (Select-Rows $rows -Product 'SharePoint Server').Count | Should -Be 0
    }

    It 'says that a build newer than the last update is supported at least until the end of the support of that update' {
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20400.20001'))) -Product 'SharePoint Server' -Check 'Verified')[0]
        $row.Detail | Should -Match 'supported at least until 2027-12-14'
    }

    It 'does not say that a build newer than the last update is fine once the support of that update has ended: the baseline cannot say when the support of the newer build ends' {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20400.20001')) -Now '2027-12-15'
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'Verified').Count | Should -Be 0
        $row = (Select-Rows $rows -Product 'SharePoint Server' -Check 'NotInBaseline')[0]
        $row.Detail | Should -Match 'the baseline is too old to tell'
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Match 'VersionBaseline\.custom\.json'
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20400.20001')) -Now '2027-12-14') -Product 'SharePoint Server' -Check 'Verified').Count | Should -Be 1
    }

    It 'matches the Target of an exception whatever its case, and the other parts too' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-WIN' -Product 'WindowsServer' -Fixed ([ordered]@{ '20348' = '20348.5900' }) -Kb ([ordered]@{})))
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'cve-win'; Product = 'WINDOWS SERVER'; Server = 'wfe1' }) } }
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE1' -OsUbr 5000)) -Baseline $baseline -Config $config
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
    }

    It 'matches the server of an exception by its name, not by what looks like it (<Name>)' -ForEach @(
        @{ Name = 'a short name for a name with a domain'; Exception = 'wfe1'; Server = 'wfe1.contoso.com'; Hidden = $true }
        @{ Name = 'a name with a domain for a short name'; Exception = 'wfe1.contoso.com'; Server = 'WFE1'; Hidden = $true }
        @{ Name = 'the same name with a domain'; Exception = 'WFE1.contoso.com'; Server = 'wfe1.CONTOSO.com'; Hidden = $true }
        @{ Name = 'two names of different domains'; Exception = 'wfe1.lab.contoso.com'; Server = 'wfe1.prod.contoso.com'; Hidden = $false }
        @{ Name = 'two addresses of the same network'; Exception = '10.1.2.10'; Server = '10.99.88.77'; Hidden = $false }
        @{ Name = 'the same address'; Exception = '10.1.2.10'; Server = '10.1.2.10'; Hidden = $true }
        @{ Name = 'two short names that differ'; Exception = 'wfe1'; Server = 'wfe2'; Hidden = $false }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -Server $Server -OsBuild 14393)) -Now '2027-02-01' -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'LifecycleEnded'; Server = $Exception }) } }
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be $(if ($Hidden) { 0 } else { 1 })
    }

    It 'says that the Workflow Manager client could not be read, and says nothing when it is not installed (<Name>)' -ForEach @(
        @{ Name = 'unreadable'; State = 'Unreadable'; Expected = 1 }
        @{ Name = 'absent'; State = 'Absent'; Expected = 0 }
        @{ Name = 'no state, as an older fact'; State = $null; Expected = 0 }
    ) {
        $fact = New-Fact
        $fact | Add-Member -NotePropertyName 'WorkflowManagerClientState' -NotePropertyValue $State
        $rows = Invoke-Judge -Facts @($fact)
        (Select-Rows $rows -Check 'NotChecked' -Product 'Workflow Manager client').Count | Should -Be $Expected
        (Select-Rows $rows -Product 'Workflow Manager client' -Check 'Verified').Count | Should -Be 0
    }

    It 'does not say that the Workflow Manager client could not be read when the baseline has no minimum for it, or the check is off' {
        $fact = New-Fact
        $fact | Add-Member -NotePropertyName 'WorkflowManagerClientState' -NotePropertyValue 'Unreadable'
        (Select-Rows (Invoke-Judge -Facts @($fact) -Baseline (New-Baseline -Minimums @(New-Minimum -Id 'X' -Minimum '1.0.0.0') -Advisories @())) -Check 'NotChecked' -Product 'Workflow Manager client').Count | Should -Be 1
        $noMinimum = New-Baseline -Advisories @()
        $noMinimum.Minimums = @()
        (Select-Rows (Invoke-Judge -Facts @($fact) -Baseline $noMinimum) -Check 'NotChecked' -Product 'Workflow Manager client').Count | Should -Be 0
        (Select-Rows (Invoke-Judge -Facts @($fact) -Config @{ VersionBaseline = @{ Disabled = @('BelowMinimum') } }) -Check 'NotChecked' -Product 'Workflow Manager client').Count | Should -Be 0
    }

    It 'warns when the baseline has no date, instead of saying what is fine without one' {
        $baseline = New-Baseline
        $baseline.UpdatedOn = $null
        $rows = Invoke-Judge -Baseline $baseline
        $row = (Select-Rows $rows -Check 'BaselineStale')[0]
        $row.Detail | Should -Match 'no valid UpdatedOn'
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Not -BeNullOrEmpty
        (Select-Rows (Invoke-Judge -Baseline $baseline -Config @{ VersionBaseline = @{ Disabled = @('BaselineStale') } }) -Check 'BaselineStale').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: the severity of a CVE' {
    It 'is a failure for Critical, a warning below, and not judged under MinSeverity (<Severity> with MinSeverity <Min>)' -ForEach @(
        @{ Severity = 'Critical'; Min = 'Critical'; Expected = 'fail' }
        @{ Severity = 'Important'; Min = 'Critical'; Expected = 'none' }
        @{ Severity = 'Important'; Min = 'Important'; Expected = 'warn' }
        @{ Severity = 'Moderate'; Min = 'Important'; Expected = 'none' }
        @{ Severity = 'Moderate'; Min = 'Moderate'; Expected = 'warn' }
        @{ Severity = 'Low'; Min = 'Moderate'; Expected = 'none' }
        @{ Severity = 'Low'; Min = 'Low'; Expected = 'warn' }
        @{ Severity = 'Critical'; Min = 'Low'; Expected = 'fail' }
    ) {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-5' -Severity $Severity))
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0')) -Baseline $baseline -Config @{ VersionBaseline = @{ MinSeverity = $Min } }
        $found = Select-Rows $rows -Check 'AdvisoryNotFixed'
        if ($Expected -eq 'none') {
            $found.Count | Should -Be 0
            (Select-Rows $rows -Product '.NET Framework').Count | Should -Be 0 -Because 'a CVE that is not judged is not said to be fixed either'
        }
        else {
            $found.Count | Should -Be 1
            Get-RowSeverity -Row $found[0] | Should -Be $Expected
        }
    }

    It 'does not let a CVE under MinSeverity hide the one that is judged' {
        $baseline = New-Baseline -Advisories @((New-Advisory -Id 'CVE-2026-LOW' -Severity 'Low'), (New-Advisory -Id 'CVE-2026-CRIT' -Severity 'Critical'))
        $rows = Invoke-Judge -Facts @((New-Fact -SystemWeb '4.8.4805.0')) -Baseline $baseline
        @(Select-Rows $rows -Check 'AdvisoryNotFixed' | ForEach-Object -Process { $_.Target }) | Should -Be @('CVE-2026-CRIT')
    }
}

Describe 'Get-SPSVersionBaselineRow: the SharePoint build' {
    It 'is fine on the update of the lab (November 2026) on 2026-12-09, with its KB and the end of its support' {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20326.20278'))
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'Verified')[0].Detail | Should -Match 'the November 2026 Public Update, KB5002945\) is supported until 2027-11-09'
    }

    It 'is a failure the day after the end of the support of the December 2025 update (2026-12-08 is its last day)' {
        $build = '16.0.19127.20378'
        $onLastDay = Invoke-Judge -Facts @((New-Fact -SharePoint $build)) -Now '2026-12-08'
        (Select-Rows $onLastDay -Check 'BuildOutOfSupport').Count | Should -Be 0
        (Select-Rows $onLastDay -Check 'BuildSupportEnding').Count | Should -Be 1
        (Select-Rows $onLastDay -Check 'BuildSupportEnding')[0].Detail | Should -Match '\(0 days from now\)'

        $nextDay = Invoke-Judge -Facts @((New-Fact -SharePoint $build)) -Now '2026-12-09'
        $row = (Select-Rows $nextDay -Check 'BuildOutOfSupport')[0]
        $row.IsInfo | Should -BeFalse
        $row.Target | Should -Be $build
        $row.Detail | Should -Match 'the December 2025 Public Update, KB5002815'
        $row.Detail | Should -Match 'no longer supported'
        $row.Detail | Should -Match '2026-12-08'
        $row.Recommendation | Should -Match 'latest Public Update'
        $row.Recommendation | Should -Match 'Configuration Wizard'
        Get-RowSeverity -Row $row | Should -Be 'fail'
        (Select-Rows $nextDay -Product 'SharePoint Server' -Check 'Verified').Count | Should -Be 0
    }

    It 'starts to warn exactly WarnBeforeEndDays days before the end of the support of a build: day 90 warns, day 91 does not' {
        # The October 2026 update (16.0.20326.20190) is supported until 2027-10-12
        $end = [datetime]'2027-10-12'
        $onTheDay = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20326.20190')) -Now $end.AddDays(-90).ToString('yyyy-MM-dd')
        (Select-Rows $onTheDay -Check 'BuildSupportEnding').Count | Should -Be 1
        $before = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20326.20190')) -Now $end.AddDays(-91).ToString('yyyy-MM-dd')
        (Select-Rows $before -Check 'BuildSupportEnding').Count | Should -Be 0
        (Select-Rows $before -Product 'SharePoint Server' -Check 'Verified').Count | Should -Be 1
    }

    It 'is a failure for the November 2025 update (support ended on 2026-11-10)' {
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.19127.20338'))) -Check 'BuildOutOfSupport')[0]
        $row.Detail | Should -Match '2026-11-10'
    }

    It 'warns when the end of the support is near: the January 2026 update ends on 2027-01-12, 34 days from 2026-12-09' {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.19127.20442'))
        $row = (Select-Rows $rows -Check 'BuildSupportEnding')[0]
        $row.IsInfo | Should -BeTrue
        $row.Detail | Should -Match 'ends on 2027-01-12 \(34 days from now\)'
        Get-RowSeverity -Row $row | Should -Be 'warn'
        (Select-Rows $rows -Check 'BuildOutOfSupport').Count | Should -Be 0
    }

    It 'is a failure for a build that is older than every update of the baseline, and says which is the oldest' {
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.15601.20418'))) -Check 'BuildOutOfSupport')[0]
        $row.Detail | Should -Match 'older than the oldest Public Update of the baseline \(16\.0\.19127\.20338, November 2025\)'
    }

    It 'takes a build that is between two updates for the lower one' {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20326.20250'))
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'Verified')[0].Detail | Should -Match 'above the October 2026 Public Update\) is supported until 2027-10-12'
    }

    It 'takes a build that is newer than the last update of the baseline for supported, and says so' {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20400.20001'))
        $row = (Select-Rows $rows -Product 'SharePoint Server' -Check 'Verified')[0]
        $row.Detail | Should -Match 'newer than the last Public Update of the baseline \(16\.0\.20326\.20440, December 2026\)'
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'BuildOutOfSupport').Count | Should -Be 0
    }

    It 'takes the build of the last update itself for an update, not for a newer build' {
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.20326.20440'))) -Product 'SharePoint Server' -Check 'Verified')[0]
        $row.Detail | Should -Match 'the December 2026 Public Update, KB5002953\) is supported until 2027-12-14'
    }

    It 'says that the SharePoint build could not be read, or is not a version (<Name>)' -ForEach @(
        @{ Name = 'empty'; Value = ''; Expected = 'could not be read' }
        @{ Name = 'not a version'; Value = 'abc'; Expected = "is not a version" }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint $Value))
        (Select-Rows $rows -Check 'NotChecked' -Product 'SharePoint Server')[0].Detail | Should -Match $Expected
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'Verified').Count | Should -Be 0
    }

    It 'does not say that the SharePoint build could not be read when the baseline holds only an older update: that build is newer, which is supported' {
        $rows = Invoke-Judge -Baseline (New-Baseline -Builds @(New-Build -Version '16.0.1.1' -Released '2026-01-01') -Advisories @())
        (Select-Rows $rows -Product 'SharePoint Server' -Check 'NotChecked').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: the Workflow Manager client' {
    It 'says nothing about a server that has no Workflow Manager client' {
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -Wfm ''))) -Product 'Workflow Manager client').Count | Should -Be 0
    }

    It 'is a warning under the minimum, with the version, the KB, the reason and the source' {
        $rows = Invoke-Judge -Facts @((New-Fact -Wfm '16.0.15601.20418'))
        $row = (Select-Rows $rows -Check 'BelowMinimum')[0]
        $row.IsInfo | Should -BeTrue
        $row.Product | Should -Be 'Workflow Manager client'
        $row.Target | Should -Be 'WorkflowManagerClient-KB5002799'
        $row.Detail | Should -Match 'The Workflow Manager client is 16\.0\.15601\.20418, under the minimum 16\.0\.19127\.20336 \(KB5002799\)'
        $row.Detail | Should -Match 'prevents workflows from loading'
        $row.Recommendation | Should -Match 'KB5002799'
        $row.Recommendation | Should -Match 'support\.microsoft\.com'
        Get-RowSeverity -Row $row | Should -Be 'warn'
    }

    It 'is a failure when the entry says Critical' {
        $baseline = New-Baseline -Minimums @((New-Minimum -Severity 'Critical'))
        $row = (Select-Rows (Invoke-Judge -Facts @((New-Fact -Wfm '16.0.15601.20418')) -Baseline $baseline) -Check 'BelowMinimum')[0]
        $row.IsInfo | Should -BeFalse
    }

    It 'is fine at the minimum and above it, and says so (<Version>)' -ForEach @(
        @{ Version = '16.0.19127.20336' }, @{ Version = '16.0.19127.20400' }, @{ Version = '16.0.20326.1' }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -Wfm $Version))
        (Select-Rows $rows -Check 'BelowMinimum').Count | Should -Be 0
        (Select-Rows $rows -Product 'Workflow Manager client' -Check 'Verified')[0].Detail | Should -Match 'is at least the minimum 16\.0\.19127\.20336 \(KB5002799\)'
    }

    It 'says that the version is not a version' {
        $rows = Invoke-Judge -Facts @((New-Fact -Wfm 'two'))
        (Select-Rows $rows -Check 'NotChecked' -Product 'Workflow Manager client')[0].Detail | Should -Match 'is not a version'
    }

    It 'compares on four components: 16.0.19127 is under 16.0.19127.20336' {
        (Select-Rows (Invoke-Judge -Facts @((New-Fact -Wfm '16.0.19127'))) -Check 'BelowMinimum').Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: what is turned off, and what an exception hides, is never said to be fine' {
    It 'says nothing about what a check that is turned off judges (<Check> -> <Product>)' -ForEach @(
        @{ Check = 'AdvisoryNotFixed'; Product = '.NET Framework' }
        @{ Check = 'LifecycleEnded'; Product = 'Windows Server' }
        @{ Check = 'LifecycleEnding'; Product = 'Windows Server' }
        @{ Check = 'BuildOutOfSupport'; Product = 'SharePoint Server' }
        @{ Check = 'BuildSupportEnding'; Product = 'SharePoint Server' }
    ) {
        $rows = Invoke-Judge -Config @{ VersionBaseline = @{ Disabled = @($Check) } }
        (Select-Rows $rows -Product $Product).Count | Should -Be 0
        $rows.Count | Should -Be 2
    }

    It 'does not report what a check that is turned off would have reported (<Check>)' -ForEach @(
        @{ Check = 'AdvisoryNotFixed'; Fact = @{ SystemWeb = '4.8.4805.0' } }
        @{ Check = 'LifecycleEnded'; Fact = @{ OsBuild = 14393 }; Now = '2027-02-01' }
        @{ Check = 'LifecycleEnding'; Fact = @{ OsBuild = 14393 } }
        @{ Check = 'BuildOutOfSupport'; Fact = @{ SharePoint = '16.0.19127.20338' } }
        @{ Check = 'BuildSupportEnding'; Fact = @{ SharePoint = '16.0.19127.20442' } }
        @{ Check = 'BelowMinimum'; Fact = @{ Wfm = '16.0.15601.20418' } }
        @{ Check = 'NotInBaseline'; Fact = @{ OsBuild = 9600 } }
    ) {
        $now = if ($Now) { $Now } else { '2026-12-09' }
        $rows = Invoke-Judge -Facts @((New-Fact @Fact)) -Config @{ VersionBaseline = @{ Disabled = @($Check) } } -Now $now
        (Select-Rows $rows -Check $Check).Count | Should -Be 0
    }

    It 'still judges the other check of a pair when only one is turned off, but does not say that the subject is fine' {
        $config = @{ VersionBaseline = @{ Disabled = @('LifecycleEnding') } }
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Config $config -Now '2027-02-01'
        (Select-Rows $rows -Check 'LifecycleEnded').Count | Should -Be 1
        $fine = Invoke-Judge -Facts @((New-Fact -OsBuild 20348)) -Config $config
        (Select-Rows $fine -Product 'Windows Server').Count | Should -Be 0
    }

    It 'hides a finding that an exception names, and does not say that its subject is fine (<Name>)' -ForEach @(
        @{ Name = 'by Target'; Item = @{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748' } }
        @{ Name = 'by Product'; Item = @{ Check = 'AdvisoryNotFixed'; Product = '.NET Framework' } }
        @{ Name = 'by Server'; Item = @{ Check = 'AdvisoryNotFixed'; Server = 'WFE1' } }
        @{ Name = 'by Server, given as an FQDN'; Item = @{ Check = 'AdvisoryNotFixed'; Server = 'wfe1.contoso.com' } }
        @{ Name = 'by all three'; Item = @{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Product = '.NET Framework'; Server = 'WFE1' } }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE1' -SystemWeb '4.8.4805.0')) -Config @{ VersionBaseline = @{ Exceptions = @($Item) } }
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 0
        (Select-Rows $rows -Product '.NET Framework').Count | Should -Be 0
    }

    It 'does not hide a finding that the exception does not name (<Name>)' -ForEach @(
        @{ Name = 'another CVE'; Item = @{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-9' } }
        @{ Name = 'another product'; Item = @{ Check = 'AdvisoryNotFixed'; Product = 'SharePoint Server' } }
        @{ Name = 'another server'; Item = @{ Check = 'AdvisoryNotFixed'; Server = 'WFE2' } }
        @{ Name = 'another check'; Item = @{ Check = 'LifecycleEnded'; Target = 'CVE-2026-142748' } }
    ) {
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE1' -SystemWeb '4.8.4805.0')) -Config @{ VersionBaseline = @{ Exceptions = @($Item) } }
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 1
    }

    It 'hides the finding of one server only, and keeps judging the others' {
        $facts = @((New-Fact -Server 'WFE1' -SystemWeb '4.8.4805.0'), (New-Fact -Server 'WFE2' -SystemWeb '4.8.4805.0'))
        $rows = Invoke-Judge -Facts $facts -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Server = 'WFE1' }) } }
        @(Select-Rows $rows -Check 'AdvisoryNotFixed' | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE2')
    }

    It 'lets an Extended Security Update exception hide the end of support of an operating system, and say nothing about it' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' }) } }
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 14393)) -Config $config -Now '2027-03-01'
        (Select-Rows $rows -Product 'Windows Server').Count | Should -Be 0
    }

    It 'hides a Workflow Manager minimum that an exception names, and does not say it is fine' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Workflow Manager client' }) } }
        $rows = Invoke-Judge -Facts @((New-Fact -Wfm '16.0.15601.20418')) -Config $config
        (Select-Rows $rows -Product 'Workflow Manager client').Count | Should -Be 0
    }

    It 'hides the end of the support of a SharePoint build that an exception names by its build' {
        $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BuildOutOfSupport'; Target = '16.0.19127.20338' }) } }
        $rows = Invoke-Judge -Facts @((New-Fact -SharePoint '16.0.19127.20338')) -Config $config
        (Select-Rows $rows -Product 'SharePoint Server').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: what could not be read' {
    It 'is a NotChecked row for the server, and the other servers are still judged' {
        $rows = Invoke-Judge -Facts @((New-Fact -Server 'WFE1' -Error 'Access is denied'), (New-Fact -Server 'WFE2'))
        $unread = Select-Rows $rows -Check 'NotChecked'
        $unread.Count | Should -Be 1
        $unread[0].Server | Should -Be 'WFE1'
        $unread[0].Product | Should -Be 'Versions'
        $unread[0].Detail | Should -Match 'could not be read \(Access is denied\): the check was not done'
        $unread[0].Recommendation | Should -Match 'not a finding about the server'
        $unread[0].IsInfo | Should -BeTrue
        Get-RowSeverity -Row $unread[0] | Should -Be 'warn'
        (Select-Rows $rows -Check 'Verified' -Server 'WFE2').Count | Should -Be 3
        (Select-Rows $rows -Check 'Verified' -Server 'WFE1').Count | Should -Be 0
    }

    It 'keeps NotChecked when every check is turned off: what could not be read is never hidden' {
        $config = @{ VersionBaseline = @{ Disabled = $checks } }
        $rows = Invoke-Judge -Facts @((New-Fact -Error 'no CredSSP'), (New-Fact -Server 'WFE2' -OsBuild 0)) -Config $config
        (Select-Rows $rows -Check 'NotChecked').Count | Should -Be 2
    }

    It 'is one NotChecked row, and nothing else, when the baseline could not be read' {
        $rows = Invoke-Judge -NoBaseline -BaselineError 'The version baseline file does not exist'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Server | Should -Be ''
        $rows[0].Detail | Should -Match 'The version baseline could not be read \(The version baseline file does not exist\): the check was not done'
        $rows[0].Recommendation | Should -Match 'VersionBaseline\.json'
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'is a NotChecked row for a Windows version, a .NET version, a SharePoint build, each of its own, and the rest is still judged' {
        $rows = Invoke-Judge -Facts @((New-Fact -OsBuild 0 -Release 0 -SharePoint ''))
        @(Select-Rows $rows -Check 'NotChecked' | ForEach-Object -Process { $_.Product } | Sort-Object) | Should -Be @('.NET Framework', 'SharePoint Server', 'Windows Server')
        (Select-Rows $rows -Check 'Verified').Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: the age of the baseline' {
    It 'warns that the baseline is old, once for the farm, and says what that means (<Days> days)' -ForEach @(
        @{ Days = 61 }, @{ Days = 400 }
    ) {
        $updated = $today.AddDays(-$Days).ToString('yyyy-MM-dd')
        $rows = Invoke-Judge -Baseline (New-Baseline -UpdatedOn $updated) -Facts @((New-Fact), (New-Fact -Server 'WFE2'))
        $stale = Select-Rows $rows -Check 'BaselineStale'
        $stale.Count | Should -Be 1
        $stale[0].Server | Should -Be ''
        $stale[0].Product | Should -Be 'Versions'
        $stale[0].Detail | Should -Match "last updated on $updated, $Days days ago \(more than 60\)"
        $stale[0].Recommendation | Should -Match 'VersionBaseline\.custom\.json'
        $stale[0].IsInfo | Should -BeTrue
        Get-RowSeverity -Row $stale[0] | Should -Be 'warn'
    }

    It 'does not warn at 60 days, which is the delay, nor before' {
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $today.AddDays(-60).ToString('yyyy-MM-dd'))) -Check 'BaselineStale').Count | Should -Be 0
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $today.ToString('yyyy-MM-dd'))) -Check 'BaselineStale').Count | Should -Be 0
    }

    It 'takes StaleAfterDays of the configuration, and can be turned off' {
        $updated = $today.AddDays(-20).ToString('yyyy-MM-dd')
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $updated) -Config @{ VersionBaseline = @{ StaleAfterDays = 10 } }) -Check 'BaselineStale').Count | Should -Be 1
        (Select-Rows (Invoke-Judge -Baseline (New-Baseline -UpdatedOn $updated) -Config @{ VersionBaseline = @{ StaleAfterDays = 10; Disabled = @('BaselineStale') } }) -Check 'BaselineStale').Count | Should -Be 0
    }

    It 'still says what is fine, and says to which date' {
        $updated = $today.AddDays(-100).ToString('yyyy-MM-dd')
        $rows = Invoke-Judge -Baseline (New-Baseline -UpdatedOn $updated)
        (Select-Rows $rows -Check 'Verified' -Product 'Windows Server')[0].Detail | Should -Match "\(baseline of $updated\)"
    }
}

Describe 'Get-SPSVersionBaselineRow: the lab of the 2026-12-09, with the real versions read on it' {
    It 'finds the .NET Framework without the fix and the Workflow Manager client under its minimum, and the rest fine' {
        $facts = @('APP1', 'WFE1', 'WFE2') | ForEach-Object -Process { New-Fact -Server $_ -SystemWeb '4.8.4805.0' -Wfm '16.0.15601.20418' }
        $rows = Invoke-Judge -Facts $facts
        (Select-Rows $rows -Check 'AdvisoryNotFixed').Count | Should -Be 3
        (Select-Rows $rows -Check 'BelowMinimum').Count | Should -Be 3
        (Select-Rows $rows -Check 'Verified' -Product 'Windows Server')[0].Server | Should -Be 'APP1, WFE1, WFE2'
        (Select-Rows $rows -Check 'Verified' -Product 'SharePoint Server')[0].Server | Should -Be 'APP1, WFE1, WFE2'
        (Select-Rows $rows -Check 'Verified' -Product '.NET Framework').Count | Should -Be 0
    }

    It 'sorts the failures first, then the warnings, then what is fine' {
        $facts = @((New-Fact -Server 'WFE1' -SystemWeb '4.8.4805.0' -Wfm '16.0.15601.20418'))
        $rows = Invoke-Judge -Facts $facts
        $order = @($rows | ForEach-Object -Process { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } })
        $order | Should -Be @($order | Sort-Object)
        $rows[0].IsInfo | Should -BeFalse
        $rows[-1].Check | Should -Be 'Verified'
    }
}

Describe 'Get-SPSVersionBaselineRow: the shipped baseline, on the lab of the 2026-12-09' {
    BeforeAll {
        $script:shipped = (Get-SPSVersionBaselineData -ConfigFolder (Join-Path -Path $repoRoot -ChildPath 'src/Config')).Baseline
    }

    It 'gives the rows of the lab with the real file: the CVE with the KB of Windows Server 2022, and the Workflow Manager client' {
        $facts = @('APP1', 'WFE1') | ForEach-Object -Process { New-Fact -Server $_ -SystemWeb '4.8.4805.0' -Wfm '16.0.15601.20418' }
        $rows = Invoke-Judge -Facts $facts -Baseline $script:shipped
        $cve = (Select-Rows $rows -Check 'AdvisoryNotFixed')
        $cve.Count | Should -Be 2
        $cve[0].Target | Should -Be 'CVE-2026-142748'
        $cve[0].Recommendation | Should -Match 'KB5137287'
        (Select-Rows $rows -Check 'BelowMinimum')[0].Target | Should -Be 'WorkflowManagerClient-KB5002799'
        (Select-Rows $rows -Check 'Verified' -Product 'SharePoint Server')[0].Detail | Should -Match 'November 2026 Public Update, KB5002945\) is supported until 2027-11-09'
        (Select-Rows $rows -Check 'Verified' -Product 'Windows Server')[0].Detail | Should -Match 'Windows Server 2022 is supported until 2031-10-14'
        (Select-Rows $rows -Check 'BaselineStale').Count | Should -Be 0
    }

    It 'warns about Windows Server 2016 five weeks before the end of its support, and flags a farm on the December 2025 update' {
        $facts = @((New-Fact -Server 'OLD1' -OsBuild 14393 -OsName 'Windows Server 2016 Standard' -SharePoint '16.0.19127.20378' -SystemWeb '4.8.4813.0'))
        $rows = Invoke-Judge -Facts $facts -Baseline $script:shipped
        (Select-Rows $rows -Check 'LifecycleEnding')[0].Detail | Should -Match '2027-01-12 \(34 days from now\)'
        (Select-Rows $rows -Check 'BuildOutOfSupport')[0].Detail | Should -Match 'December 2025 Public Update'
    }
}
