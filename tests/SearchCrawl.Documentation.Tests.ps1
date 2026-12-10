# Tests that keep the documentation of the Search crawl settings check (wiki page, example configuration, change log) in step with the code (#161).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the Search crawl settings check' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Search-Crawl.md') -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
        $script:checks = @((Get-SPSWeatherSearchCrawlSetting -Config @{}).Checks)
    }

    It 'describes every check of the code in its table, and only those' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| (Warning|\*\*Failure\*\*|Failure|Information)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $inWiki | Should -Be @($checks | Sort-Object)
    }

    It 'lists the checks that can be turned off, as the code knows them' {
        $disabled = [regex]::Match($wiki, '(?m)^\| `Disabled` \| (?<cell>.*) \|$').Groups['cell'].Value
        foreach ($check in $checks) { $disabled | Should -Match ('`' + $check + '`') }
        (Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = $checks } }).Disabled.Count | Should -Be $checks.Count
    }

    It 'names the settings of the block and of an exception that the code reads' {
        foreach ($name in 'Disabled', 'Exceptions', 'StaleAfterDays', 'MaxContentSourcesPerType', 'Check', 'Source', 'Reason') { $wiki | Should -Match ('`' + $name + '`|\*\*`' + $name + '`\*\*') }
    }

    It 'gives the defaults and the ranges that the code uses' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{}
        $wiki | Should -Match "StaleAfterDays\s+= $($setting.StaleAfterDays)\s+# age, in days.*\(1 to 365\)"
        $wiki | Should -Match "MaxContentSourcesPerType\s+= $($setting.MaxContentSourcesPerType)\s+# .*\(1 to 100\)"
        (Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ StaleAfterDays = 365; MaxContentSourcesPerType = 100 } }).Messages.Count | Should -Be 0
        (Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ StaleAfterDays = 366 } }).Messages.Count | Should -Be 1
        (Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ MaxContentSourcesPerType = 101 } }).Messages.Count | Should -Be 1
    }

    It 'says what it never does, which properties were read on a farm, and that a continuous crawl that stopped is not detected' {
        $wiki | Should -Match 'never changes a content source'
        $wiki | Should -Match 'SPSWeather never starts a crawl'
        $wiki | Should -Match '`ContinuousCrawlStatus` property, but its values have not been read'
        $wiki | Should -Not -Match '\*\*No\*\*: not read yet'
        $wiki | Should -Match 'continuous crawl that has stopped is therefore \*\*not\*\* detected'
        $wiki | Should -Match '`NotChecked`'
    }

    It 'has the example configuration understood without a message, with nothing turned off, no exception and the defaults, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('SearchCrawl') | Should -BeTrue
        $resolved = Get-SPSWeatherSearchCrawlSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $resolved.StaleAfterDays | Should -Be 7
        $resolved.MaxContentSourcesPerType | Should -Be 1
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'gives in the example configuration an exception that is understood' {
        $line = [regex]::Match($example, '(?m)^\s*#\s+(@\{ Check = ''StaleCrawl''.*\})\s*$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $table = & ([scriptblock]::Create($line))
        $resolved = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = @($table) } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 1
    }

    It 'gives in the wiki exceptions that are understood' {
        $block = [regex]::Match($wiki, '(?s)Exceptions = @\((?<body>.*?)\r?\n\)').Groups['body'].Value
        $block | Should -Not -BeNullOrEmpty
        $lines = @($block -split '\r?\n' | Where-Object { $_.Trim() -match '^@\{' })
        $lines.Count | Should -Be 2
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 2
    }

    It 'documents SearchCrawlStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`SearchCrawlStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '`SearchCrawlStatus`'
        $wiki | Should -Match '`SearchCrawlStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(Search-Crawl\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '\(Search-Crawl\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`SearchCrawl`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw) | Should -Match '\(Search-Crawl\)'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        # One entry of the list: from its title to the next entry
        $changelog | Should -Match '(?s)- \*\*Search crawl settings:(?:(?!\n- \*\*).)*?`SearchCrawl`(?:(?!\n- \*\*).)*?\(#161\)'
    }
}
