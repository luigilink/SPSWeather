# Tests of the Search crawl settings rows (SearchCrawlStatus) in what a run produces (#161): the severity model, the dashboard, the short alert
# email, the identity that follows an item from one run to the next, the cockpit dataset, the run journal and the texts in both languages.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-CrawlRow {
        param([string]$Check = 'StaleCrawl', [string]$Source = 'Local SharePoint sites', [bool]$IsInfo = $false, [string]$Detail = 'The last crawl of this source finished on 2026-09-28, 66 days ago (more than 7), and no crawl is running.', [string]$Recommendation = 'Look at the crawl log of the content source', [string]$Service = 'SVCSearchService')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; SearchService = $Service; ContentSource = $Source; Check = $Check; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
    }
    function script:Get-DashboardHtml {
        param($Report, [string]$Language = 'en-US')
        $file = Join-Path -Path $TestDrive -ChildPath ('dash-' + [guid]::NewGuid().ToString('N') + '.html')
        [void](Export-SPSWeatherReport -InputObject $Report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Version '3.8.0' -ExecutedBy 'DOM\jc' -Duration '00:01:00' -History @() -Language $Language)
        [System.IO.File]::ReadAllText($file)
    }
    function script:New-ReportWith {
        param($Rows)
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name SearchCrawlStatus -Value @($Rows) }
        $report
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'A Search crawl settings row in the severity model' {
    It 'is a failure for a failing row, a warning for a row with a recommendation and healthy for information without one' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'StaleCrawl'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'NoCrawlSchedule'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'ContinuousCrawlOff'; IsInfo = $true; Recommendation = '' }) | Should -Be 'ok'
        }
    }

    It 'counts in the summary of the report like any other check, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus   = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            SearchCrawlStatus = @((New-CrawlRow), (New-CrawlRow -Check 'NoCrawlSchedule' -IsInfo $true -Source 'Other'), (New-CrawlRow -Check 'ContinuousCrawlOff' -IsInfo $true -Recommendation '' -Source 'Third'))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 0
        $with.Summary.Ok | Should -Be 1
        $with.Summary.RowFail | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 2
        $with.IsAlert | Should -BeTrue
        $sections.SearchCrawlStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'Dashboard with Search crawl settings rows' {
    It 'shows the section in the Search area, with the rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-CrawlRow))
        $html | Should -Match 'Search - Crawl Settings'
        $html | Should -Match '<h4>Search</h4>'
        $html | Should -Match 'Local SharePoint sites'
        $html | Should -Match 'StaleCrawl'
        $html | Should -Match 'Look at the crawl log of the content source'
    }

    It 'gives the area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-CrawlRow))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $sections | Should -Contain 'd-SearchCrawlStatus'
        $links | Should -Not -BeNullOrEmpty
        foreach ($link in $links) { $sections | Should -Contain $link }
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-CrawlRow)) -Language 'fr-FR'
        $html | Should -Match 'Recherche - Param&#232;tres d&#39;analyse'
        $html | Should -Match 'StaleCrawl'
        $html | Should -Not -Match 'Crawl Settings'
    }

    It 'adds nothing for a farm with no row: no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'Search - Crawl Settings'
        $quiet.Length | Should -Be $absent.Length
    }

    It 'counts a failing row in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-CrawlRow -Check 'NoCrawlSchedule' -IsInfo $true))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-CrawlRow))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }
}

Describe 'Short alert email with Search crawl settings rows' {
    It 'lists the row among the alerts, under the Search area, with the check, the source and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-CrawlRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128269; Search &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>StaleCrawl / SVCSearchService / Local SharePoint sites</b>'
        $html | Should -Match '66 days ago'
    }

    It 'names only the check for a NotChecked row, which has no source' {
        $row = New-CrawlRow -Check 'NotChecked' -Source '' -Service '' -IsInfo $true -Detail 'The crawl settings could not be read.'
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @($row)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>NotChecked</b>'
    }

    It 'says nothing about it when there is no row' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Not -Match 'Search crawl|StaleCrawl'
    }

    It 'puts the failures before the warnings of the same area, so that a cap never hides a failure' {
        $rows = @((New-CrawlRow -Check 'NoCrawlSchedule' -IsInfo $true -Source 'WARNSOURCE'), (New-CrawlRow -Source 'FAILSOURCE'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('FAILSOURCE') | Should -BeLessThan $html.IndexOf('WARNSOURCE')
    }
}

Describe 'Identity of a Search crawl settings row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'SearchCrawlStatus' -Row $R }
        }
    }

    It 'is the check, the Search service application and the content source, whatever the detail, so that a date that changes stays the same item' {
        $a = Get-Identity -Row (New-CrawlRow)
        $b = Get-Identity -Row (New-CrawlRow -Detail 'The last crawl of this source finished on 2026-09-28, 67 days ago (more than 7), and no crawl is running.')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'SearchCrawlStatus|stalecrawl|svcsearchservice|local sharepoint sites'
        $a.Name | Should -Be 'StaleCrawl / SVCSearchService / Local SharePoint sites'
    }

    It 'tells apart a source of the same name in two Search service applications' {
        (Get-Identity -Row (New-CrawlRow -Service 'SearchA')).Id | Should -Not -Be (Get-Identity -Row (New-CrawlRow -Service 'SearchB')).Id
    }

    It 'has no source in its name for a row that has none' {
        (Get-Identity -Row (New-CrawlRow -Check 'NotChecked' -Source '' -Service '')).Name | Should -Be 'NotChecked'
    }

    It 'tells two checks and two sources apart' {
        (Get-Identity -Row (New-CrawlRow -Check 'StaleCrawl')).Id | Should -Not -Be (Get-Identity -Row (New-CrawlRow -Check 'NoCrawlSchedule')).Id
        (Get-Identity -Row (New-CrawlRow -Source 'A')).Id | Should -Not -Be (Get-Identity -Row (New-CrawlRow -Source 'B')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        (Get-Identity -Row (New-CrawlRow -Detail 'Never crawled' -Recommendation 'Start a crawl')).Detail | Should -Be 'Never crawled'
    }
}

Describe 'Cockpit dataset with Search crawl settings rows' {
    BeforeAll {
        function script:Get-CrawlData {
            param($Snapshot)
            $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $res -ItemType Directory -Force | Out-Null
            $now = [datetime]'2026-12-03T09:00:00'
            $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
            [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $Snapshot -Depth 6))
            (Get-Item -LiteralPath $file).LastWriteTime = $now.AddHours(-1)
            InModuleScope SPSWeather.Common -Parameters @{ R = $res; N = $now } {
                param($R, $N)
                Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now $N -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
            }
        }
    }

    It 'lists a finding as an item to watch, with its name, its section and its severity' {
        $data = Get-CrawlData -Snapshot (New-ReportWith -Rows @((New-CrawlRow), (New-CrawlRow -Check 'NoCrawlSchedule' -Source 'Archive' -IsInfo $true -Detail 'This SharePoint sites source has neither continuous crawl nor an incremental crawl schedule.')))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'SearchCrawlStatus' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'StaleCrawl / SVCSearchService / Local SharePoint sites' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'NoCrawlSchedule / SVCSearchService / Archive' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -eq 'NoCrawlSchedule / SVCSearchService / Archive' }).cause | Should -Match 'neither continuous crawl'
    }

    It 'lists nothing when the farm has no row' {
        $data = Get-CrawlData -Snapshot (New-ReportWith -Rows @())
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'SearchCrawlStatus' }).Count | Should -Be 0
    }
}

Describe 'The run journal with the Search crawl settings' {
    It 'is taken by the run setting: the two thresholds, the number of exceptions and the checks that are off, never a source' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = @('StaleCrawl'); StaleAfterDays = 14; Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Archive'; Reason = 'why' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('SearchCrawlStatus') } -SearchCrawlSetting $setting
        $run.Record.thresholds.'SearchCrawl.StaleAfterDays'.value | Should -Be 14
        $run.Record.thresholds.'SearchCrawl.StaleAfterDays'.source | Should -Be 'config'
        $run.Record.thresholds.'SearchCrawl.MaxContentSourcesPerType'.value | Should -Be 1
        $run.Record.thresholds.'SearchCrawl.Exceptions'.value | Should -Be 1
        @($run.Record.exclusionRules) | Should -Contain 'SearchCrawl.StaleCrawl'
        @($run.Record.exclusionRules) | Should -Contain 'SearchCrawlStatus'
        (ConvertTo-Json -InputObject $run.Record -Depth 6) | Should -Not -Match 'Archive|why'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'SearchCrawl.Exceptions'
    }
}

Describe 'Texts of the Search crawl settings check' {
    It 'exist in both languages, and the French section is not the English one' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            $en['Section_SearchCrawlStatus'] | Should -Not -BeNullOrEmpty
            $fr['Section_SearchCrawlStatus'] | Should -Not -BeNullOrEmpty
            $fr['Section_SearchCrawlStatus'] | Should -Not -Be $en['Section_SearchCrawlStatus']
        }
    }

    It 'shows the settings of the check in the cockpit as counts, and the age as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw
        $js | Should -Match "name\.indexOf\('SearchCrawl\.'\) === 0 && name !== 'SearchCrawl\.StaleAfterDays'\) return n0\(v\)"
    }
}
