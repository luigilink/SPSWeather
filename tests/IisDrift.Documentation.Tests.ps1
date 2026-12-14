# Tests that keep the documentation of the IIS drift check (wiki page, example configuration, change log) in step with the code (#138).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the IIS drift check' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/IIS-Drift.md') -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
        $script:checks = @((Get-SPSWeatherIisDriftSetting -Config @{}).Checks)
    }

    It 'describes every check of the code in its table, and only those' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| (Failure|\*\*Failure\*\*|Warning)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $inWiki | Should -Be @($checks | Sort-Object)
    }

    It 'lists the checks that can be turned off, as the code knows them' {
        $disabled = [regex]::Match($wiki, '(?m)^\| `Disabled` \| (?<cell>.*) \|$').Groups['cell'].Value
        foreach ($check in $checks) { $disabled | Should -Match ('`' + $check + '`') }
        (Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = $checks } }).Disabled.Count | Should -Be $checks.Count
    }

    It 'names the settings of the block and of an exception that the code reads' {
        foreach ($name in 'Disabled', 'Exceptions', 'Check', 'Site', 'Server', 'Binding', 'Reason') { $wiki | Should -Match ('`' + $name + '`|\*\*`' + $name + '`\*\*') }
    }

    It 'tells the MinRole rule by the service instances, not by the role' {
        $wiki | Should -Match 'Microsoft SharePoint Foundation Web\s+Application'
        $wiki | Should -Match 'Central Administration'
        $wiki | Should -Match 'name of the role'
    }

    It 'has the example configuration understood without a message, with nothing turned off and no exception, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('IisDrift') | Should -BeTrue
        $resolved = Get-SPSWeatherIisDriftSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'gives in the example configuration an exception that is understood' {
        $line = [regex]::Match($example, '(?m)^\s*#\s+(@\{ Check = ''UnknownBinding''.*\})\s*$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $table = & ([scriptblock]::Create($line))
        $resolved = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @($table) } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 1
    }

    It 'gives in the wiki exceptions that are understood' {
        $block = [regex]::Match($wiki, '(?s)Exceptions = @\((?<body>.*?)\r?\n\)').Groups['body'].Value
        $block | Should -Not -BeNullOrEmpty
        $lines = @($block -split '\r?\n' | Where-Object { $_.Trim() -match '^@\{' })
        $lines.Count | Should -Be 2
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 2
    }

    It 'documents IISDriftStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'LimitStatus, IISDriftStatus, OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`IISDriftStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '`IISDriftStatus`'
        $wiki | Should -Match '`IISDriftStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(IIS-Drift\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '\(IIS-Drift\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`IisDrift`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw) | Should -Match '\(IIS-Drift\)'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        # One entry of the list: from its title to the next entry
        $changelog | Should -Match '(?s)- \*\*IIS drift:(?:(?!\n- \*\*).)*?`IisDrift`(?:(?!\n- \*\*).)*?\(#138\)'
    }

    It 'says that an exception with a key that is not known is ignored as a whole, as the code does (#174)' {
        $flat = $wiki -replace '\s+', ' '
        $flat | Should -Match 'An exception that holds a \*\*key that is not known\*\* \(`Sevrer` for `Server`, `Sitee` for `Site`, for instance\) is \*\*ignored as a whole\*\*, and the message says so'
        $flat | Should -Match 'would apply to \*\*every\*\* one of them, and hide the difference everywhere'
        foreach ($exception in @(@{ Check = 'UnexpectedSite'; Site = 'Intranet'; Sevrer = 'WFE1' }, @{ Check = 'MissingSite'; Sitee = 'SharePoint' })) {
            $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @($exception) } }
            @($setting.Exceptions).Count | Should -Be 0
            $setting.Messages[0] | Should -Match 'the exception is ignored'
        }
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        # The entry of #174 alone, from its title to the next entry: another fix added to the same part must not change this test. It is in the unreleased part, then in the version that shipped it
        $unreleased = (@([regex]::Matches($changelog, '(?s)## \[(?:Unreleased|3\.9\.0)\][^\r\n]*(?<body>.*?)(?=\r?\n## \[\d|\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $fixedPart = (@([regex]::Matches($unreleased, '(?s)### Fixed(?<body>.*?)(?=\r?\n### |\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $found = [regex]::Match($fixedPart, '(?s)(?<entry>- \*\*An exception with a misspelled key hid more than it was written for\..*?)(?=\r?\n- \*\*|\r?\n#|\z)')
        $entry = ($found.Groups['entry'].Value -replace '\s+', ' ').Trim()
        $entry | Should -Not -BeNullOrEmpty
        $entry | Should -Match 'In the `IisDrift`, `OfficeOnline` and `KerberosSpn` blocks'
        $entry | Should -Match '`IisDrift`'
        $entry | Should -Match '\(#174\)\.$'
    }
}
