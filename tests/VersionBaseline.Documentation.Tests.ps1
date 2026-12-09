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

    It 'gives for the three statements of a Verified row in the wiki the text that the judge writes' {
        $statements = @([regex]::Matches($wiki, '(?m)^- `(?<text>[^`]+) \(baseline of \d{4}-\d{2}-\d{2}\)`$') | ForEach-Object { $_.Groups['text'].Value })
        $statements.Count | Should -Be 3
        $baseline = $loaded.Baseline
        $fact = [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = 20348; OsUbr = 5870; DotNetRelease = 528449; DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }); SharePointBuild = '16.0.20326.20278'; WorkflowManagerClient = '' }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{}
        $details = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $baseline; F = $fact } {
            param($S, $B, $F)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10') | ForEach-Object { $_.Detail })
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
            param([int]$OsBuild = 20348, [int]$DotNetRelease = 528449, $DotNetFiles = @([PSCustomObject]@{ Name = 'System.Web.dll'; Version = '4.8.4813.0' }), [string]$SharePointBuild = '16.0.20326.20278')
            [PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022 Datacenter'; OsBuild = $OsBuild; OsUbr = 5870; DotNetRelease = $DotNetRelease; DotNetFiles = $DotNetFiles; SharePointBuild = $SharePointBuild; WorkflowManagerClient = '' }
        }
        function Get-Rows {
            param($Baseline, $Fact, $Setting = $script:setting)
            InModuleScope SPSWeather.Common -Parameters @{ S = $Setting; B = $Baseline; F = $Fact } {
                param($S, $B, $F)
                @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact @($F) -Now ([datetime]'2026-12-10'))
            }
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
        It 'lists in the wiki the three causes, with the product and the target that the judge gives' {
            $section = [regex]::Match($wiki, '(?s)### Why a row says NotInBaseline\r?\n(?<body>.*?)\r?\n## ').Groups['body'].Value
            $section | Should -Not -BeNullOrEmpty
            $rows = @([regex]::Matches($section, '(?m)^\| (?<cause>[^|]+) \| `(?<product>[^`]+)` \| `(?<target>[^`]+)` \|') | Where-Object { $_.Groups['cause'].Value -notmatch '^Cause' })
            $rows.Count | Should -Be 3
            $judged = @{}
            $judged['build 30000'] = Get-Rows -Baseline $baseline -Fact (New-Fact -OsBuild 30000)
            $judged['.NET Framework older than 4.8'] = Get-Rows -Baseline $baseline -Fact (New-Fact -DotNetRelease 461814 -DotNetFiles @())
            $judged['SharePointBuilds'] = Get-Rows -Baseline ($baseline | Select-Object -Property * -ExcludeProperty SharePointBuilds | Select-Object -Property *, @{ Name = 'SharePointBuilds'; Expression = { @() } }) -Fact (New-Fact)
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

        It 'is turned off by Disabled for the three causes, and hidden by an exception that names its target, as the wiki says' {
            $facts = @((New-Fact -OsBuild 30000 -DotNetRelease 461814 -DotNetFiles @()))
            $empty = [PSCustomObject]@{ UpdatedOn = $baseline.UpdatedOn; Lifecycle = $baseline.Lifecycle; Advisories = $baseline.Advisories; SharePointBuilds = @(); Minimums = $baseline.Minimums }
            @(Get-Rows -Baseline $empty -Fact $facts[0] | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 3
            $off = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('NotInBaseline') } }
            @(Get-Rows -Baseline $empty -Fact $facts[0] -Setting $off | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $hidden = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'NotInBaseline'; Target = '.NET Framework older than 4.8' }, @{ Check = 'NotInBaseline'; Product = 'SharePoint Server' }, @{ Check = 'NotInBaseline'; Server = 'APP1'; Target = 'build 30000' }) } }
            @($hidden.Messages).Count | Should -Be 0
            @(Get-Rows -Baseline $empty -Fact $facts[0] -Setting $hidden | Where-Object { $_.Check -eq 'NotInBaseline' }).Count | Should -Be 0
            $flat | Should -Match '`NotInBaseline` in `Disabled` turns the three causes off'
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
}
