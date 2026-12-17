# Tests that keep the documentation of the version baseline check (wiki page, example configuration, change log, the shipped baseline file) in step with the code (#172).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the version baseline check' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wikiPath = Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md'
        $script:wiki = Get-Content -Path $wikiPath -Raw -Encoding UTF8
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw -Encoding UTF8
        $script:configFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'
        $script:defaults = Get-SPSWeatherVersionBaselineSetting -Config @{}
        $script:checks = @($defaults.Checks)
    }

    It 'has a wiki page in English, with LF line endings, no byte order mark and no emoji in a heading' {
        Test-Path -Path $wikiPath | Should -BeTrue
        $bytes = [System.IO.File]::ReadAllBytes($wikiPath)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
        $bytes -contains 13 | Should -BeFalse
        $wiki | Should -Match '(?m)^# Version baseline\s*$'
        $wiki | Should -Not -Match '(?m)^#+ .*[^\x00-\x7F]'
    }

    It 'describes every check of the code in its table, and only those, with NotChecked and Verified next to them' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| (Failure|Warning|Information)\b') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $inWiki | Should -Be @(@($checks) + 'NotChecked' + 'Verified' | Sort-Object)
    }

    It 'gives each check the severity that the code gives it' {
        $wiki | Should -Match '(?m)^\| `LifecycleEnded` \| Failure \|'
        $wiki | Should -Match '(?m)^\| `LifecycleEnding` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `AdvisoryNotFixed` \| Failure for a Critical CVE, Warning below Critical \|'
        $wiki | Should -Match '(?m)^\| `BuildOutOfSupport` \| Failure \|'
        $wiki | Should -Match '(?m)^\| `BuildSupportEnding` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `BelowMinimum` \| Warning, or Failure when the entry says `Critical` \|'
        $wiki | Should -Match '(?m)^\| `NotInBaseline` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `BaselineStale` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `NotChecked` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `Verified` \| Information \|'
    }

    It 'lists the checks that can be turned off, as the code knows them, and says that NotChecked cannot' {
        $disabled = [regex]::Match($wiki, '(?m)^\| `Disabled` \| (?<cell>.*) \|$').Groups['cell'].Value
        $disabled | Should -Not -BeNullOrEmpty
        foreach ($check in $checks) { $disabled | Should -Match ('`' + $check + '`') }
        $disabled | Should -Match '`NotChecked` cannot be turned off'
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = $checks } }).Disabled.Count | Should -Be $checks.Count
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('NotChecked') } }).Disabled.Count | Should -Be 0
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('Verified') } }).Disabled.Count | Should -Be 0
        $wiki | Should -Match '`NotChecked` cannot be turned off and cannot be an exception'
    }

    It 'names the settings of the block and of an exception that the code reads' {
        foreach ($name in 'Disabled', 'Exceptions', 'WarnBeforeEndDays', 'StaleAfterDays', 'MinSeverity', 'Check', 'Target', 'Product', 'Server', 'Reason') { $wiki | Should -Match ('`' + $name + '`|\*\*`' + $name + '`\*\*') }
    }

    It 'gives the severities that MinSeverity accepts and the names of the products of an exception' {
        foreach ($name in 'Critical', 'Important', 'Moderate', 'Low') { $wiki | Should -Match ('`' + $name + '`') }
        foreach ($name in 'Windows Server', '.NET Framework', 'SharePoint Server', 'Workflow Manager client') { $wiki | Should -Match ([regex]::Escape($name)) }
    }

    It 'says 90 days for the warning before an end of support in the page and in the change log, as the default of the code, and names no fact that the code no longer has' {
        $defaults.WarnBeforeEndDays | Should -Be 90
        $flat = $wiki -replace '\s+', ' '
        $flat | Should -Match 'within `WarnBeforeEndDays` days\*\* \(90 by default\)'
        $flat | Should -Match 'WarnBeforeEndDays = 90 '
        $flat | Should -Not -Match '\b180 days|WarnBeforeEndDays\W+(=\s*)?180\b'
        $changeLog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8
        ($changeLog -replace '\s+', ' ') | Should -Match '`LifecycleEnding`, 90 by default\)'
        $old = 'SystemWeb' + 'Version'
        foreach ($text in $wiki, $changeLog, $example) { $text | Should -Not -Match $old }
        foreach ($path in 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1', 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineRow.ps1', 'src/Modules/SPSWeather.Common/Public/Get-SPSVersionBaselineStatus.ps1') {
            (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath $path) -Raw -Encoding UTF8) | Should -Not -Match $old
        }
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8) | Should -Match 'DotNetFiles'
    }

    It 'documents the defaults and the ranges that the code uses, and the block of the wiki is understood without a message' {
        $block = [regex]::Match($wiki, '(?s)VersionBaseline = @\{.*?\r?\n\}').Value
        $block | Should -Not -BeNullOrEmpty
        $config = & ([scriptblock]::Create('@{ ' + $block + ' }'))
        $resolved = Get-SPSWeatherVersionBaselineSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $resolved.WarnBeforeEndDays | Should -Be $defaults.WarnBeforeEndDays
        $resolved.StaleAfterDays | Should -Be $defaults.StaleAfterDays
        $resolved.MinSeverity | Should -Be $defaults.MinSeverity
        $defaults.WarnBeforeEndDays | Should -Be 90
        $defaults.StaleAfterDays | Should -Be 60
        $defaults.MinSeverity | Should -Be 'Critical'
        $wiki | Should -Match 'from 0 to 3650'
        $wiki | Should -Match 'from 1 to 3650'
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ WarnBeforeEndDays = 3650; StaleAfterDays = 1 } }).Messages.Count | Should -Be 0
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ WarnBeforeEndDays = 3651 } }).Messages.Count | Should -BeGreaterThan 0
        (Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ StaleAfterDays = 0 } }).Messages.Count | Should -BeGreaterThan 0
    }

    It 'tells what it never does, what the files are, and the limits that the code has' {
        $wiki | Should -Match '\*\*never downloads anything\*\*'
        $wiki | Should -Match 'VersionBaseline\.json'
        $wiki | Should -Match 'VersionBaseline\.custom\.json'
        $wiki | Should -Match 'never replaced|\*\*Never replaced\*\*'
        $wiki | Should -Match 'file version proves that the update is installed, not that the server restarted'
        $wiki | Should -Match 'The Workflow Manager server is not covered yet'
        $wiki | Should -Match '3\.10\.0'
        $wiki | Should -Match '2027-01-12'
        $wiki | Should -Match 'second Tuesday of the same month of the next year'
        $wiki | Should -Match 'last day of support, as Microsoft publishes them'
        $wiki | Should -Match 'Extended Security Update'
        $wiki | Should -Match 'src/Config/VersionBaseline\.json|Config\\VersionBaseline\.json'
        $wiki | Should -Match '\.NET Framework 4\.7\.2 and older is not supported by\s+SharePoint Server Subscription Edition'
        $wiki | Should -Match 'later of the two dates'
    }

    It 'has the example configuration understood without a message, with nothing turned off, no exception and the defaults of the code, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('VersionBaseline') | Should -BeTrue
        $resolved = Get-SPSWeatherVersionBaselineSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $resolved.WarnBeforeEndDays | Should -Be $defaults.WarnBeforeEndDays
        $resolved.StaleAfterDays | Should -Be $defaults.StaleAfterDays
        $resolved.MinSeverity | Should -Be $defaults.MinSeverity
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'names in the example configuration every check that can be turned off, and says that NotChecked cannot' {
        foreach ($check in $checks) { $example | Should -Match $check }
        $example | Should -Match 'NotChecked \(a version could not be read\) cannot be turned off'
        $example | Should -Match 'See the wiki page Version baseline\.'
    }

    It 'gives in the example configuration an exception that is understood' {
        $line = [regex]::Match($example, '(?m)^\s*#\s+(@\{ Check = ''LifecycleEnded''.*\})\s*$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $table = & ([scriptblock]::Create($line))
        $resolved = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @($table) } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 1
    }

    It 'gives in the wiki exceptions that are understood, one of them for an Extended Security Update' {
        $block = [regex]::Match($wiki, '(?s)Exceptions = @\((?<body>.*?)\r?\n\)').Groups['body'].Value
        $block | Should -Not -BeNullOrEmpty
        $lines = @($block -split '\r?\n' | Where-Object { $_.Trim() -match '^@\{' })
        $lines.Count | Should -Be 5
        ($lines -join "`n") | Should -Match 'Extended Security Update subscription'
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 5
    }

    It 'documents VersionBaselineStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw -Encoding UTF8) | Should -Match '`VersionBaselineStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw -Encoding UTF8) | Should -Match '`VersionBaselineStatus`'
        $wiki | Should -Match '`VersionBaselineStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw -Encoding UTF8) | Should -Match '\(Version-Baseline\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw -Encoding UTF8) | Should -Match '(?m)^\| Version baseline \|.*\(Version-Baseline\).*`VersionBaselineStatus` \|$'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw -Encoding UTF8) | Should -Match '`VersionBaseline`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw -Encoding UTF8) | Should -Match '\(Version-Baseline\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw -Encoding UTF8) | Should -Match '\(Version-Baseline\)'
    }

    It 'tells in the page of the cockpit data which settings the journal keeps for the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $cockpit = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw -Encoding UTF8
        foreach ($key in 'VersionBaseline.Exceptions', 'VersionBaseline.WarnBeforeEndDays', 'VersionBaseline.StaleAfterDays', 'VersionBaseline.<Check>') { $cockpit | Should -Match ([regex]::Escape($key)) }
        foreach ($key in 'VersionBaseline.Exceptions', 'VersionBaseline.WarnBeforeEndDays', 'VersionBaseline.StaleAfterDays', 'VersionBaseline.<Check>') { $wiki | Should -Match ([regex]::Escape($key)) }
    }

    It 'tells in the page what the readiness script reports about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $readiness = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Raw -Encoding UTF8
        $readiness | Should -Match ([regex]::Escape("Key 'VersionBaseline'"))
        $readiness | Should -Match 'Version baseline file'
        $wiki | Should -Match ([regex]::Escape('`Key ''VersionBaseline''`'))
        $wiki | Should -Match ([regex]::Escape('`Version baseline file`'))
    }

    It 'tells what the readiness script does with the baseline file when the check is excluded, when its date is in the future and when it is old, in the words of the script' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $readiness = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Raw -Encoding UTF8
        foreach ($phrase in 'VersionBaselineStatus is in ExclusionRules', 'which is in the future', '(check the UpdatedOn date of the file)', 'SPSWeather.Common is not loaded', ': the versions are not checked') {
            $readiness | Should -Match ([regex]::Escape($phrase))
        }
        $flat = $wiki -replace '\s+', ' '
        foreach ($phrase in '`[SKIP]` when `VersionBaselineStatus` is in `ExclusionRules`', 'which is in the future', '(check the UpdatedOn date of the file)', '`SPSWeather.Common` is not loaded', 'older than `StaleAfterDays`', 'the versions are not checked') {
            $flat | Should -Match ([regex]::Escape($phrase))
        }
        $flat | Should -Match 'does not read the baseline file either'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`VersionBaseline`(?:(?!\n- \*\*).)*?\(#172\)'
        foreach ($check in $checks) { $changelog | Should -Match ('(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`' + $check + '`') }
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`NotChecked`'
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`VersionBaselineStatus`'
    }

    It 'says in the change log the rules of File, the cases of NotInBaseline and what the readiness script and the transcript do' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8) -replace '\s+', ' '
        $entry = [regex]::Match($changelog, '- \*\*Version baseline:.*?(?= ## \[)').Value
        $entry | Should -Not -BeNullOrEmpty
        foreach ($phrase in '`File` of the advisory', 'plain DLL name and never a path', 'a .NET Framework older than 4.8', 'does not support', 'a baseline with no Public Update', 'dated in the future', 'skips the file when the check is excluded', 'warning of the transcript of the run, not as an event') {
            $entry | Should -Match ([regex]::Escape($phrase))
        }
    }
}

Describe 'Documentation of the version baseline file' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw -Encoding UTF8
        $script:configFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'
        $script:shippedPath = Join-Path -Path $configFolder -ChildPath 'VersionBaseline.json'
        $script:shipped = Get-Content -Path $shippedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:loaded = Get-SPSVersionBaselineData -ConfigFolder $configFolder
        $script:listNames = @($shipped.PSObject.Properties | Where-Object { $_.Value -is [System.Array] -or $_.Value -is [System.Object[]] } | ForEach-Object { $_.Name })

        $script:examples = @{}
        foreach ($list in 'Lifecycle', 'Advisories', 'SharePointBuilds', 'Minimums') {
            $match = [regex]::Match($wiki, '(?s)### ' + $list + '\r?\n.*?```json\r?\n(?<json>.*?)\r?\n```')
            $script:examples[$list] = $match.Groups['json'].Value
        }
        # The examples of the day-to-day section: the examples for an application are checked with their own section (VersionBaseline.Applications.Documentation.Tests.ps1)
        $dayToDay = [regex]::Match($wiki, '(?s)## Adding a CVE, a Public Update or a SQL Server update day to day(?<body>.*?)\r?\n## ').Groups['body'].Value
        $script:customExamples = @([regex]::Matches($dayToDay, '(?s)```json\r?\n(?<json>\{\s*"SchemaVersion".*?)\r?\n```') | ForEach-Object { $_.Groups['json'].Value })
    }

    It 'has a shipped file that the loader reads without an error and without a message' {
        $loaded.Error | Should -BeNullOrEmpty
        @($loaded.Messages).Count | Should -Be 0
        $loaded.Baseline | Should -Not -BeNullOrEmpty
    }

    It 'documents in the wiki every list of the shipped file, under its own heading' {
        $listNames | Should -Contain 'Lifecycle'
        $listNames | Should -Contain 'Advisories'
        $listNames | Should -Contain 'SharePointBuilds'
        $listNames | Should -Contain 'Minimums'
        foreach ($name in $listNames) {
            $wiki | Should -Match ('(?m)^### ' + $name + '\s*$')
            $examples[$name] | Should -Not -BeNullOrEmpty
        }
    }

    It 'documents in the wiki every field that the shipped file gives to an entry' {
        foreach ($name in $listNames) {
            $fields = @($shipped.$name | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
            foreach ($field in $fields) { $wiki | Should -Match ('`' + $field + '`') }
        }
    }

    It 'documents the fields of the top of the file' {
        foreach ($field in 'SchemaVersion', 'UpdatedOn') {
            $shipped.PSObject.Properties.Name | Should -Contain $field
            $wiki | Should -Match ('`' + $field + '`')
        }
    }

    It 'has an example for each list that the loader accepts without a message' {
        $folder = Join-Path -Path $TestDrive -ChildPath 'examples'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $json = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Lifecycle": [' + $examples['Lifecycle'] + '], "Advisories": [' + $examples['Advisories'] + '], "SharePointBuilds": [' + $examples['SharePointBuilds'] + '], "Minimums": [' + $examples['Minimums'] + '] }'
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.json'), $json)
        $result = Get-SPSVersionBaselineData -ConfigFolder $folder
        $result.Error | Should -BeNullOrEmpty
        @($result.Messages).Count | Should -Be 0
        @($result.Baseline.Lifecycle).Count | Should -Be 1
        @($result.Baseline.Advisories).Count | Should -Be 1
        @($result.Baseline.SharePointBuilds).Count | Should -Be 1
        @($result.Baseline.Minimums).Count | Should -Be 1
        $result.Baseline.Lifecycle[0].Id | Should -Be 'WindowsServer2022'
        $result.Baseline.Advisories[0].Fixed['4.8.1'] | Should -Be '4.8.9366.0'
        $result.Baseline.SharePointBuilds[0].SupportEnd | Should -Be ([datetime]'2027-12-14')
        $result.Baseline.Minimums[0].Minimum | Should -Be '16.0.19127.20336'
    }

    It 'has the two examples of the custom file merged with the shipped file without a message, and the Public Update ends as the page says' {
        $customExamples.Count | Should -Be 3
        $folder = Join-Path -Path $TestDrive -ChildPath 'custom'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        Copy-Item -Path $shippedPath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.json')
        $before = Get-SPSVersionBaselineData -ConfigFolder $folder
        foreach ($example in $customExamples) {
            [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $example)
            $result = Get-SPSVersionBaselineData -ConfigFolder $folder
            $result.Error | Should -BeNullOrEmpty
            @($result.Messages).Count | Should -Be 0
            $result.Baseline.UpdatedOn | Should -Be ([datetime]'2026-12-09')
        }
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $customExamples[0])
        $withCve = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($withCve.Baseline.Advisories).Count | Should -Be (@($before.Baseline.Advisories).Count + 1)
        @($withCve.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2027-0001' }).Count | Should -Be 1
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $customExamples[1])
        $withBuild = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($withBuild.Baseline.SharePointBuilds).Count | Should -Be (@($before.Baseline.SharePointBuilds).Count + 1)
        ($withBuild.Baseline.SharePointBuilds | Where-Object { $_.Version -eq '16.0.20326.20500' }).SupportEnd | Should -Be ([datetime]'2027-12-14')
        $wiki | Should -Match 'computed: 2027-12-14'
        # The third example is the security update of SQL Server (#177): it adds one update, with its CVE, to the shipped ones
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $customExamples[2])
        $withSql = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($withSql.Baseline.Advisories).Count | Should -Be (@($before.Baseline.Advisories).Count + 1)
        @($withSql.Baseline.Advisories | Where-Object { $_.Id -eq 'SQL2022-2027-01' -and $_.Product -eq 'SqlServer' }).Count | Should -Be 1
    }

    It 'says in the wiki what the shipped file holds: the end of support of Windows Server 2016, the Workflow Manager client minimum and the CVE of the examples' {
        $wiki | Should -Match '2027-01-12'
        ($loaded.Baseline.Lifecycle | Where-Object { $_.Id -eq 'WindowsServer2016' }).ExtendedEnd | Should -Be ([datetime]'2027-01-12')
        foreach ($id in 'WindowsServer2016', 'WindowsServer2019', 'WindowsServer2022', 'WindowsServer2025') { @($loaded.Baseline.Lifecycle | Where-Object { $_.Id -eq $id }).Count | Should -Be 1 }
        $minimum = $loaded.Baseline.Minimums | Where-Object { $_.Id -eq 'WorkflowManagerClient-KB5002799' }
        $minimum | Should -Not -BeNullOrEmpty
        $wiki | Should -Match ([regex]::Escape($minimum.Minimum))
        $wiki | Should -Match ([regex]::Escape('KB' + $minimum.Kb))
        $advisory = $loaded.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2026-142748' }
        $advisory | Should -Not -BeNullOrEmpty
        foreach ($line in $advisory.Fixed.Keys) { $wiki | Should -Match ([regex]::Escape($advisory.Fixed[$line])) }
    }

    It 'gives for the four statements of a Verified row in the wiki the text that the judge writes' {
        $statements = @([regex]::Matches($wiki, '(?m)^- `(?<text>[^`]+) \(baseline of \d{4}-\d{2}-\d{2}\)`$') | ForEach-Object { $_.Groups['text'].Value })
        $statements.Count | Should -Be 5
        $baseline = $loaded.Baseline
        $fact = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 528449; DotNetVersion = '4.8.04161'; DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }); SharePointBuild = '16.0.20326.20278'; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' }
        $newer = $fact | Select-Object -Property *
        $newer.Server = 'APP2'
        $newer.SharePointBuild = '16.0.20500.20000'
        # The last Public Update of the file moves with each release: the page speaks of the December 2026 one, so the file is cut there
        $upToDecember = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = @($baseline.SharePointBuilds | Where-Object { [System.Version]$_.Version -le [System.Version]'16.0.20326.20440' }); Minimums = $baseline.Minimums }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{}
        # The security updates of SQL Server are rated Important: the statement about one is only said from MinSeverity Important
        $important = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ MinSeverity = 'Important' } }
        $sqlFact = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'SQL1'; Version = '16.0.4335.5'; ProductLevel = 'RTM'; UpdateLevel = 'CU28'; Edition = 'Standard Edition (64-bit)'; Error = '' }
        $details = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; I = $important; B = $baseline; C = $upToDecember; F = $fact; N = $newer; Q = $sqlFact } {
            param($S, $I, $B, $C, $F, $N, $Q)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail }) +
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $C -Fact @($N) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail }) +
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $I -Baseline $B -Fact @() -SqlFact @($Q) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail })
        }
        foreach ($statement in $statements) { ($details | Where-Object { $_ -like ($statement + ' (baseline of *') }) | Should -Not -BeNullOrEmpty }
    }
}

Describe 'Documentation of the rules of the version baseline' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw -Encoding UTF8
        $script:flat = $wiki -replace '\s+', ' '
        $script:shippedPath = Join-Path -Path $repoRoot -ChildPath 'src/Config/VersionBaseline.json'
        $script:setting = Get-SPSWeatherVersionBaselineSetting -Config @{}

        function Write-Site {
            param([string]$Name, [string]$Custom = $null, [string]$Shipped = $null)
            $folder = Join-Path -Path $TestDrive -ChildPath $Name
            New-Item -Path $folder -ItemType Directory -Force | Out-Null
            if ($Shipped) { [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.json'), $Shipped) }
            else { Copy-Item -Path $shippedPath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.json') }
            if ($Custom) { [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $Custom) }
            $folder
        }
        function New-Fact {
            param([int]$OsBuild = 20348, $OsUbr = 5870, [int]$DotNetRelease = 528449, [string]$DotNetVersion = '4.8.04161', $DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }), [string]$SharePointBuild = '16.0.20326.20278', [string]$Server = 'APP1', [string]$WorkflowManagerClient = '', [string]$WorkflowManagerClientState = 'Absent')
            [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = $OsBuild; OsUbr = $OsUbr; DotNetRelease = $DotNetRelease; DotNetVersion = $DotNetVersion; DotNetFiles = $DotNetFiles; SharePointBuild = $SharePointBuild; WorkflowManagerClient = $WorkflowManagerClient; WorkflowManagerClientState = $WorkflowManagerClientState }
        }
        function Get-Rows {
            param($Baseline, $Fact, $Setting = $script:setting, [datetime]$Now = [datetime]'2026-12-10', $SqlFact = $null)
            InModuleScope SPSWeather.Common -Parameters @{ S = $Setting; B = $Baseline; F = $Fact; N = $Now; Q = $SqlFact } {
                param($S, $B, $F, $N, $Q)
                @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -SqlFact @($Q) -Now $N)
            }
        }
        function New-SqlFact {
            param([string]$Server = 'SQL1', [string]$Version = '16.0.4335.5')
            [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Version = $Version; ProductLevel = 'RTM'; UpdateLevel = ''; Edition = 'Standard Edition (64-bit)'; Error = '' }
        }
        function Get-Json {
            param([string]$Entry, [string]$List, [string]$UpdatedOn = '2020-01-01')
            '{ "SchemaVersion": 1, "UpdatedOn": "' + $UpdatedOn + '", "' + $List + '": [' + $Entry + '] }'
        }
        $script:baseline = (Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'plain')).Baseline
    }

    Context 'the KB of an advisory, for each product' {
        It 'gives in the wiki a shape of Kb for each product that the loader and the recommendation of the row understand' {
            $shapes = @{}
            foreach ($product in 'DotNetFramework', 'WindowsServer', 'SharePointServer') {
                $row = [regex]::Match($wiki, '(?m)^\| `' + $product + '` \| [^|]+ \| `"Kb": (?<json>\{.*\})` \|$')
                $row.Success | Should -BeTrue
                $shapes[$product] = $row.Groups['json'].Value
            }
            $custom = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [' +
            '{ "Id": "CVE-2027-0101", "Severity": "Critical", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.9999.0" }, "Kb": ' + $shapes['DotNetFramework'] + ' },' +
            '{ "Id": "CVE-2027-0102", "Severity": "Critical", "Product": "WindowsServer", "Fixed": { "20348": "20348.99999" }, "Kb": ' + $shapes['WindowsServer'] + ' },' +
            '{ "Id": "CVE-2027-0103", "Severity": "Critical", "Product": "SharePointServer", "Fixed": { "SE": "16.0.99999.1" }, "Kb": ' + $shapes['SharePointServer'] + ' } ] }'
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'kb' -Custom $custom)
            @($data.Messages).Count | Should -Be 0
            $rows = Get-Rows -Baseline $data.Baseline -Fact (New-Fact)
            $byTarget = @{}
            foreach ($row in $rows | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }) { $byTarget[$row.Target] = $row }
            $byTarget['CVE-2027-0101'].Recommendation | Should -Match 'KB5137287'
            $byTarget['CVE-2027-0102'].Recommendation | Should -Match 'KB5041234'
            $byTarget['CVE-2027-0103'].Recommendation | Should -Match 'KB5002953'
        }

        It 'names no KB, and raises no error, when the table gives none for the server, as the wiki says' {
            $custom = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [{ "Id": "CVE-2027-0104", "Severity": "Critical", "Product": "WindowsServer", "Fixed": { "20348": "20348.99999" }, "Kb": { "17763": "5041234" } }] }'
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'nokb' -Custom $custom)
            @($data.Messages).Count | Should -Be 0
            $row = Get-Rows -Baseline $data.Baseline -Fact (New-Fact) | Where-Object { $_.Target -eq 'CVE-2027-0104' }
            $row.Recommendation | Should -Match 'the update that fixes CVE-2027-0104 for this version'
            $row.Recommendation | Should -Not -Match 'KB\d'
            $flat | Should -Match 'the recommendation then says "the update that fixes the CVE for this version" and names no KB'
        }

        It 'says that the KB numbers are texts' {
            $flat | Should -Match 'The KB numbers are \*\*texts\*\*'
        }
    }

    Context 'the File of an advisory' {
        It 'gives the pattern of the wiki, and the loader refuses the names that it refuses and accepts the others, with a message for each' {
            $pattern = [regex]::Match($wiki, 'the pattern `(?<pattern>\^[^`]+)`').Groups['pattern'].Value
            $pattern | Should -Be '^[A-Za-z0-9_.-]+\.dll$'
            $cases = @(
                @{ Name = 'System.Web.dll'; Valid = $true }
                @{ Name = 'System.Data.dll'; Valid = $true }
                @{ Name = 'Microsoft_Web-x.Core.DLL'; Valid = $true }
                @{ Name = '..\evil.dll'; Valid = $false }
                @{ Name = 'a..b.dll'; Valid = $false }
                @{ Name = 'C:\\Windows\\a.dll'; Valid = $false }
                @{ Name = '\\\\server\\share\\a.dll'; Valid = $false }
                @{ Name = 'sub/a.dll'; Valid = $false }
                @{ Name = 'System.Web'; Valid = $false }
                @{ Name = 'tool.exe'; Valid = $false }
                @{ Name = 'a b.dll'; Valid = $false }
            )
            foreach ($case in $cases) {
                ((($case.Name -match $pattern) -and ($case.Name -notmatch '\.\.')) -eq $case.Valid) | Should -BeTrue -Because "the pattern of the wiki and $($case.Name)"
                $entry = '{ "Id": "CVE-2027-0200", "Severity": "Low", "Product": "DotNetFramework", "File": ' + (ConvertTo-Json -InputObject $case.Name) + ', "Fixed": { "4.8": "4.8.9999.0" } }'
                $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'file' -Custom ('{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [' + $entry + '] }'))
                $data.Error | Should -BeNullOrEmpty
                $found = @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2027-0200' }).Count
                if ($case.Valid) { $found | Should -Be 1 -Because $case.Name; @($data.Messages).Count | Should -Be 0 }
                else {
                    $found | Should -Be 0 -Because $case.Name
                    @($data.Messages).Count | Should -Be 1
                    $data.Messages[0] | Should -Match 'File that is the name of a DLL'
                }
            }
        }

        It 'reads System.Web.dll when the advisory gives no File, and says so, with the folder where the files are read' {
            $baseline.Advisories[0].File | Should -Be 'System.Web.dll'
            $flat | Should -Match '`System.Web.dll` when it is absent'
            $flat | Should -Match 'the folder `Microsoft.NET\\Framework64\\v4.0.30319` of the Windows folder'
            $fact = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8
            $fact | Should -Match ([regex]::Escape('Microsoft.NET\Framework64\v4.0.30319'))
        }

        It 'judges a .NET Framework CVE on the file that it names, and says that a file that is not read is NotChecked, as the wiki says' {
            $custom = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [{ "Id": "CVE-2027-0300", "Severity": "Critical", "Product": "DotNetFramework", "File": "System.Data.dll", "Fixed": { "4.8": "4.8.4900.0" } }] }'
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'datafile' -Custom $custom)
            $withFile = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }, [PSCustomObject]@{ Name = 'System.Data.dll'; Version = '4.8.4806.0' })
            $row = Get-Rows -Baseline $data.Baseline -Fact (New-Fact -DotNetFiles $withFile) | Where-Object { $_.Target -eq 'CVE-2027-0300' }
            $row.Check | Should -Be 'AdvisoryNotFixed'
            $row.Detail | Should -Match 'System\.Data\.dll is 4\.8\.4806\.0'
            $missing = @(Get-Rows -Baseline $data.Baseline -Fact (New-Fact) | Where-Object { $_.Check -eq 'NotChecked' })
            $missing.Count | Should -Be 1
            $missing[0].Detail | Should -Match 'The version of System\.Data\.dll on this server could not be read'
            $flat | Should -Match 'A file that is not in that folder of a server gives a `NotChecked` row for it, never a clean result'
        }
    }

    Context 'the causes of NotInBaseline' {
        It 'lists in the wiki the eight causes, with the product and the target that the judge gives' {
            $section = [regex]::Match($wiki, '(?s)### Why a row says NotInBaseline\r?\n(?<body>.*?)\r?\n## ').Groups['body'].Value
            $section | Should -Not -BeNullOrEmpty
            $rows = @([regex]::Matches($section, '(?m)^\| (?<cause>[^|]+) \| `(?<product>[^`]+)` \| `(?<target>[^`]+)` \|') | Where-Object { $_.Groups['cause'].Value -notmatch '^Cause' })
            $rows.Count | Should -Be 8
            $flat | Should -Match 'It has eight causes'
            $judged = @{}
            $judged['build 30000'] = Get-Rows -Baseline $baseline -Fact (New-Fact -OsBuild 30000)
            $judged['.NET Framework older than 4.8'] = Get-Rows -Baseline $baseline -Fact (New-Fact -DotNetRelease 461814 -DotNetFiles @())
            $judged['SharePointBuilds'] = Get-Rows -Baseline ($baseline | Select-Object -Property * -ExcludeProperty SharePointBuilds | Select-Object -Property *, @{ Name = 'SharePointBuilds'; Expression = { @() } }) -Fact (New-Fact)
            $lastEnd = ([datetime]($baseline.SharePointBuilds | Select-Object -Last 1).SupportEnd).Date
            $judged['16.0.20500.20000'] = Get-Rows -Baseline $baseline -Fact (New-Fact -SharePointBuild '16.0.20500.20000') -Now $lastEnd.AddDays(1)
            # The three causes of SQL Server: a version that has no lifecycle entry, a lifecycle entry that has no CuStart, and a fixed build that is not on its track
            $important = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ MinSeverity = 'Important' } }
            $judged['SQL Server 18.0'] = Get-Rows -Baseline $baseline -Fact @() -Setting $important -SqlFact (New-SqlFact -Version '18.0.1000.1')
            $noCu = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = @($baseline.Lifecycle | ForEach-Object { if ($_.Product -eq 'SqlServer' -and $_.SqlMajor -eq 16) { $_ | Select-Object -Property * -ExcludeProperty CuStart } else { $_ } }); Advisories = $baseline.Advisories; SharePointBuilds = $baseline.SharePointBuilds; Minimums = $baseline.Minimums }
            $judged['SQL Server 16.0'] = Get-Rows -Baseline $noCu -Fact @() -Setting $important -SqlFact (New-SqlFact -Version '16.0.1000.6')
            $swapped = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; SharePointBuilds = $baseline.SharePointBuilds; Minimums = $baseline.Minimums
                Advisories = @($baseline.Advisories | ForEach-Object { if ($_.Id -eq 'SQL2022-2026-12') { $copy = $_ | Select-Object -Property *; $copy.Fixed = [ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.4400.1'; CU = '16.0.4335.5' } }; $copy } else { $_ } }) }
            $judged['SQL2022-2026-12'] = Get-Rows -Baseline $swapped -Fact @() -Setting $important -SqlFact (New-SqlFact -Version '16.0.1000.6')
            # The cause of an application (#176): the major version of the installed version is not in the Fixed table of a CVE, and there is no All
            $application = [PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } }
            $applicationAdvisory = [PSCustomObject]@{ Id = 'CVE-2026-0001'; Title = ''; Severity = 'Critical'; Published = [datetime]'2026-12-08'; Product = 'NotepadPlusPlus'; File = ''; Fixed = [ordered]@{ '8' = '8.7.0' }; Kb = [ordered]@{}; Source = '' }
            $withApplication = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = @($applicationAdvisory); SharePointBuilds = $baseline.SharePointBuilds; Minimums = @(); Products = @($application) }
            $installed = New-Fact
            $installed | Add-Member -MemberType NoteProperty -Name ProgramsState -Value 'Read'
            $installed | Add-Member -MemberType NoteProperty -Name Programs -Value @([PSCustomObject]@{ Name = 'Notepad++ (64-bit x64)'; Version = '7.9.5' })
            $judged['CVE-2026-0001'] = Get-Rows -Baseline $withApplication -Fact $installed
            foreach ($row in $rows) {
                $target = $row.Groups['target'].Value
                $judged.ContainsKey($target) | Should -BeTrue
                $found = @($judged[$target] | Where-Object { $_.Check -eq 'NotInBaseline' -and $_.Target -eq $target })
                $found.Count | Should -Be 1 -Because $target
                $found[0].Product | Should -Be $row.Groups['product'].Value
                $found[0].IsInfo | Should -BeTrue
                $found[0].Recommendation | Should -Not -BeNullOrEmpty
            }
        }

        It 'puts the limit of .NET Framework 4.8 at the Release key 528040, and only when a .NET Framework CVE is judged' {
            $wiki | Should -Match '`Release` key is under 528040'
            @(Get-Rows -Baseline $baseline -Fact (New-Fact -DotNetRelease 528039) | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 1
            @(Get-Rows -Baseline $baseline -Fact (New-Fact -DotNetRelease 528040) | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $noCve = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = @(); SharePointBuilds = $baseline.SharePointBuilds; Minimums = $baseline.Minimums }
            @(Get-Rows -Baseline $noCve -Fact (New-Fact -DotNetRelease 461814 -DotNetFiles @()) | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $flat | Should -Match 'at least one \.NET Framework CVE is judged \(`MinSeverity`\)'
        }

        It 'is turned off by Disabled for the causes, and hidden by an exception that names its target, as the wiki says' {
            $facts = @((New-Fact -OsBuild 30000 -DotNetRelease 461814 -DotNetFiles @()))
            $empty = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = @(); Minimums = $baseline.Minimums }
            @(Get-Rows -Baseline $empty -Fact $facts[0] | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 3
            $off = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('NotInBaseline') } }
            @(Get-Rows -Baseline $empty -Fact $facts[0] -Setting $off | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $hidden = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'NotInBaseline'; Target = '.NET Framework older than 4.8' }, @{ Check = 'NotInBaseline'; Product = 'SharePoint Server' }, @{ Check = 'NotInBaseline'; Server = 'APP1'; Target = 'build 30000' }) } }
            @($hidden.Messages).Count | Should -Be 0
            @(Get-Rows -Baseline $empty -Fact $facts[0] -Setting $hidden | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0

            $lateFact = New-Fact -SharePointBuild '16.0.20500.20000'
            $late = ([datetime]($baseline.SharePointBuilds | Select-Object -Last 1).SupportEnd).Date.AddDays(1)
            @(Get-Rows -Baseline $baseline -Fact $lateFact -Now $late | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 1
            @(Get-Rows -Baseline $baseline -Fact $lateFact -Now $late -Setting $off | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $byBuild = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'NotInBaseline'; Target = '16.0.20500.20000' }) } }
            @(Get-Rows -Baseline $baseline -Fact $lateFact -Now $late -Setting $byBuild | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $flat | Should -Match '`NotInBaseline` in `Disabled` turns the eight causes off'
        }
    }

    Context 'the date of the baseline' {
        It 'is the later of the two dates, whichever file holds it, and the shipped one when the custom file has none that is valid' {
            $shippedDate = [datetime]'2026-12-09'
            # Dates of the past only: a date of the future in the custom file is not used (see below)
            $laterShipped = '{ "SchemaVersion": 1, "UpdatedOn": "2020-06-01" }'
            $later = (Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'later' -Shipped $laterShipped -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2020-07-03" }')).Baseline.UpdatedOn
            $later | Should -Be ([datetime]'2020-07-03')
            $earlier = (Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'earlier' -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01" }')).Baseline.UpdatedOn
            $earlier | Should -Be $shippedDate
            $none = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'nodate' -Custom '{ "SchemaVersion": 1 }')
            $none.Baseline.UpdatedOn | Should -Be $shippedDate
            @($none.Messages).Count | Should -Be 1
            $newerShipped = Write-Site -Name 'newershipped' -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01" }' -Shipped '{ "SchemaVersion": 1, "UpdatedOn": "2026-06-01" }'
            (Get-SPSVersionBaselineData -ConfigFolder $newerShipped).Baseline.UpdatedOn | Should -Be ([datetime]'2026-06-01')
            $flat | Should -Match 'the date of the shipped file when the custom file has none that is valid'
        }

        It 'is the date that BaselineStale judges, so that a recent custom file hides an old shipped file, as the wiki warns' {
            $old = '{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01", "Lifecycle": [], "Advisories": [], "SharePointBuilds": [], "Minimums": [] }'
            $plain = (Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'oldshipped' -Shipped $old)).Baseline
            @(Get-Rows -Baseline $plain -Fact (New-Fact) | Where-Object { $_.Check -eq 'BaselineStale' }).Count | Should -Be 1
            $recent = (Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'oldshipped2' -Shipped $old -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09" }')).Baseline
            @(Get-Rows -Baseline $recent -Fact (New-Fact) | Where-Object { $_.Check -eq 'BaselineStale' }).Count | Should -Be 0
            $flat | Should -Match 'makes the baseline look recent even when the shipped file is old'
        }
    }

    Context 'the messages about the files of the baseline' {
        It 'are warnings of the transcript for each farm, never events, as the wiki says' {
            $custom = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [{ "Id": "", "Severity": "Low" }] }'
            $folder = Write-Site -Name 'messages' -Custom $custom
            $global:VersionBaselineDocEvents = 0
            Mock -ModuleName SPSWeather.Common -CommandName Add-SPSWeatherEvent -MockWith { $global:VersionBaselineDocEvents++ }
            Mock -ModuleName SPSWeather.Common -CommandName Get-SPSVersionBaselineFact -MockWith { @() }
            try {
                $rows = @(Get-SPSVersionBaselineStatus -Server 'app1' -Farm 'CONTENT' -Servers @('APP1') -Setting $setting -ConfigFolder $folder -WarningVariable warnings -WarningAction SilentlyContinue)
                @($warnings).Count | Should -Be 1
                "$($warnings[0])" | Should -Match "^Version baseline of farm 'CONTENT': VersionBaseline\.custom\.json\.Advisories\[1\]"
                $global:VersionBaselineDocEvents | Should -Be 0
            }
            finally { Remove-Variable -Name VersionBaselineDocEvents -Scope Global -ErrorAction SilentlyContinue }
            $flat | Should -Match ([regex]::Escape('reported as a **warning in the transcript of the run** (`Version baseline of farm ''CONTENT'': ...`, once for each farm)'))
            $flat | Should -Match 'they are \*\*not written to the Event Log \(Event ID 2001\)\*\*'
        }

        It 'are not read by the entry script, which writes the messages of the VersionBaseline block as the event 2001 and nothing else about the check' {
            $repoRoot = Split-Path -Path $PSScriptRoot -Parent
            $entry = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
            $entry | Should -Not -Match 'Get-SPSVersionBaselineData'
            $entry | Should -Match 'SPSWeather version baseline configuration: \$versionBaselineMessage'
        }
    }

    Context 'what the loader checks when it reads a file' {
        BeforeAll {
            function Get-Loaded {
                param([string]$Name, [string]$Custom = $null, [string]$Shipped = '{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01" }')
                Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name $Name -Custom $Custom -Shipped $Shipped)
            }
        }

        It 'reads every entry apart: one that is not valid is a message and is ignored, the others of its list are used, and nothing is an exception' {
            $custom = @'
{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01",
  "Lifecycle": [
    { "Id": "Big", "Product": "WindowsServer", "Name": "Big", "WindowsBuild": 99999999999, "MainstreamEnd": "2026-01-01", "ExtendedEnd": "2027-01-01" },
    { "Id": "Good", "Product": "WindowsServer", "Name": "Good", "WindowsBuild": 22222, "MainstreamEnd": "2026-01-01", "ExtendedEnd": "2027-01-01" } ],
  "Advisories": [
    { "Id": "Typed", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.8": 5 } },
    { "Id": "Good", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.4900.0" } } ],
  "SharePointBuilds": [
    { "Version": "16.0.30000.1", "Released": "9999-12" },
    { "Version": "16.0.30000.2", "Released": "2026-12" } ],
  "Minimums": [
    { "Id": "Typed", "Product": "WorkflowManagerClient", "Minimum": "not a version", "Severity": "Warning" },
    { "Id": "Good", "Product": "WorkflowManagerClient", "Minimum": "16.0.1.1", "Severity": "Warning" } ]
}
'@
            $data = Get-Loaded -Name 'apart' -Custom $custom
            $data.Error | Should -BeNullOrEmpty
            @($data.Messages).Count | Should -Be 4
            foreach ($list in 'Lifecycle', 'Advisories', 'SharePointBuilds', 'Minimums') { @($data.Messages | Where-Object { $_ -like "VersionBaseline.custom.json.$list[[]1[]]*" }).Count | Should -Be 1 -Because $list }
            @($data.Baseline.Lifecycle | ForEach-Object { $_.Id }) | Should -Be @('Good')
            @($data.Baseline.Advisories | ForEach-Object { $_.Id }) | Should -Be @('Good')
            @($data.Baseline.SharePointBuilds | ForEach-Object { $_.Version }) | Should -Be @('16.0.30000.2')
            @($data.Baseline.Minimums | ForEach-Object { $_.Id }) | Should -Be @('Good')
            $flat | Should -Match 'read \*\*apart from the others\*\*'
            $flat | Should -Match 'never an exception'
        }

        It 'checks Fixed for its product, with the lines and the builds that the table of the page gives, and refuses the others with a message' {
            $cases = @(
                @{ Product = 'DotNetFramework'; Fixed = '{ "4.8": "4.8.4813.0", "4.8.1": "4.8.9366.0" }'; Valid = $true }
                @{ Product = 'DotNetFramework'; Fixed = '{ "4.8.0": "4.8.4813.0" }'; Valid = $false; Shown = '4.8.0' }
                @{ Product = 'DotNetFramework'; Fixed = '{ "4.7.2": "4.7.4000.0" }'; Valid = $false; Shown = '4.7.2' }
                @{ Product = 'DotNetFramework'; Fixed = '{ "4.8": "10.0.4813.0" }'; Valid = $false; Shown = '10.0.4813.0' }
                @{ Product = 'WindowsServer'; Fixed = '{ "20348": "20348.5900" }'; Valid = $true }
                @{ Product = 'WindowsServer'; Fixed = '{ "20348": "10.0.20348.5900" }'; Valid = $false; Shown = '10.0.20348.5900' }
                @{ Product = 'WindowsServer'; Fixed = '{ "20348": "20348.5900.1" }'; Valid = $false; Shown = '20348.5900.1' }
                @{ Product = 'WindowsServer'; Fixed = '{ "20348": "17763.5000" }'; Valid = $false; Shown = '17763.5000' }
                @{ Product = 'SharePointServer'; Fixed = '{ "SE": "16.0.20326.20440" }'; Valid = $true }
                @{ Product = 'SharePointServer'; Fixed = '{ "2019": "16.0.5000.1000" }'; Valid = $false; Shown = '2019' }
                @{ Product = 'SharePointServer'; Fixed = '{ "SE": "15.0.5000.1000" }'; Valid = $false; Shown = '15.0.5000.1000' }
            )
            foreach ($case in $cases) {
                $entry = '{ "Id": "CVE-2027-0400", "Severity": "Low", "Product": "' + $case.Product + '", "Fixed": ' + $case.Fixed + ' }'
                $data = Get-Loaded -Name 'fixed' -Custom (Get-Json -Entry $entry -List 'Advisories')
                $found = @($data.Baseline.Advisories).Count
                if ($case.Valid) { $found | Should -Be 1 -Because $case.Fixed; @($data.Messages).Count | Should -Be 0 -Because $case.Fixed }
                else {
                    $found | Should -Be 0 -Because $case.Fixed
                    @($data.Messages).Count | Should -Be 1 -Because $case.Fixed
                    $data.Messages[0] | Should -Match 'the fixed build of each line for that product'
                    $flat | Should -Match ([regex]::Escape('`' + $case.Shown + '`')) -Because $case.Fixed
                }
            }
            $flat | Should -Match 'Exactly `4\.8` or `4\.8\.1` \| A build that starts with 4'
            $flat | Should -Match '`<build>\.<revision>` \(`20348\.5900`\): two numbers, the first one is the key'
            $flat | Should -Match '\| `SharePointServer` \| `SE` \| A build of 16\.0'
        }

        It 'tells how to write the build of Windows that the update guide gives as 10.0.<build>.<revision>, and a build written that way is judged' {
            $flat | Should -Match 'remove the leading `10\.0\.`'
            $guide = '10.0.20348.5900'
            $converted = $guide -replace '^10\.0\.', ''
            $converted | Should -Be '20348.5900'
            $entry = { param($fixed) '{ "Id": "CVE-2027-0410", "Severity": "Critical", "Product": "WindowsServer", "Fixed": { "20348": "' + $fixed + '" } }' }
            $refused = Get-Loaded -Name 'guide' -Custom (Get-Json -Entry (& $entry $guide) -List 'Advisories')
            @($refused.Baseline.Advisories).Count | Should -Be 0
            @($refused.Messages).Count | Should -Be 1
            $refused.Messages[0] | Should -Match '20348\.5900'
            $accepted = Get-Loaded -Name 'converted' -Custom (Get-Json -Entry (& $entry $converted) -List 'Advisories')
            @($accepted.Messages).Count | Should -Be 0
            @(Get-Rows -Baseline $accepted.Baseline -Fact (New-Fact -OsUbr 5899) | Where-Object { $_.Check -eq 'AdvisoryNotFixed' -and $_.Target -eq 'CVE-2027-0410' }).Count | Should -Be 1
            @(Get-Rows -Baseline $accepted.Baseline -Fact (New-Fact -OsUbr 5900) | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 0
        }

        It 'keeps the shipped advisory when a custom one that has its Id has a Fixed that does not fit, and replaces it when it fits' {
            $bad = '{ "Id": "CVE-2026-142748", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.7.2": "4.7.4000.0" } }'
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'sameid' -Custom (Get-Json -Entry $bad -List 'Advisories'))
            @($data.Messages).Count | Should -Be 1
            $kept = @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2026-142748' })
            $kept.Count | Should -Be 1
            $kept[0].Severity | Should -Be 'Critical'
            $kept[0].Fixed['4.8'] | Should -Be '4.8.4813.0'
            $good = '{ "Id": "CVE-2026-142748", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.4999.0" } }'
            $replaced = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'sameid2' -Custom (Get-Json -Entry $good -List 'Advisories'))
            @($replaced.Messages).Count | Should -Be 0
            $new = @($replaced.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2026-142748' })
            $new.Count | Should -Be 1
            $new[0].Fixed['4.8'] | Should -Be '4.8.4999.0'
            $flat | Should -Match 'it does not replace the shipped one, which \*\*stays\*\*'
        }

        It 'replaces a lifecycle entry that has the same Id, or the same WindowsBuild whatever its Id' {
            $plain = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'lcplain')
            $count = @($plain.Baseline.Lifecycle).Count
            $sameBuild = '{ "Id": "WindowsServer2022Custom", "Product": "WindowsServer", "Name": "WS2022 custom", "WindowsBuild": 20348, "MainstreamEnd": "2026-01-01", "ExtendedEnd": "2036-01-01" }'
            $byBuild = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'lcbuild' -Custom (Get-Json -Entry $sameBuild -List 'Lifecycle'))
            @($byBuild.Messages).Count | Should -Be 0
            @($byBuild.Baseline.Lifecycle).Count | Should -Be $count
            @($byBuild.Baseline.Lifecycle | Where-Object { $_.WindowsBuild -eq 20348 }).Count | Should -Be 1
            @($byBuild.Baseline.Lifecycle | Where-Object { $_.Id -eq 'WindowsServer2022' }).Count | Should -Be 0
            ($byBuild.Baseline.Lifecycle | Where-Object { $_.WindowsBuild -eq 20348 }).ExtendedEnd | Should -Be ([datetime]'2036-01-01')
            $sameId = '{ "Id": "WindowsServer2019", "Product": "WindowsServer", "Name": "WS2019 custom", "WindowsBuild": 17763, "MainstreamEnd": "2026-01-01", "ExtendedEnd": "2036-01-01" }'
            $byId = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'lcid' -Custom (Get-Json -Entry $sameId -List 'Lifecycle'))
            @($byId.Baseline.Lifecycle).Count | Should -Be $count
            ($byId.Baseline.Lifecycle | Where-Object { $_.Id -eq 'WindowsServer2019' }).Name | Should -Be 'WS2019 custom'
            $flat | Should -Match 'the same `Id` \*\*or the same `WindowsBuild`, or the same `SqlMajor`\*\*'
        }

        It 'reads a SharePoint build on four components, so that 16.0.20326 and 16.0.20326.0 are one entry, and only a build of 16.0' {
            $shipped = '{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01", "SharePointBuilds": [{ "Version": "16.0.20326", "Kb": "1", "Released": "2026-11" }] }'
            $custom = Get-Json -Entry '{ "Version": "16.0.20326.0", "Kb": "2", "Released": "2026-11" }, { "Version": "15.0.1.1", "Released": "2026-11" }' -List 'SharePointBuilds'
            $data = Get-Loaded -Name 'fourparts' -Custom $custom -Shipped $shipped
            @($data.Baseline.SharePointBuilds).Count | Should -Be 1
            $data.Baseline.SharePointBuilds[0].Version | Should -Be '16.0.20326.0'
            $data.Baseline.SharePointBuilds[0].Kb | Should -Be '2'
            @($data.Messages).Count | Should -Be 1
            $data.Messages[0] | Should -Match 'SharePointBuilds\[2\]'
            $flat | Should -Match '`16\.0\.20326` and `16\.0\.20326\.0` are the same build'
        }

        It 'accepts a Windows build that is a whole number from 1 to 999999999, and refuses the others' {
            foreach ($case in @(@{ Raw = '1'; Valid = $true }, @{ Raw = '999999999'; Valid = $true }, @{ Raw = '0'; Valid = $false }, @{ Raw = '1000000000'; Valid = $false }, @{ Raw = '99999999999'; Valid = $false }, @{ Raw = '"20348"'; Valid = $false }, @{ Raw = '20348.5'; Valid = $false })) {
                $entry = '{ "Id": "T", "Product": "WindowsServer", "Name": "T", "WindowsBuild": ' + $case.Raw + ', "MainstreamEnd": "2026-01-01", "ExtendedEnd": "2027-01-01" }'
                $data = Get-Loaded -Name 'wbuild' -Custom (Get-Json -Entry $entry -List 'Lifecycle')
                $data.Error | Should -BeNullOrEmpty
                @($data.Baseline.Lifecycle).Count | Should -Be ([int]$case.Valid) -Because $case.Raw
                @($data.Messages).Count | Should -Be ([int](-not $case.Valid)) -Because $case.Raw
            }
            $flat | Should -Match 'A whole number from \*\*1 to 999999999\*\*'
        }

        It 'accepts a date as yyyy-MM-dd or yyyy-MM from the year 1990 to the year 2200, and refuses a date that has a time, as the wiki says' {
            $cases = @(
                @{ Raw = '2026-12-09'; Valid = $true }, @{ Raw = '2026-12'; Valid = $true }, @{ Raw = '1990-01-01'; Valid = $true }, @{ Raw = '2200-12-31'; Valid = $true }
                @{ Raw = '1989-12-31'; Valid = $false }, @{ Raw = '2201-01-01'; Valid = $false }, @{ Raw = '2026-12-09T10:00:00'; Valid = $false }, @{ Raw = '09/12/2026'; Valid = $false }, @{ Raw = '2026-02-30'; Valid = $false }
            )
            foreach ($case in $cases) {
                $entry = '{ "Version": "16.0.30000.1", "Released": "' + $case.Raw + '" }'
                $data = Get-Loaded -Name 'dates' -Custom (Get-Json -Entry $entry -List 'SharePointBuilds')
                $data.Error | Should -BeNullOrEmpty
                @($data.Baseline.SharePointBuilds).Count | Should -Be ([int]$case.Valid) -Because $case.Raw
                @($data.Messages).Count | Should -Be ([int](-not $case.Valid)) -Because $case.Raw
            }
            (Get-Loaded -Name 'month' -Custom (Get-Json -Entry '{ "Version": "16.0.30000.1", "Released": "2026-12" }' -List 'SharePointBuilds')).Baseline.SharePointBuilds[0].Released | Should -Be ([datetime]'2026-12-01')
            $flat | Should -Match 'The year is from \*\*1990 to 2200\*\*'
            $flat | Should -Match 'A date that \*\*has a time\*\*'
        }

        It 'refuses a file whose root is a list, as the shipped file and as the custom file' {
            $shipped = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'rootlist1' -Shipped '[ { "SchemaVersion": 1, "UpdatedOn": "2020-01-01" } ]')
            $shipped.Baseline | Should -BeNullOrEmpty
            $shipped.Error | Should -Match 'must hold one JSON object'
            $custom = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'rootlist2' -Custom '[ { "SchemaVersion": 1, "UpdatedOn": "2020-01-01" } ]')
            $custom.Error | Should -BeNullOrEmpty
            @($custom.Messages).Count | Should -Be 1
            $custom.Messages[0] | Should -Match 'must hold one JSON object'
            $flat | Should -Match 'a file whose root is a \*\*list\*\*'
        }

        It 'reads a SchemaVersion that is exactly the whole number 1' {
            foreach ($case in @(@{ Raw = '1'; Valid = $true }, @{ Raw = '"1"'; Valid = $false }, @{ Raw = '1.0'; Valid = $false }, @{ Raw = '2'; Valid = $false }, @{ Raw = '0'; Valid = $false })) {
                $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'schema' -Shipped ('{ "SchemaVersion": ' + $case.Raw + ', "UpdatedOn": "2020-01-01" }'))
                if ($case.Valid) { $data.Error | Should -BeNullOrEmpty -Because $case.Raw }
                else { $data.Error | Should -Match 'SchemaVersion' -Because $case.Raw }
            }
            $flat | Should -Match 'Exactly the whole number `1`'
        }

        It 'does not use an UpdatedOn of the custom file that is in the future, says so, and still merges the entries of that file' {
            $future = (Get-Date).Date.AddDays(2).ToString('yyyy-MM-dd')
            $custom = '{ "SchemaVersion": 1, "UpdatedOn": "' + $future + '", "Advisories": [{ "Id": "CVE-2027-0420", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.4900.0" } }] }'
            $data = Get-Loaded -Name 'future' -Custom $custom
            $data.Baseline.UpdatedOn | Should -Be ([datetime]'2020-01-01')
            @($data.Messages).Count | Should -Be 1
            $data.Messages[0] | Should -Match "UpdatedOn in the future \($future\): the date is not used"
            @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'CVE-2027-0420' }).Count | Should -Be 1
            $today = (Get-Date).Date
            $current = Get-Loaded -Name 'today' -Custom ('{ "SchemaVersion": 1, "UpdatedOn": "' + $today.ToString('yyyy-MM-dd') + '" }')
            @($current.Messages).Count | Should -Be 0
            $current.Baseline.UpdatedOn | Should -Be $today
            $flat | Should -Match 'A custom `UpdatedOn` that is \*\*in the future\*\* is \*\*not used\*\*'
        }
    }

    Context 'what the judge does with the rules of the page' {
        It 'gives one NotChecked row for a .NET Framework file that is not read, however many CVE name it, and judges the CVE that name other files' {
            $custom = @'
{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [
  { "Id": "CVE-2027-0501", "Severity": "Critical", "Product": "DotNetFramework", "File": "System.Data.dll", "Fixed": { "4.8": "4.8.4900.0" } },
  { "Id": "CVE-2027-0502", "Severity": "Critical", "Product": "DotNetFramework", "File": "System.Data.dll", "Fixed": { "4.8": "4.8.4901.0" } },
  { "Id": "CVE-2027-0503", "Severity": "Critical", "Product": "DotNetFramework", "File": "System.Xml.dll", "Fixed": { "4.8": "4.8.4902.0" } } ] }
'@
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'perfile' -Custom $custom)
            @($data.Messages).Count | Should -Be 0
            $files = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }, [PSCustomObject]@{ Name = 'System.Xml.dll'; Version = '4.8.4800.0' })
            $rows = Get-Rows -Baseline $data.Baseline -Fact (New-Fact -DotNetFiles $files)
            $notChecked = @($rows | Where-Object { $_.Check -eq 'NotChecked' })
            $notChecked.Count | Should -Be 1
            $notChecked[0].Detail | Should -Match 'The version of System\.Data\.dll on this server could not be read'
            @($rows | Where-Object { $_.Check -eq 'AdvisoryNotFixed' -and $_.Target -eq 'CVE-2027-0503' }).Count | Should -Be 1
            @($rows | Where-Object { $_.Check -eq 'Verified' -and $_.Detail -match 'has the fix for CVE-2026-142748' }).Count | Should -Be 1
            $flat | Should -Match 'gives \*\*one\*\* `NotChecked` row for that file, however many CVE name it'
        }

        It 'gives a NotChecked row for a revision of Windows that is not a number, and judges 0 as a real revision' {
            $entry = '{ "Id": "CVE-2027-0510", "Severity": "Critical", "Product": "WindowsServer", "Fixed": { "20348": "20348.5900" } }'
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'ubr' -Custom (Get-Json -Entry $entry -List 'Advisories' -UpdatedOn '2026-12-09'))
            @($data.Messages).Count | Should -Be 0
            $text = @(Get-Rows -Baseline $data.Baseline -Fact (New-Fact -OsUbr 'abc'))
            @($text | Where-Object { $_.Check -eq 'NotChecked' -and $_.Product -eq 'Windows Server' -and $_.Detail -match 'The revision of the Windows build of this server could not be read' }).Count | Should -Be 1
            @($text | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }).Count | Should -Be 0
            $zero = @(Get-Rows -Baseline $data.Baseline -Fact (New-Fact -OsUbr 0) | Where-Object { $_.Check -eq 'AdvisoryNotFixed' })
            $zero.Count | Should -Be 1
            $zero[0].Detail | Should -Match 'Windows build 20348\.0 is under'
            @(Get-Rows -Baseline $data.Baseline -Fact (New-Fact -OsUbr 0) | Where-Object { $_.Check -eq 'NotChecked' }).Count | Should -Be 0
            $flat | Should -Match 'A revision that is \*\*not a number\*\* is a `NotChecked` row'
            $flat | Should -Match '`0` is a real revision'
        }

        It 'matches the server of an exception by its name as the page says: a short name matches the host of a name with a domain, two names with a domain or two addresses must be the same' {
            $cases = @(
                @{ Exception = 'APP1'; Server = 'app1.contoso.com'; Hidden = $true }
                @{ Exception = 'app1.contoso.com'; Server = 'APP1'; Hidden = $true }
                @{ Exception = 'app1.contoso.com'; Server = 'APP1.CONTOSO.COM'; Hidden = $true }
                @{ Exception = 'app1.contoso.com'; Server = 'app1.fabrikam.com'; Hidden = $false }
                @{ Exception = '10.0.0.5'; Server = '10.0.0.5'; Hidden = $true }
                @{ Exception = '10.0.0.5'; Server = '10.0.0.9'; Hidden = $false }
                @{ Exception = 'APP1'; Server = 'APP2'; Hidden = $false }
            )
            foreach ($case in $cases) {
                $resolved = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'NotInBaseline'; Target = 'build 30000'; Server = $case.Exception }) } }
                @($resolved.Messages).Count | Should -Be 0
                $found = @(Get-Rows -Baseline $baseline -Fact (New-Fact -OsBuild 30000 -Server $case.Server) -Setting $resolved | Where-Object { $_.Check -eq 'NotInBaseline' }).Count
                $found | Should -Be ([int](-not $case.Hidden)) -Because "the exception $($case.Exception) and the server $($case.Server)"
            }
            foreach ($name in 'app1.contoso.com', 'app1.fabrikam.com', '10.0.0.5', '10.0.0.9') { $flat | Should -Match ([regex]::Escape('`' + $name + '`')) }
            $flat | Should -Match 'A \*\*short name\*\* \(`APP1`\) matches the server whatever its domain'
            $flat | Should -Match 'must be \*\*identical\*\*'
        }

        It 'says that a SharePoint build newer than the last Public Update is supported at least until its end, until that day has passed, and never when an exception or a check that is off covers it' {
            $upToDecember = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = @($baseline.SharePointBuilds | Where-Object { [System.Version]$_.Version -le [System.Version]'16.0.20326.20440' }); Minimums = $baseline.Minimums }
            $fact = New-Fact -SharePointBuild '16.0.20500.20000'
            $sentence = 'build 16.0.20500.20000 is newer than the last Public Update of the baseline (16.0.20326.20440, December 2026), supported at least until 2027-12-14'
            $said = { param($Rows) @($Rows | Where-Object { $_.Check -eq 'Verified' -and $_.Detail -like "*$sentence*" }).Count }

            $before = Get-Rows -Baseline $upToDecember -Fact $fact -Now ([datetime]'2026-12-10')
            (& $said $before) | Should -Be 1
            @($before | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $onTheDay = Get-Rows -Baseline $upToDecember -Fact $fact -Now ([datetime]'2027-12-14')
            (& $said $onTheDay) | Should -Be 1
            @($onTheDay | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0

            $after = Get-Rows -Baseline $upToDecember -Fact $fact -Now ([datetime]'2027-12-15')
            (& $said $after) | Should -Be 0
            $unknown = @($after | Where-Object { $_.Check -eq 'NotInBaseline' })
            $unknown.Count | Should -Be 1
            $unknown[0].Product | Should -Be 'SharePoint Server'
            $unknown[0].Target | Should -Be '16.0.20500.20000'
            $unknown[0].Detail | Should -Match 'the baseline is too old to tell until when this build is supported'
            $unknown[0].Detail | Should -Match 'whose own support ended on 2027-12-14'

            $excepted = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BuildSupportEnding'; Target = '16.0.20500.20000' }) } }
            (& $said (Get-Rows -Baseline $upToDecember -Fact $fact -Now ([datetime]'2026-12-10') -Setting $excepted)) | Should -Be 0
            foreach ($check in 'BuildOutOfSupport', 'BuildSupportEnding') {
                $off = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @($check) } }
                (& $said (Get-Rows -Baseline $upToDecember -Fact $fact -Now ([datetime]'2026-12-10') -Setting $off)) | Should -Be 0 -Because $check
            }
            $flat | Should -Match 'supported \*\*at least until the end of that last update\*\*'
            $flat | Should -Match 'the baseline is too old to tell'
        }

        It 'warns that the baseline has no valid UpdatedOn, with what it says' {
            $data = Get-SPSVersionBaselineData -ConfigFolder (Write-Site -Name 'nodateshipped' -Shipped '{ "SchemaVersion": 1 }')
            $data.Baseline.UpdatedOn | Should -BeNullOrEmpty
            $row = @(Get-Rows -Baseline $data.Baseline -Fact (New-Fact) | Where-Object { $_.Check -eq 'BaselineStale' })
            $row.Count | Should -Be 1
            $row[0].Product | Should -Be 'Versions'
            $row[0].Target | Should -Be 'VersionBaseline.json'
            $row[0].Detail | Should -Match 'no valid UpdatedOn'
            $row[0].Recommendation | Should -Not -BeNullOrEmpty
            $flat | Should -Match '\*no valid UpdatedOn\*'
        }

        It 'tells a Workflow Manager client that is absent, installed or unreadable apart: only an unreadable one is a NotChecked row, when the baseline has a minimum for it and BelowMinimum is on' {
            $isWfm = { param($Rows, $Check) @($Rows | Where-Object { $_.Product -eq 'Workflow Manager client' -and $_.Check -eq $Check }).Count }
            (& $isWfm (Get-Rows -Baseline $baseline -Fact (New-Fact)) 'NotChecked') | Should -Be 0
            $unreadable = Get-Rows -Baseline $baseline -Fact (New-Fact -WorkflowManagerClientState 'Unreadable')
            (& $isWfm $unreadable 'NotChecked') | Should -Be 1
            ($unreadable | Where-Object { $_.Product -eq 'Workflow Manager client' }).Detail | Should -Match 'the list of the programs, or an entry of the client that has no version'
            $installed = Get-Rows -Baseline $baseline -Fact (New-Fact -WorkflowManagerClient '16.0.19000.1' -WorkflowManagerClientState 'Installed')
            (& $isWfm $installed 'BelowMinimum') | Should -Be 1
            (& $isWfm $installed 'NotChecked') | Should -Be 0
            $off = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('BelowMinimum') } }
            (& $isWfm (Get-Rows -Baseline $baseline -Fact (New-Fact -WorkflowManagerClientState 'Unreadable') -Setting $off) 'NotChecked') | Should -Be 0
            $noMinimum = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = $baseline.SharePointBuilds; Minimums = @() }
            (& $isWfm (Get-Rows -Baseline $noMinimum -Fact (New-Fact -WorkflowManagerClientState 'Unreadable')) 'NotChecked') | Should -Be 0
            $reader = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8
            foreach ($state in 'Absent', 'Installed', 'Unreadable') {
                $reader | Should -Match ("WorkflowManagerClientState = '" + $state + "'")
                $flat | Should -Match ('\*\*' + $state + '\*\*')
            }
        }
    }

    Context 'the farm whose servers cannot be listed, and the readiness script' {
        BeforeAll {
            $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
            $script:hostExe = (Get-Process -Id $PID).Path
            $script:site = Join-Path -Path $TestDrive -ChildPath 'readiness'
            $script:siteConfig = Join-Path -Path $site -ChildPath 'Config'
            New-Item -Path $siteConfig -ItemType Directory -Force | Out-Null
            Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Destination $site
            Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/Modules') -Destination $site -Recurse

            function Invoke-Readiness {
                param([int]$AgeDays, [string]$Custom = '')
                $updated = (Get-Date).Date.AddDays(-$AgeDays).ToString('yyyy-MM-dd')
                $shippedText = [System.IO.File]::ReadAllText($shippedPath) -replace '"UpdatedOn":\s*"[^"]*"', ('"UpdatedOn": "' + $updated + '"')
                [System.IO.File]::WriteAllText((Join-Path -Path $siteConfig -ChildPath 'VersionBaseline.json'), $shippedText)
                Remove-Item -Path (Join-Path -Path $siteConfig -ChildPath 'VersionBaseline.custom.json') -Force -ErrorAction SilentlyContinue
                if ($Custom) { [System.IO.File]::WriteAllText((Join-Path -Path $siteConfig -ChildPath 'VersionBaseline.custom.json'), $Custom) }
                $cfgPath = Join-Path -Path $TestDrive -ChildPath ('cfg-' + [guid]::NewGuid().ToString('N') + '.psd1')
                Set-Content -Path $cfgPath -Encoding UTF8 -Value "@{ ConfigurationName = 'PROD'; ApplicationName = 'lab'; Domain = 'contoso.com'; CredentialKey = 'svc'; Farms = @( @{ Name = 'CONTENT'; Server = 'app1' } ); SMTPEnabled = `$false }"
                $out = & $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $site -ChildPath 'Test-SPSWeatherReadiness.ps1') -ConfigFile $cfgPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
                @(($out -split "`r?`n") | Where-Object { $_ -match 'Version baseline file' })
            }
            $badEntry = '{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01", "Lifecycle": [ { "Id": "X" } ] }'
            $script:oldWithBadEntry = @(Invoke-Readiness -AgeDays 100 -Custom $badEntry)
            $script:freshWithBadEntry = @(Invoke-Readiness -AgeDays 3 -Custom $badEntry)
            $script:freshAndClean = @(Invoke-Readiness -AgeDays 3)
        }

        It 'warns about the age of the baseline file in addition to the entries that are ignored, and passes only when there is no message and the age is fine' {
            $oldWithBadEntry.Count | Should -Be 2
            @($oldWithBadEntry | Where-Object { $_ -match '^\[WARN\].*VersionBaseline\.custom\.json\.Lifecycle\[1\]' }).Count | Should -Be 1
            @($oldWithBadEntry | Where-Object { $_ -match '^\[WARN\].*100 day\(s\) ago.*older than 60 days' }).Count | Should -Be 1

            $freshWithBadEntry.Count | Should -Be 1
            $freshWithBadEntry[0] | Should -Match '^\[WARN\].*VersionBaseline\.custom\.json\.Lifecycle\[1\]'

            $freshAndClean.Count | Should -Be 1
            $freshAndClean[0] | Should -Match '^\[ OK \]'

            $flat | Should -Match 'only when there is no message at all'
            $flat | Should -Match '\*\*In addition\*\*'
            $flat | Should -Match 'does not hide the age of the file'
        }

        It 'gives a farm whose servers cannot be listed one NotChecked row, as the page says, in the words of the entry script' {
            $entry = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
            $sentence = 'The list of the servers of the farm could not be read: the versions of the servers were not checked'
            $entry | Should -Match ([regex]::Escape($sentence))
            $flat | Should -Match ([regex]::Escape($sentence))
            $flat | Should -Match 'one `NotChecked` row\*\* \(product `Versions`, no server'
        }
    }
}

Describe 'Documentation of the sections of the version baseline' {
    BeforeAll {
        $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw -Encoding UTF8
        $script:flat = $wiki -replace '\s+', ' '
        $script:changeLog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8
        $script:healthChecks = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw -Encoding UTF8
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
        $script:moduleRoot = Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common'
        $script:shippedPath = Join-Path -Path $repoRoot -ChildPath 'src/Config/VersionBaseline.json'
        $script:products = @(InModuleScope SPSWeather.Common { Get-SPSVersionBaselineProduct })
        $script:texts = InModuleScope SPSWeather.Common { @{ 'en-US' = (Get-SPSWeatherResource -Language 'en-US'); 'fr-FR' = (Get-SPSWeatherResource -Language 'fr-FR') } }
        $script:productRows = @([regex]::Matches($wiki, '(?m)^\| `(?<product>[^`]+)` \| `(?<section>Version\w+Status)` \| (?<en>[^|]+?) \| (?<fr>[^|]+?) \| (?<holds>[^|]+?) \|$'))
        $script:oldTable = [PSCustomObject]@{ En = $texts['en-US']['Section_SYSDOTNETVersion']; Fr = $texts['fr-FR']['Section_SYSDOTNETVersion'] }

        function Get-ChangeLogPart {
            param([string]$Heading)
            $unreleased = (@([regex]::Matches($changeLog, '(?s)## \[(?:Unreleased|3\.9\.0)\][^\r\n]*(?<body>.*?)(?=\r?\n## \[\d|\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
            # The same part of the unreleased changes and of 3.9.0 (the entries of 3.9.0 stay where they were released), one after the other
            (@([regex]::Matches($unreleased, '(?s)### ' + $Heading + '(?<body>.*?)(?=\r?\n### |\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        }
        function Get-ChangeLogEntry {
            param([string]$Part, [string]$Title)
            $found = [regex]::Match($Part, '(?s)(?<entry>- \*\*' + [regex]::Escape($Title) + '.*?)(?=\r?\n- \*\*|\r?\n#|\z)')
            ($found.Groups['entry'].Value -replace '\s+', ' ').Trim()
        }
        function New-DotNetFact {
            param([string]$DotNetVersion = '4.8.04161', [int]$DotNetRelease = 528449, $DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }))
            [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = $DotNetRelease; DotNetVersion = $DotNetVersion; DotNetFiles = $DotNetFiles; SharePointBuild = '16.0.20326.20278'; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' }
        }
        function Get-JudgedRows {
            param($Facts, $Config = @{})
            $folder = Join-Path -Path $TestDrive -ChildPath ('sections-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $folder -ItemType Directory -Force | Out-Null
            Copy-Item -Path $shippedPath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.json')
            $baseline = (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline
            $setting = Get-SPSWeatherVersionBaselineSetting -Config $Config
            InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $baseline; F = @($Facts) } {
                param($S, $B, $F)
                @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10'))
            }
        }
        function Get-JudgedRow {
            param($Fact, $Config = @{})
            $folder = Join-Path -Path $TestDrive -ChildPath ('sections-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $folder -ItemType Directory -Force | Out-Null
            Copy-Item -Path $shippedPath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.json')
            $baseline = (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline
            $setting = Get-SPSWeatherVersionBaselineSetting -Config $Config
            InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $baseline; F = $Fact } {
                param($S, $B, $F)
                @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10'))
            }
        }
        function New-SectionReport {
            param($Row, $Extra = @{})
            $report = [PSCustomObject]@{}
            $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
            foreach ($entry in (Get-SPSVersionBaselineSection -Row @($Row)).GetEnumerator()) { $report | Add-Member -MemberType NoteProperty -Name $entry.Key -Value @($entry.Value) }
            foreach ($key in $Extra.Keys) { $report | Add-Member -MemberType NoteProperty -Name $key -Value @($Extra[$key]) }
            $report
        }
        function Get-DashboardText {
            param($Report, [string]$Language = 'en-US')
            $file = Join-Path -Path $TestDrive -ChildPath ('sections-dash-' + [guid]::NewGuid().ToString('N') + '.html')
            [void](Export-SPSWeatherReport -InputObject $Report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:01:00' -History @() -Language $Language)
            [System.Net.WebUtility]::HtmlDecode([System.IO.File]::ReadAllText($file))
        }
        function New-VersionRow {
            param([string]$Product, [string]$Check = 'Verified', [string]$Server = 'APP1', [string]$Target = '', [bool]$IsInfo = $true, [string]$Detail = 'x', [string]$Recommendation = '')
            [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Product = $Product; Check = $Check; Target = $Target; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
        }
    }

    Context 'the table of the products, the sections and their titles' {
        It 'has in the wiki a line for each product of the registry, in its order, with the section and the title in each language that the code has' {
            $productRows.Count | Should -Be $products.Count
            for ($i = 0; $i -lt $products.Count; $i++) {
                $productRows[$i].Groups['product'].Value | Should -Be $products[$i].Name
                $productRows[$i].Groups['section'].Value | Should -Be $products[$i].Section
                $productRows[$i].Groups['en'].Value | Should -Be $texts['en-US']["Section_$($products[$i].Section)"]
                $productRows[$i].Groups['fr'].Value | Should -Be $texts['fr-FR']["Section_$($products[$i].Section)"]
                $productRows[$i].Groups['holds'].Value | Should -Not -BeNullOrEmpty
            }
            $flat | Should -Match 'The sections are shown in this order'
        }

        It 'gives a French title that is not the English one only to the section that says the baseline, and every title starts with Versions - ' {
            foreach ($product in $products) {
                $en = $texts['en-US']["Section_$($product.Section)"]
                $fr = $texts['fr-FR']["Section_$($product.Section)"]
                $en | Should -Match '^Versions - '
                $fr | Should -Match '^Versions - '
                if ($product.Key -eq 'Versions') { $fr | Should -Not -Be $en } else { $fr | Should -Be $en }
            }
            $texts['en-US']['Section_VersionBaselineStatus'] | Should -Be 'Versions - Baseline and checks not done'
            $texts['fr-FR']['Section_VersionBaselineStatus'] | Should -Be 'Versions - Référentiel et contrôles non faits'
        }

        It 'shows in the dashboard, in both languages, the title of the wiki for each section that has a row, and no line for a section that has none' {
            foreach ($language in 'en-US', 'fr-FR') {
                $rows = @($products | ForEach-Object -Process { New-VersionRow -Product $_.Name })
                $shown = Get-DashboardText -Report (New-SectionReport -Row $rows) -Language $language
                $column = if ($language -eq 'en-US') { 'en' } else { 'fr' }
                foreach ($line in $productRows) { $shown | Should -Match ('>' + [regex]::Escape($line.Groups[$column].Value) + '<') -Because "$language $($line.Groups['section'].Value)" }

                $one = Get-DashboardText -Report (New-SectionReport -Row @(New-VersionRow -Product 'Windows Server')) -Language $language
                $one | Should -Match ('>' + [regex]::Escape($productRows[0].Groups[$column].Value) + '<')
                foreach ($line in $productRows | Select-Object -Skip 1) { $one | Should -Not -Match ('>' + [regex]::Escape($line.Groups[$column].Value) + '<') -Because "$language $($line.Groups['section'].Value)" }
            }
            $flat | Should -Match 'A section that has no row is not shown, and the area is absent when none of its sections has a row'
        }

        It 'puts the last section, about no product, in the wiki as the place of the baseline, of the list of the servers, of a server that cannot be read and of a row that has no product, and a product that SPSWeather does not judge by itself in the section of the applications' {
            $products[-1].Key | Should -Be 'Versions'
            $productRows[-1].Groups['product'].Value | Should -Be 'Versions'
            $flat | Should -Match 'The last one holds what is \*\*about no product\*\*: the baseline file \(`BaselineStale`, and a baseline that cannot be read\)'
            $flat | Should -Match 'the list of the servers of the farm that cannot be read \(product `Versions`, no server\), and a server whose versions cannot be read at all \(`NotChecked`, product `Versions`\)'
            $flat | Should -Match 'A row with \*\*no product\*\* is there too, so that nothing is ever lost'
            $flat | Should -Match 'The rows about the applications that a baseline file declares, \*\*one section for all of them\*\*'
            $rows = @(
                (New-VersionRow -Product 'Versions' -Check 'BaselineStale' -Server '' -Target 'VersionBaseline.json' -IsInfo $false)
                (New-VersionRow -Product 'Versions' -Check 'NotChecked' -Server 'APP2' -IsInfo $false)
                (New-VersionRow -Product '' -Check 'BelowMinimum' -Server 'APP1' -IsInfo $false)
                (New-VersionRow -Product 'Notepad++' -Check 'BelowMinimum' -Server 'APP1' -IsInfo $false)
            )
            $sections = Get-SPSVersionBaselineSection -Row $rows
            @($sections['VersionBaselineStatus']).Count | Should -Be 3
            @($sections['VersionApplicationStatus']).Count | Should -Be 1
            @($sections.Keys | Where-Object { $_ -notin 'VersionBaselineStatus', 'VersionApplicationStatus' } | ForEach-Object { @($sections[$_]).Count } | Where-Object { $_ -gt 0 }).Count | Should -Be 0
        }

        It 'gives the titles of the old .NET table, in both languages, in the wiki and in the change log' {
            $oldTable.En | Should -Be 'Versions - .NET Framework installed'
            $oldTable.Fr | Should -Be 'Versions - .NET Framework installé'
            $flat | Should -Match ([regex]::Escape($oldTable.En))
            $flat | Should -Match ([regex]::Escape($oldTable.Fr))
            $flatLog = $changeLog -replace '\s+', ' '
            $flatLog | Should -Match ([regex]::Escape($oldTable.En))
            $flatLog | Should -Match ([regex]::Escape($oldTable.Fr))
        }

        It 'shows the old .NET table in the Versions card, after the sections of the products and not in the Servers card' {
            $rows = @(New-VersionRow -Product 'Windows Server')
            $report = New-SectionReport -Row $rows -Extra @{
                SYSDOTNETVersion = @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; NetVersion = '4.8.04161'; NetRequiredVersion = $true })
                SYSDiskUsageStatus = @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; DriveLetter = 'C:'; FreePercent = 40; Status = 'OK'; IsInfo = $true })
            }
            foreach ($language in 'en-US', 'fr-FR') {
                $shown = Get-DashboardText -Report $report -Language $language
                $cards = @($shown -split '<div class="card">' | Select-Object -Skip 1 | ForEach-Object { $_.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0] })
                $title = if ($language -eq 'en-US') { $oldTable.En } else { $oldTable.Fr }
                $versions = @($cards | Where-Object { $_ -match '<h4>Versions</h4>' })
                $versions.Count | Should -Be 1
                $versions[0].IndexOf($title) | Should -BeGreaterThan $versions[0].IndexOf($productRows[0].Groups['en'].Value)
                @($cards | Where-Object { $_ -match '<h4>(Servers|Serveurs)</h4>' }).Count | Should -Be 1
                @($cards | Where-Object { $_ -match '<h4>(Servers|Serveurs)</h4>' -and $_.Contains($title) }).Count | Should -Be 0
            }
            $flat | Should -Match 'it sits in the same \*\*Versions\*\* card, after the sections of the products'
        }
    }

    Context 'the old .NET table, read in every run and kept for the servers that the version baseline says nothing about' {
        BeforeAll {
            function script:New-ServerFact {
                param([string]$Server)
                $fact = New-DotNetFact
                $fact.Server = $Server
                $fact
            }
            function script:Get-OldTableServers {
                param($Config = @{}, [string[]]$Servers = @('APP1', 'WFE1'), [switch]$NoRows)
                $rows = if ($NoRows) { @() } else { @(Get-JudgedRows -Facts @($Servers | ForEach-Object { New-ServerFact -Server $_ }) -Config $Config) }
                $legacy = @($Servers | ForEach-Object { [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $_; NetVersion = '4.8.04161'; NetRequiredVersion = $true } })
                $sections = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion $legacy
                , @($sections['SYSDOTNETVersion'] | ForEach-Object { $_.Server })
            }
        }

        It 'says in the wiki, the change log and the health checks that the table is kept for the servers that the .NET Framework section says nothing about, and when' {
            $flat | Should -Match 'is \*\*read in every run\*\* and \*\*kept for the servers that the \*\.NET Framework\* section says nothing about\*\*: when `VersionBaselineStatus` is in `ExclusionRules`, when the check of the CVE is turned off \(`Disabled = @\(''AdvisoryNotFixed''\)`, without regard to case\), when an exception hides the row of a server, or when the baseline has nothing to judge for it'
            $flat | Should -Match 'so that no server is listed twice and none is left without its version'
            $flat | Should -Not -Match 'In any other case it is not collected'
            $log = $changeLog -replace '\s+', ' '
            $log | Should -Match 'is still read in every run and is kept for the servers that the \*Versions - \.NET Framework\* section says nothing about: when `VersionBaselineStatus` is in `ExclusionRules`, when the check of the CVE is turned off \(`Disabled = @\(''AdvisoryNotFixed''\)`\), when an exception hides the row of a server, or when the baseline has nothing to judge for it'
            $log | Should -Match 'so that no server is listed twice and none is left without its version'
            $log | Should -Not -Match 'is only read when the version baseline does not give the version'
            $healthChecks | Should -Match '(?m)^\| \.NET version \|.*is kept for the servers that the \[Version baseline\]\(Version-Baseline\) says nothing about in the rows of its \*\.NET Framework\* section: when `VersionBaselineStatus` is excluded, when its `AdvisoryNotFixed` check is turned off, or when an exception hides the row of a server'
        }

        It 'is read without any condition by the entry script, which is what the wiki says' {
            $entrySource | Should -Match '(?s)Write-Output ''Getting \.Net Framework Version for Each SharePoint Server''\s*\r?\n\s*\$tbSYSDOTNETVersion \+= Get-SYSDOTNETVersion'
            $entrySource | Should -Not -Match 'ExclusionRules\.Contains\(''VersionBaselineStatus''\) -or @\(\$versionBaselineSetting\.Disabled\)'
        }

        It 'shows no server of the old table when the baseline says every server (the usual case)' {
            (Get-OldTableServers) | Should -Be @()
        }

        It 'shows every server of the old table when the check is excluded, since the baseline says no server' {
            (Get-OldTableServers -NoRows) | Should -Be @('APP1', 'WFE1')
        }

        It 'shows every server of the old table when the check of the CVE is turned off, whatever the case of its name, and the rows of the baseline say no .NET version' -ForEach @(
            @{ Name = 'AdvisoryNotFixed' }
            @{ Name = 'advisorynotfixed' }
        ) {
            $config = @{ VersionBaseline = @{ Disabled = @($Name) } }
            @(Get-JudgedRows -Facts @((New-ServerFact -Server 'APP1')) -Config $config | Where-Object { $_.Product -eq '.NET Framework' }).Count | Should -Be 0
            (Get-OldTableServers -Config $config) | Should -Be @('APP1', 'WFE1')
        }

        It 'shows only the server that an exception hides, and not the other, which the baseline says' {
            $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Server = 'APP1' }) } }
            (Get-OldTableServers -Config $config) | Should -Be @('APP1')
        }

        It 'shows every server of the old table when an exception hides the CVE on all of them: the version of no server is lost' {
            $config = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748' }) } }
            (Get-OldTableServers -Config $config) | Should -Be @('APP1', 'WFE1')
        }

        It 'does not show the old table for the other checks that are turned off, since the rows of the .NET Framework section are still there' {
            foreach ($other in 'LifecycleEnded', 'LifecycleEnding', 'BuildOutOfSupport', 'BuildSupportEnding', 'BelowMinimum', 'NotInBaseline', 'BaselineStale') {
                $config = @{ VersionBaseline = @{ Disabled = @($other) } }
                (Get-OldTableServers -Config $config) | Should -Be @() -Because $other
            }
        }

        It 'gives a Disabled that the wiki and the change log write, and that the code understands without a message and takes for the check of the CVE' {
            foreach ($text in $wiki, $changeLog) {
                $written = [regex]::Match($text, '`(?<setting>Disabled = @\(''AdvisoryNotFixed''\))`').Groups['setting'].Value
                $written | Should -Not -BeNullOrEmpty
                $config = & ([scriptblock]::Create('@{ VersionBaseline = @{ ' + $written + ' } }'))
                $resolved = Get-SPSWeatherVersionBaselineSetting -Config $config
                @($resolved.Messages).Count | Should -Be 0
                @($resolved.Disabled) | Should -Be @('AdvisoryNotFixed')
                (Get-OldTableServers -Config $config) | Should -Be @('APP1', 'WFE1')
            }
        }
    }

    Context 'the rules that the review of the pull request settled, in the wiki and in the change log' {
        It 'says that an exception with a key that is not known is ignored as a whole, and the code does so, with a message that says it' {
            $flat | Should -Match 'An exception that holds a \*\*key that is not known\*\* \(`Sevrer` for `Server`, for instance\) is \*\*ignored as a whole\*\*'
            $flat | Should -Match 'would apply to \*\*every\*\* server, and hide the CVE everywhere'
            ($changeLog -replace '\s+', ' ') | Should -Match 'an exception that holds a key that is not known, a misspelled `Server` for instance, is ignored as a whole, since it would apply to every server'
            $resolved = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Sevrer = 'APP1' }) } }
            @($resolved.Exceptions).Count | Should -Be 0
            ($resolved.Messages -join ' ') | Should -Match 'Sevrer is not a known setting.*the exception is ignored'
        }

        It 'says that a Windows build key has no leading zero, and the loader refuses it' {
            $flat | Should -Match 'The Windows build, a whole number \*\*without a leading zero\*\* \(`20348`\)'
            $flat | Should -Match 'the key `020348`, which no server has'
            ($changeLog -replace '\s+', ' ') | Should -Match 'or the key `020348`, is refused instead of switching a CVE off'
        }

        It 'says that a baseline dated in the future is a BaselineStale warning, and the judge gives it' {
            $flat | Should -Match 'or its date is \*\*in the future\*\* \(\*which is in the future\*\)'
            ($changeLog -replace '\s+', ' ') | Should -Match 'with no valid date or dated in the future \(`BaselineStale`, 60 by default\)'
        }

        It 'says that the name of the file is the target of the NotChecked row of a file that cannot be read' {
            $flat | Should -Match 'The \*\*name of the file is the target of the row\*\*: two files that cannot be read are two rows with two identities'
        }

        It 'says that the readiness script reads ExclusionRules as a run does' {
            $flat | Should -Match 'is read as a run reads it \(`ExclusionRules\.Contains\(''VersionBaselineStatus''\)`\)'
            ($changeLog -replace '\s+', ' ') | Should -Match 'skips the file when the check is excluded, reading `ExclusionRules` as a run does'
        }
    }

    Context 'the .NET version in the rows of the .NET Framework section' {
        It 'reads the version text of the registry key that the wiki names, apart from the Release key' {
            $reader = Get-Content -Path (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8
            $reader | Should -Match 'DotNetRelease = 0; DotNetVersion = '''''
            $reader | Should -Match '\$net\.Version'
            $reader | Should -Match ([regex]::Escape('HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full'))
            $flat | Should -Match ([regex]::Escape('The .NET Framework `Release` key and its version text (`Version`, for instance `4.8.04161`)'))
            $flat | Should -Match ([regex]::Escape('`HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full` (`Release` and `Version`)'))
        }

        It 'says the installed version in the row that has the fix and in the row that has not, and puts both in the .NET Framework section, as the wiki and the change log say' {
            $fixed = @(Get-JudgedRow -Fact (New-DotNetFact) | Where-Object { $_.Check -eq 'Verified' -and $_.Product -eq '.NET Framework' })
            $fixed.Count | Should -Be 1
            $fixed[0].Detail | Should -BeLike '.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748 (baseline of *)'
            $sentence = '.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748'
            $flat | Should -Match ([regex]::Escape($sentence))
            ($changeLog -replace '\s+', ' ') | Should -Match ([regex]::Escape($sentence))

            $old = Get-JudgedRow -Fact (New-DotNetFact -DotNetFiles @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4806.0' }))
            $alert = @($old | Where-Object { $_.Check -eq 'AdvisoryNotFixed' })
            $alert.Count | Should -Be 1
            $alert[0].Product | Should -Be '.NET Framework'
            $alert[0].Detail | Should -Match ([regex]::Escape('On .NET Framework 4.8 (4.8.04161), System.Web.dll is 4.8.4806.0, under the build that fixes it, 4.8.4813.0.'))
            $flat | Should -Match 'and the row of a build that does not have the fix gives it too'

            $sections = Get-SPSVersionBaselineSection -Row (@($fixed) + @($alert))
            @($sections['VersionDotNetFrameworkStatus']).Count | Should -Be 2
            foreach ($key in $sections.Keys | Where-Object { $_ -ne 'VersionDotNetFrameworkStatus' }) { @($sections[$key] | Where-Object { $_.Detail -match '4\.8\.04161' }).Count | Should -Be 0 }
        }

        It 'leaves the version out when the text of the key is not read, and says nothing of it where the CVE is not judged, an exception hides the row or the file is not read, as the wiki says' {
            @(Get-JudgedRow -Fact (New-DotNetFact -DotNetVersion '') | Where-Object { $_.Product -eq '.NET Framework' -and $_.Check -eq 'Verified' })[0].Detail | Should -BeLike '.NET Framework 4.8: System.Web.dll 4.8.4813.0 has the fix*'

            $hidden = @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748' }) } }
            @(Get-JudgedRow -Fact (New-DotNetFact) -Config $hidden | Where-Object { $_.Detail -match '4\.8\.04161' }).Count | Should -Be 0

            $tooOld = New-DotNetFact -DotNetVersion '4.7.03190' -DotNetRelease 461814 -DotNetFiles @()
            @(Get-JudgedRow -Fact $tooOld | Where-Object { $_.Detail -match '4\.7\.03190' }).Count | Should -Be 0

            $unread = Get-JudgedRow -Fact (New-DotNetFact -DotNetFiles @())
            @($unread | Where-Object { $_.Check -eq 'NotChecked' -and $_.Product -eq '.NET Framework' }).Count | Should -Be 1
            @($unread | Where-Object { $_.Detail -match '4\.8\.04161' }).Count | Should -Be 0
            $flat | Should -Match 'a server for which an exception hides that row, or that the CVE does not judge \(a \.NET Framework older than 4\.8, a file that cannot be read\), has no version in this section'
        }
    }

    Context 'the identity of the rows, the email and the cockpit' {
        It 'names the item of a product section by its server, its check and its target, as the wiki and the change log say, and the item of the last section with its product' {
            $name = [regex]::Match($wiki, 'the item is named `(?<name>[^`]+)`').Groups['name'].Value
            $name | Should -Be 'APP1 / AdvisoryNotFixed / CVE-2026-142748'
            ($changeLog -replace '\s+', ' ') | Should -Match ([regex]::Escape('`' + $name + '`'))
            foreach ($product in $products | Where-Object { $_.Key -notin 'Versions', 'Applications' }) {
                $row = New-VersionRow -Product $product.Name -Check 'AdvisoryNotFixed' -Server 'APP1' -Target 'CVE-2026-142748' -IsInfo $false -Detail 'd' -Recommendation 'r'
                $identity = InModuleScope SPSWeather.Common -Parameters @{ R = $row; S = $product.Section } { param($R, $S) Get-SPSWeatherItemIdentity -Section $S -Row $R }
                $identity.Name | Should -Be $name -Because $product.Section
                ($identity.Id -split '\|').Count | Should -Be 4
            }
            $last = New-VersionRow -Product 'Versions' -Check 'BaselineStale' -Server '' -Target 'VersionBaseline.json' -IsInfo $false -Detail 'd' -Recommendation 'r'
            $identity = InModuleScope SPSWeather.Common -Parameters @{ R = $last; S = $products[-1].Section } { param($R, $S) Get-SPSWeatherItemIdentity -Section $S -Row $R }
            $identity.Name | Should -Be 'BaselineStale / Versions / VersionBaseline.json'
            # The section of the applications holds every application: the product is part of the identity there, and two applications never share an item
            $application = New-VersionRow -Product 'Notepad++' -Check 'BelowMinimum' -Server 'WFE1' -Target 'NPP-min' -IsInfo $true -Detail 'd' -Recommendation 'r'
            $identity = InModuleScope SPSWeather.Common -Parameters @{ R = $application; S = 'VersionApplicationStatus' } { param($R, $S) Get-SPSWeatherItemIdentity -Section $S -Row $R }
            $identity.Name | Should -Be 'WFE1 / BelowMinimum / Notepad++ / NPP-min'
            ($identity.Id -split '\|').Count | Should -Be 5
            $flat | Should -Match ([regex]::Escape('the item is named `' + $identity.Name + '`'))
            $flat | Should -Match 'In \*Versions - Baseline and checks not done\* it is the \*\*server, the check, the product and the target\*\*'
            $flat | Should -Match 'In the five sections of a product the product is the section, so the identity is the \*\*server, the check and the target\*\*'
        }

        It 'lists in the short alert email the rows of every section by area (Security for the end of support and the CVE, Versions for the other checks), with the server, the product and the check, and never a Verified row' {
            $rows = @(
                (New-VersionRow -Product 'Workflow Manager client' -Check 'BelowMinimum' -Server 'APP3' -Target 'WorkflowManagerClient-KB5002799' -IsInfo $true -Detail 'The Workflow Manager client is under the minimum' -Recommendation 'Install the update')
                (New-VersionRow -Product '.NET Framework' -Check 'AdvisoryNotFixed' -Server 'APP1' -Target 'CVE-2026-142748' -IsInfo $false -Detail 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0' -Recommendation 'Install the update')
                (New-VersionRow -Product 'Windows Server' -Check 'LifecycleEnded' -Server 'APP2' -Target 'WindowsServer2016' -IsInfo $false -Detail 'Windows Server 2016 is past the end of its support' -Recommendation 'Move the server')
                (New-VersionRow -Product 'SharePoint Server' -Check 'Verified' -Server 'APP1, APP2' -Detail 'build 16.0.20326.20278 is supported until 2027-11-09')
            )
            $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-SectionReport -Row $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
            ([regex]::Matches($html, '&#128274; Security &nbsp;&middot;&nbsp; 2 items')).Count | Should -Be 1
            ([regex]::Matches($html, '&#128230; Versions &nbsp;&middot;&nbsp; 1 item')).Count | Should -Be 1
            $html | Should -Match '<b>APP1 / \.NET Framework / AdvisoryNotFixed</b>'
            $html | Should -Match '<b>APP2 / Windows Server / LifecycleEnded</b>'
            $html | Should -Match '<b>APP3 / Workflow Manager client / BelowMinimum</b>'
            $html.IndexOf('APP1 / .NET Framework') | Should -BeLessThan $html.IndexOf('APP3 / Workflow Manager client')
            $html | Should -Not -Match 'supported until 2027-11-09'
            $html | Should -Not -Match 'Verified'
            $flat | Should -Match 'lists the rows under \*\*Versions\*\*, one area for all the sections \(the rows about the end of support and a CVE are under \*\*Security\*\*\), with the server, the product and the check, and the detail'
        }
    }

    Context 'adding a product' {
        BeforeAll {
            $script:adding = [regex]::Match($wiki, '(?ms)^## Adding a product\r?\n(?<body>.*?)(?=^## |\z)').Groups['body'].Value
            $script:addingFlat = $adding -replace '\s+', ' '
        }

        It 'has a section for the maintainer, that names the registry and the splitter, which are in the code, and the files that it names' {
            $adding | Should -Not -BeNullOrEmpty
            $addingFlat | Should -Match 'This section is for the maintainer'
            $addingFlat | Should -Match '`Get-SPSVersionBaselineProduct`'
            $addingFlat | Should -Match '`Get-SPSVersionBaselineSection`'
            @(Get-Command -Module SPSWeather.Common -Name 'Get-SPSVersionBaselineSection').Count | Should -Be 1
            @(Get-Command -Module SPSWeather.Common -Name 'Get-SPSVersionBaselineProduct' -ErrorAction SilentlyContinue).Count | Should -Be 0
            $products.Count | Should -BeGreaterThan 0
            $paths = @([regex]::Matches($adding, '`(?<path>src/[^`]+)`') | ForEach-Object { $_.Groups['path'].Value })
            $paths.Count | Should -BeGreaterThan 0
            foreach ($path in $paths) { Test-Path -Path (Join-Path -Path $repoRoot -ChildPath $path) | Should -BeTrue -Because $path }
            $addingFlat | Should -Match ([regex]::Escape('`src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineProduct.ps1`'))
            $entrySource | Should -Match 'Get-SPSVersionBaselineSection -Row \$tbVersionBaselineStatus'
            $addingFlat | Should -Match '`SPSWeather.ps1`'
        }

        It 'names the properties of an entry of the registry, and says that Versions stays the last one, as it is' {
            @($products[0].PSObject.Properties.Name) | Should -Be @('Key', 'Name', 'Section')
            foreach ($name in 'Key', 'Name', 'Section') { $addingFlat | Should -Match ('`' + $name + '`') }
            $products[-1].Key | Should -Be 'Versions'
            $addingFlat | Should -Match 'before `Applications` and `Versions`, which stay the last ones'
            $addingFlat | Should -Match 'The last entry, `Versions`, is what is about no product, and the fallback'
        }

        It 'lists the places that know a section, and each of them knows each section of the registry' {
            $sources = @{
                'Export-SPSWeatherReport'      = 'Public/Export-SPSWeatherReport.ps1'
                'ConvertTo-SPSWeatherEmailBody' = 'Public/ConvertTo-SPSWeatherEmailBody.ps1'
                'Get-SPSWeatherAreaId'         = 'Private/Get-SPSWeatherAreaId.ps1'
                'Get-SPSWeatherItemIdentity'   = 'Private/Get-SPSWeatherItemIdentity.ps1'
                'Get-SPSVersionBaselineFact'   = 'Private/Get-SPSVersionBaselineFact.ps1'
                'Get-SPSVersionBaselineRow'    = 'Private/Get-SPSVersionBaselineRow.ps1'
            }
            foreach ($name in $sources.Keys) {
                $addingFlat | Should -Match ([regex]::Escape($name)) -Because $name
                Test-Path -Path (Join-Path -Path $moduleRoot -ChildPath $sources[$name]) | Should -BeTrue -Because $name
            }
            $addingFlat | Should -Match 'Get-SPSVersionBaselineStatus'
            $addingFlat | Should -Match '`Section_<key>` in the `en-US` and `fr-FR` strings, which start with `Versions - `'
            # The dashboard, the emails and the cockpit take the area of a section from the one definition: its table has each section, and the row rule splits them by check
            $addingFlat | Should -Match 'in the \*\*Versions\*\* area, or \*\*Security\*\* for the end of support and the CVE'
            $rowArea = Get-Content -Path (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherRowArea.ps1') -Raw -Encoding UTF8
            $rowArea | Should -Match "-like 'Version\*Status'"
            foreach ($name in 'ConvertTo-SPSWeatherEmailBody', 'Get-SPSWeatherAreaId', 'Get-SPSWeatherItemIdentity') {
                $source = Get-Content -Path (Join-Path -Path $moduleRoot -ChildPath $sources[$name]) -Raw -Encoding UTF8
                foreach ($product in $products) { $source | Should -Match ([regex]::Escape($product.Section)) -Because "$name and $($product.Section)" }
            }
            foreach ($product in $products) { $entrySource | Should -Match ([regex]::Escape($product.Section)) -Because "the entry script and $($product.Section)" }
        }

        It 'takes the name of each product of the registry in the judge, which is what the Product column and an exception say' {
            $rows = Get-JudgedRow -Fact (New-DotNetFact)
            $names = @($products | ForEach-Object -Process { $_.Name })
            foreach ($row in $rows) { $names | Should -Contain $row.Product }
            $judge = Get-Content -Path (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSVersionBaselineRow.ps1') -Raw -Encoding UTF8
            $judge | Should -Match 'foreach \(\$product in @\(Get-SPSVersionBaselineProduct\)\) \{ \$names\[\$product\.Key\] = \$product\.Name \}'
            $addingFlat | Should -Match 'which takes the name of each product from the registry'
            $addingFlat | Should -Match 'a `Name` \(the text of the `Product` column, which an exception names\)'
        }

        It 'says that SQL Server is a product of the registry since 3.10.0, that an application is not code any more, and promises no other date' {
            $addingFlat | Should -Match '\*\*SQL Server\*\* is a product of the registry since \*\*3\.10\.0\*\*'
            $addingFlat | Should -Match '\*\*An application\*\* such as Notepad\+\+, SQL Server Management Studio or Visual Studio Code is \*\*not code any more\*\*'
            $addingFlat | Should -Match 'No date is promised beyond that'
            @([regex]::Matches($adding, '\b\d+\.\d+\.\d+\b') | ForEach-Object { $_.Value } | Select-Object -Unique) | Should -Be @('3.10.0')
            $adding | Should -Not -Match '\b(19|20)\d\d\b'
            $addingFlat | Should -Match ([regex]::Escape('[SQL Server](#sql-server)'))
            $wiki | Should -Match 'The Workflow Manager server is not covered yet'
            $wiki | Should -Not -Match 'SQL Server are not covered yet'
            @($products | Where-Object { $_.Key -eq 'SqlServer' }).Count | Should -Be 1
        }

        It 'spreads the rows over the sections of the registry, in its order, and keeps them all, as the section says' {
            $addingFlat | Should -Match 'spreads them over the sections\*\* of the registry, in the order of the card'
            $addingFlat | Should -Match 'the sections hold as many rows as the check gave'
            $rows = @($products | ForEach-Object -Process { New-VersionRow -Product $_.Name }) + @(New-VersionRow -Product 'Notepad++') + @(New-VersionRow -Product 'SQL Server Management Studio')
            $sections = Get-SPSVersionBaselineSection -Row $rows
            @($sections.Keys) | Should -Be @($products | ForEach-Object -Process { $_.Section })
            $total = 0
            foreach ($key in $sections.Keys) { $total += @($sections[$key]).Count }
            $total | Should -Be $rows.Count
            # The product Versions is the last section; Notepad++ and SQL Server Management Studio are applications of the baseline file, in the section of the applications
            @($sections[$products[-1].Section]).Count | Should -Be 1
            @($sections['VersionApplicationStatus']).Count | Should -Be 3
        }
    }

    Context 'what the documents say' {
        It 'keeps the titles of the sections of the version baseline in the wiki and the change log that the strings have, and no document says the title of before' {
            $before = @(('Support and ' + 'security updates'), ('Support et mises ' + [char]0x00E0 + ' jour de ' + 's' + [char]0x00E9 + 'curit' + [char]0x00E9))
            $files = @(Get-ChildItem -Path $repoRoot -Recurse -File -Force | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' -and $_.Extension -in '.md', '.ps1', '.psd1', '.json', '.js', '.yml', '.html', '.txt' })
            $files.Count | Should -BeGreaterThan 50
            foreach ($file in $files) {
                $content = [System.IO.File]::ReadAllText($file.FullName)
                foreach ($phrase in $before) { $content.Contains($phrase) | Should -BeFalse -Because "$($file.FullName) says '$phrase'" }
            }
        }

        It 'says in the table of the health checks that each product has its own section, and the .NET version row follows the baseline' {
            $row = [regex]::Match($healthChecks, '(?m)^\| Version baseline \|.*$').Value
            $row | Should -Match 'each product has its own section in the \*Versions\* card'
            $row | Should -Match '\(Version-Baseline\)'
            $dotNet = [regex]::Match($healthChecks, '(?m)^\| \.NET version \|.*$').Value
            $dotNet | Should -Not -BeNullOrEmpty
            $dotNet | Should -Match 'rows of its \*\.NET Framework\* section'
            $dotNet | Should -Match '\(Version-Baseline\)'
            $dotNet | Should -Not -Match '_\(always\)_'
        }

        It 'has the version baseline entry of the change log in the unreleased part or in the version that shipped it, under Added, with its sections, and it ends with its issue' {
            $entry = Get-ChangeLogEntry -Part (Get-ChangeLogPart -Heading 'Added') -Title 'Version baseline: '
            $entry | Should -Not -BeNullOrEmpty
            $entry | Should -Match '\(#172\)\.$'
            $entry | Should -Match 'with \*\*one section for each product\*\*'
            # The entry of 3.9.0 says the sections that 3.9.0 shipped; the SQL Server section is the entry of 3.10.0 (below)
            foreach ($product in $products | Where-Object { $_.Key -notin 'SqlServer', 'Applications' }) { $entry | Should -Match ([regex]::Escape($texts['en-US']["Section_$($product.Section)"])) }
            $entry | Should -Match ([regex]::Escape($texts['fr-FR']['Section_VersionBaselineStatus']))
            $entry | Should -Match 'and any product that has no section yet, so that no row is ever lost'
            $entry | Should -Match ([regex]::Escape('The rows of the *.NET Framework* section say the installed .NET version'))
            $entry | Should -Match ([regex]::Escape('`Get-SPSVersionBaselineProduct`'))
            $entry | Should -Match 'SQL Server \(planned for 3\.10\.0\) and, after it, applications'
            $entry | Should -Not -Match '\b180 days|WarnBeforeEndDays\W+(=\s*)?180\b'
            $entry | Should -Match '`LifecycleEnding`, 90 by default\)'
        }

        It 'has the .NET Framework entry of the change log in the unreleased part or in the version that shipped it, under Changed, that says the version, the old table and the titles, and it ends with its issue' {
            $entry = Get-ChangeLogEntry -Part (Get-ChangeLogPart -Heading 'Changed') -Title 'The installed .NET Framework version is in the Versions & support area.'
            $entry | Should -Not -BeNullOrEmpty
            $entry | Should -Match '\(#172\)\.$'
            $entry | Should -Match ([regex]::Escape('the version is now said in the rows of the *Versions - .NET Framework* section of the *Versions & support* area'))
            $entry | Should -Match ([regex]::Escape('The old table (`SYSDOTNETVersion`) is still read in every run and is kept for the servers that the *Versions - .NET Framework* section says nothing about'))
            $entry | Should -Match ([regex]::Escape('`VersionBaselineStatus` is in `ExclusionRules`'))
            $entry | Should -Match ([regex]::Escape('`Disabled = @(''AdvisoryNotFixed'')`'))
            $entry | Should -Match ([regex]::Escape('*' + $oldTable.En + '*'))
            $entry | Should -Match ([regex]::Escape($oldTable.Fr))
            $entry | Should -Match ([regex]::Escape('.NET Framework 4.8 (4.8.04161)'))
            $entry | Should -Match 'gave the installed \.NET Framework version of each server, is gone from the \*System\* area'
            $entry | Should -Not -Match 'only its place and its title change'
        }

        It 'links, in the wiki page, only to headings of the page that exist' {
            $withoutCode = [regex]::Replace($wiki, '(?s)```.*?```', '')
            $slugs = @([regex]::Matches($withoutCode, '(?m)^#{1,6} (?<heading>.+?)\s*$') | ForEach-Object { ($_.Groups['heading'].Value.ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]', '') -replace '\s', '-' })
            $links = @([regex]::Matches($wiki, '\]\(#(?<anchor>[^)]+)\)') | ForEach-Object { $_.Groups['anchor'].Value } | Select-Object -Unique)
            $links | Should -Contain 'in-the-report-the-cockpit-and-the-journal'
            $links | Should -Contain 'what-it-does-not-check-yet'
            foreach ($link in $links) { $slugs | Should -Contain $link -Because "the link #$link" }
        }
    }
}
