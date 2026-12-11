# Verified rows of the supported-limit checks: a kind of limit whose objects were judged and found under their warning threshold gives
# one Verified row, which the report counts as OK. Get-SPSLimitRow is private and pure.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:Get-Rows {
        param($Setting = $null, $Fact = $null, $Sql = @(), $Cache = @(), $Pools = @(), $Topology = @())
        if ($null -eq $Setting) { $Setting = Get-SPSWeatherLimitSetting -Config @{} }
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'F'; Setting = $Setting; Fact = $Fact; SqlDatabase = $Sql; DistributedCache = $Cache; ApplicationPool = $Pools; SearchTopology = $Topology } } {
            param($A)
            @(Get-SPSLimitRow @A)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    function script:Get-Verified {
        param($Rows, [string]$Limit)
        , @($Rows | Where-Object -FilterScript { $_.Status -eq 'Verified' -and $_.Limit -eq $Limit })
    }
    function script:New-Fact {
        param($Databases = @(), [int]$WebApplications = 1, $Paths = @(), $HostNamed = 0)
        [PSCustomObject]@{ Farm = 'F'; Error = ''; ContentDatabases = @($Databases); WebApplicationCount = $WebApplications; WebApplications = @($Paths); HostNamedManagedPathCount = $HostNamed }
    }
    function script:New-Db {
        param([string]$Name = 'DB', [int]$Sites = 10)
        [PSCustomObject]@{ Name = $Name; SqlServer = 'SQL1'; SiteCount = $Sites; Rbs = $false }
    }
    function script:New-Sql {
        param([string]$Name = 'DB', [double]$DataGB = 1)
        [PSCustomObject]@{ Name = $Name; SqlServer = 'SQL1'; DataSizeMB = $DataGB * 1024 }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSLimitRow: Verified rows' {
    Context 'one row for each kind of limit' {
        BeforeAll {
            $script:rows = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name 'A' -Sites 100), (New-Db -Name 'B' -Sites 300), (New-Db -Name 'C' -Sites 50)) -WebApplications 3 -Paths @([PSCustomObject]@{ Name = 'W'; PathCount = 5 }) -HostNamed 2) `
                -Sql @((New-Sql -Name 'A' -DataGB 10), (New-Sql -Name 'B' -DataGB 41.5), (New-Sql -Name 'C' -DataGB 3)) `
                -Cache @([PSCustomObject]@{ Server = 'WFE1'; Size = '2048' }) `
                -Pools @(1..4 | ForEach-Object { [PSCustomObject]@{ Server = 'WFE1'; ApplicationPool = "p$_" } }) `
                -Topology @([PSCustomObject]@{ ComponentHost = 'APP1'; ComponentName = 'CrawlComponent1' })
        }

        It 'gives exactly one Verified row for each of the eight kinds, sorted by Limit' {
            @($rows.Status | Select-Object -Unique) | Should -Be @('Verified')
            @($rows.Limit) | Should -Be @('ApplicationPoolsPerServer', 'ContentDatabaseSize', 'ContentDatabasesPerFarm', 'DistributedCacheSize', 'ManagedPaths', 'SearchTopology', 'SiteCountPerDatabase', 'WebApplicationsPerFarm')
        }

        It 'follows the common row model: information row, no recommendation, a note' {
            foreach ($row in $rows) {
                $row.IsInfo | Should -BeTrue
                $row.Recommendation | Should -Be ''
                $row.Note | Should -Not -BeNullOrEmpty
                $row.Note | Should -Not -Match "`n"
                $row.Farm | Should -Be 'F'
                $row.Object | Should -Be 'All objects judged'
            }
        }

        It 'describes the largest object of the kind, with its thresholds, its unit and its basis' {
            $size = Get-Verified -Rows $rows -Limit 'ContentDatabaseSize'
            $size.Count | Should -Be 1
            $size[0].Value | Should -Be 41.5
            $size[0].Unit | Should -Be 'GB'
            $size[0].Warning | Should -Be 150
            $size[0].Failure | Should -Be 200
            $size[0].Note | Should -Be '3 content databases were judged for data size and none reaches its warning threshold; the largest is B with 41.5 GB (allocated), warning from 150 GB, failure above 200 GB.'
            $sites = Get-Verified -Rows $rows -Limit 'SiteCountPerDatabase'
            $sites[0].Value | Should -Be 300
            $sites[0].Unit | Should -Be ''
            $sites[0].Note | Should -Match 'the largest is B with 300,'
        }

        It 'says used when the used size was the one judged' {
            $used = @([PSCustomObject]@{ Name = 'DB'; SqlServer = 'SQL1'; UsedDataMB = 20 * 1024; Error = '' })
            $found = InModuleScope SPSWeather.Common -Parameters @{ S = (Get-SPSWeatherLimitSetting -Config @{}); F = (New-Fact -Databases @(New-Db)); U = $used } { param($S, $F, $U) @(Get-SPSLimitRow -Farm 'F' -Setting $S -Fact $F -UsedSize $U) }
            $size = Get-Verified -Rows $found -Limit 'ContentDatabaseSize'
            $size.Count | Should -Be 1
            $size[0].Note | Should -Match '20 GB \(used\)'
        }

        It 'uses the singular for one object, and no warning threshold wording when the kind has none' {
            $pool = Get-Verified -Rows $rows -Limit 'ApplicationPoolsPerServer'
            $pool[0].Note | Should -Match '^1 web server was judged'
            $pool[0].Value | Should -Be 4
            $search = Get-Verified -Rows $rows -Limit 'SearchTopology'
            $search[0].Warning | Should -BeNullOrEmpty
            $search[0].Failure | Should -Be 1
            $search[0].Note | Should -Match 'none exceeds its limit'
        }

        It 'has the columns of the rows of a finding, in the same order' {
            $found = Get-Rows -Fact (New-Fact -Databases @(New-Db)) -Sql @(New-Sql -DataGB 210)
            $finding = @($found | Where-Object -FilterScript { $_.Status -ne 'Verified' })[0]
            $finding.Status | Should -Be 'Failure'
            foreach ($row in $rows) { (@($row.PSObject.Properties.Name) -join ',') | Should -Be (@($finding.PSObject.Properties.Name) -join ',') }
            @($rows[0].PSObject.Properties.Name) | Should -Not -Contain 'Check'
            @($rows[0].PSObject.Properties.Name) | Should -Not -Contain 'Detail'
        }

        It 'is an OK row for the report: Get-SPSWeatherRowSeverity says ok' {
            foreach ($row in $rows) {
                InModuleScope SPSWeather.Common -Parameters @{ R = $row } { param($R) Get-SPSWeatherRowSeverity -Row $R } | Should -Be 'ok'
            }
        }
    }

    Context 'objects that warn or fail in the same kind' {
        It 'says Other objects judged for the ones that are under the threshold, with the largest of those' {
            $rows = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name 'A'), (New-Db -Name 'B'), (New-Db -Name 'C'))) -Sql @((New-Sql -Name 'A' -DataGB 160), (New-Sql -Name 'B' -DataGB 30), (New-Sql -Name 'C' -DataGB 70))
            @($rows | Where-Object -FilterScript { $_.Status -eq 'Warning' }).Count | Should -Be 1
            $verified = Get-Verified -Rows $rows -Limit 'ContentDatabaseSize'
            $verified.Count | Should -Be 1
            $verified[0].Object | Should -Be 'Other objects judged'
            $verified[0].Value | Should -Be 70
            $verified[0].Note | Should -Match '^2 other content databases were judged'
            $verified[0].Note | Should -Match 'the largest is C with 70 GB'
            $rows[-1].Status | Should -Be 'Verified' -Because 'the Verified rows come after the findings'
            $rows[0].Status | Should -Be 'Warning'
        }

        It 'gives no Verified row when every object of the kind has a finding' {
            $rows = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name 'A'), (New-Db -Name 'B'))) -Sql @((New-Sql -Name 'A' -DataGB 160), (New-Sql -Name 'B' -DataGB 210))
            @($rows | Where-Object -FilterScript { $_.Limit -eq 'ContentDatabaseSize' }).Count | Should -Be 2
            (Get-Verified -Rows $rows -Limit 'ContentDatabaseSize').Count | Should -Be 0
            (Get-Verified -Rows $rows -Limit 'SiteCountPerDatabase').Count | Should -Be 1 -Because 'another kind is judged on its own'
        }

        It 'gives no Verified row for a farm-level count that has a finding' {
            $rows = Get-Rows -Fact (New-Fact -WebApplications 21)
            (Get-Verified -Rows $rows -Limit 'WebApplicationsPerFarm').Count | Should -Be 0
            @($rows | Where-Object -FilterScript { $_.Limit -eq 'WebApplicationsPerFarm' -and $_.Status -eq 'Failure' }).Count | Should -Be 1
        }
    }

    Context 'what is not judged' {
        It 'gives no Verified row for a limit that is turned off, or for an exempt object' {
            $setting = Get-SPSWeatherLimitSetting -Config @{ Limits = @{ Disabled = @('ContentDatabaseSize', 'SearchTopology'); Exceptions = @(@{ Limit = 'SiteCountPerDatabase'; Object = 'DB'; Exempt = $true }) } }
            $rows = Get-Rows -Setting $setting -Fact (New-Fact -Databases @(New-Db)) -Sql @(New-Sql -DataGB 5) -Topology @([PSCustomObject]@{ ComponentHost = 'APP1'; ComponentName = 'CrawlComponent1' })
            (Get-Verified -Rows $rows -Limit 'ContentDatabaseSize').Count | Should -Be 0
            (Get-Verified -Rows $rows -Limit 'SearchTopology').Count | Should -Be 0
            (Get-Verified -Rows $rows -Limit 'SiteCountPerDatabase').Count | Should -Be 0
            (Get-Verified -Rows $rows -Limit 'ContentDatabasesPerFarm').Count | Should -Be 1
        }

        It 'does not judge a database whose size cannot be known' {
            $rows = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name 'A'), (New-Db -Name 'NOSIZE'))) -Sql @(New-Sql -Name 'A' -DataGB 8)
            $verified = Get-Verified -Rows $rows -Limit 'ContentDatabaseSize'
            $verified[0].Note | Should -Match '^1 content database was judged'
            $verified[0].Note | Should -Match 'it is A with 8 GB'
        }

        It 'gives none for a kind where no size is known at all' {
            (Get-Verified -Rows (Get-Rows -Fact (New-Fact -Databases @(New-Db))) -Limit 'ContentDatabaseSize').Count | Should -Be 0
        }

        It 'gives nothing from the farm facts when the fact is null or has an error, and still verifies the sections that do not depend on it' {
            $cache = @([PSCustomObject]@{ Server = 'WFE1'; Size = '1024' })
            $pools = @(1..3 | ForEach-Object { [PSCustomObject]@{ Server = 'WFE1'; ApplicationPool = "p$_" } })
            $topology = @([PSCustomObject]@{ ComponentHost = 'APP1'; ComponentName = 'CrawlComponent1' })
            foreach ($fact in @($null, [PSCustomObject]@{ Error = 'the farm is down' })) {
                $rows = Get-Rows -Fact $fact -Sql @(New-Sql -DataGB 5) -Cache $cache -Pools $pools -Topology $topology
                @($rows.Limit) | Should -Be @('ApplicationPoolsPerServer', 'DistributedCacheSize', 'SearchTopology')
            }
            (Get-Rows -Fact $null).Count | Should -Be 0
        }

        It 'does not judge an empty search topology' {
            (Get-Verified -Rows (Get-Rows -Fact $null -Topology @()) -Limit 'SearchTopology').Count | Should -Be 0
        }
    }

    Context 'the identity of the row' {
        It 'does not change from one run to the next when the counts and the values change' {
            $first = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name 'A'), (New-Db -Name 'B'))) -Sql @((New-Sql -Name 'A' -DataGB 5), (New-Sql -Name 'B' -DataGB 9)) -Pools @(1..3 | ForEach-Object { [PSCustomObject]@{ Server = 'WFE1'; ApplicationPool = "p$_" } })
            $second = Get-Rows -Fact (New-Fact -Databases @(1..7 | ForEach-Object { New-Db -Name "D$_" -Sites (20 + $_) })) -Sql @(1..7 | ForEach-Object { New-Sql -Name "D$_" -DataGB (20 + $_) }) -Pools @(1..9 | ForEach-Object { [PSCustomObject]@{ Server = 'WFE2'; ApplicationPool = "p$_" } })
            foreach ($limit in 'ContentDatabaseSize', 'SiteCountPerDatabase', 'ContentDatabasesPerFarm', 'ApplicationPoolsPerServer') {
                $a = (Get-Verified -Rows $first -Limit $limit)[0]
                $b = (Get-Verified -Rows $second -Limit $limit)[0]
                "$($a.Limit)|$($a.Object)" | Should -Be "$($b.Limit)|$($b.Object)"
                $a.Object | Should -Be 'All objects judged'
                $a.Value | Should -Not -Be $b.Value
            }
        }

        It 'keeps Other objects judged while one object of the kind warns, whatever its name' {
            foreach ($name in 'ARCHIVE', 'CONTENT_2') {
                $rows = Get-Rows -Fact (New-Fact -Databases @((New-Db -Name $name), (New-Db -Name 'OK'))) -Sql @((New-Sql -Name $name -DataGB 170), (New-Sql -Name 'OK' -DataGB 3))
                (Get-Verified -Rows $rows -Limit 'ContentDatabaseSize')[0].Object | Should -Be 'Other objects judged'
            }
        }

        It 'is the same for the cockpit as the identity of any limit row: Limit and Object' {
            $rows = Get-Rows -Fact (New-Fact -Databases @(New-Db)) -Sql @(New-Sql -DataGB 5)
            $identity = InModuleScope SPSWeather.Common -Parameters @{ R = (Get-Verified -Rows $rows -Limit 'ContentDatabaseSize')[0] } { param($R) Get-SPSWeatherItemIdentity -Section 'SPSLimitStatus' -Row $R }
            $identity.Id | Should -Be 'SPSLimitStatus|contentdatabasesize|all objects judged'
        }
    }
}

Describe 'Get-SPSLimitRow: what was not measured in full is not said to be fine' {
    It 'gives no Verified size for a database that uses Remote BLOB Storage, whose external BLOBs are not measured, and does not hide the others' {
        $rbs = [PSCustomObject]@{ Name = 'RBS'; SqlServer = 'SQL1'; SiteCount = 10; Rbs = $true }
        $rows = Get-Rows -Fact (New-Fact -Databases @($rbs, (New-Db -Name 'Plain'))) -Sql @((New-Sql -Name 'RBS' -DataGB 150), (New-Sql -Name 'Plain' -DataGB 2))
        $size = Get-Verified -Rows $rows -Limit 'ContentDatabaseSize'
        $size.Count | Should -Be 1
        $size[0].Note | Should -Match 'Plain'
        $size[0].Note | Should -Not -Match 'RBS'
        $size[0].Object | Should -Be 'Other objects judged'
    }

    It 'gives no Verified size at all when the only database uses Remote BLOB Storage, and still reports the sites of it' {
        $rbs = [PSCustomObject]@{ Name = 'RBS'; SqlServer = 'SQL1'; SiteCount = 10; Rbs = $true }
        $rows = Get-Rows -Fact (New-Fact -Databases @($rbs)) -Sql @((New-Sql -Name 'RBS' -DataGB 150))
        (Get-Verified -Rows $rows -Limit 'ContentDatabaseSize').Count | Should -Be 0
        (Get-Verified -Rows $rows -Limit 'SiteCountPerDatabase').Count | Should -Be 1
    }

    It 'still reports a database with Remote BLOB Storage that is over its threshold' {
        $rbs = [PSCustomObject]@{ Name = 'RBS'; SqlServer = 'SQL1'; SiteCount = 10; Rbs = $true }
        $rows = Get-Rows -Fact (New-Fact -Databases @($rbs)) -Sql @((New-Sql -Name 'RBS' -DataGB 250))
        @($rows | Where-Object { $_.Limit -eq 'ContentDatabaseSize' -and $_.Status -ne 'Verified' }).Count | Should -Be 1
    }

    It 'gives no Verified total for a search topology that could not be read, and still reports a limit that it already exceeds' {
        $unread = [PSCustomObject]@{ ComponentHost = 'Unreachable'; ComponentName = 'Search unavailable'; State = 'boom'; IsInfo = $false }
        $rows = Get-Rows -Fact $null -Topology @($unread)
        (Get-Verified -Rows $rows -Limit 'SearchTopology').Count | Should -Be 0
        $many = @(1..61 | ForEach-Object { [PSCustomObject]@{ ComponentHost = "APP$_"; ComponentName = "IndexComponent$_" } }) + @($unread)
        $over = Get-Rows -Fact $null -Topology $many
        @($over | Where-Object { $_.Limit -eq 'SearchTopology' -and $_.Status -eq 'Failure' }).Count | Should -BeGreaterThan 0
        @($over | Where-Object { $_.Limit -eq 'SearchTopology' -and $_.Object -like '*Unreachable*' }).Count | Should -Be 0
    }

    It 'does not count the placeholder of a web server that could not be read as one application pool, and does not verify that server' {
        $pools = @([PSCustomObject]@{ Server = 'WFE1'; ApplicationPool = 'Unreachable'; Status = ''; IsInfo = $false })
        (Get-Verified -Rows (Get-Rows -Pools $pools) -Limit 'ApplicationPoolsPerServer').Count | Should -Be 0
        $mixed = $pools + @([PSCustomObject]@{ Server = 'WFE2'; ApplicationPool = 'p1' })
        $verified = Get-Verified -Rows (Get-Rows -Pools $mixed) -Limit 'ApplicationPoolsPerServer'
        $verified.Count | Should -Be 1
        $verified[0].Note | Should -Match 'WFE2'
        $verified[0].Note | Should -Not -Match 'WFE1'
    }
}
