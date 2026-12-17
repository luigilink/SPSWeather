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
        # The rows go to the section of their product, as the entry script does
        if ($null -ne $Rows) { foreach ($entry in (Get-SPSVersionBaselineSection -Row @($Rows)).GetEnumerator()) { $report | Add-Member -MemberType NoteProperty -Name $entry.Key -Value @($entry.Value) } }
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
        function script:New-ProductRows {
            @(
                (New-VbRow -Server 'WFE2' -Product '.NET Framework' -Check 'AdvisoryNotFixed' -IsInfo $false),
                (New-VbRow -Server 'APP1, WFE1' -Product '.NET Framework' -Check 'Verified' -Target '' -IsInfo $true -Detail '.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix' -Recommendation ''),
                (New-VbRow -Server 'APP1, WFE1, WFE2' -Product 'Windows Server' -Check 'Verified' -Target '' -IsInfo $true -Detail 'Windows Server 2022 is supported until 2031-10-14' -Recommendation ''),
                (New-VbRow -Server 'APP1, WFE1, WFE2' -Product 'SharePoint Server' -Check 'Verified' -Target '' -IsInfo $true -Detail 'build 16.0.20326.20278 is supported until 2027-11-09' -Recommendation ''),
                (New-VbRow -Server 'APP1' -Product 'Workflow Manager client' -Check 'BelowMinimum' -Target 'WorkflowManagerClient-KB5002799' -IsInfo $true -Detail 'The Workflow Manager client is under the minimum' -Recommendation 'Install the update')
            )
        }
        function script:New-CardReport {
            $report = New-ReportWith -Rows (New-ProductRows)
            $report | Add-Member -MemberType NoteProperty -Name SYSDiskUsageStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; DriveLetter = 'C:'; FreePercent = 40; Status = 'OK'; IsInfo = $true })
            $report
        }
    }

    It 'has one line for each product, with its own state, in the card of the area, and the end of support or the CVE of a product in the Security card (<Language>)' -ForEach @(
        @{ Language = 'en-US'; Card = 'Versions'; Security = 'Security'; Verified = '1 verified' }
        @{ Language = 'fr-FR'; Card = 'Versions'; Security = 'S&#233;curit&#233;'; Verified = '1 v&#233;rifi&#233;(s)' }
    ) {
        $html = Get-DashboardHtml -Report (New-CardReport) -Language $Language
        $cards = Get-Cards -Html $html
        $versions = @($cards | Where-Object { $_ -match "<h4>$([regex]::Escape($Card))</h4>" })
        $versions.Count | Should -Be 1
        foreach ($line in 'Versions - Windows Server', 'Versions - SharePoint Server', 'Versions - .NET Framework', 'Versions - Workflow Manager') { $versions[0] | Should -Match ([regex]::Escape($line)) }
        # A line is a row of the card: its title, then its count
        $lines = @([regex]::Matches($versions[0], '<div class="rowline"><span>([^<]+)</span><span class="v (ok|warn|fail)">([^<]+)</span></div>') | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
        $lines.Count | Should -Be 4
        $lines | Should -Contain "Versions - Windows Server|ok|$Verified"
        $lines | Should -Contain "Versions - SharePoint Server|ok|$Verified"
        $lines | Should -Contain "Versions - .NET Framework|ok|$Verified"
        @($lines | Where-Object { $_ -like 'Versions - Workflow Manager|warn|1 *' }).Count | Should -Be 1
        # The verified sentence of a product is under its line
        $versions[0] | Should -Match '<div class="vsent">Windows Server 2022 is supported until 2031-10-14</div>'
        # The .NET Framework row that does not carry the fix is a failure of the Security card, not of the Versions card
        $security = @($cards | Where-Object { $_ -match "<h4>$([regex]::Escape($Security))</h4>" })
        $security.Count | Should -Be 1
        $securityLines = @([regex]::Matches($security[0], '<div class="rowline"><span>([^<]+)</span><span class="v (ok|warn|fail)">([^<]+)</span></div>') | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
        $securityLines.Count | Should -Be 1
        @($securityLines | Where-Object { $_ -like 'Versions - .NET Framework|fail|1 *' }).Count | Should -Be 1
    }

    It 'gives each product its own table, in the detail of the page, with the rows of that product only' {
        $html = Get-DashboardHtml -Report (New-CardReport)
        foreach ($section in 'VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus') {
            $html | Should -Match "id=`"d-$section`""
        }
        $html | Should -Not -Match 'id="d-VersionBaselineStatus"'
        $detail = [regex]::Match($html, '(?s)id="d-VersionDotNetFrameworkStatus".*?</details>').Value
        $detail | Should -Match 'AdvisoryNotFixed'
        $detail | Should -Match '4\.8\.04161'
        $detail | Should -Not -Match 'Windows Server 2022 is supported'
    }

    It 'does not hold the .NET Framework in the Servers card' {
        $html = Get-DashboardHtml -Report (New-CardReport)
        $servers = @(Get-Cards -Html $html | Where-Object { $_ -match '<h4>Servers</h4>' })
        $servers.Count | Should -Be 1
        $servers[0] | Should -Not -Match '\.NET'
    }

    It 'puts a row that is about no product in the section of the baseline, and the row of an application of the baseline file in the section of the applications: no row is lost' {
        $rows = @(
            (New-VbRow -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json' -IsInfo $true -Detail 'The baseline is old' -Recommendation 'Update'),
            (New-VbRow -Server 'APP1' -Product 'Notepad++' -Check 'BelowMinimum' -Target 'Notepad-8.6' -IsInfo $false -Detail 'under the minimum' -Recommendation 'Update')
        )
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows $rows)
        $baseline = [regex]::Match($html, '(?s)id="d-VersionBaselineStatus".*?</details>').Value
        $baseline | Should -Match 'BaselineStale'
        $baseline | Should -Not -Match 'Notepad\+\+'
        $applications = [regex]::Match($html, '(?s)id="d-VersionApplicationStatus".*?</details>').Value
        $applications | Should -Match 'Notepad\+\+'
        $html | Should -Match 'Versions - Baseline and checks not done'
        $html | Should -Match 'Versions - Applications'
    }

    It 'keeps the .NET Framework table of before, in the same area, when the baseline does not give the version (the check is off or excluded)' {
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        $report | Add-Member -MemberType NoteProperty -Name SYSDOTNETVersion -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'APP1'; NetVersion = '4.8.04161'; NetRequiredVersion = $true })
        $cards = Get-Cards -Html (Get-DashboardHtml -Report $report)
        $versions = @($cards | Where-Object { $_ -match '<h4>Versions</h4>' })
        $versions.Count | Should -Be 1
        $versions[0] | Should -Match '\.NET Framework installed'
        $versions[0] | Should -Not -Match 'Windows Server'
    }
}

Describe 'The Security and Versions areas for the rows of a version section' {
    BeforeAll {
        function script:Get-AreaCard {
            param([string]$Html, [string]$Area)
            @($Html -split '<div class="card">' | Select-Object -Skip 1 | ForEach-Object { $_.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0] } | Where-Object { $_ -match "<h4>$([regex]::Escape($Area))</h4>" })
        }
        function script:New-CheckRow {
            param([string]$Check, [string]$Server = 'APP1')
            $failing = $Check -in 'LifecycleEnded', 'AdvisoryNotFixed', 'BuildOutOfSupport'
            New-VbRow -Server $Server -Product 'SharePoint Server' -Check $Check -Target "T-$Check" -IsInfo (-not $failing) -Detail "detail of $Check" -Recommendation 'Update'
        }
    }

    It 'puts a <Check> row in the Security card and in the Security group of the email, and not in Versions' -ForEach @(
        @{ Check = 'LifecycleEnded' }, @{ Check = 'AdvisoryNotFixed' }, @{ Check = 'BuildOutOfSupport' }
    ) {
        $report = New-ReportWith -Rows @((New-CheckRow -Check $Check))
        $html = Get-DashboardHtml -Report $report
        @(Get-AreaCard -Html $html -Area 'Security').Count | Should -Be 1
        @(Get-AreaCard -Html $html -Area 'Security')[0] | Should -Match 'Versions - SharePoint Server</span><span class="v fail">1 alert'
        @(Get-AreaCard -Html $html -Area 'Versions').Count | Should -Be 0
        $mail = ConvertTo-SPSWeatherEmailBody -InputObject $report -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $mail | Should -Match '&#128274; Security &nbsp;&middot;&nbsp; 1 item'
        $mail | Should -Match "<b>APP1 / SharePoint Server / $Check</b>"
        $mail | Should -Not -Match '&#128230; Versions'
    }

    It 'puts a BuildSupportEnding warning in the Security card too' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-CheckRow -Check 'BuildSupportEnding')))
        @(Get-AreaCard -Html $html -Area 'Security').Count | Should -Be 1
        @(Get-AreaCard -Html $html -Area 'Versions').Count | Should -Be 0
    }

    It 'keeps a <Check> row in the Versions card and in the Versions group of the email, and not in Security' -ForEach @(
        @{ Check = 'BelowMinimum' }, @{ Check = 'NotChecked' }
    ) {
        $report = New-ReportWith -Rows @((New-CheckRow -Check $Check))
        $html = Get-DashboardHtml -Report $report
        @(Get-AreaCard -Html $html -Area 'Versions').Count | Should -Be 1
        @(Get-AreaCard -Html $html -Area 'Security').Count | Should -Be 0
        $mail = ConvertTo-SPSWeatherEmailBody -InputObject $report -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $mail | Should -Match '&#128230; Versions &nbsp;&middot;&nbsp; 1 item'
        $mail | Should -Not -Match '&#128274; Security'
    }

    It 'keeps a Verified row in the Versions card, with no Security card and nothing in the email' {
        $report = New-ReportWith -Rows @((New-VerifiedRow))
        $html = Get-DashboardHtml -Report $report
        $versions = @(Get-AreaCard -Html $html -Area 'Versions')
        $versions.Count | Should -Be 1
        $versions[0] | Should -Match 'Versions - Windows Server</span><span class="v ok">1 verified'
        @(Get-AreaCard -Html $html -Area 'Security').Count | Should -Be 0
        $mail = ConvertTo-SPSWeatherEmailBody -InputObject $report -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $mail | Should -Not -Match '&#128274; Security'
        $mail | Should -Not -Match '&#128230; Versions'
    }

    It 'splits one section between the two cards by the check of the row, with the section and its table in the detail once' {
        $rows = @((New-CheckRow -Check 'AdvisoryNotFixed'), (New-CheckRow -Check 'BelowMinimum' -Server 'APP2'))
        $report = New-ReportWith -Rows $rows
        $html = Get-DashboardHtml -Report $report
        @(Get-AreaCard -Html $html -Area 'Security')[0] | Should -Match 'Versions - SharePoint Server</span><span class="v fail">1 alert'
        @(Get-AreaCard -Html $html -Area 'Versions')[0] | Should -Match 'Versions - SharePoint Server</span><span class="v warn">1 warn'
        @([regex]::Matches($html, 'id="d-VersionSharePointServerStatus"')).Count | Should -Be 1
        $mail = ConvertTo-SPSWeatherEmailBody -InputObject $report -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $mail | Should -Match '&#128274; Security &nbsp;&middot;&nbsp; 1 item'
        $mail | Should -Match '&#128230; Versions &nbsp;&middot;&nbsp; 1 item'
        # The section is one unit, with its worst status
        (ConvertTo-SPSWeatherReport -Section ([ordered]@{ VersionSharePointServerStatus = $rows })).Summary.Fail | Should -Be 1
        (ConvertTo-SPSWeatherReport -Section ([ordered]@{ VersionSharePointServerStatus = $rows })).Summary.Warn | Should -Be 0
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

    It 'counts in the summary of the report like any other check, one unit for each section with its worst status, a Verified row as healthy, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus               = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            VersionDotNetFrameworkStatus  = @((New-VbRow))
            VersionSharePointServerStatus = @((New-WarnRow))
            VersionWindowsServerStatus    = @((New-VerifiedRow))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 1
        $with.Summary.Ok | Should -Be 2
        $with.Summary.RowFail | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 2
        $with.IsAlert | Should -BeTrue
        $verified = ConvertTo-SPSWeatherReport -Section ([ordered]@{ SPAPIHttpStatus = $sections.SPAPIHttpStatus; VersionBaselineStatus = @((New-VerifiedRow)) })
        $verified.Summary.Fail | Should -Be 0
        $verified.Summary.Warn | Should -Be 0
        $verified.Summary.Ok | Should -Be 2
        $verified.IsAlert | Should -BeFalse
        $none = ConvertTo-SPSWeatherReport -Section ([ordered]@{ SPAPIHttpStatus = $sections.SPAPIHttpStatus; VersionBaselineStatus = @() })
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.Summary.Ok | Should -Be 1
        $none.IsAlert | Should -BeFalse
    }

    It 'counts the rows of one section as one unit with the worst status, and keeps the count of the rows' {
        $sections = [ordered]@{
            SPAPIHttpStatus              = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            VersionDotNetFrameworkStatus = @((New-VbRow), (New-VbRow -Server 'APP2'), (New-VerifiedRow))
        }
        $result = ConvertTo-SPSWeatherReport -Section $sections
        $result.Summary.Fail | Should -Be 1
        $result.Summary.Warn | Should -Be 0
        $result.Summary.Ok | Should -Be 1
        $result.Summary.RowFail | Should -Be 2
        $result.Summary.RowOk | Should -Be 2
        $result.IsAlert | Should -BeTrue
    }
}

Describe 'Dashboard with version baseline rows' {
    It 'shows the area and the section with their names, and the rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow), (New-WarnRow), (New-VerifiedRow)))
        $html | Should -Match 'Versions - \.NET Framework'
        $html | Should -Match 'Versions - SharePoint Server'
        $html | Should -Match 'Versions - Windows Server'
        $html | Should -Match '<h4>Versions</h4>'
        $html | Should -Match '<h4>Security</h4>'
        $html | Should -Not -Match 'Versions &amp; support'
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
        $links | Should -Contain 'd-VersionDotNetFrameworkStatus'
        $sections | Should -Contain 'd-VersionDotNetFrameworkStatus'
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VbRow), (New-VerifiedRow))) -Language 'fr-FR'
        $html | Should -Match 'Versions - \.NET Framework'
        $html | Should -Match '<h4>Versions</h4>'
        $html | Should -Match '<h4>S&#233;curit&#233;</h4>'
        $html | Should -Match 'AdvisoryNotFixed'
        $html | Should -Match 'CVE-2026-142748'
        $html | Should -Not -Match 'Versions &amp; support'
    }

    It 'adds nothing for a farm with no row: no area card, no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'Versions - Windows Server'
        $quiet | Should -Not -Match '<h4>Versions</h4>'
        $quiet | Should -Not -Match '<h4>Security</h4>'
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
    It 'lists the row among the alerts, under its own area (Security for a CVE), with the server, the product, the check and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128274; Security &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Not -Match '&#128230; Versions'
        $html | Should -Match '<b>APP1 / \.NET Framework / AdvisoryNotFixed</b>'
        $html | Should -Match 'is under 4\.8\.4813\.0'
    }

    It 'counts the failure and the warning of the area, and names the area in French' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow), (New-WarnRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128274; Security &nbsp;&middot;&nbsp; 2 items'
        $html | Should -Match '<b>APP2 / SharePoint Server / BuildSupportEnding</b>'
        $fr = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VbRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Language 'fr-FR'
        $fr | Should -Match '&#128274; S&#233;curit&#233;'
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
        $html | Should -Match '&#128230; Versions &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Not -Match '&#128274; Security'
        $html | Should -Match '<b>Versions / NotChecked</b>'
        $html | Should -Match 'The list of the servers of the farm could not be read'
        $report = ConvertTo-SPSWeatherReport -Section ([ordered]@{ VersionBaselineStatus = @($row) })
        $report.Summary.Fail | Should -Be 0
        $report.Summary.Warn | Should -Be 1
        $report.IsAlert | Should -BeTrue
    }

    It 'says nothing about it when there is no row, and nothing for a Verified row that has no recommendation' {
        $none = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $none | Should -Not -Match '&#128230; Versions'
        $none | Should -Not -Match '&#128274; Security'
        $info = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VerifiedRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $info | Should -Not -Match '&#128230; Versions'
        $info | Should -Not -Match '&#128274; Security'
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
        $text | Should -Match 'Security 1 failure, 1 warning'
        $text | Should -Match 'CONTENT srvcontent ALERT'
    }

    It 'lists it under its name in French' {
        $mail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult @((New-Entry -Rows @((New-VbRow)))) -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:11:42' -Language 'fr-FR'
        (Get-Text -Mail $mail) | Should -Match 'Sécurité'
    }

    It 'says all clear for a farm whose only row is a Verified one, and lists no area' {
        $mail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult @((New-Entry -Rows @((New-VerifiedRow)))) -Application 'zebes' -Environment 'PROD' -Version '3.9.0' -ExecutedBy 'DOM\jc' -Duration '00:11:42' -Language 'en-US'
        $text = Get-Text -Mail $mail
        $text | Should -Not -Match 'Versions|Security'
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
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -like 'Version*Status' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'APP1 / AdvisoryNotFixed / CVE-2026-142748' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'APP2 / BuildSupportEnding / 16.0.19127.20100' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -like '*Verified*' }) | Should -BeNullOrEmpty
        ($items | Where-Object { $_.severity -eq 'warn' }).cause | Should -Match 'is supported until'
        # The area of an item is the one of its row: the end of support and the CVE are about security
        ($items | Where-Object { $_.severity -eq 'fail' }).area | Should -Be 'Security'
        ($items | Where-Object { $_.severity -eq 'warn' }).area | Should -Be 'Security'
    }

    It 'lists nothing when the farm has no row, or only a Verified one' {
        $none = Get-VbData -Current (New-ReportWith -Rows @())
        @(@($none.farms)[0].attention | Where-Object { $_.section -like 'Version*Status' }).Count | Should -Be 0
        $verified = Get-VbData -Current (New-ReportWith -Rows @((New-VerifiedRow)))
        @(@($verified.farms)[0].attention | Where-Object { $_.section -like 'Version*Status' }).Count | Should -Be 0
    }

    It 'follows an item from one run to the next: a build that changes in the detail is the same item, with the same start' {
        $previous = New-ReportWith -Rows @((New-VbRow -Detail 'System.Web.dll 4.8.4806.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.'))
        $current = New-ReportWith -Rows @((New-VbRow -Detail 'System.Web.dll 4.8.4810.0 is under 4.8.4813.0, the build that fixes CVE-2026-142748.'))
        $data = Get-VbData -Previous $previous -Current $current
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -like 'Version*Status' })
        $items.Count | Should -Be 1
        $items[0].since | Should -Be '2026-12-07'
    }

    It 'starts again when the finding changes its check: a build whose support ended is not the build whose support was ending' {
        $previous = New-ReportWith -Rows @((New-VbRow -Product 'SharePoint Server' -Check 'BuildSupportEnding' -Target '16.0.19127.20100' -IsInfo $true))
        $current = New-ReportWith -Rows @((New-VbRow -Product 'SharePoint Server' -Check 'BuildOutOfSupport' -Target '16.0.19127.20100'))
        $data = Get-VbData -Previous $previous -Current $current
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -like 'Version*Status' })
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
    It 'exist in both languages, and the French section and the Security area are not the English ones' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($key in 'Area_Versions', 'Area_Security', 'Section_VersionWindowsServerStatus', 'Section_VersionSharePointServerStatus', 'Section_VersionDotNetFrameworkStatus', 'Section_VersionWorkflowManagerStatus', 'Section_VersionSqlServerStatus', 'Section_VersionBaselineStatus') {
                $en[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -BeNullOrEmpty
            }
            # The product names are the same in both languages; what is said about the baseline is not
            $fr['Section_VersionBaselineStatus'] | Should -Not -Be $en['Section_VersionBaselineStatus']
            $fr['Area_Security'] | Should -Not -Be $en['Area_Security']
        }
    }

    It 'shows the number of exceptions of the check in the cockpit as a count, and the two delays as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw -Encoding UTF8
        $js | Should -Match "name === 'VersionBaseline\.Exceptions'\) return n0\(v\)"
        $js | Should -Not -Match "name\.indexOf\('VersionBaseline\.'\) === 0\) return n0\(v\)"
    }
}

Describe 'SQL Server rows in what a run produces' {
    BeforeAll {
        function script:New-SqlRow {
            param([string]$Server = 'SQL1', [string]$Check = 'AdvisoryNotFixed', [string]$Target = 'SQL2022-2026-12', [bool]$IsInfo = $true, [string]$Detail = 'SQL2022-2026-12 (Important): SQL Server build 16.0.1000.6 (RTM) is on the GDR track and is under the build that fixes it on that track, 16.0.1230.4.', [string]$Recommendation = 'Install the update KB5136059 on this SQL Server instance.')
            New-VbRow -Server $Server -Product 'SQL Server' -Check $Check -Target $Target -IsInfo $IsInfo -Detail $Detail -Recommendation $Recommendation
        }
    }

    It 'has a line of its own in the Security card for the update that it lacks, one in the Versions card for what is verified, and a table of its own in the detail, in both languages (<Language>)' -ForEach @(
        @{ Language = 'en-US'; Security = 'Security'; Card = 'Versions'; Verified = '1 verified' }
        @{ Language = 'fr-FR'; Security = 'S&#233;curit&#233;'; Card = 'Versions'; Verified = '1 v&#233;rifi&#233;(s)' }
    ) {
        $rows = @((New-SqlRow), (New-SqlRow -Server 'SQL2' -Check 'Verified' -Target '' -Detail 'SQL Server 2022 is supported until 2033-01-11' -Recommendation ''), (New-VerifiedRow))
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows $rows) -Language $Language
        $pattern = '<div class="rowline"><span>([^<]+)</span><span class="v (ok|warn|fail)">([^<]+)</span></div>'
        $cards = @($html -split '<div class="card">' | Select-Object -Skip 1 | ForEach-Object { $_.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0] })
        $security = @($cards | Where-Object { $_ -match "<h4>$([regex]::Escape($Security))</h4>" })
        $security.Count | Should -Be 1
        $securityLines = @([regex]::Matches($security[0], $pattern) | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
        @($securityLines | Where-Object { $_ -like 'Versions - SQL Server|warn|*' }).Count | Should -Be 1
        $card = @($cards | Where-Object { $_ -match "<h4>$([regex]::Escape($Card))</h4>" })
        $card.Count | Should -Be 1
        $lines = @([regex]::Matches($card[0], $pattern) | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
        $lines | Should -Contain "Versions - SQL Server|ok|$Verified"
        $card[0] | Should -Match '<div class="vsent">SQL Server 2022 is supported until 2033-01-11</div>'
        $html | Should -Match 'id="d-VersionSqlServerStatus"'
        $detail = [regex]::Match($html, '(?s)id="d-VersionSqlServerStatus".*?</details>').Value
        $detail | Should -Match 'SQL2022-2026-12'
        $detail | Should -Match '16\.0\.1000\.6'
        $detail | Should -Not -Match 'Windows Server 2022 is supported'
    }

    It 'is listed in the short alert email under the Security area, with the server, the product and the check' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-SqlRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128274; Security &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>SQL1 / SQL Server / AdvisoryNotFixed</b>'
        $html | Should -Match 'is on the GDR track'
    }

    It 'is told apart by its server, its check and its target, the section saying the product, so that the cockpit follows an update from one run to the next' {
        $identity = InModuleScope SPSWeather.Common -Parameters @{ R = (New-SqlRow) } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionSqlServerStatus' -Row $R }
        $identity.Id | Should -Be 'VersionSqlServerStatus|sql1|advisorynotfixed|sql2022-2026-12'
        $same = InModuleScope SPSWeather.Common -Parameters @{ R = (New-SqlRow -Detail 'another build') } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionSqlServerStatus' -Row $R }
        $same.Id | Should -Be $identity.Id
    }

    It 'counts a failing row as a failure and a warning as a warning, and a Verified row as healthy' {
        $severity = { param($Row) InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R } }
        & $severity (New-SqlRow -IsInfo $false -Check 'LifecycleEnded' -Target 'SqlServer2016') | Should -Be 'fail'
        & $severity (New-SqlRow) | Should -Be 'warn'
        & $severity (New-SqlRow -Check 'Verified' -Target '' -Recommendation '' -Detail 'SQL Server 2022 is supported until 2033-01-11') | Should -Be 'ok'
    }

    It 'goes to the SQL Server section of the report, and the section is in the Versions area before the baseline' {
        $sections = Get-SPSVersionBaselineSection -Row @((New-SqlRow), (New-VbRow))
        @($sections['VersionSqlServerStatus']).Count | Should -Be 1
        @($sections['VersionDotNetFrameworkStatus']).Count | Should -Be 1
        @($sections['VersionBaselineStatus']).Count | Should -Be 0
        $names = @($sections.Keys)
        $names.IndexOf('VersionSqlServerStatus') | Should -BeLessThan $names.IndexOf('VersionBaselineStatus')
    }

    It 'shows in the cockpit an item to watch for the update that a SQL Server lacks, with its section' {
        $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
        New-Item -Path $res -ItemType Directory -Force | Out-Null
        $when = [datetime]'2026-12-09T08:00:00'
        $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
        [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject (New-ReportWith -Rows @((New-SqlRow), (New-SqlRow -Server 'SQL2' -Check 'Verified' -Target '' -Recommendation '' -Detail 'SQL Server 2022 is supported until 2033-01-11'))) -Depth 6))
        (Get-Item -LiteralPath $file).LastWriteTime = $when
        $data = InModuleScope SPSWeather.Common -Parameters @{ R = $res } {
            param($R)
            Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now ([datetime]'2026-12-09T09:00:00') -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
        }
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'VersionSqlServerStatus' })
        $items.Count | Should -Be 1
        $items[0].name | Should -Be 'SQL1 / AdvisoryNotFixed / SQL2022-2026-12'
        $items[0].severity | Should -Be 'warn'
    }
}

Describe 'Application rows in what a run produces' {
    BeforeAll {
        function script:New-AppRow {
            param([string]$Server = 'WFE1', [string]$Product = 'Notepad++', [string]$Check = 'BelowMinimum', [string]$Target = 'NPP-min', [bool]$IsInfo = $true, [string]$Detail = 'Notepad++ is 8.5.1, under the minimum 8.6.0.', [string]$Recommendation = 'Update Notepad++ on this server to 8.6.0 or later.')
            New-VbRow -Server $Server -Product $Product -Check $Check -Target $Target -IsInfo $IsInfo -Detail $Detail -Recommendation $Recommendation
        }
    }

    It 'has a line of its own in the card of the Versions area and one table in the detail for every application, in both languages (<Language>)' -ForEach @(
        @{ Language = 'en-US'; Card = 'Versions'; Title = 'Versions - Applications' }
        @{ Language = 'fr-FR'; Card = 'Versions'; Title = 'Versions - Applications' }
    ) {
        $rows = @((New-AppRow), (New-AppRow -Server 'WFE2' -Product 'SQL Server Management Studio' -Check 'Verified' -Target '' -Detail 'version 20.2.30.0 has the fix for CVE-2026-1' -Recommendation ''), (New-VerifiedRow))
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows $rows) -Language $Language
        $card = @($html -split '<div class="card">' | Select-Object -Skip 1 | ForEach-Object { $_.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0] } | Where-Object { $_ -match "<h4>$([regex]::Escape($Card))</h4>" })
        $card.Count | Should -Be 1
        $lines = @([regex]::Matches($card[0], '<div class="rowline"><span>([^<]+)</span><span class="v (ok|warn|fail)">([^<]+)</span></div>') | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
        @($lines | Where-Object { $_ -like "$Title|warn|*" }).Count | Should -Be 1
        @([regex]::Matches($html, 'id="d-VersionApplicationStatus"')).Count | Should -Be 1
        $detail = [regex]::Match($html, '(?s)id="d-VersionApplicationStatus".*?</details>').Value
        $detail | Should -Match 'Notepad\+\+'
        $detail | Should -Match 'SQL Server Management Studio'
        $detail | Should -Not -Match 'Windows Server 2022 is supported'
    }

    It 'adds no section and no line when no application has a row, which is the page of before' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VerifiedRow)))
        $html | Should -Not -Match 'id="d-VersionApplicationStatus"'
        $html | Should -Not -Match 'Versions - Applications'
    }

    It 'is listed in the short alert email under the Versions area, with the server, the product and the check' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-AppRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128230; Versions &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>WFE1 / Notepad\+\+ / BelowMinimum</b>'
        $html | Should -Match 'under the minimum 8\.6\.0'
    }

    It 'is told apart by its server, its check, its product and its target, so that two applications never share an item of the cockpit' {
        $identity = InModuleScope SPSWeather.Common -Parameters @{ R = (New-AppRow) } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionApplicationStatus' -Row $R }
        $identity.Id | Should -Be 'VersionApplicationStatus|wfe1|belowminimum|notepad++|npp-min'
        $identity.Name | Should -Be 'WFE1 / BelowMinimum / Notepad++ / NPP-min'
        $same = InModuleScope SPSWeather.Common -Parameters @{ R = (New-AppRow -Detail 'Notepad++ is 8.5.2, under the minimum 8.6.0.') } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionApplicationStatus' -Row $R }
        $same.Id | Should -Be $identity.Id
        $other = InModuleScope SPSWeather.Common -Parameters @{ R = (New-AppRow -Product 'SQL Server Management Studio') } { param($R) Get-SPSWeatherItemIdentity -Section 'VersionApplicationStatus' -Row $R }
        $other.Id | Should -Not -Be $identity.Id
    }

    It 'counts a failing row as a failure, a row that has a recommendation as a warning, and a Verified row as healthy' {
        $severity = { param($Row) InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R } }
        & $severity (New-AppRow -IsInfo $false -Check 'AdvisoryNotFixed' -Target 'CVE-2026-1') | Should -Be 'fail'
        & $severity (New-AppRow) | Should -Be 'warn'
        & $severity (New-AppRow -Check 'NotChecked' -Target '') | Should -Be 'warn'
        & $severity (New-AppRow -Check 'Verified' -Target '' -Recommendation '' -Detail 'version 8.9.0 is at least the minimum 8.6.0') | Should -Be 'ok'
    }

    It 'shows in the cockpit an item to watch for an application that is under its minimum, one for each application, with the section' {
        $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
        New-Item -Path $res -ItemType Directory -Force | Out-Null
        $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
        $rows = @((New-AppRow), (New-AppRow -Product 'SQL Server Management Studio' -Detail 'SQL Server Management Studio is 19.1, under the minimum 20.0.'), (New-AppRow -Server 'WFE2' -Check 'Verified' -Target '' -Recommendation '' -Detail 'version 8.9.0 is at least the minimum 8.6.0'))
        [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject (New-ReportWith -Rows $rows) -Depth 6))
        (Get-Item -LiteralPath $file).LastWriteTime = [datetime]'2026-12-09T08:00:00'
        $data = InModuleScope SPSWeather.Common -Parameters @{ R = $res } {
            param($R)
            Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now ([datetime]'2026-12-09T09:00:00') -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
        }
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'VersionApplicationStatus' })
        $items.Count | Should -Be 2
        @($items | ForEach-Object { $_.name }) | Should -Contain 'WFE1 / BelowMinimum / Notepad++ / NPP-min'
        @($items | ForEach-Object { $_.name }) | Should -Contain 'WFE1 / BelowMinimum / SQL Server Management Studio / NPP-min'
        foreach ($item in $items) { $item.severity | Should -Be 'warn' }
    }

    It 'has its title in both languages, which is not its key, and the area of the Versions (or of the Security for a CVE)' {
        $titles = InModuleScope SPSWeather.Common { @{ en = (Get-SPSWeatherResource -Language 'en-US')['Section_VersionApplicationStatus']; fr = (Get-SPSWeatherResource -Language 'fr-FR')['Section_VersionApplicationStatus'] } }
        $titles.en | Should -Be 'Versions - Applications'
        $titles.fr | Should -Be 'Versions - Applications'
        $map = InModuleScope SPSWeather.Common { @{ Below = (Get-SPSWeatherRowArea -Section 'VersionApplicationStatus' -Row ([PSCustomObject]@{ Check = 'BelowMinimum' })); Advisory = (Get-SPSWeatherRowArea -Section 'VersionApplicationStatus' -Row ([PSCustomObject]@{ Check = 'AdvisoryNotFixed' })) } }
        $map.Below | Should -Be 'Versions'
        $map.Advisory | Should -Be 'Security'
    }
}
