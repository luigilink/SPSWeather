# Tests of the version baseline rows (VersionBaselineStatus) in what a run produces (#172): the severity model, the dashboard, the short alert email,
# the consolidated email, the identity that follows an item from one run to the next, the cockpit dataset, the comparison of two runs, the run journal
# and the texts in both languages.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-VbRow {
        param([string]$Server = 'APP1', [string]$Product = '.NET Framework', [string]$Check = 'AdvisoryNotFixed', [string]$Target = 'CVE-2026-142748', [bool]$IsInfo = $false, [string]$Detail = 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.', [string]$Recommendation = 'Install KB5137287, then restart the server')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Product = $Product; Check = $Check; Target = $Target; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
    }
    function script:New-WarnRow {
        New-VbRow -Server 'APP2' -Product 'SharePoint Server' -Check 'BuildSupportEnding' -Target '16.0.19127.20100' -IsInfo $true -Detail 'build 16.0.19127.20100 is supported until 2027-01-12' -Recommendation 'Install the latest Public Update'
    }
    function script:New-VerifiedRow {
        New-VbRow -Server 'APP1, APP2' -Product 'Windows Server' -Check 'Verified' -Target '' -IsInfo $true -Detail 'Windows Server 2022 is supported until 2031-10-14; mainstream support ended on 2026-10-13 (baseline of 2026-12-09)' -Recommendation ''
    }
    function script:Get-DashboardHtml {
        param($Report, [string]$Language = 'en-US')
        $file = Join-Path -Path $TestDrive -ChildPath ('dash-' + [guid]::NewGuid().ToString('N') + '.html')
        [void](Export-SPSWeatherReport -InputObject $Report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:01:00' -History @() -Language $Language)
        [System.IO.File]::ReadAllText($file)
    }
    function script:New-ReportWith {
        param($Rows)
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name VersionBaselineStatus -Value @($Rows) }
        $report
    }
    function script:Get-Text {
        param($Mail)
        $plain = $Mail.Body -replace '</?(b|span|a)\b[^>]*>', '' -replace '<[^>]+>', ' ' -replace '[ \t\r\n]+', ' '
        [System.Net.WebUtility]::HtmlDecode($plain)
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The Versions & support card of the dashboard' {
    BeforeAll {
        function script:Get-Cards {
            param([string]$Html)
            # A card ends at its footer: what follows belongs to the next card or to the detail of the page
            @($Html -split '<div class="card">' | Select-Object -Skip 1 | ForEach-Object { $_.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0] })
        }
        function script:New-CardReport {
            $report = New-ReportWith -Rows @((New-VerifiedRow))
            $report | Add-Member -MemberType NoteProperty -Name SYSDOTNETVersion -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; NetVersion = '4.8.04161'; NetRequiredVersion = $true })
            $report | Add-Member -MemberType NoteProperty -Name SYSDiskUsageStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; DriveLetter = 'C:'; FreePercent = 40; Status = 'OK'; IsInfo = $true })
            $report
        }
    }

    It 'holds the installed .NET Framework version with the rows of the baseline, and the System card does not hold it any more (<Language>)' -ForEach @(
        @{ Language = 'en-US'; Card = 'Versions &amp; support'; Support = 'Versions - Support and security updates'; Net = 'Versions - .NET Framework installed'; Old = 'System - .NET Framework'; System = 'System - Disk Usage' }
        @{ Language = 'fr-FR'; Card = 'Versions et support'; Support = 'Versions - Support et mises &#224; jour de s&#233;curit&#233;'; Net = 'Versions - .NET Framework install&#233;'; Old = 'Syst&#232;me - .NET Framework'; System = 'Syst&#232;me - Utilisation des disques' }
    ) {
        $html = Get-DashboardHtml -Report (New-CardReport) -Language $Language
        $cards = Get-Cards -Html $html
        $versions = @($cards | Where-Object { $_ -match "<h4>$([regex]::Escape($Card))</h4>" })
        $versions.Count | Should -Be 1
        $versions[0] | Should -Match ([regex]::Escape($Support))
        $versions[0] | Should -Match ([regex]::Escape($Net))
        $system = @($cards | Where-Object { $_ -match '<h4>(System|Syst&#232;me)</h4>' })
        $system.Count | Should -Be 1
        $system[0] | Should -Not -Match '\.NET'
        $html | Should -Not -Match ([regex]::Escape($Old))
    }

    It 'keeps the card when only the .NET Framework rows are there, as before the baseline, and shows no card for the baseline when it has no row' {
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        $report | Add-Member -MemberType NoteProperty -Name SYSDOTNETVersion -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; NetVersion = '4.8.04161'; NetRequiredVersion = $true })
        $cards = Get-Cards -Html (Get-DashboardHtml -Report $report)
        $versions = @($cards | Where-Object { $_ -match '<h4>Versions &amp; support</h4>' })
        $versions.Count | Should -Be 1
        $versions[0] | Should -Match '\.NET Framework installed'
        $versions[0] | Should -Not -Match 'Support and security updates'
    }
}

Describe 'A version baseline row in the severity model' {
    It 'is a failure for a failing check, a warning when it has a recommendation, and healthy for a Verified row that has none' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'LifecycleEnded'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'AdvisoryNotFixed'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'BuildSupportEnding'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'NotChecked'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'Verified'; IsInfo = $true; Recommendation = '' }) | Should -Be 'ok'
        }
    }

    It 'counts in the summary of the report like any other check, a Verified row as healthy, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus       = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            VersionBaselineStatus = @((New-VbRow), (New-WarnRow), (New-VerifiedRow))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 1
        $with.Summary.Ok | Should -Be 2
        $with.IsAlert | Should -BeTrue
        $sections.VersionBaselineStatus = @((New-VerifiedRow))
        $verified = ConvertTo-SPSWeatherReport -Section $sections
        $verified.Summary.Fail | Should -Be 0
        $verified.Summary.Warn | Should -Be 0
        $verified.Summary.Ok | Should -Be 2
        $verified.IsAlert | Should -BeFalse
        $sections.VersionBaselineStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.Summary.Ok | Should -Be 1
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'Dashboard with version baseline rows' {
    It 'shows the area and the section with their names, and the rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow), (New-WarnRow), (New-VerifiedRow)))
        $html | Should -Match 'Versions - Support and security updates'
        $html | Should -Match '<h4>Versions &amp; support</h4>'
        $html | Should -Match 'APP1'
        $html | Should -Match 'AdvisoryNotFixed'
        $html | Should -Match 'CVE-2026-142748'
        $html | Should -Match 'Install KB5137287, then restart the server'
        $html | Should -Match 'BuildSupportEnding'
        $html | Should -Match '16\.0\.19127\.20100'
    }

    It 'shows a Verified row with what was judged and the date of the baseline' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VerifiedRow)))
        $html | Should -Match 'Verified'
        $html | Should -Match 'APP1, APP2'
        $html | Should -Match 'Windows Server 2022 is supported until 2031-10-14'
        $html | Should -Match 'baseline of 2026-12-09'
    }

    It 'gives the area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow)))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $links | Should -Contain 'd-VersionBaselineStatus'
        $sections | Should -Contain 'd-VersionBaselineStatus'
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow))) -Language 'fr-FR'
        $html | Should -Match 'Versions - Support et mises (&#224;|à) jour de s(&#233;|é)curit(&#233;|é)'
        $html | Should -Match '<h4>Versions et support</h4>'
        $html | Should -Match 'AdvisoryNotFixed'
        $html | Should -Match 'CVE-2026-142748'
        $html | Should -Not -Match 'Support and security updates'
        $html | Should -Not -Match 'Versions &amp; support'
    }

    It 'adds nothing for a farm with no row: no area card, no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'Support and security updates'
        $quiet | Should -Not -Match '<h4>Versions &amp; support</h4>'
        $quiet.Length | Should -Be $absent.Length
    }

    It 'counts a failing row in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-WarnRow)))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow)))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }
}

Describe 'Short alert email with version baseline rows' {
    It 'lists the row among the alerts, under its own area, with the server, the product, the check and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128230; Versions &amp; support &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>APP1 / \.NET Framework / AdvisoryNotFixed</b>'
        $html | Should -Match 'is under 4\.8\.4813\.0'
    }

    It 'counts the failure and the warning of the area, and names the area in French' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow), (New-WarnRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128230; Versions &amp; support &nbsp;&middot;&nbsp; 2 items'
        $html | Should -Match '<b>APP2 / SharePoint Server / BuildSupportEnding</b>'
        $fr = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Language 'fr-FR'
        $fr | Should -Match '&#128230; Versions et support'
    }

    It 'names only the product and the check for a row of the baseline, which has no server' {
        $row = New-VbRow -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json' -IsInfo $true -Detail 'The baseline is 75 days old.' -Recommendation 'Update SPSWeather'
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @($row)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>Versions / BaselineStale</b>'
        $html | Should -Match 'The baseline is 75 days old\.'
    }

    It 'lists the row of a farm whose servers could not be listed as one warning of the area, with no server in its name, and counts it as a warning' {
        $row = New-VbRow -Server '' -Product 'Versions' -Check 'NotChecked' -Target '' -IsInfo $true -Detail 'The list of the servers of the farm could not be read: the versions of the servers were not checked.' -Recommendation 'This is not a finding about the servers. Check that the account of the run can read the servers of the farm (Get-SPServer); the check is done again at the next run.'
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @($row)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128230; Versions &amp; support &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>Versions / NotChecked</b>'
        $html | Should -Match 'The list of the servers of the farm could not be read'
        $report = ConvertTo-SPSWeatherReport -Section ([ordered]@{ VersionBaselineStatus = @($row) })
        $report.Summary.Fail | Should -Be 0
        $report.Summary.Warn | Should -Be 1
        $report.IsAlert | Should -BeTrue
    }

    It 'says nothing about it when there is no row, and nothing for a Verified row that has no recommendation' {
        $none = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $none | Should -Not -Match 'Versions &amp; support'
        $info = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VerifiedRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $info | Should -Not -Match 'Versions &amp; support'
        $info | Should -Not -Match 'baseline of 2026-12-09'
    }

    It 'puts the failures before the warnings of the same area, so that a cap never hides a failure' {
        $rows = @((New-VbRow -Server 'APPWARN' -Check 'BuildSupportEnding' -IsInfo $true), (New-VbRow -Server 'APPFAIL'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('APPFAIL') | Should -BeLessThan $html.IndexOf('APPWARN')
    }
}

Describe 'Consolidated email with version baseline rows' {
    BeforeAll {
        function script:New-Entry {
            param($Rows, [string]$Name = 'CONTENT')
            $sections = [ordered]@{}
            $sections.SPAPIHttpStatus = @([PSCustomObject]@{ Farm = $Name; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            $sections.VersionBaselineStatus = @($Rows)
            $result = ConvertTo-SPSWeatherReport -Section $sections
            [PSCustomObject]@{ Name = $Name; Server = 'srv' + $Name.ToLower(); Reachable = $true; Report = $result.Report; Summary = $result.Summary; DashboardUrl = '' }
        }
    }

    It 'lists the area of the farm with its failures and warnings' {
        $mail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult @((New-Entry -Rows @((New-VbRow), (New-WarnRow), (New-VerifiedRow)))) -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:11:42' -Language 'en-US'
        $text = Get-Text -Mail $mail
        $text | Should -Match 'Versions & support 1 failure, 1 warning'
        $text | Should -Match 'CONTENT srvcontent ALERT'
    }

    It 'lists it under its name in French' {
        $mail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult @((New-Entry -Rows @((New-VbRow)))) -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:11:42' -Language 'fr-FR'
        (Get-Text -Mail $mail) | Should -Match 'Versions et support'
    }

    It 'says all clear for a farm whose only row is a Verified one, and lists no area' {
        $mail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult @((New-Entry -Rows @((New-VerifiedRow)))) -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:11:42' -Language 'en-US'
        $text = Get-Text -Mail $mail
        $text | Should -Not -Match 'Versions & support'
        $text | Should -Match 'CONTENT srvcontent HEALTHY'
    }
}

Describe 'Identity of a version baseline row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionBaselineStatus' -Row $R }
        }
    }

    It 'is the server, the check, the product and the target, whatever the detail, so that a build that changes stays the same item' {
        $a = Get-Identity -Row (New-VbRow)
        $b = Get-Identity -Row (New-VbRow -Detail 'System.Web.dll 4.8.4810.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'VersionBaselineStatus|app1|advisorynotfixed|.net framework|cve-2026-142748'
        $a.Name | Should -Be 'APP1 / AdvisoryNotFixed / .NET Framework / CVE-2026-142748'
    }

    It 'has no server and no target in its name for a row of the baseline' {
        $row = New-VbRow -Server '' -Product 'Versions' -Check 'NotChecked' -Target ''
        (Get-Identity -Row $row).Name | Should -Be 'NotChecked / Versions'
        $stale = New-VbRow -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json'
        (Get-Identity -Row $stale).Name | Should -Be 'BaselineStale / Versions / VersionBaseline.json'
    }

    It 'tells two servers, two checks, two products and two targets apart' {
        (Get-Identity -Row (New-VbRow -Server 'APP1')).Id | Should -Not -Be (Get-Identity -Row (New-VbRow -Server 'APP2')).Id
        (Get-Identity -Row (New-VbRow -Check 'BelowMinimum')).Id | Should -Not -Be (Get-Identity -Row (New-VbRow -Check 'AdvisoryNotFixed')).Id
        (Get-Identity -Row (New-VbRow -Product 'Windows Server')).Id | Should -Not -Be (Get-Identity -Row (New-VbRow -Product '.NET Framework')).Id
        (Get-Identity -Row (New-VbRow -Target 'CVE-2026-1')).Id | Should -Not -Be (Get-Identity -Row (New-VbRow -Target 'CVE-2026-2')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        (Get-Identity -Row (New-VbRow -Detail 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0' -Recommendation 'Install the update')).Detail | Should -Be 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0'
    }

    It 'is the same item whatever the case of the names' {
        (Get-Identity -Row (New-VbRow -Server 'app1' -Target 'cve-2026-142748')).Id | Should -Be (Get-Identity -Row (New-VbRow)).Id
    }
}

Describe 'Cockpit dataset with version baseline rows' {
    BeforeAll {
        $script:now = [datetime]'2026-12-09T09:00:00'
        function script:Write-Snapshot {
            param([string]$Results, [datetime]$When, $Snapshot, [switch]$Current)
            if ($Current) { $file = Join-Path -Path $Results -ChildPath 'zebes-PROD-CONTENT.json' }
            else {
                $folder = Join-Path -Path $Results -ChildPath 'history/CONTENT'
                New-Item -Path $folder -ItemType Directory -Force | Out-Null
                $file = Join-Path -Path $folder -ChildPath ('zebes-PROD-CONTENT-' + $When.ToString('yyyyMMdd-HHmm') + '.json')
            }
            [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $Snapshot -Depth 6))
            (Get-Item -LiteralPath $file).LastWriteTime = $When
        }
        function script:Get-VbData {
            param($Previous, $Current)
            $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $res -ItemType Directory -Force | Out-Null
            if ($null -ne $Previous) { Write-Snapshot -Results $res -When ([datetime]'2026-12-07T09:00:00') -Snapshot $Previous }
            Write-Snapshot -Results $res -When $script:now.AddHours(-1) -Snapshot $Current -Current
            InModuleScope SPSWeather.Common -Parameters @{ R = $res; N = $script:now } {
                param($R, $N)
                Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now $N -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
            }
        }
    }

    It 'lists a difference as an item to watch, with its name, its section and its severity, and no item for a Verified row' {
        $data = Get-VbData -Current (New-ReportWith -Rows @((New-VbRow), (New-WarnRow), (New-VerifiedRow)))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'VersionBaselineStatus' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'APP1 / AdvisoryNotFixed / .NET Framework / CVE-2026-142748' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'APP2 / BuildSupportEnding / SharePoint Server / 16.0.19127.20100' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -like '*Verified*' }) | Should -BeNullOrEmpty
        ($items | Where-Object { $_.severity -eq 'warn' }).cause | Should -Match 'is supported until'
    }

    It 'lists nothing when the farm has no row, or only a Verified one' {
        $none = Get-VbData -Current (New-ReportWith -Rows @())
        @(@($none.farms)[0].attention | Where-Object { $_.section -eq 'VersionBaselineStatus' }).Count | Should -Be 0
        $verified = Get-VbData -Current (New-ReportWith -Rows @((New-VerifiedRow)))
        @(@($verified.farms)[0].attention | Where-Object { $_.section -eq 'VersionBaselineStatus' }).Count | Should -Be 0
    }

    It 'follows an item from one run to the next: a build that changes in the detail is the same item, with the same start' {
        $previous = New-ReportWith -Rows @((New-VbRow -Detail 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.'))
        $current = New-ReportWith -Rows @((New-VbRow -Detail 'System.Web.dll 4.8.4810.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.'))
        $data = Get-VbData -Previous $previous -Current $current
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'VersionBaselineStatus' })
        $items.Count | Should -Be 1
        $items[0].since | Should -Be '2026-12-07'
    }

    It 'starts again when the finding changes its check: a build whose support ended is not the build whose support was ending' {
        $previous = New-ReportWith -Rows @((New-VbRow -Product 'SharePoint Server' -Check 'BuildSupportEnding' -Target '16.0.19127.20100' -IsInfo $true))
        $current = New-ReportWith -Rows @((New-VbRow -Product 'SharePoint Server' -Check 'BuildOutOfSupport' -Target '16.0.19127.20100'))
        $data = Get-VbData -Previous $previous -Current $current
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'VersionBaselineStatus' })
        $items.Count | Should -Be 1
        $items[0].since | Should -Be '2026-12-09'
        $items[0].severity | Should -Be 'fail'
    }
}

Describe 'Comparison of two runs with version baseline rows' {
    It 'counts a failing row as an alert and the other rows as healthy, as it does for the other sections' {
        $previous = New-ReportWith -Rows @((New-VerifiedRow))
        $current = New-ReportWith -Rows @((New-VbRow), (New-WarnRow), (New-VerifiedRow))
        $result = Compare-SPSWeatherSnapshots -CurrentObject $current -PreviousObject $previous
        $result.HasPrevious | Should -BeTrue
        $result.Previous.Alert | Should -Be 0
        $result.Current.Alert | Should -Be 1
        $result.DeltaAlert | Should -Be 1
        $result.Current.Ok | Should -Be 3
    }

    It 'compares two runs that are read from their JSON files' {
        $folder = Join-Path -Path $TestDrive -ChildPath 'compare'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $before = Join-Path -Path $folder -ChildPath 'before.json'
        $after = Join-Path -Path $folder -ChildPath 'after.json'
        [System.IO.File]::WriteAllText($before, (ConvertTo-Json -InputObject (New-ReportWith -Rows @((New-VbRow))) -Depth 5))
        [System.IO.File]::WriteAllText($after, (ConvertTo-Json -InputObject (New-ReportWith -Rows @((New-VerifiedRow))) -Depth 5))
        $result = Compare-SPSWeatherSnapshots -CurrentFile $after -PreviousFile $before
        $result.Previous.Alert | Should -Be 1
        $result.Current.Alert | Should -Be 0
        $result.DeltaAlert | Should -Be -1
    }
}

Describe 'The run journal with the version baseline settings' {
    It 'is taken by the run setting, which shows the checks that are off next to the exclusions' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('BuildSupportEnding'); WarnBeforeEndDays = 30; StaleAfterDays = 45; Exceptions = @(@{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('VersionBaselineStatus') } -VersionBaselineSetting $setting
        $run.Record.thresholds.'VersionBaseline.Exceptions'.value | Should -Be 1
        $run.Record.thresholds.'VersionBaseline.WarnBeforeEndDays'.value | Should -Be 30
        $run.Record.thresholds.'VersionBaseline.StaleAfterDays'.value | Should -Be 45
        @($run.Record.exclusionRules) | Should -Contain 'VersionBaseline.BuildSupportEnding'
        @($run.Record.exclusionRules) | Should -Contain 'VersionBaselineStatus'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'VersionBaseline.Exceptions'
    }

    It 'takes VersionBaselineStatus as a known exclusion' {
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('VersionBaselineStatus') }
        @($run.Messages | Where-Object { $_ -match 'VersionBaselineStatus' }).Count | Should -Be 0
        @($run.Record.exclusionRules) | Should -Contain 'VersionBaselineStatus'
    }
}

Describe 'Texts of the version baseline check' {
    It 'exist in both languages, and the French section and area are not the English ones' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($key in 'Area_Versions', 'Section_VersionBaselineStatus') {
                $en[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -Be $en[$key]
            }
        }
    }

    It 'shows the number of exceptions of the check in the cockpit as a count, and the two delays as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw
        $js | Should -Match "name === 'VersionBaseline\.Exceptions'\) return n0\(v\)"
        $js | Should -Not -Match "name\.indexOf\('VersionBaseline\.'\) === 0\) return n0\(v\)"
    }
}
