# Tests of the version baseline file for SQL Server (#177): Get-SPSVersionBaselineData reads the SQL Server entries of the shipped file and of the
# file of the site, validates them (a build that would never match, a track that the judge never asks for, a GDR build that is not under the CU
# build would switch an update off without a word) and merges them. The shipped file is checked here too: a typo in it would raise a false alert.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:shippedFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'

    function script:Write-Baseline {
        param([string]$Folder, [string]$Name = 'VersionBaseline.json', $Content)
        $encoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
        [System.IO.File]::WriteAllText((Join-Path -Path $Folder -ChildPath $Name), ($Content | ConvertTo-Json -Depth 10), $encoding)
    }
    function script:New-Folder {
        $path = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $path
        $path
    }
    function script:New-Doc {
        param($Lifecycle = @(), $Advisories = @(), $Minimums = @())
        [ordered]@{ SchemaVersion = 1; UpdatedOn = '2026-12-09'; Lifecycle = @($Lifecycle); Advisories = @($Advisories); SharePointBuilds = @(); Minimums = @($Minimums) }
    }
    function script:New-SqlLifecycle {
        param([string]$Id = 'SqlServer2022', $Major = 16, [string]$CuStart = '16.0.4003.1', [string]$Main = '2028-01-11', [string]$Ext = '2033-01-11')
        $entry = [ordered]@{ Id = $Id; Product = 'SqlServer'; Name = 'SQL Server 2022'; SqlMajor = $Major }
        if ($CuStart) { $entry['CuStart'] = $CuStart }
        $entry['MainstreamEnd'] = $Main; $entry['ExtendedEnd'] = $Ext; $entry['Source'] = 'https://learn.microsoft.com/lifecycle/products/sql-server-2022'
        $entry
    }
    function script:New-SqlAdvisory {
        param([string]$Id = 'SQL2022-2026-12', $Fixed = $null, $Kb = $null, $Cves = $null)
        if ($null -eq $Fixed) { $Fixed = [ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.1230.4'; CU = '16.0.4335.5' } } }
        if ($null -eq $Kb) { $Kb = [ordered]@{ '16.0' = [ordered]@{ GDR = '5136059'; CU = '5133578' } } }
        $entry = [ordered]@{ Id = $Id; Title = 'SQL Server 2022 security update'; Severity = 'Important'; Published = '2026-12-08'; Product = 'SqlServer'; Fixed = $Fixed; Kb = $Kb; Source = 'https://support.microsoft.com/' }
        if ($null -ne $Cves) { $entry['Cves'] = $Cves }
        $entry
    }
    function script:New-SqlMinimum {
        param([string]$Id = 'Sql2016-SP3', [string]$Minimum = '13.0.6300.2')
        [ordered]@{ Id = $Id; Product = 'SqlServer'; Minimum = $Minimum; Kb = '5003279'; Severity = 'Critical'; Reason = 'A reason.'; Source = 'https://learn.microsoft.com/' }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The shipped version baseline file: SQL Server' {
    BeforeAll {
        $script:shipped = Get-SPSVersionBaselineData -ConfigFolder $script:shippedFolder
        $script:sqlLifecycle = @($script:shipped.Baseline.Lifecycle | Where-Object -FilterScript { $_.Product -eq 'SqlServer' })
        $script:sqlAdvisories = @($script:shipped.Baseline.Advisories | Where-Object -FilterScript { $_.Product -eq 'SqlServer' })
    }

    It 'is read without an error and without a message, with the SQL Server entries kept (none is dropped as invalid)' {
        $script:shipped.Error | Should -BeNullOrEmpty
        @($script:shipped.Messages) | Should -BeNullOrEmpty
        $json = Get-Content -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:sqlLifecycle.Count | Should -Be @($json.Lifecycle | Where-Object -FilterScript { $_.Product -eq 'SqlServer' }).Count
        $script:sqlAdvisories.Count | Should -Be @($json.Advisories | Where-Object -FilterScript { $_.Product -eq 'SqlServer' }).Count
        $script:sqlLifecycle.Count | Should -BeGreaterOrEqual 5
        $script:sqlAdvisories.Count | Should -BeGreaterOrEqual 4
    }

    It 'covers SQL Server 2016, 2017, 2019, 2022 and 2025 with the dates of Microsoft (the last day of support)' {
        $byMajor = @{}
        foreach ($entry in $script:sqlLifecycle) { $byMajor[[int]$entry.SqlMajor] = $entry }
        $byMajor.Keys.Count | Should -Be $script:sqlLifecycle.Count -Because 'a major version has one entry'
        $expected = @{
            13 = @('2021-07-13', '2026-07-14'); 14 = @('2022-10-11', '2027-10-12'); 15 = @('2025-02-28', '2030-01-08')
            16 = @('2028-01-11', '2033-01-11'); 17 = @('2031-01-06', '2036-01-06')
        }
        foreach ($major in $expected.Keys) {
            $byMajor.ContainsKey($major) | Should -BeTrue -Because "SQL Server major version $major"
            $byMajor[$major].MainstreamEnd.ToString('yyyy-MM-dd') | Should -Be $expected[$major][0]
            $byMajor[$major].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be $expected[$major][1]
        }
        foreach ($entry in $script:sqlLifecycle) { $entry.ExtendedEnd | Should -BeGreaterOrEqual $entry.MainstreamEnd }
    }

    It 'has the first cumulative update of each version that has a security update, as a build of that version' {
        $byMajor = @{}
        foreach ($entry in $script:sqlLifecycle) { $byMajor[[int]$entry.SqlMajor] = $entry }
        $byMajor[14].CuStart | Should -Be '14.0.3006.16'
        $byMajor[15].CuStart | Should -Be '15.0.4003.23'
        $byMajor[16].CuStart | Should -Be '16.0.4003.1'
        $byMajor[17].CuStart | Should -Be '17.0.4006.2'
        foreach ($entry in $script:sqlLifecycle | Where-Object -FilterScript { $_.PSObject.Properties['CuStart'] }) {
            ([version]$entry.CuStart).Major | Should -Be $entry.SqlMajor
            ([version]$entry.CuStart).Minor | Should -Be 0
        }
    }

    It 'gives for each security update the fixed build of each track, with the GDR build under the first cumulative update and the CU build from it, and the KB of each' {
        foreach ($advisory in $script:sqlAdvisories) {
            $advisory.Id | Should -Match '^SQL(2017|2019|2022|2025)-2026-12$'
            @($advisory.Fixed.Keys).Count | Should -Be 1
            $line = @($advisory.Fixed.Keys)[0]
            $major = [int]($line -replace '\.0$', '')
            $lifecycle = @($script:sqlLifecycle | Where-Object -FilterScript { $_.SqlMajor -eq $major })
            $lifecycle.Count | Should -Be 1 -Because "the line $line of $($advisory.Id) has a lifecycle entry"
            $cuStart = [version]$lifecycle[0].CuStart
            [version]$advisory.Fixed[$line]['GDR'] | Should -BeLessThan $cuStart -Because "the GDR build of $($advisory.Id)"
            [version]$advisory.Fixed[$line]['CU'] | Should -BeGreaterOrEqual $cuStart -Because "the CU build of $($advisory.Id)"
            $advisory.Kb[$line]['GDR'] | Should -Match '^[0-9]{7}$'
            $advisory.Kb[$line]['CU'] | Should -Match '^[0-9]{7}$'
            $advisory.Source | Should -Match "^https://support\.microsoft\.com/en-us/servicing/sql/sql-server-$([regex]::Escape("$($lifecycle[0].Name -replace 'SQL Server ', '')"))/"
        }
    }

    It 'holds the update of December 8, 2026 for each supported version: the builds and the KB of the pages of Microsoft, rated Important' {
        $byId = @{}
        foreach ($advisory in $script:sqlAdvisories) { $byId[$advisory.Id] = $advisory }
        $expected = @{
            'SQL2025-2026-12' = @('17.0', '17.0.1165.4', '17.0.5075.4', '5136058', '5133577', 93)
            'SQL2022-2026-12' = @('16.0', '16.0.1230.4', '16.0.4335.5', '5136059', '5133578', 81)
            'SQL2019-2026-12' = @('15.0', '15.0.2220.5', '15.0.4520.7', '5136061', '5136060', 67)
            'SQL2017-2026-12' = @('14.0', '14.0.2160.6', '14.0.3580.5', '5136063', '5136062', 58)
        }
        foreach ($id in $expected.Keys) {
            $byId.ContainsKey($id) | Should -BeTrue -Because $id
            $e = $expected[$id]
            $byId[$id].Severity | Should -Be 'Important'
            $byId[$id].Published.ToString('yyyy-MM-dd') | Should -Be '2026-12-08'
            $byId[$id].Fixed[$e[0]]['GDR'] | Should -Be $e[1]
            $byId[$id].Fixed[$e[0]]['CU'] | Should -Be $e[2]
            $byId[$id].Kb[$e[0]]['GDR'] | Should -Be $e[3]
            $byId[$id].Kb[$e[0]]['CU'] | Should -Be $e[4]
            @($byId[$id].Cves).Count | Should -Be $e[5] -Because "the CVE of $id"
        }
    }

    It 'lists the CVE of each update as unique CVE numbers' {
        foreach ($advisory in $script:sqlAdvisories) {
            $cves = @($advisory.Cves)
            $cves.Count | Should -BeGreaterThan 0
            @($cves | Select-Object -Unique).Count | Should -Be $cves.Count
            foreach ($cve in $cves) { $cve | Should -Match '^CVE-[0-9]{4}-[0-9]{4,}$' }
        }
    }

    It 'has no security update for SQL Server 2016, which is past its extended support, and no SQL Server entry that is not one of the lines above' {
        @($script:sqlAdvisories | Where-Object -FilterScript { $_.Fixed.Contains('13.0') }).Count | Should -Be 0
        foreach ($entry in $script:sqlLifecycle) { @(13, 14, 15, 16, 17) | Should -Contain $entry.SqlMajor }
    }
}

Describe 'Get-SPSVersionBaselineData: SQL Server lifecycle' {
    It 'reads a SQL Server entry by its major version, with the first cumulative update when it has one' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-SqlLifecycle), (New-SqlLifecycle -Id 'SqlServer2016' -Major 13 -CuStart '')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Lifecycle).Count | Should -Be 2
        $entry = $data.Baseline.Lifecycle | Where-Object -FilterScript { $_.Id -eq 'SqlServer2022' }
        $entry.Product | Should -Be 'SqlServer'
        $entry.SqlMajor | Should -Be 16
        $entry.CuStart | Should -Be '16.0.4003.1'
        $entry.ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2033-01-11'
        @($entry.PSObject.Properties.Name) | Should -Be @('Id', 'Product', 'Name', 'SqlMajor', 'CuStart', 'MainstreamEnd', 'ExtendedEnd', 'Source')
        $old = $data.Baseline.Lifecycle | Where-Object -FilterScript { $_.Id -eq 'SqlServer2016' }
        $old.PSObject.Properties['CuStart'] | Should -BeNullOrEmpty
        $old.PSObject.Properties['WindowsBuild'] | Should -BeNullOrEmpty
    }

    It 'keeps the shape of a Windows Server entry (no SQL Server key) and takes the product whatever its case' {
        $folder = New-Folder
        $windows = [ordered]@{ Id = 'WS2022'; Product = 'windowsserver'; Name = 'Windows Server 2022'; WindowsBuild = 20348; MainstreamEnd = '2026-10-13'; ExtendedEnd = '2031-10-14' }
        $sql = New-SqlLifecycle
        $sql['Product'] = 'SQLSERVER'
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @($windows, $sql))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        $ws = $data.Baseline.Lifecycle | Where-Object -FilterScript { $_.Id -eq 'WS2022' }
        $ws.Product | Should -Be 'WindowsServer'
        @($ws.PSObject.Properties.Name) | Should -Be @('Id', 'Product', 'Name', 'WindowsBuild', 'MainstreamEnd', 'ExtendedEnd', 'Source')
        ($data.Baseline.Lifecycle | Where-Object -FilterScript { $_.Id -eq 'SqlServer2022' }).Product | Should -Be 'SqlServer'
    }

    It 'ignores a SQL Server lifecycle entry that is not valid, says which one, and keeps the others (<Name>)' -ForEach @(
        @{ Name = 'no SqlMajor'; Edit = { param($e) $e.Remove('SqlMajor') } }
        @{ Name = 'SqlMajor as a text'; Edit = { param($e) $e['SqlMajor'] = '16'; $e.Remove('CuStart') } }
        @{ Name = 'SqlMajor of 0'; Edit = { param($e) $e['SqlMajor'] = 0; $e.Remove('CuStart') } }
        @{ Name = 'SqlMajor of 100'; Edit = { param($e) $e['SqlMajor'] = 100; $e.Remove('CuStart') } }
        @{ Name = 'SqlMajor of 100 with a CuStart of that version'; Edit = { param($e) $e['SqlMajor'] = 100; $e['CuStart'] = '100.0.4003.1' } }
        @{ Name = 'a CuStart of another major version'; Edit = { param($e) $e['CuStart'] = '15.0.4003.23' } }
        @{ Name = 'a CuStart that is not a version'; Edit = { param($e) $e['CuStart'] = 'CU1' } }
        @{ Name = 'a CuStart with three components'; Edit = { param($e) $e['CuStart'] = '16.0.4003' } }
        @{ Name = 'a CuStart with a minor version other than 0'; Edit = { param($e) $e['CuStart'] = '16.1.4003.1' } }
        @{ Name = 'an extended end before the mainstream end'; Edit = { param($e) $e['ExtendedEnd'] = '2020-01-01' } }
        @{ Name = 'a Windows build and no SqlMajor, with the SQL Server product'; Edit = { param($e) $e.Remove('SqlMajor'); $e['WindowsBuild'] = 20348 } }
    ) {
        $folder = New-Folder
        $bad = New-SqlLifecycle -Id 'SqlBad'
        & $Edit $bad
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-SqlLifecycle -Id 'SqlGood' -Major 15 -CuStart '15.0.4003.23'), $bad))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Lifecycle\[2\]'
        $data.Messages[0] | Should -Match 'SqlMajor'
        @($data.Baseline.Lifecycle).Count | Should -Be 1
        $data.Baseline.Lifecycle[0].Id | Should -Be 'SqlGood'
    }

    It 'refuses a product that is not Windows Server or SQL Server for a lifecycle entry' {
        $folder = New-Folder
        $entry = New-SqlLifecycle
        $entry['Product'] = 'Exchange'
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Lifecycle).Count | Should -Be 0
        $data.Messages[0] | Should -Match 'Product \(WindowsServer, SqlServer\)'
    }

    It 'does not let two SQL Server entries replace each other for having no Windows build, nor a Windows entry and a SQL Server entry for having no SQL Server key' {
        $folder = New-Folder
        $windows = [ordered]@{ Id = 'WS2022'; Product = 'WindowsServer'; Name = 'Windows Server 2022'; WindowsBuild = 20348; MainstreamEnd = '2026-10-13'; ExtendedEnd = '2031-10-14' }
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @($windows, (New-SqlLifecycle -Id 'Sql2019' -Major 15 -CuStart '15.0.4003.23'), (New-SqlLifecycle -Id 'Sql2022' -Major 16)))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Lifecycle @((New-SqlLifecycle -Id 'Sql2017' -Major 14 -CuStart '14.0.3006.16')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Lifecycle | ForEach-Object -Process { $_.Id } | Sort-Object) | Should -Be @('Sql2017', 'Sql2019', 'Sql2022', 'WS2022')
    }

    It 'replaces the shipped SQL Server entry that has the same Id, or the same major version whatever the Id, and only that one' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-SqlLifecycle -Id 'Sql2019' -Major 15 -CuStart '15.0.4003.23'), (New-SqlLifecycle -Id 'Sql2022' -Major 16 -Ext '2033-01-11')))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Lifecycle @((New-SqlLifecycle -Id 'Sql2022-ESU' -Major 16 -Ext '2036-01-11'), (New-SqlLifecycle -Id 'Sql2019' -Major 15 -CuStart '15.0.4003.23' -Ext '2031-01-08')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Lifecycle).Count | Should -Be 2
        ($data.Baseline.Lifecycle | Where-Object -FilterScript { $_.SqlMajor -eq 16 }).Id | Should -Be 'Sql2022-ESU'
        ($data.Baseline.Lifecycle | Where-Object -FilterScript { $_.SqlMajor -eq 16 }).ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2036-01-11'
        ($data.Baseline.Lifecycle | Where-Object -FilterScript { $_.SqlMajor -eq 15 }).ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2031-01-08'
    }
}

Describe 'Get-SPSVersionBaselineData: the security updates of SQL Server' {
    It 'accepts the fixed builds that the judge asks for: a line as 16.0, the tracks GDR and CU, a build of four components of that major version' {
        $folder = New-Folder
        $entry = New-SqlAdvisory -Cves @('CVE-2026-116937', 'CVE-2026-116938')
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        $advisory = $data.Baseline.Advisories[0]
        $advisory.Product | Should -Be 'SqlServer'
        $advisory.Fixed['16.0']['GDR'] | Should -Be '16.0.1230.4'
        $advisory.Fixed['16.0']['CU'] | Should -Be '16.0.4335.5'
        $advisory.Kb['16.0']['GDR'] | Should -Be '5136059'
        $advisory.Kb['16.0']['CU'] | Should -Be '5133578'
        @($advisory.Cves) | Should -Be @('CVE-2026-116937', 'CVE-2026-116938')
    }

    It 'accepts an update that gives one track only, and several lines in one entry' {
        $folder = New-Folder
        $one = New-SqlAdvisory -Id 'Only-CU' -Fixed ([ordered]@{ '16.0' = [ordered]@{ CU = '16.0.4335.5' } }) -Kb ([ordered]@{})
        $two = New-SqlAdvisory -Id 'Two-lines' -Fixed ([ordered]@{ '15.0' = [ordered]@{ GDR = '15.0.2220.5' }; '16.0' = [ordered]@{ CU = '16.0.4335.5' } }) -Kb ([ordered]@{})
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($one, $two))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Advisories).Count | Should -Be 2
    }

    It 'takes a track whatever its case, and gives it back as GDR or CU' {
        $folder = New-Folder
        $entry = New-SqlAdvisory -Fixed ([ordered]@{ '16.0' = [ordered]@{ gdr = '16.0.1230.4'; Cu = '16.0.4335.5' } })
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Advisories[0].Fixed['16.0'].Keys) | Should -Be @('GDR', 'CU')
    }

    It 'refuses a table Fixed that the judge would never match or that would switch the update off, and keeps the shipped update that it would replace (<Name>)' -ForEach @(
        @{ Name = 'a line that is only the major version'; Fixed = @{ '16' = @{ GDR = '16.0.1230.4' } } }
        @{ Name = 'a line that is not a version'; Fixed = @{ '2022' = @{ GDR = '16.0.1230.4' } } }
        @{ Name = 'a line with a minor version other than 0'; Fixed = @{ '16.1' = @{ GDR = '16.1.1230.4' } } }
        @{ Name = 'a line with a leading zero'; Fixed = @{ '016.0' = @{ GDR = '16.0.1230.4' } } }
        @{ Name = 'a track that the judge never asks for (SP)'; Fixed = @{ '16.0' = @{ SP = '16.0.4335.5' } } }
        @{ Name = 'a build instead of the tracks'; Fixed = @{ '16.0' = '16.0.4335.5' } }
        @{ Name = 'no track at all'; Fixed = @{ '16.0' = @{} } }
        @{ Name = 'no line at all'; Fixed = @{} }
        @{ Name = 'a build of another major version'; Fixed = @{ '16.0' = @{ GDR = '15.0.2220.5' } } }
        @{ Name = 'a build with three components'; Fixed = @{ '16.0' = @{ CU = '16.0.4335' } } }
        @{ Name = 'a build with a minor version other than 0'; Fixed = @{ '16.0' = @{ CU = '16.1.4335.5' } } }
        @{ Name = 'a build that is not a version'; Fixed = @{ '16.0' = @{ CU = 'CU28' } } }
        @{ Name = 'a GDR build above the CU build (the two swapped)'; Fixed = @{ '16.0' = @{ GDR = '16.0.4335.5'; CU = '16.0.1230.4' } } }
        @{ Name = 'a GDR build equal to the CU build'; Fixed = @{ '16.0' = @{ GDR = '16.0.4335.5'; CU = '16.0.4335.5' } } }
        @{ Name = 'one good line and one bad line'; Fixed = [ordered]@{ '16.0' = [ordered]@{ GDR = '16.0.1230.4' }; '15' = [ordered]@{ GDR = '15.0.2220.5' } } }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-SqlAdvisory -Id 'SQL-SHIPPED')))
        $bad = New-SqlAdvisory -Id 'SQL-SHIPPED' -Fixed $Fixed
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @($bad))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Advisories\[1\]'
        $data.Messages[0] | Should -Match 'SQL Server: the line as 16.0'
        @($data.Baseline.Advisories).Count | Should -Be 1
        $data.Baseline.Advisories[0].Fixed['16.0']['CU'] | Should -Be '16.0.4335.5'
    }

    It 'refuses a track that is given twice, in two cases, whichever edition of PowerShell reads the file (the file or the entry is refused, never adopted)' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-SqlAdvisory -Id 'SQL-SHIPPED')))
        $raw = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [ { "Id": "SQL-SHIPPED", "Severity": "Important", "Product": "SqlServer", "Fixed": { "16.0": { "GDR": "16.0.1230.4", "gdr": "16.0.1240.1" } } } ] }'
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $raw)
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        @($data.Baseline.Advisories).Count | Should -Be 1
        $data.Baseline.Advisories[0].Fixed['16.0']['CU'] | Should -Be '16.0.4335.5'
    }

    It 'refuses a list of CVE that is not a list of CVE numbers (<Name>)' -ForEach @(
        @{ Name = 'a text'; Cves = 'CVE-2026-116937' }
        @{ Name = 'a number that is not a CVE'; Cves = @('CVE-1') }
        @{ Name = 'a number that is not a text'; Cves = @(116937) }
        @{ Name = 'a null in the list'; Cves = @('CVE-2026-116937', $null) }
        @{ Name = 'a text around a CVE'; Cves = @('see CVE-2026-116937') }
        @{ Name = 'a sequence number of fewer than four digits'; Cves = @('CVE-2026-1') }
        @{ Name = 'a year of fewer than four digits'; Cves = @('CVE-26-116937') }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-SqlAdvisory -Id 'SQL-CVE' -Cves $Cves)))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Cves'
        @($data.Baseline.Advisories).Count | Should -Be 0
    }

    It 'reads the CVE of an update in upper case, once each, and accepts an empty list or none' {
        $folder = New-Folder
        $listed = New-SqlAdvisory -Id 'Listed' -Cves @('cve-2026-116937', 'CVE-2026-116937', ' CVE-2026-116938 ')
        $empty = New-SqlAdvisory -Id 'Empty' -Cves @()
        $none = New-SqlAdvisory -Id 'None'
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($listed, $empty, $none))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @(($data.Baseline.Advisories | Where-Object -FilterScript { $_.Id -eq 'Listed' }).Cves) | Should -Be @('CVE-2026-116937', 'CVE-2026-116938')
        ($data.Baseline.Advisories | Where-Object -FilterScript { $_.Id -eq 'Empty' }).PSObject.Properties['Cves'] | Should -BeNullOrEmpty
        ($data.Baseline.Advisories | Where-Object -FilterScript { $_.Id -eq 'None' }).PSObject.Properties['Cves'] | Should -BeNullOrEmpty
    }

    It 'reads an update that fixes one CVE, which a list of one must not make a text' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-SqlAdvisory -Id 'One' -Cves @('CVE-2026-116937'))))
        $raw = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": [ { "Id": "OneRaw", "Severity": "Important", "Product": "SqlServer", "Cves": ["CVE-2026-116938"], "Fixed": { "16.0": { "GDR": "16.0.1230.4" } } } ] }'
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $raw)
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Advisories).Count | Should -Be 2
        @(($data.Baseline.Advisories | Where-Object { $_.Id -eq 'One' }).Cves) | Should -Be @('CVE-2026-116937')
        @(($data.Baseline.Advisories | Where-Object { $_.Id -eq 'OneRaw' }).Cves) | Should -Be @('CVE-2026-116938')
    }

    It 'keeps the shape of the other advisories (no Cves) when they give none' {
        $folder = New-Folder
        $dotNet = [ordered]@{ Id = 'CVE-1'; Severity = 'Critical'; Product = 'DotNetFramework'; Fixed = [ordered]@{ '4.8' = '4.8.4813.0' } }
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($dotNet))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Advisories[0].PSObject.Properties.Name) | Should -Be @('Id', 'Title', 'Severity', 'Published', 'Product', 'File', 'Fixed', 'Kb', 'Source')
    }

    It 'keeps the KB of each track of an update as a table by line, and reads a KB that is a number as its text' {
        $folder = New-Folder
        $entry = New-SqlAdvisory -Kb ([ordered]@{ '16.0' = [ordered]@{ GDR = 5136059; CU = '5133578' } })
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline.Advisories[0].Kb['16.0']['GDR'] | Should -Be '5136059'
        $data.Baseline.Advisories[0].Kb['16.0']['CU'] | Should -Be '5133578'
    }

    It 'replaces a shipped update that has the same Id, as a whole, and adds the others' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-SqlAdvisory -Id 'SQL2022-2026-12')))
        $custom = New-SqlAdvisory -Id 'sql2022-2026-12' -Fixed ([ordered]@{ '16.0' = [ordered]@{ CU = '16.0.4400.1' } }) -Kb ([ordered]@{})
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @($custom, (New-SqlAdvisory -Id 'SQL2022-2027-01')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Advisories).Count | Should -Be 2
        $replaced = $data.Baseline.Advisories | Where-Object -FilterScript { $_.Id -ieq 'SQL2022-2026-12' }
        $replaced.Fixed['16.0'].Contains('GDR') | Should -BeFalse
        $replaced.Fixed['16.0']['CU'] | Should -Be '16.0.4400.1'
    }

    It 'still refuses a SQL Server update as a product of another list, and names SQL Server among the products of an advisory' {
        $folder = New-Folder
        $entry = New-SqlAdvisory
        $entry['Product'] = 'Oracle'
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Advisories).Count | Should -Be 0
        $data.Messages[0] | Should -Match 'Product \(WindowsServer, DotNetFramework, SharePointServer, SqlServer, or the Key of an application that Products declares\)'
    }
}

Describe 'Get-SPSVersionBaselineData: the minimum build of SQL Server' {
    It 'reads a minimum of SQL Server, as a build of four components' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Minimums @((New-SqlMinimum)))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        $data.Baseline.Minimums[0].Product | Should -Be 'SqlServer'
        $data.Baseline.Minimums[0].Minimum | Should -Be '13.0.6300.2'
    }

    It 'ignores a minimum of SQL Server that is not valid, and says which one (<Name>)' -ForEach @(
        @{ Name = 'a build of two components'; Minimum = '13.0' }
        @{ Name = 'a build of three components'; Minimum = '13.0.6300' }
        @{ Name = 'a minor version other than 0'; Minimum = '13.1.6300.2' }
        @{ Name = 'a major version of 0'; Minimum = '0.0.6300.2' }
        @{ Name = 'a text that is not a version'; Minimum = 'SP3' }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Minimums @((New-SqlMinimum -Id 'Sql-Good'), (New-SqlMinimum -Id 'Sql-Bad' -Minimum $Minimum)))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Minimums\[2\]'
        @($data.Baseline.Minimums | ForEach-Object -Process { $_.Id }) | Should -Be @('Sql-Good')
    }

    It 'still reads the minimum of the Workflow Manager client, and names both products in the message' {
        $folder = New-Folder
        $wfm = [ordered]@{ Id = 'WFM'; Product = 'WorkflowManagerClient'; Minimum = '16.0.19127.20336'; Severity = 'Warning' }
        $bad = [ordered]@{ Id = 'Bad'; Product = 'Other'; Minimum = '1.0'; Severity = 'Warning' }
        Write-Baseline -Folder $folder -Content (New-Doc -Minimums @($wfm, $bad))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Minimums).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Product \(WorkflowManagerClient, SqlServer, or the Key of an application that Products declares\)'
    }
}
