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
        $script:wiki = Get-Content -Path $wikiPath -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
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
        $changeLog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        ($changeLog -replace '\s+', ' ') | Should -Match '`LifecycleEnding`, 90 by default\)'
        $old = 'SystemWeb' + 'Version'
        foreach ($text in $wiki, $changeLog, $example) { $text | Should -Not -Match $old }
        foreach ($path in 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1', 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineRow.ps1', 'src/Modules/SPSWeather.Common/Public/Get-SPSVersionBaselineStatus.ps1') {
            (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath $path) -Raw) | Should -Not -Match $old
        }
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw) | Should -Match 'DotNetFiles'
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
        $wiki | Should -Match 'Workflow Manager server and SQL Server are not covered yet'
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
        $lines.Count | Should -Be 3
        ($lines -join "`n") | Should -Match 'Extended Security Update subscription'
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 3
    }

    It 'documents VersionBaselineStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'OfficeOnlineStatus, KerberosSpnStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`VersionBaselineStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '`VersionBaselineStatus`'
        $wiki | Should -Match '`VersionBaselineStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(Version-Baseline\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '(?m)^\| Version baseline \|.*\(Version-Baseline\).*`VersionBaselineStatus` \|$'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`VersionBaseline`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '\(Version-Baseline\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw) | Should -Match '\(Version-Baseline\)'
    }

    It 'tells in the page of the cockpit data which settings the journal keeps for the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $cockpit = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw
        foreach ($key in 'VersionBaseline.Exceptions', 'VersionBaseline.WarnBeforeEndDays', 'VersionBaseline.StaleAfterDays', 'VersionBaseline.<Check>') { $cockpit | Should -Match ([regex]::Escape($key)) }
        foreach ($key in 'VersionBaseline.Exceptions', 'VersionBaseline.WarnBeforeEndDays', 'VersionBaseline.StaleAfterDays', 'VersionBaseline.<Check>') { $wiki | Should -Match ([regex]::Escape($key)) }
    }

    It 'tells in the page what the readiness script reports about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $readiness = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Raw
        $readiness | Should -Match ([regex]::Escape("Key 'VersionBaseline'"))
        $readiness | Should -Match 'Version baseline file'
        $wiki | Should -Match ([regex]::Escape('`Key ''VersionBaseline''`'))
        $wiki | Should -Match ([regex]::Escape('`Version baseline file`'))
    }

    It 'tells what the readiness script does with the baseline file when the check is excluded, when its date is in the future and when it is old, in the words of the script' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $readiness = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Raw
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
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`VersionBaseline`(?:(?!\n- \*\*).)*?\(#172\)'
        foreach ($check in $checks) { $changelog | Should -Match ('(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`' + $check + '`') }
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`NotChecked`'
        $changelog | Should -Match '(?s)- \*\*Version baseline:(?:(?!\n- \*\*).)*?`VersionBaselineStatus`'
    }

    It 'says in the change log the rules of File, the cases of NotInBaseline and what the readiness script and the transcript do' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw) -replace '\s+', ' '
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
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw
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
        $script:customExamples = @([regex]::Matches($wiki, '(?s)```json\r?\n(?<json>\{\s*"SchemaVersion".*?)\r?\n```') | ForEach-Object { $_.Groups['json'].Value })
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
        $customExamples.Count | Should -Be 2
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
        $statements.Count | Should -Be 4
        $baseline = $loaded.Baseline
        $fact = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 528449; DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }); SharePointBuild = '16.0.20326.20278'; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent' }
        $newer = $fact | Select-Object -Property *
        $newer.Server = 'APP2'
        $newer.SharePointBuild = '16.0.20500.20000'
        # The last Public Update of the file moves with each release: the page speaks of the December 2026 one, so the file is cut there
        $upToDecember = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = @($baseline.SharePointBuilds | Where-Object { [System.Version]$_.Version -le [System.Version]'16.0.20326.20440' }); Minimums = $baseline.Minimums }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{}
        $details = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $baseline; C = $upToDecember; F = $fact; N = $newer } {
            param($S, $B, $C, $F, $N)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail }) +
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $C -Fact @($N) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail })
        }
        foreach ($statement in $statements) { ($details | Where-Object { $_ -like ($statement + ' (baseline of *') }) | Should -Not -BeNullOrEmpty }
    }
}

Describe 'Documentation of the rules of the version baseline' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw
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
            param([int]$OsBuild = 20348, $OsUbr = 5870, [int]$DotNetRelease = 528449, $DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }), [string]$SharePointBuild = '16.0.20326.20278', [string]$Server = 'APP1', [string]$WorkflowManagerClient = '', [string]$WorkflowManagerClientState = 'Absent')
            [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = $OsBuild; OsUbr = $OsUbr; DotNetRelease = $DotNetRelease; DotNetFiles = $DotNetFiles; SharePointBuild = $SharePointBuild; WorkflowManagerClient = $WorkflowManagerClient; WorkflowManagerClientState = $WorkflowManagerClientState }
        }
        function Get-Rows {
            param($Baseline, $Fact, $Setting = $script:setting, [datetime]$Now = [datetime]'2026-12-10')
            InModuleScope SPSWeather.Common -Parameters @{ S = $Setting; B = $Baseline; F = $Fact; N = $Now } {
                param($S, $B, $F, $N)
                @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now $N)
            }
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
            $fact = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw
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
        It 'lists in the wiki the four causes, with the product and the target that the judge gives' {
            $section = [regex]::Match($wiki, '(?s)### Why a row says NotInBaseline\r?\n(?<body>.*?)\r?\n## ').Groups['body'].Value
            $section | Should -Not -BeNullOrEmpty
            $rows = @([regex]::Matches($section, '(?m)^\| (?<cause>[^|]+) \| `(?<product>[^`]+)` \| `(?<target>[^`]+)` \|') | Where-Object { $_.Groups['cause'].Value -notmatch '^Cause' })
            $rows.Count | Should -Be 4
            $flat | Should -Match 'It has four causes'
            $judged = @{}
            $judged['build 30000'] = Get-Rows -Baseline $baseline -Fact (New-Fact -OsBuild 30000)
            $judged['.NET Framework older than 4.8'] = Get-Rows -Baseline $baseline -Fact (New-Fact -DotNetRelease 461814 -DotNetFiles @())
            $judged['SharePointBuilds'] = Get-Rows -Baseline ($baseline | Select-Object -Property * -ExcludeProperty SharePointBuilds | Select-Object -Property *, @{ Name = 'SharePointBuilds'; Expression = { @() } }) -Fact (New-Fact)
            $lastEnd = ([datetime]($baseline.SharePointBuilds | Select-Object -Last 1).SupportEnd).Date
            $judged['16.0.20500.20000'] = Get-Rows -Baseline $baseline -Fact (New-Fact -SharePointBuild '16.0.20500.20000') -Now $lastEnd.AddDays(1)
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

        It 'is turned off by Disabled for the four causes, and hidden by an exception that names its target, as the wiki says' {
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
            $flat | Should -Match '`NotInBaseline` in `Disabled` turns the four causes off'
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
            $entry = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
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
            $flat | Should -Match 'the same `Id` \*\*or the same `WindowsBuild`\*\*'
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
            $reader = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw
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
            $entry = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
            $sentence = 'The list of the servers of the farm could not be read: the versions of the servers were not checked'
            $entry | Should -Match ([regex]::Escape($sentence))
            $flat | Should -Match ([regex]::Escape($sentence))
            $flat | Should -Match 'one `NotChecked` row\*\* \(product `Versions`, no server'
        }
    }
}
