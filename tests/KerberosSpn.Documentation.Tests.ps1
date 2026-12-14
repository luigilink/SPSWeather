# Tests that keep the documentation of the Kerberos SPN check (wiki page, example configuration, change log) in step with the code (#156).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the Kerberos SPN check' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Kerberos-Spn.md') -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
        $script:checks = @((Get-SPSWeatherKerberosSpnSetting -Config @{}).Checks)
    }

    It 'describes every check of the code in its table, and only those, with NotChecked next to them' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| (Failure|Warning|Information) \|') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $inWiki | Should -Be @(@($checks) + 'NotChecked' | Sort-Object)
    }

    It 'gives each check the severity that the code gives it' {
        $wiki | Should -Match '(?m)^\| `SpnMissing` \| Warning \|'
        $wiki | Should -Match '(?m)^\| `SpnOnOtherAccount` \| Failure \|'
        $wiki | Should -Match '(?m)^\| `SpnDuplicate` \| Failure \|'
        $wiki | Should -Match '(?m)^\| `SpnDuplicateUnused` \| Information \|'
        $wiki | Should -Match '(?m)^\| `NotChecked` \| Warning \|'
    }

    It 'lists the checks that can be turned off, as the code knows them, and says that NotChecked cannot' {
        $disabled = [regex]::Match($wiki, '(?m)^\| `Disabled` \| (?<cell>.*) \|$').Groups['cell'].Value
        foreach ($check in $checks) { $disabled | Should -Match ('`' + $check + '`') }
        $disabled | Should -Not -Match '`NotChecked`.*without regard'
        (Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = $checks } }).Disabled.Count | Should -Be $checks.Count
        (Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = @('NotChecked') } }).Disabled.Count | Should -Be 0
        $wiki | Should -Match 'NotChecked` cannot be turned off|cannot be turned off'
    }

    It 'names the settings of the block and of an exception that the code reads' {
        foreach ($name in 'Disabled', 'Exceptions', 'MaxQueries', 'Check', 'Spn', 'WebApplication', 'Reason') { $wiki | Should -Match ('`' + $name + '`|\*\*`' + $name + '`\*\*') }
    }

    It 'tells the rules that decide what is judged, and what it never does' {
        $wiki | Should -Match 'DisableKerberos'
        $wiki | Should -Match 'UseWindowsClaimsAuthenticationProvider'
        $wiki | Should -Match 'global catalog'
        $wiki | Should -Match 'SID'
        $wiki | Should -Match 'application pool'
        $wiki | Should -Match '\*\*never\*\* registers or removes'
        $wiki | Should -Match 'setspn -S'
        $wiki | Should -Match 'setspn -D'
        $wiki | Should -Match 'setspn -X'
    }

    It 'has the example configuration understood without a message, with nothing turned off, no exception and 200 queries, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('KerberosSpn') | Should -BeTrue
        $resolved = Get-SPSWeatherKerberosSpnSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        $resolved.MaxQueries | Should -Be 200
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'gives in the example configuration an exception that is understood' {
        $line = [regex]::Match($example, '(?m)^\s*#\s+(@\{ Check = ''SpnMissing''.*\})\s*$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $table = & ([scriptblock]::Create($line))
        $resolved = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @($table) } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 1
    }

    It 'gives in the wiki exceptions that are understood' {
        $block = [regex]::Match($wiki, '(?s)Exceptions = @\((?<body>.*?)\r?\n\)').Groups['body'].Value
        $block | Should -Not -BeNullOrEmpty
        $lines = @($block -split '\r?\n' | Where-Object { $_.Trim() -match '^@\{' })
        $lines.Count | Should -Be 2
        $tables = @($lines | ForEach-Object { & ([scriptblock]::Create($_)) })
        $resolved = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = $tables } }
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 2
    }

    It 'documents KerberosSpnStatus where the other exclusions are listed' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $example | Should -Match 'OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus\.'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`KerberosSpnStatus`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '`KerberosSpnStatus`'
        $wiki | Should -Match '`KerberosSpnStatus`'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(Kerberos-Spn\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '\(Kerberos-Spn\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`KerberosSpn`'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Cockpit-Data.md') -Raw) | Should -Match '\(Kerberos-Spn\)'
    }

    It 'is no longer listed as a check that the Office Online Server page does not do' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $oos = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Office-Online.md') -Raw
        $oos | Should -Not -Match 'whether a \*\*Kerberos\*\* web application has its'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        $changelog | Should -Match '(?s)- \*\*Kerberos SPNs:(?:(?!\n- \*\*).)*?`KerberosSpn`(?:(?!\n- \*\*).)*?\(#156\)'
    }

    It 'says that an exception with a key that is not known is ignored as a whole, as the code does (#174)' {
        $flat = $wiki -replace '\s+', ' '
        $flat | Should -Match 'An exception that holds a \*\*key that is not known\*\* \(`WebApplicaton` for `WebApplication`, `Spnn` for `Spn`, for instance\) is \*\*ignored as a whole\*\*, and the message says so'
        $flat | Should -Match 'would apply to \*\*every\*\* one of them, and hide the difference everywhere'
        foreach ($exception in @(@{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; WebApplicaton = 'https://portal.contoso.com' }, @{ Check = 'SpnMissing'; Spnn = 'HTTP/portal.contoso.com' })) {
            $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @($exception) } }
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
        $entry | Should -Match '`KerberosSpn`'
        $entry | Should -Match '\(#174\)\.$'
    }
}
