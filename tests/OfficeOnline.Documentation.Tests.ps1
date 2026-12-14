# Tests that keep the documentation of the Office Online Server check (wiki page, example configuration, change log) in step with the code (#155).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the Office Online Server check' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Office-Online.md') -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
        $script:checks = @((Get-SPSWeatherOfficeOnlineSetting -Config @{}).Checks)
    }

    It 'describes every check of the code in its table, and only those, with NotChecked and Verified next to them' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| (Failure|\*\*Failure\*\*|Warning|Information) \|') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $inWiki | Should -Be @(@($checks) + 'NotChecked' + 'Verified' | Sort-Object)
    }

    It 'gives NotChecked and Verified the severity that the code gives them, and says that a healthy farm is shown' {
        $wiki | Should -Match '(?m)^\| `NotChecked` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `Verified` \| Information \|'
        $wiki | Should -Match 'cannot be turned off'
        $wiki | Should -Match 'no WOPI binding'
    }

    It 'says when a proof key that could not be compared, or a discovery that no server reached, is a NotChecked row' {
        $wiki | Should -Match 'proof key could not be compared'
        $wiki | Should -Match 'no server reached the discovery'
        $wiki | Should -Match 'and in a `NotChecked` row when nothing else was'
    }

    It 'lists the checks that can be turned off, as the code knows them' {
        $disabled = [regex]::Match($wiki, '(?m)^\| `Disabled` \| (?<cell>.*) \|$').Groups['cell'].Value
        foreach ($check in $checks) { $disabled | Should -Match ('`' + $check + '`') }
        (Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = $checks } }).Disabled.Count | Should -Be $checks.Count
    }

    It 'names the settings of the block and of an exception that the code reads' {
        foreach ($name in 'Disabled', 'Exceptions', 'AllServers', 'Check', 'Server', 'Target', 'Reason') { $wiki | Should -Match ('`' + $name + '`|\*\*`' + $name + '`\*\*') }
    }

    It 'tells the rule of the servers that test by the service instance, not by the role, and what it never does' {
        $wiki | Should -Match 'Microsoft SharePoint Foundation Web\s+Application'
        $wiki | Should -Match 'name of the role'
        $wiki | Should -Match 'no key leaves a server'
        $wiki | Should -Match '\*\*never\*\* runs it'
    }

    It 'has the example configuration understood without a message, with nothing turned off and no exception, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('OfficeOnline') | Should -BeTrue
        $resolved = Get-SPSWeatherOfficeOnlineSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $resolved.AllServers | Should -BeFalse
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'gives in the example configuration an exception that is understood' {
        $line = [regex]::Match($example, '(?m)^\s*#\s+(@\{ Check = ''ClassicAuthentication''.*\})\s*$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $table = & ([scriptblock]::Create($line))
        $resolved = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @($table) } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 1
    }

    It 'gives in the wiki exceptions that are understood' {
        $block = [regex]::Match($wiki, '(?s)Exceptions = @\((?<body>.*?)\r?\n\)').Groups['body'].Value
        $block | Should -Not -BeNullOrEmpty
        $lines = @($block -split '\r?\n' | Where-Object { $_.Trim() -match '^@\{' })
        $lines.Count | Should -Be 2
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 2
    }

    It 'documents OfficeOnlineStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'IISDriftStatus, OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`OfficeOnlineStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '`OfficeOnlineStatus`'
        $wiki | Should -Match '`OfficeOnlineStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(Office-Online\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '\(Office-Online\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`OfficeOnline`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw) | Should -Match '\(Office-Online\)'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        # One entry of the list: from its title to the next entry
        $changelog | Should -Match '(?s)- \*\*Office Online Server:(?:(?!\n- \*\*).)*?`OfficeOnline`(?:(?!\n- \*\*).)*?\(#155\)'
    }

    It 'says that an exception with a key that is not known is ignored as a whole, as the code does (#174)' {
        $flat = $wiki -replace '\s+', ' '
        $flat | Should -Match 'An exception that holds a \*\*key that is not known\*\* \(`Sevrer` for `Server`, `Targt` for `Target`, for instance\) is \*\*ignored as a whole\*\*, and the message says so'
        $flat | Should -Match 'would apply to \*\*every\*\* one of them, and hide the difference everywhere'
        foreach ($exception in @(@{ Check = 'ZoneMismatch'; Target = 'wac.contoso.com'; Sevrer = 'WFE1' }, @{ Check = 'ZoneMismatch'; Targt = 'wac.contoso.com' })) {
            $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @($exception) } }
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
        $entry | Should -Match '`OfficeOnline`'
        $entry | Should -Match '\(#174\)\.$'
    }
}
