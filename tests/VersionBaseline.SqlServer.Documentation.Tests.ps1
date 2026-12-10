# Tests of what the documents say about SQL Server in the version baseline (#177): the wiki page, the change log and the example configuration say what the
# code does, and the examples of the wiki are read by the loader without a message. A document that says something else than the code is a defect.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw -Encoding UTF8
    $script:flat = $wiki -replace '\s+', ' '
    $script:changeLog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8
    $script:example = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1') -Raw -Encoding UTF8
    $script:healthChecks = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw -Encoding UTF8
    $script:sqlSection = [regex]::Match($wiki, '(?ms)^## SQL Server\r?\n(?<body>.*?)(?=^## )').Groups['body'].Value
    $script:sqlFlat = $sqlSection -replace '\s+', ' '
    $script:shippedPath = Join-Path -Path $repoRoot -ChildPath 'src/Config/VersionBaseline.json'

    function script:Get-Unreleased {
        $found = [regex]::Match($changeLog, '(?s)## \[Unreleased\](?<body>.*?)(?=\r?\n## \[\d|\z)').Groups['body'].Value
        # Once the version is released the entry is in its own section: look in the unreleased part, then in the version that shipped it
        if ($found -notmatch 'SQL Server in the version baseline') { $found = [regex]::Match($changeLog, '(?s)## \[3\.10\.0\][^\r\n]*(?<body>.*?)(?=\r?\n## \[\d|\z)').Groups['body'].Value }
        $found
    }
    function script:Get-SqlEntry {
        $part = [regex]::Match((Get-Unreleased), '(?s)### Added(?<body>.*?)(?=\r?\n### |\z)').Groups['body'].Value
        $found = [regex]::Match($part, '(?s)(?<entry>- \*\*SQL Server in the version baseline.*?)(?=\r?\n- \*\*|\r?\n#|\z)')
        ($found.Groups['entry'].Value -replace '\s+', ' ').Trim()
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The wiki page: the SQL Server section' {
    It 'is a section of its own, before the checks, that the page links to' {
        $sqlSection | Should -Not -BeNullOrEmpty
        $wiki.IndexOf('## SQL Server') | Should -BeLessThan $wiki.IndexOf('## The checks')
        $slugs = @([regex]::Matches($wiki, '(?m)^#{1,6} (?<heading>.+?)\s*$') | ForEach-Object { ($_.Groups['heading'].Value.ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]', '') -replace '\s', '-' })
        $slugs | Should -Contain 'sql-server'
        ([regex]::Matches($wiki, '\]\(#sql-server\)')).Count | Should -BeGreaterThan 3
    }

    It 'says that the versions are the instances that the SQL checks read, with no second connection, and what happens when every SQL check is excluded' {
        $sqlFlat | Should -Match 'the version baseline judges \*\*those instances\*\*: there is no second connection and no remote session for it'
        $sqlFlat | Should -Match 'An instance that two aliases reach is judged \*\*once\*\*, by the name that SQL Server says'
        foreach ($name in 'SQLInstanceStatus', 'SQLDatabaseStatus', 'SQLDiskStatus', 'SQLAvailabilityStatus', 'SQLAliasStatus') { $sqlFlat | Should -Match ('`' + $name + '`') }
        $sqlFlat | Should -Match 'SQL Server is \*\*not judged\*\*, and the transcript of the run says so'
        $entry = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
        $entry | Should -Match 'SQL Server is not judged against the version baseline: every SQL check is in ExclusionRules'
        # The five names of the wiki are the ones that the entry script tests to decide that the SQL checks run
        $list = [regex]::Match($entry, "\`$sqlExclusions = @\((?<names>[^)]*)\)").Groups['names'].Value
        foreach ($name in 'SQLInstanceStatus', 'SQLDatabaseStatus', 'SQLDiskStatus', 'SQLAvailabilityStatus', 'SQLAliasStatus') { $list | Should -Match $name }
    }

    It 'says the two servicing tracks, how a build is put on one of them, and that the build is compared with the fixed build of its own track' {
        $sqlFlat | Should -Match 'A security update has two fixed builds, one for each servicing track'
        $sqlFlat | Should -Match 'is judged against the fixed build \*\*of its own track\*\*, and never as a raw number across the tracks'
        $sqlFlat | Should -Match 'a build under the first cumulative update of its major version \(`CuStart` of its lifecycle entry, `16\.0\.4003\.1` for SQL Server 2022\) is on the GDR track, any other build is on the CU track'
        $sqlFlat | Should -Match '`ProductBuildType` is not used'
        foreach ($build in '16.0.1000.6', '16.0.1230.4', '16.0.4003.1', '16.0.4325.4', '16.0.4335.5') { $sqlFlat | Should -Match ([regex]::Escape($build)) }
        $sqlFlat | Should -Match 'An update that gives no fixed build for the track of a build is not judged for it'
    }

    It 'gives for SQL Server 2022 the builds of the wiki that the shipped file has' {
        $json = Get-Content -LiteralPath $shippedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $update = @($json.Advisories | Where-Object { $_.Id -eq 'SQL2022-2026-12' })[0]
        $update.Fixed.'16.0'.GDR | Should -Be '16.0.1230.4'
        $update.Fixed.'16.0'.CU | Should -Be '16.0.4335.5'
        @($json.Lifecycle | Where-Object { $_.Id -eq 'SqlServer2022' })[0].CuStart | Should -Be '16.0.4003.1'
        $sqlSection | Should -Match '16\.0\.1230\.4'
        $sqlSection | Should -Match '16\.0\.4335\.5'
    }

    It 'says that Microsoft rates the monthly updates Important, so that MinSeverity decides, and that the end of support is judged whatever it says' {
        $sqlFlat | Should -Match '\*\*Microsoft rates these updates Important\.\*\*'
        $sqlFlat | Should -Match 'with the default `MinSeverity` \(`Critical`\) they are \*\*neither reported nor said to be fixed\*\*'
        $sqlFlat | Should -Match 'Set `MinSeverity = ''Important''` to judge them: a build under the fix is then a \*\*warning\*\*'
        $sqlFlat | Should -Match 'The \*\*end of support\*\* of SQL Server is judged whatever `MinSeverity` says'
        $setting = Get-SPSWeatherVersionBaselineSetting -Config $null
        $setting.MinSeverity | Should -Be 'Critical'
    }

    It 'says that a minimum is compared with the servers of its major version only, and that SQL Server 2016 ended on the date of the shipped file' {
        $sqlFlat | Should -Match 'compared with the servers of \*\*that major version only\*\*'
        $sqlFlat | Should -Match 'Its extended support ended on \*\*2026-07-14\*\*'
        $json = Get-Content -LiteralPath $shippedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        @($json.Lifecycle | Where-Object { $_.Id -eq 'SqlServer2016' })[0].ExtendedEnd | Should -Be '2026-07-14'
        @($json.Advisories | Where-Object { $_.Product -eq 'SqlServer' -and $_.Fixed.PSObject.Properties.Name -contains '13.0' }).Count | Should -Be 0
    }
}

Describe 'The wiki page: SQL Server in the rest of the page' {
    It 'names the SQL Server product in the checks, the targets and the causes of NotInBaseline, with the three causes that SQL Server adds' {
        $flat | Should -Match 'Windows Server or SQL Server is \*\*past the end of its extended support\*\*'
        $flat | Should -Match 'within `WarnBeforeEndDays` days\*\* \(90 by default\)'
        $flat | Should -Match 'It has eight causes'
        $flat | Should -Match 'turns the eight causes off'
        foreach ($target in 'SQL Server 18.0', 'SQL Server 16.0', 'SQL2022-2026-12', 'SqlServer2016') { $wiki | Should -Match ([regex]::Escape($target)) }
        $wiki | Should -Match '\| The SQL Server version is not known \| `SQL Server` \|'
        $wiki | Should -Match '\| The track of a SQL Server build is not known \| `SQL Server` \|'
        $wiki | Should -Match '\| A fixed build is not on its track \| `SQL Server` \|'
    }

    It 'documents the fields of a SQL Server entry, in the lifecycle, the advisories and the minimums' {
        foreach ($field in 'SqlMajor', 'CuStart', 'Cves') { $wiki | Should -Match ('`' + $field + '`') }
        $wiki | Should -Match '`Product` `SqlServer`, a \*\*`SqlMajor`\*\*'
        $wiki | Should -Match '\| `SqlServer` \| A table by line \(`16\.0`\), then by track, with the KB as a text \|'
        $wiki | Should -Match '\| `SqlServer` \| The major version and the minor, as `16\.0`'
        $wiki | Should -Match '`Product` \(`WorkflowManagerClient`, `SqlServer` or the `Key` of an application that `Products` declares\)'
        $wiki | Should -Match '`DotNetFramework`, `WindowsServer`, `SharePointServer`, `SqlServer` or the `Key` of an application that `Products` declares'
    }

    It 'has a section of the report and a line of the table of the products for SQL Server, before the baseline, and says the identity of its rows' {
        $wiki | Should -Match '\| `SQL Server` \| `VersionSqlServerStatus` \| Versions - SQL Server \| Versions - SQL Server \|'
        $wiki.IndexOf('`VersionSqlServerStatus`') | Should -BeLessThan $wiki.IndexOf('| `Versions` | `VersionBaselineStatus`')
        $flat | Should -Match 'In the five sections of a product the product is the section'
    }

    It 'says in the merge table that a SQL Server entry is found by its major version and never replaces an entry of the other product' {
        $flat | Should -Match 'or the same `SqlMajor`'
        $flat | Should -Match 'An entry has one of the two keys, and never replaces an entry of the other product'
    }

    It 'names SQL Server among the products that an exception can name, with an example for each of its two targets' {
        $flat | Should -Match '`SharePoint Server`, `Workflow Manager client`, `SQL Server`, or the `Name` or the `Key` of an application'
        $flat | Should -Match 'a `Product` that is not one of the five'
        $wiki | Should -Match "Check = 'LifecycleEnded'; Target = 'SqlServer2016'"
        $wiki | Should -Match "Check = 'AdvisoryNotFixed'; Target = 'SQL2022-2026-12'; Server = 'SQL1'"
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'LifecycleEnded'; Target = 'SqlServer2016' }, @{ Check = 'BelowMinimum'; Product = 'SQL Server' }, @{ Check = 'AdvisoryNotFixed'; Product = 'SqlServer'; Server = 'SQL1' }) } }
        @($setting.Messages) | Should -BeNullOrEmpty
        @($setting.Exceptions).Count | Should -Be 3
        $setting.Exceptions[2].Product | Should -Be 'SQL Server'
    }

    It 'says that the name of the instance must be the same in an exception, as the judge does' {
        $flat | Should -Match 'A SQL Server instance is named `HOST\\INSTANCE`\*\*, and the name of the instance must be the same'
        $flat | Should -Match 'neither covers the default instance `SQL1`, and `SQL1` does not cover `SQL1\\INST2`'
        $flat | Should -Match 'Only the host follows the rule above'
    }

    It 'says what to do for SQL Server, and that the track is the choice of the database administrator and never SPSWeather''s' {
        $flat | Should -Match '\*\*`AdvisoryNotFixed` on SQL Server\.\*\* Install the update that the row names \(the KB of the \*\*track\*\* of the build\)'
        $flat | Should -Match 'back up the databases, and plan the restart of the SQL Server service'
        $flat | Should -Match 'which is a choice of the database administrator and never SPSWeather''s'
        $flat | Should -Match 'For a SQL Server that cannot be read, check that the account of the run can connect to the instance'
    }

    It 'says in the limits what is not judged for SQL Server, and no longer says that SQL Server is not covered' {
        $flat | Should -Match 'The Workflow Manager server is not covered yet'
        $flat | Should -Not -Match 'SQL Server are not covered yet'
        $flat | Should -Match 'SQL Server is judged from the instances that the SQL checks read'
        $flat | Should -Match 'SQL Server updates are judged from the build number'
        $flat | Should -Match 'A SQL Server on \*\*Linux\*\*, an Azure SQL Managed Instance and the replicas of an availability group behind a listener'
    }

    It 'says in the table of what is read that the SQL Server versions are not read again, and in the health checks that the baseline reuses them' {
        $wiki | Should -Match '\| The SQL Server version of each SQL server of the farm \| \*\*Not read again\*\*'
        $healthChecks | Should -Match 'the end of support and the security updates of SQL Server \(judged from the instances that the SQL checks read\)'
        $healthChecks | Should -Match 'it opens no connection of its own'
    }

    It 'links, in the page, only to headings that exist (the new links included)' {
        $withoutCode = [regex]::Replace($wiki, '(?s)```.*?```', '')
        $slugs = @([regex]::Matches($withoutCode, '(?m)^#{1,6} (?<heading>.+?)\s*$') | ForEach-Object { ($_.Groups['heading'].Value.ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]', '') -replace '\s', '-' })
        foreach ($link in @([regex]::Matches($wiki, '\]\(#(?<anchor>[^)]+)\)') | ForEach-Object { $_.Groups['anchor'].Value } | Select-Object -Unique)) { $slugs | Should -Contain $link -Because "the link #$link" }
        $healthChecks | Should -Match '\]\(Version-Baseline#sql-server\)'
    }
}

Describe 'The examples of the wiki for SQL Server' {
    BeforeAll {
        $script:blocks = @([regex]::Matches($wiki, '(?s)```json\r?\n(?<json>.*?)\r?\n```') | ForEach-Object { $_.Groups['json'].Value } | Where-Object { $_ -match 'SqlServer|SQL2022' })
        function script:Read-Example {
            param([string]$Json)
            $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
            New-Item -Path $folder -ItemType Directory -Force | Out-Null
            Copy-Item -LiteralPath $shippedPath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.json')
            $text = if ($Json.TrimStart().StartsWith('{') -and $Json -match '"SchemaVersion"') { $Json } else { '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Lifecycle": [' + $Json + '] }' }
            [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $text)
            Get-SPSVersionBaselineData -ConfigFolder $folder
        }
    }

    It 'has an example for the lifecycle and one for a security update of SQL Server' {
        $blocks.Count | Should -BeGreaterOrEqual 2
        @($blocks | Where-Object { $_ -match '"SqlMajor"' }).Count | Should -Be 1
        @($blocks | Where-Object { $_ -match '"Product": "SqlServer"' -and $_ -match '"Cves"' }).Count | Should -Be 1
    }

    It 'reads each example without a message, and the entry of the example replaces or adds a SQL Server entry' {
        foreach ($block in $blocks) {
            $data = Read-Example -Json $block
            $data.Error | Should -BeNullOrEmpty
            @($data.Messages) | Should -BeNullOrEmpty -Because $block
        }
        $lifecycle = Read-Example -Json (@($blocks | Where-Object { $_ -match '"SqlMajor"' })[0])
        $entry = @($lifecycle.Baseline.Lifecycle | Where-Object { $_.SqlMajor -eq 16 })
        $entry.Count | Should -Be 1
        $entry[0].CuStart | Should -Be '16.0.4003.1'
        $advisory = Read-Example -Json (@($blocks | Where-Object { $_ -match '"Cves"' })[0])
        @($advisory.Baseline.Advisories | Where-Object { $_.Product -eq 'SqlServer' }).Count | Should -Be 5
        $added = @($advisory.Baseline.Advisories | Where-Object { $_.Id -eq 'SQL2022-2027-01' })
        $added.Count | Should -Be 1
        @($added[0].Cves).Count | Should -Be 2
    }
}

Describe 'The change log, the example configuration and the strings: SQL Server' {
    It 'has the entry of SQL Server in the unreleased part, under Added, that says what the code does, and ends with its issue' {
        $entry = Get-SqlEntry
        $entry | Should -Not -BeNullOrEmpty
        $entry | Should -Match '\(#177\)\.$'
        foreach ($phrase in '*Versions - SQL Server*', 'no new read of a server', 'instances that the SQL checks already read', 'judged once, by the name that SQL Server says', 'end of support of SQL Server 2016, 2017, 2019, 2022 and 2025', '`CuStart`', '`SqlMajor`',
            'one entry for each update and each major version', '`Cves`', 'GDR track', 'CU track', 'never as one raw number across the tracks', 'KB5136059', 'Microsoft rates these monthly updates Important', '`MinSeverity = ''Important''`',
            '`LifecycleEnded` failure', '`Minimums` accepts `SqlServer`', 'product `SQL Server`', '`NotInBaseline` warning, never silence', 'after the SQL checks', 'every SQL check is in `ExclusionRules`') {
            $entry | Should -Match ([regex]::Escape($phrase)) -Because $phrase
        }
    }

    It 'gives the numbers of the change log that the shipped file has (the CVE of each update, the date of the end of support of SQL Server 2016)' {
        $json = Get-Content -LiteralPath $shippedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $counts = @($json.Advisories | Where-Object { $_.Product -eq 'SqlServer' } | ForEach-Object { @($_.Cves).Count } | Sort-Object)
        $entry = Get-SqlEntry
        $entry | Should -Match ([regex]::Escape('(`Cves`, ' + $counts[0] + ' to ' + $counts[-1] + ' of them)'))
        $entry | Should -Match '2026-07-14'
    }

    It 'says SQL Server in the example configuration, with the product among those that an exception can name, and the rating of the updates' {
        $example | Should -Match 'It also judges SQL Server from the instances that the\s+# SQL checks read'
        $example | Should -Match "set MinSeverity = 'Important'"
        $example | Should -Match 'Workflow Manager client, SQL Server, or the\s+#\s+Name of an application that Config\\VersionBaseline\.custom\.json declares in its\s+#\s+list Products\) and Server'
    }

    It 'has the title of the SQL Server section in both languages, starting with Versions - like the others' {
        InModuleScope SPSWeather.Common {
            (Get-SPSWeatherResource -Language 'en-US')['Section_VersionSqlServerStatus'] | Should -Be 'Versions - SQL Server'
            (Get-SPSWeatherResource -Language 'fr-FR')['Section_VersionSqlServerStatus'] | Should -Be 'Versions - SQL Server'
        }
    }

    It 'names SQL Server in the dashboard page of the wiki, with the other products of the card' {
        $dashboard = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Dashboard.md') -Raw -Encoding UTF8
        ($dashboard -replace '\s+', ' ') | Should -Match 'a line for each product \(Windows Server, SharePoint Server, \.NET Framework, Workflow Manager, SQL Server\)'
    }
}
