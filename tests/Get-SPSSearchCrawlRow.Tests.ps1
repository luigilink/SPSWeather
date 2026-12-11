# Tests of the judge of the Search crawl settings check (#161): Get-SPSSearchCrawlRow. It is pure, so every case is a fake fact: continuous crawl
# on, incremental schedule only, neither, a stale crawl, a crawl that is running, the People source, several sources of the same type, a
# farm with no Search service application and a configuration that could not be read. The Verified rows are tested in
# Get-SPSSearchCrawlRow.Verified.Tests.ps1; here a healthy farm gives the Verified rows and nothing else.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:now = [datetime]'2026-12-03T10:00:00'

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
        param($Sources = @(), [string[]]$WebApplicationUrls = @('https://sharepoint.contoso.com'), [string]$Error = '', [bool]$Present = $true)
        [PSCustomObject]@{ Farm = 'CONTENT'; Present = $Present; Sources = @($Sources); WebApplicationUrls = @($WebApplicationUrls); Truncated = $false; Error = $Error }
    }
    function script:Get-Rows {
        param($Fact, $Setting = $null, [string]$Farm = 'CONTENT')
        $found = InModuleScope SPSWeather.Common -Parameters @{ Fact = $Fact; Setting = $Setting; Farm = $Farm; Now = $script:now } {
            param($Fact, $Setting, $Farm, $Now)
            if ($null -eq $Setting) { $Setting = Get-SPSWeatherSearchCrawlSetting -Config $null }
            @(Get-SPSSearchCrawlRow -Farm $Farm -Setting $Setting -Fact $Fact -Now $Now)
        }
        $found
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ Row = $Row } { param($Row) Get-SPSWeatherRowSeverity -Row $Row }
    }
    function script:Get-Setting { param($Block) Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = $Block } }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSearchCrawlRow: a farm that is compliant' {
    It 'gives only Verified rows for the lab farm as it was read: continuous crawl on the sites source, an incremental and a full schedule on the People source' {
        $sites = New-Source -Name 'Local SharePoint sites' -Continuous $true -Completed ([datetime]'2026-09-28T13:04:02') -Start @('https://sharepoint.contoso.com/')
        $people = New-Source -Name 'SharePoint Profiles' -Incremental $true -Completed ([datetime]'2026-12-03T14:57:20') -Start @('sps3s://sharepoint.contoso.com/')
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($sites, $people))
        $rows.Count | Should -Be 3
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @($rows | ForEach-Object { $_.ContentSource } | Sort-Object) | Should -Be @('Local SharePoint sites', 'SharePoint Profiles', 'type SharePoint')
    }

    It 'gives no finding for a source with continuous crawl that is not stale, so that the run does not change' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true))
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @($rows | Where-Object { $_.ContentSource -eq 'Local SharePoint sites' }).Count | Should -Be 1
    }

    It 'gives no finding for a source with continuous crawl whose last crawl is old: that date does not follow a continuous crawl' {
        $source = New-Source -Continuous $true -Completed ([datetime]'2026-09-28T13:04:00')
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($source))
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
    }

    It 'gives no Verified row for a fresh source with an incremental schedule, but an information row about the continuous crawl' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Incremental $true))
        $ofSource = @($rows | Where-Object { $_.ContentSource -eq 'Local SharePoint sites' })
        $ofSource.Count | Should -Be 1
        $ofSource[0].Check | Should -Be 'ContinuousCrawlOff'
    }
}

Describe 'Get-SPSSearchCrawlRow: NoCrawlSchedule and ContinuousCrawlOff' {
    It 'warns for a SharePoint sites source with neither continuous crawl nor an incremental schedule, and does not verify it' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source)) | Where-Object { $_.ContentSource -eq 'Local SharePoint sites' }
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NoCrawlSchedule'
        $rows[0].ContentSource | Should -Be 'Local SharePoint sites'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -Match 'Enable Continuous Crawls'
        (Get-Severity -Row $rows[0]) | Should -Be 'warn'
    }

    It 'reports ContinuousCrawlOff for information: no recommendation, so that it is not a warning' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Incremental $true))
        $rows[0].Check | Should -Be 'ContinuousCrawlOff'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -BeNullOrEmpty
        (Get-Severity -Row $rows[0]) | Should -Be 'ok'
    }

    It 'raises no finding when the continuous crawl is on, whether there is an incremental schedule or not' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Continuous $true -Incremental $true))
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
    }

    It 'leaves out a source that is not a SharePoint sites source (<Type>)' -ForEach @(
        @{ Type = 'Web' }
        @{ Type = 'File' }
        @{ Type = 'Exchange' }
    ) {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Name 'Other' -Type $Type -Start @('\\files\share')))
        @($rows | Where-Object { $_.Check -in 'NoCrawlSchedule', 'ContinuousCrawlOff' }).Count | Should -Be 0
    }

    It 'leaves the People source out: continuous crawl does not apply to it, so its Verified row only speaks of the last crawl' {
        $people = New-Source -Name 'SharePoint Profiles' -Start @('sps3s://sharepoint.contoso.com')
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($people))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'schedule|continuous'
    }

    It 'does not judge the schedule of a source whose start addresses could not be read: it may be the People source' {
        $unknown = New-Source -Name 'SharePoint Profiles' -Start @()
        @(Get-Rows -Fact (New-Fact -Sources @($unknown)) | Where-Object { $_.Check -in 'NoCrawlSchedule', 'ContinuousCrawlOff' }).Count | Should -Be 0
        $unknown = New-Source -Name 'SharePoint Profiles' -Start @() -Incremental $true
        @(Get-Rows -Fact (New-Fact -Sources @($unknown)) | Where-Object { $_.Check -in 'NoCrawlSchedule', 'ContinuousCrawlOff' }).Count | Should -Be 0
    }

    It 'matches the type of the source without regard to case' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(New-Source -Type 'sharepoint'))
        $rows[0].Check | Should -Be 'NoCrawlSchedule'
    }
}

Describe 'Get-SPSSearchCrawlRow: StaleCrawl' {
    It 'warns for a source whose last crawl is older than StaleAfterDays and that is idle' {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-11-20T08:00:00') -Start @('https://extranet.fabrikam.com')
        $rows = @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' })
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match '2026-11-20'
        $rows[0].Detail | Should -Match '13 days ago'
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'is not stale at the limit and is stale just after it (StaleAfterDays 7)' {
        $atLimit = New-Source -Incremental $true -Completed $script:now.AddDays(-7)
        $past = New-Source -Incremental $true -Completed $script:now.AddDays(-7).AddMinutes(-1)
        @(Get-Rows -Fact (New-Fact -Sources @($atLimit)) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 0
        @(Get-Rows -Fact (New-Fact -Sources @($past)) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 1
    }

    It 'follows StaleAfterDays of the configuration' {
        $source = New-Source -Incremental $true -Completed $script:now.AddDays(-10)
        @(Get-Rows -Fact (New-Fact -Sources @($source)) -Setting (Get-Setting @{ StaleAfterDays = 30 }) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 0
        @(Get-Rows -Fact (New-Fact -Sources @($source)) -Setting (Get-Setting @{ StaleAfterDays = 3 }) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 1
    }

    It 'says nothing for a source whose crawl is running (<State>), however old the last one is' -ForEach @(
        @{ State = 'CrawlingIncremental' }
        @{ State = 'CrawlingFull' }
        @{ State = 'CrawlStarting' }
        @{ State = 'CrawlResuming' }
        @{ State = 'Completing' }
    ) {
        $source = New-Source -Incremental $true -State $State -Completed ([datetime]'2026-09-28T13:04:00')
        @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 0
    }

    It 'judges a paused crawl as a crawl that is not running' {
        $source = New-Source -Incremental $true -State 'CrawlPaused' -Completed ([datetime]'2026-09-28T13:04:00')
        @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 1
    }

    It 'says nothing when the state of the crawl is not known, since a crawl may be running' {
        $source = New-Source -Incremental $true -State '' -Completed ([datetime]'2026-09-28T13:04:00')
        @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 0
    }

    It 'reports a source that never finished a crawl (<Name>)' -ForEach @(
        @{ Name = 'no date'; Completed = $null }
        @{ Name = 'the empty date of SharePoint'; Completed = [datetime]::MinValue }
    ) {
        $source = New-Source -Incremental $true -Completed $Completed
        $rows = @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' })
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match 'never finished a crawl'
    }

    It 'is a failure for the source that holds the URL of a web application, a warning for another' {
        $holds = New-Source -Name 'Local SharePoint sites' -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00')
        $other = New-Source -Name 'Extranet' -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @('https://extranet.fabrikam.com')
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($holds, $other))
        $failure = @($rows | Where-Object { $_.Check -eq 'StaleCrawl' -and $_.ContentSource -eq 'Local SharePoint sites' })[0]
        $warning = @($rows | Where-Object { $_.Check -eq 'StaleCrawl' -and $_.ContentSource -eq 'Extranet' })[0]
        $failure.IsInfo | Should -BeFalse
        (Get-Severity -Row $failure) | Should -Be 'fail'
        $failure.Detail | Should -Match 'web application'
        $warning.IsInfo | Should -BeTrue
        (Get-Severity -Row $warning) | Should -Be 'warn'
    }

    It 'holds a web application URL for a start address that is the URL, with a slash, or under it, without regard to case (<Address>)' -ForEach @(
        @{ Address = 'https://sharepoint.contoso.com' }
        @{ Address = 'HTTPS://SharePoint.Contoso.com/' }
        @{ Address = 'https://sharepoint.contoso.com/sites/hr' }
    ) {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @($Address)
        $row = @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' })[0]
        $row.IsInfo | Should -BeFalse
    }

    It 'does not take for a web application URL an address that only starts like it, or a web application of another host (<Address>)' -ForEach @(
        @{ Address = 'https://sharepoint.contoso.com.evil.example' }
        @{ Address = 'https://sharepoint.contoso.comX/sites' }
        @{ Address = 'http://sharepoint.contoso.com' }
        @{ Address = 'https://other.contoso.com' }
    ) {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @($Address)
        $row = @(Get-Rows -Fact (New-Fact -Sources @($source)) | Where-Object { $_.Check -eq 'StaleCrawl' })[0]
        $row.IsInfo | Should -BeTrue
    }

    It 'takes the URL of any zone of a web application' {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @('https://intranet.contoso.com')
        $fact = New-Fact -Sources @($source) -WebApplicationUrls @('https://sharepoint.contoso.com', 'https://intranet.contoso.com')
        @(Get-Rows -Fact $fact | Where-Object { $_.Check -eq 'StaleCrawl' })[0].IsInfo | Should -BeFalse
    }

    It 'judges the People source for a stale crawl, as a warning' {
        $people = New-Source -Name 'SharePoint Profiles' -Completed ([datetime]'2026-09-28T13:04:00') -Start @('sps3s://sharepoint.contoso.com')
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @($people))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'StaleCrawl'
        $rows[0].IsInfo | Should -BeTrue
    }
}

Describe 'Get-SPSSearchCrawlRow: TooManyContentSources' {
    It 'warns for two sources of the same type, and lists them with the legitimate reasons for several' {
        $rows = @(Get-Rows -Fact (New-Fact -Sources @(
                    (New-Source -Name 'Local SharePoint sites' -Continuous $true), (New-Source -Name 'Extranet' -Continuous $true -Start @('https://extranet.fabrikam.com')))) | Where-Object { $_.Check -eq 'TooManyContentSources' })
        $rows.Count | Should -Be 1
        $rows[0].ContentSource | Should -Be 'type SharePoint'
        $rows[0].Detail | Should -Match 'There are 2 content sources of type SharePoint: Extranet, Local SharePoint sites'
        $rows[0].Recommendation | Should -Match 'another type of content, another crawl schedule or priority'
        $rows[0].IsInfo | Should -BeTrue
        (Get-Severity -Row $rows[0]) | Should -Be 'warn'
    }

    It 'leaves the People source out of the count: a sites source and the People source are not too many' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(
                (New-Source -Name 'Local SharePoint sites' -Continuous $true),
                (New-Source -Name 'SharePoint Profiles' -Start @('sps3s://sharepoint.contoso.com'))))
        @($rows | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
    }

    It 'counts a source that has the People address and another address, which is not the People source' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(
                (New-Source -Name 'A' -Continuous $true),
                (New-Source -Name 'B' -Continuous $true -Start @('sps3://sharepoint.contoso.com', 'https://sharepoint.contoso.com/sites/x'))))
        @($rows | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 1
    }

    It 'counts the sources of each type apart: a SharePoint source and a file share source are not too many' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(
                (New-Source -Name 'Sites' -Continuous $true),
                (New-Source -Name 'Shares' -Type 'File' -Start @('\\files\share'))))
        @($rows | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
    }

    It 'gives one row for each type that has too many' {
        [array]$rows = Get-Rows -Fact (New-Fact -Sources @(
                (New-Source -Name 'S1' -Continuous $true), (New-Source -Name 'S2' -Continuous $true),
                (New-Source -Name 'F1' -Type 'File' -Start @('\\a\b')), (New-Source -Name 'F2' -Type 'File' -Start @('\\c\d'))))
        @($rows | Where-Object { $_.Check -eq 'TooManyContentSources' } | ForEach-Object { $_.ContentSource } | Sort-Object) | Should -Be @('type File', 'type SharePoint')
    }

    It 'follows MaxContentSourcesPerType of the configuration' {
        $fact = New-Fact -Sources @((New-Source -Name 'S1' -Continuous $true), (New-Source -Name 'S2' -Continuous $true), (New-Source -Name 'S3' -Continuous $true))
        @(Get-Rows -Fact $fact -Setting (Get-Setting @{ MaxContentSourcesPerType = 3 }) | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
        @(Get-Rows -Fact $fact -Setting (Get-Setting @{ MaxContentSourcesPerType = 2 }) | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 1
    }

    It 'leaves out of the count a source that an exception names, so that it can be a deliberate one' {
        $fact = New-Fact -Sources @((New-Source -Name 'Sites' -Continuous $true), (New-Source -Name 'Extranet' -Continuous $true))
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'TooManyContentSources'; Source = 'extranet' }) }
        [array]$rows = Get-Rows -Fact $fact -Setting $setting
        @($rows | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
        @($rows | Where-Object { $_.ContentSource -eq 'type SharePoint' }).Count | Should -Be 0
    }

    It 'leaves out of the count a source whose start addresses could not be read' {
        $fact = New-Fact -Sources @((New-Source -Name 'Sites' -Continuous $true), (New-Source -Name 'Unknown' -Continuous $true -Start @()))
        @(Get-Rows -Fact $fact | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlRow: nothing to judge, or nothing that could be read' {
    It 'judges each Search service application apart: the same source name in two of them gives two rows, told apart by the service' {
        $a = New-Source -Name 'Local SharePoint sites' -Service 'SearchA'
        $b = New-Source -Name 'Local SharePoint sites' -Service 'SearchB'
        $rows = @(Get-Rows -Fact (New-Fact -Sources @($a, $b)) | Where-Object { $_.Check -eq 'NoCrawlSchedule' })
        @($rows | ForEach-Object { $_.SearchService } | Sort-Object) | Should -Be @('SearchA', 'SearchB')
    }

    It 'counts the sources of a type for each Search service application, not for the farm' {
        $apart = @((New-Source -Name 'S1' -Continuous $true -Service 'SearchA'), (New-Source -Name 'S2' -Continuous $true -Service 'SearchB'))
        @(Get-Rows -Fact (New-Fact -Sources $apart) | Where-Object { $_.Check -eq 'TooManyContentSources' }).Count | Should -Be 0
        $together = @((New-Source -Name 'S1' -Continuous $true -Service 'SearchA'), (New-Source -Name 'S2' -Continuous $true -Service 'SearchA'), (New-Source -Name 'S3' -Continuous $true -Service 'SearchB'))
        $rows = @(Get-Rows -Fact (New-Fact -Sources $together) | Where-Object { $_.Check -eq 'TooManyContentSources' })
        $rows.Count | Should -Be 1
        $rows[0].SearchService | Should -Be 'SearchA'
    }
    It 'adds nothing for a farm with no Search service application' {
        @(Get-Rows -Fact (New-Fact -Present $false)).Count | Should -Be 0
    }

    It 'adds nothing without a fact' {
        @(Get-Rows -Fact $null).Count | Should -Be 0
    }

    It 'adds nothing for a Search service application with no content source' {
        @(Get-Rows -Fact (New-Fact -Sources @())).Count | Should -Be 0
    }

    It 'gives one NotChecked row when the configuration could not be read: neither a finding nor a clean result' {
        [array]$rows = Get-Rows -Fact (New-Fact -Error 'Login failed for user')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'could not be read \(Login failed for user\).*not done'
        $rows[0].IsInfo | Should -BeTrue
        (Get-Severity -Row $rows[0]) | Should -Be 'warn'
        $rows[0].Recommendation | Should -Match 'not a finding about the crawl'
    }

    It 'gives the NotChecked row even when nothing is present, and no other row, whatever the sources say' {
        $fact = New-Fact -Present $false -Error 'no answer' -Sources @(New-Source)
        [array]$rows = Get-Rows -Fact $fact
        @($rows.Check) | Should -Be @('NotChecked')
    }

    It 'gives the NotChecked row even when every check is off, since it is not a check' {
        $setting = Get-Setting @{ Disabled = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl', 'TooManyContentSources') }
        @(Get-Rows -Fact (New-Fact -Error 'boom') -Setting $setting).Count | Should -Be 1
    }
}

Describe 'Get-SPSSearchCrawlRow: the configuration' {
    BeforeAll {
        $script:wide = New-Fact -Sources @(
            (New-Source -Name 'Local SharePoint sites' -Completed ([datetime]'2026-09-28T13:04:00')),
            (New-Source -Name 'Extranet' -Incremental $true -Start @('https://extranet.fabrikam.com')),
            (New-Source -Name 'Archive' -Start @('https://archive.fabrikam.com')))
    }

    It 'gives the rows of the four checks when nothing is turned off' {
        @(Get-Rows -Fact $wide | ForEach-Object { $_.Check } | Sort-Object -Unique) | Should -Be @('ContinuousCrawlOff', 'NoCrawlSchedule', 'StaleCrawl', 'TooManyContentSources')
    }

    It 'turns a check off (<Check>), and its statements are absent from the Verified rows' -ForEach @(
        @{ Check = 'NoCrawlSchedule'; Statement = 'has continuous crawl|crawl schedule' }
        @{ Check = 'ContinuousCrawlOff'; Statement = $null }
        @{ Check = 'StaleCrawl'; Statement = 'last crawl|keeps it up to date' }
        @{ Check = 'TooManyContentSources'; Statement = 'content sources? of type' }
    ) {
        [array]$rows = Get-Rows -Fact $wide -Setting (Get-Setting @{ Disabled = @($Check) })
        @($rows | Where-Object { $_.Check -eq $Check }).Count | Should -Be 0
        $rows.Count | Should -BeGreaterThan 0
        if ($Statement) { @($rows | Where-Object { $_.Check -eq 'Verified' -and $_.Detail -match $Statement }).Count | Should -Be 0 }
    }

    It 'takes out a row with an exception by check and content source name, without regard to case, and only that one' {
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'nocrawlschedule'; Source = 'ARCHIVE' }) }
        [array]$rows = Get-Rows -Fact $wide -Setting $setting
        @($rows | Where-Object { $_.Check -eq 'NoCrawlSchedule' } | ForEach-Object { $_.ContentSource }) | Should -Be @('Local SharePoint sites')
        @($rows | Where-Object { $_.ContentSource -eq 'Archive' }).Count | Should -Be 0
    }

    It 'does not verify the source whose finding an exception drops: an exception is a deliberate difference, not a pass' {
        $fact = New-Fact -Sources @((New-Source -Name 'Archive' -Start @('https://archive.fabrikam.com')))
        @(Get-Rows -Fact $fact | Where-Object { $_.ContentSource -eq 'Archive' }).Count | Should -Be 1
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Archive' }) }
        @(Get-Rows -Fact $fact -Setting $setting | Where-Object { $_.ContentSource -eq 'Archive' }).Count | Should -Be 0
    }

    It 'does not take out the row of another check of the same source' {
        $setting = Get-Setting @{ Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Local SharePoint sites' }) }
        [array]$rows = Get-Rows -Fact $wide -Setting $setting
        @($rows | Where-Object { $_.Check -eq 'StaleCrawl' -and $_.ContentSource -eq 'Local SharePoint sites' }).Count | Should -Be 1
        @($rows | Where-Object { $_.Check -eq 'Verified' -and $_.ContentSource -eq 'Local SharePoint sites' }).Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlRow: the rows' {
    It 'have the same columns, the farm, and are sorted failures first, warnings, then information' {
        $fact = New-Fact -Sources @(
            (New-Source -Name 'Local SharePoint sites' -Completed ([datetime]'2026-09-28T13:04:00')),
            (New-Source -Name 'Extranet' -Incremental $true -Start @('https://extranet.fabrikam.com')))
        [array]$rows = Get-Rows -Fact $fact -Farm 'CONTENT'
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'SearchService', 'ContentSource', 'Check', 'Detail', 'Recommendation', 'IsInfo')
            $row.Farm | Should -Be 'CONTENT'
            $row.SearchService | Should -Be 'SVCSearchService'
        }
        $order = @($rows | ForEach-Object { Get-Severity -Row $_ })
        $order[0] | Should -Be 'fail'
        $order[-1] | Should -Be 'ok'
        [array]::IndexOf($order, 'ok') | Should -BeGreaterThan ([array]::LastIndexOf($order, 'warn'))
    }

    It 'never carry the address of a source or a URL of a web application' {
        $source = New-Source -Incremental $true -Completed ([datetime]'2026-09-28T13:04:00') -Start @('https://user:secret@sharepoint.contoso.com/sites')
        $text = ConvertTo-Json -InputObject (Get-Rows -Fact (New-Fact -Sources @($source))) -Depth 4
        $text | Should -Not -Match 'secret|sharepoint\.contoso\.com'
    }

    It 'survive a fact that is malformed, without throwing (<Name>)' -ForEach @(
        @{ Name = 'a source with no name'; Sources = @([PSCustomObject]@{ Type = 'SharePoint' }) }
        @{ Name = 'a null source'; Sources = @($null) }
        @{ Name = 'a source with only a name'; Sources = @([PSCustomObject]@{ Name = 'X' }) }
        @{ Name = 'a date that is text'; Sources = @([PSCustomObject]@{ Name = 'X'; Type = 'SharePoint'; CrawlState = 'Idle'; ContinuousCrawl = $true; CrawlCompleted = 'not a date'; StartAddresses = @('https://a') }) }
    ) {
        { Get-Rows -Fact (New-Fact -Sources $Sources) } | Should -Not -Throw
    }
}
