# Tests of the Verified rows of the Search crawl settings check: Get-SPSSearchCrawlRow says what it checked and found fine for a source
# that no check raised a finding for, and for each type of source that is within the limit. A check that is turned off never speaks for a
# source, and a finding that an exception drops is not a pass.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:now = [datetime]'2026-12-03T10:00:00'
    $script:columns = @('Farm', 'SearchService', 'ContentSource', 'Check', 'Detail', 'Recommendation', 'IsInfo')

    function script:New-Source {
        param(
            [string]$Name = 'Local SharePoint sites', [string]$Type = 'SharePoint', [string]$State = 'Idle', $Completed = $script:now.AddDays(-1),
            [bool]$Continuous = $false, [bool]$Incremental = $false, [string[]]$Start = @('https://sharepoint.contoso.com'), [string]$Service = 'SVCSearchService'
        )
        [PSCustomObject]@{
            SearchService = $Service; Name = $Name; Type = $Type; CrawlState = $State; CrawlStarted = $Completed; CrawlCompleted = $Completed
            ContinuousCrawl = $Continuous; IncrementalSchedule = $Incremental; FullSchedule = $false; StartAddresses = @($Start)
        }
    }
    function script:New-Fact {
        param($Sources = @(), [string[]]$WebApplicationUrls = @('https://sharepoint.contoso.com'))
        [PSCustomObject]@{ Farm = 'CONTENT'; Present = $true; Sources = @($Sources); WebApplicationUrls = @($WebApplicationUrls); Truncated = $false; Error = '' }
    }
    function script:Get-Rows {
        param($Fact, $Setting = $null)
        InModuleScope SPSWeather.Common -Parameters @{ Fact = $Fact; Setting = $Setting; Now = $script:now } {
            param($Fact, $Setting, $Now)
            if ($null -eq $Setting) { $Setting = Get-SPSWeatherSearchCrawlSetting -Config $null }
            @(Get-SPSSearchCrawlRow -Farm 'CONTENT' -Setting $Setting -Fact $Fact -Now $Now)
        }
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ Row = $Row } { param($Row) Get-SPSWeatherRowSeverity -Row $Row }
    }
    function script:Get-Setting { param($Block) Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = $Block } }
    # The rows of one content source (or of one type: 'type SharePoint')
    function script:Select-Source { param($Rows, [string]$Name) @($Rows | Where-Object { $_.ContentSource -eq $Name }) }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSearchCrawlRow Verified: the row' {
    It 'has the same columns as the other rows, the Verified check, no recommendation, and counts as OK' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true))
        $rows.Count | Should -Be 2
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be $columns
            $row.Farm | Should -Be 'CONTENT'
            $row.SearchService | Should -Be 'SVCSearchService'
            $row.Check | Should -Be 'Verified'
            $row.IsInfo | Should -BeTrue
            $row.Recommendation | Should -BeOfType [System.String]
            $row.Recommendation | Should -BeExactly ''
            (Get-Severity -Row $row) | Should -Be 'ok'
        }
    }

    It 'says in plain words what was checked, for a source with continuous crawl' {
        $row = (Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true))) -Name 'Local SharePoint sites')[0]
        $row.Detail | Should -BeExactly 'This source has continuous crawl on, which keeps it up to date.'
    }

    It 'says so for a source with continuous crawl whose last crawl is old: that date does not follow a continuous crawl' {
        $source = New-Source -Continuous $true -Completed ([datetime]'2026-09-28T13:04:00')
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source))) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'last crawl'
    }

    It 'says the date of the last crawl for a fresh idle source, with the days allowed' {
        $source = New-Source -Incremental $true
        $setting = Get-Setting @{ Disabled = @('ContinuousCrawlOff'); StaleAfterDays = 10 }
        $row = (Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source)) -Setting $setting) -Name 'Local SharePoint sites')[0]
        $row.Detail | Should -BeExactly 'This source has an incremental crawl schedule and finished its last crawl on 2026-12-02, 1 days ago (within the 10 days allowed).'
    }

    It 'speaks of the last crawl only, for the People source, which has no schedule check' {
        $people = New-Source -Name 'SharePoint Profiles' -Incremental $true -Start @('sps3s://sharepoint.contoso.com')
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($people))) -Name 'SharePoint Profiles'
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'This source finished its last crawl on 2026-12-02, 1 days ago (within the 7 days allowed).'
    }

    It 'speaks of continuous crawl only, for a source that is not a SharePoint sites source' {
        $files = New-Source -Name 'Shares' -Type 'File' -Continuous $true -Start @('\\files\share')
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($files))) -Name 'Shares'
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'This source uses continuous crawl, which keeps it up to date.'
    }

    It 'gives the same row each time, so that the run does not change' {
        $fact = New-Fact -Sources @((New-Source -Continuous $true), (New-Source -Name 'SharePoint Profiles' -Start @('sps3://sharepoint.contoso.com')))
        $first = ConvertTo-Json -InputObject (Get-Rows -Fact $fact) -Depth 4
        $second = ConvertTo-Json -InputObject (Get-Rows -Fact $fact) -Depth 4
        $second | Should -BeExactly $first
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: a source with a finding, or that was not judged, is not verified' {
    It 'gives no Verified row for a stale source: the finding is the answer' {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @('https://extranet.fabrikam.com')
        $setting = Get-Setting @{ Disabled = @('ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source)) -Setting $setting) -Name 'Local SharePoint sites'
        @($rows.Check) | Should -Be @('StaleCrawl')
    }

    It 'gives no Verified row for a stale People source' {
        $people = New-Source -Name 'SharePoint Profiles' -Completed ([datetime]'2026-09-28T13:04:00') -Start @('sps3s://sharepoint.contoso.com')
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($people))) -Name 'SharePoint Profiles'
        @($rows.Check) | Should -Be @('StaleCrawl')
    }

    It 'gives no Verified row for a source that never finished a crawl (<Name>)' -ForEach @(
        @{ Name = 'no date'; Completed = $null }
        @{ Name = 'the empty date of SharePoint'; Completed = [datetime]::MinValue }
    ) {
        $source = New-Source -Continuous $false -Incremental $true -Completed $Completed
        $setting = Get-Setting @{ Disabled = @('ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source)) -Setting $setting) -Name 'Local SharePoint sites'
        @($rows.Check) | Should -Be @('StaleCrawl')
    }

    It 'gives no Verified row for a sites source with neither continuous crawl nor a schedule' {
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source))) -Name 'Local SharePoint sites'
        @($rows.Check) | Should -Be @('NoCrawlSchedule')
    }

    It 'gives no Verified row for a sites source with an incremental schedule: it has the ContinuousCrawlOff information' {
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source -Incremental $true))) -Name 'Local SharePoint sites'
        @($rows.Check) | Should -Be @('ContinuousCrawlOff')
    }

    It 'does not judge the last crawl of a source whose crawl is running (<State>): its row has no word about it' -ForEach @(
        @{ State = 'CrawlingIncremental' }
        @{ State = 'CrawlingFull' }
        @{ State = 'CrawlStarting' }
        @{ State = 'Completing' }
        @{ State = '' }
    ) {
        $source = New-Source -Incremental $true -State $State -Completed ([datetime]'2026-09-28T13:04:00')
        $setting = Get-Setting @{ Disabled = @('ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source)) -Setting $setting) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -BeExactly 'This source has an incremental crawl schedule.'
    }

    It 'gives no row for a People source whose crawl is running: nothing was judged' {
        $people = New-Source -Name 'SharePoint Profiles' -State 'CrawlingIncremental' -Completed ([datetime]'2026-09-28T13:04:00') -Start @('sps3s://sharepoint.contoso.com')
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($people))) -Name 'SharePoint Profiles').Count | Should -Be 0
    }

    It 'gives no Verified row for a source that is not a sites source and whose crawl is running' {
        $files = New-Source -Name 'Shares' -Type 'File' -State 'CrawlingFull' -Start @('\\files\share')
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($files))) -Name 'Shares').Count | Should -Be 0
    }

    It 'gives no Verified row for a source whose start addresses could not be read, except for the last crawl' {
        $unknown = New-Source -Name 'SharePoint Profiles' -Start @()
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($unknown))) -Name 'SharePoint Profiles'
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'schedule|continuous'
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: a check that is turned off never says its subject is fine' {
    BeforeAll {
        $script:fresh = New-Fact -Sources @(New-Source -Incremental $true)
    }

    It 'says both things when the checks are on (ContinuousCrawlOff is off, so that the source has no finding)' {
        $setting = Get-Setting @{ Disabled = @('ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fresh -Setting $setting) -Name 'Local SharePoint sites'
        $rows[0].Detail | Should -Match 'incremental crawl schedule'
        $rows[0].Detail | Should -Match 'finished its last crawl'
    }

    It 'says nothing about the schedule when NoCrawlSchedule is turned off' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule', 'ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fresh -Setting $setting) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'This source finished its last crawl on 2026-12-02, 1 days ago (within the 7 days allowed).'
    }

    It 'does not say that a source with no schedule has one when NoCrawlSchedule is turned off' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source)) -Setting $setting) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'schedule|continuous'
    }

    It 'says nothing about the last crawl when StaleCrawl is turned off' {
        $setting = Get-Setting @{ Disabled = @('StaleCrawl', 'ContinuousCrawlOff') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fresh -Setting $setting) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'This source has an incremental crawl schedule.'
    }

    It 'says nothing about the continuous crawl keeping the source up to date when StaleCrawl is turned off' {
        $setting = Get-Setting @{ Disabled = @('StaleCrawl') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true)) -Setting $setting) -Name 'Local SharePoint sites'
        $rows[0].Detail | Should -BeExactly 'This source has continuous crawl on.'
    }

    It 'says nothing about the schedule of a continuous source when NoCrawlSchedule is turned off' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule') }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true)) -Setting $setting) -Name 'Local SharePoint sites'
        $rows[0].Detail | Should -BeExactly 'This source uses continuous crawl, which keeps it up to date.'
    }

    It 'gives no row for a source that no enabled check judged (the three checks of the source turned off)' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl') }
        foreach ($source in @((New-Source -Incremental $true), (New-Source), (New-Source -Continuous $true))) {
            @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($source)) -Setting $setting) -Name 'Local SharePoint sites').Count | Should -Be 0
        }
    }

    It 'gives no row at all when every check is turned off' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl', 'TooManyContentSources') }
        @(Get-Rows -Fact (New-Fact -Sources @((New-Source -Continuous $true), (New-Source -Name 'Other' -Incremental $true))) -Setting $setting).Count | Should -Be 0
    }

    It 'gives no row for the type when TooManyContentSources is turned off' {
        $setting = Get-Setting @{ Disabled = @('TooManyContentSources') }
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true)) -Setting $setting) -Name 'type SharePoint').Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: an exception is not a pass' {
    It 'gives no row for a source whose finding an exception drops (<Check>)' -ForEach @(
        @{ Check = 'NoCrawlSchedule'; Source = { New-Source }; Setting = @{ Disabled = @() } }
        @{ Check = 'ContinuousCrawlOff'; Source = { New-Source -Incremental $true }; Setting = @{ Disabled = @() } }
        @{ Check = 'StaleCrawl'; Source = { New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') }; Setting = @{ Disabled = @('ContinuousCrawlOff') } }
    ) {
        $block = @{ Disabled = $Setting.Disabled; Exceptions = @(@{ Check = $Check; Source = 'local sharepoint SITES' }) }
        [array]$rows = Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @(& $Source)) -Setting (Get-Setting $block)) -Name 'Local SharePoint sites'
        $rows.Count | Should -Be 0
    }

    It 'gives no row for a People source whose stale crawl an exception drops' {
        $people = New-Source -Name 'SharePoint Profiles' -Completed ([datetime]'2026-09-28T13:04:00') -Start @('sps3s://sharepoint.contoso.com')
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'StaleCrawl'; Source = 'SharePoint Profiles' }) }
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($people)) -Setting $setting) -Name 'SharePoint Profiles').Count | Should -Be 0
    }

    It 'still verifies another source, and a source of the same name in another Search service application' {
        $a = New-Source -Name 'Sites' -Service 'SearchA'
        $b = New-Source -Name 'Sites' -Service 'SearchB' -Continuous $true
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Sites' }) }
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($a, $b)) -Setting $setting
        @($rows | Where-Object { $_.Check -eq 'Verified' -and $_.ContentSource -eq 'Sites' } | ForEach-Object { $_.SearchService }) | Should -Be @('SearchB')
    }

    It 'does not verify the type when an exception takes a source out of the count that was over the limit' {
        $fact = New-Fact -Sources @((New-Source -Name 'Sites' -Continuous $true), (New-Source -Name 'Extranet' -Continuous $true))
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'TooManyContentSources'; Source = 'Extranet' }) }
        @(Select-Source -Rows (Get-Rows -Fact $fact -Setting $setting) -Name 'type SharePoint').Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: TooManyContentSources' {
    It 'says how many sources of a type there are, within the limit' {
        $fact = New-Fact -Sources @((New-Source -Name 'S1' -Continuous $true), (New-Source -Name 'S2' -Continuous $true))
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fact -Setting (Get-Setting @{ MaxContentSourcesPerType = 3 })) -Name 'type SharePoint'
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].SearchService | Should -Be 'SVCSearchService'
        $rows[0].Detail | Should -BeExactly 'There are 2 content sources of type SharePoint, within the limit of 3.'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -BeExactly ''
        (Get-Severity -Row $rows[0]) | Should -Be 'ok'
    }

    It 'is within the limit at the limit, and says it for a single source in the singular' {
        $two = New-Fact -Sources @((New-Source -Name 'S1' -Continuous $true), (New-Source -Name 'S2' -Continuous $true))
        (Select-Source -Rows (Get-Rows -Fact $two -Setting (Get-Setting @{ MaxContentSourcesPerType = 2 })) -Name 'type SharePoint')[0].Detail |
            Should -BeExactly 'There are 2 content sources of type SharePoint, within the limit of 2.'
        $one = New-Fact -Sources @(New-Source -Continuous $true)
        (Select-Source -Rows (Get-Rows -Fact $one) -Name 'type SharePoint')[0].Detail | Should -BeExactly 'There is 1 content source of type SharePoint, within the limit of 1.'
    }

    It 'gives the finding and no Verified row for a type that is over the limit' {
        $fact = New-Fact -Sources @((New-Source -Name 'S1' -Continuous $true), (New-Source -Name 'S2' -Continuous $true))
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fact) -Name 'type SharePoint'
        @($rows.Check) | Should -Be @('TooManyContentSources')
    }

    It 'does not count the People source' {
        $fact = New-Fact -Sources @((New-Source -Name 'Sites' -Continuous $true), (New-Source -Name 'SharePoint Profiles' -Start @('sps3s://sharepoint.contoso.com')))
        [array]$rows = Select-Source -Rows (Get-Rows -Fact $fact) -Name 'type SharePoint'
        $rows[0].Detail | Should -Match '^There is 1 content source'
    }

    It 'does not say that the type is within its limit when a source of that type has no start address that could be read: the count is not whole' {
        $fact = New-Fact -Sources @((New-Source -Name 'Sites' -Continuous $true), (New-Source -Name 'Unknown' -Start @()))
        @(Select-Source -Rows (Get-Rows -Fact $fact) -Name 'type SharePoint').Count | Should -Be 0
    }

    It 'gives no row for a type that only has the People source' {
        $people = New-Source -Name 'SharePoint Profiles' -Start @('sps3s://sharepoint.contoso.com')
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @($people))) -Name 'type SharePoint').Count | Should -Be 0
    }

    It 'judges each type and each Search service application apart' {
        $fact = New-Fact -Sources @(
            (New-Source -Name 'S1' -Continuous $true -Service 'SearchA'), (New-Source -Name 'S2' -Continuous $true -Service 'SearchA'),
            (New-Source -Name 'S3' -Continuous $true -Service 'SearchB'),
            (New-Source -Name 'Shares' -Type 'File' -Start @('\\files\share') -Service 'SearchB'))
        [array]$rows = Get-Rows -Fact $fact
        $ofType = @($rows | Where-Object { $_.ContentSource -like 'type *' } | Sort-Object -Property SearchService, ContentSource)
        @($ofType | ForEach-Object { "$($_.SearchService)|$($_.ContentSource)|$($_.Check)" }) | Should -Be @(
            'SearchA|type SharePoint|TooManyContentSources', 'SearchB|type File|Verified', 'SearchB|type SharePoint|Verified')
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: the identity and the order of the rows' {
    It 'gives one row for each Search service application and content source, so that the cockpit tells them apart' {
        $fact = New-Fact -Sources @(
            (New-Source -Name 'Sites' -Continuous $true -Service 'SearchA'), (New-Source -Name 'Sites' -Continuous $true -Service 'SearchB'),
            (New-Source -Name 'SITES' -Continuous $true -Service 'SearchB'),
            (New-Source -Name 'SharePoint Profiles' -Start @('sps3s://sharepoint.contoso.com') -Service 'SearchA'))
        $setting = Get-Setting @{ MaxContentSourcesPerType = 5 }
        [array]$rows = Get-Rows -Fact $fact -Setting $setting
        $keys = @($rows | ForEach-Object { "$($_.Check)|$($_.SearchService)|$($_.ContentSource)".ToLowerInvariant() })
        @($keys | Select-Object -Unique).Count | Should -Be $keys.Count
        $verified = @($rows | Where-Object { $_.Check -eq 'Verified' } | ForEach-Object { "$($_.SearchService)|$($_.ContentSource)".ToLowerInvariant() })
        @($verified | Select-Object -Unique).Count | Should -Be $verified.Count
        $verified | Should -Contain 'searcha|sites'
        $verified | Should -Contain 'searchb|sites'
    }

    It 'sorts failures first, then warnings with a recommendation, then the fine rows, the Verified rows after the information ones' {
        $fact = New-Fact -Sources @(
            (New-Source -Name 'Failing' -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00')),
            (New-Source -Name 'Warning' -Start @('https://warning.fabrikam.com')),
            (New-Source -Name 'Information' -Incremental $true -Start @('https://information.fabrikam.com')),
            (New-Source -Name 'Fine' -Continuous $true -Start @('https://fine.fabrikam.com')))
        $setting = Get-Setting @{ MaxContentSourcesPerType = 10; Disabled = @() }
        [array]$rows = Get-Rows -Fact $fact -Setting $setting
        @($rows | ForEach-Object { "$($_.Check)|$($_.ContentSource)" }) | Should -Be @(
            'StaleCrawl|Failing', 'NoCrawlSchedule|Warning', 'ContinuousCrawlOff|Failing', 'ContinuousCrawlOff|Information', 'Verified|Fine', 'Verified|type SharePoint')
        @($rows | ForEach-Object { Get-Severity -Row $_ }) | Should -Be @('fail', 'warn', 'ok', 'ok', 'ok', 'ok')
    }
}

Describe 'Get-SPSSearchCrawlRow Verified: a count that is not whole is not a pass' {
    It 'gives no Verified row for the type when the sources were read in part, and still verifies each source that was read' {
        $fact = New-Fact -Sources @((New-Source -Continuous $true))
        $fact.Truncated = $true
        $rows = Get-Rows -Fact $fact
        @(Select-Source -Rows $rows -Name 'type SharePoint').Count | Should -Be 0
        @(Select-Source -Rows $rows -Name 'Local SharePoint sites').Count | Should -Be 1
    }

    It 'gives no Verified row for the type when a source of that type has no start address that could be read, and verifies the sources that were read' {
        $fact = New-Fact -Sources @((New-Source -Continuous $true), (New-Source -Name 'Unknown' -Start @()))
        $rows = Get-Rows -Fact $fact
        @(Select-Source -Rows $rows -Name 'type SharePoint').Count | Should -Be 0
        @(Select-Source -Rows $rows -Name 'Local SharePoint sites').Count | Should -Be 1
    }

    It 'still verifies the type when the source with no readable start address is of another type' {
        $fact = New-Fact -Sources @((New-Source -Continuous $true), (New-Source -Name 'Other' -Type 'File' -Start @()))
        @(Select-Source -Rows (Get-Rows -Fact $fact) -Name 'type SharePoint').Count | Should -Be 1
    }

    It 'still verifies the type of a complete read' {
        @(Select-Source -Rows (Get-Rows -Fact (New-Fact -Sources @((New-Source -Continuous $true)))) -Name 'type SharePoint').Count | Should -Be 1
    }
}
