# Tests of the Office Online Server rows (OfficeOnlineStatus) in what a run produces (#155): the severity model, the dashboard, the short alert
# email, the identity that follows an item from one run to the next, the cockpit dataset, the run journal and the texts in both languages.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-OosRow {
        param([string]$Server = 'SRVWFE2', [string]$Check = 'DiscoveryUnreachable', [string]$Target = 'oos.contoso.com', [bool]$IsInfo = $false, [string]$Detail = 'This server did not get the discovery of the Office Online Server at https://oos.contoso.com/hosting/discovery: HTTP 503.', [string]$Recommendation = 'Check that the address answers from this server')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Check = $Check; Target = $Target; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
    }
    function script:New-VerifiedRow {
        param([string]$Target = 'oos.contoso.com', [string]$Detail = 'The discovery was reached from 2 servers (SRVWFE1, SRVWFE2); the proof key matches (AAAAAAAAAAAA); the WOPI zone external-https is one that the Office Online Server answers for.')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = ''; Check = 'Verified'; Target = $Target; Detail = $Detail; Recommendation = ''; IsInfo = $true }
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
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name OfficeOnlineStatus -Value @($Rows) }
        $report
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'An Office Online Server row in the severity model' {
    It 'is a failure for a failing check and a warning for the others, since a warning has a recommendation' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'ProofKeyMismatch'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'ZoneMismatch'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
        }
    }

    It 'counts in the summary of the report as one check for the section with its worst status, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus    = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            OfficeOnlineStatus = @((New-OosRow), (New-OosRow -Check 'ZoneMismatch' -IsInfo $true -Server ''))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 0
        $with.Summary.Ok | Should -Be 1
        $with.Summary.RowFail | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 1
        $with.IsAlert | Should -BeTrue
        $sections.OfficeOnlineStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'A healthy Office Online Server in what a run produces (#165)' {
    It 'counts a Verified row as healthy, never as an alert, so that the area shows a farm that is fine' {
        $sections = [ordered]@{
            SPAPIHttpStatus    = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            OfficeOnlineStatus = @((New-VerifiedRow), (New-VerifiedRow -Target 'SharePoint' -Detail 'AllowOAuthOverHttp is off.'))
        }
        $report = ConvertTo-SPSWeatherReport -Section $sections
        $report.Summary.Fail | Should -Be 0
        $report.Summary.Warn | Should -Be 0
        $report.Summary.Ok | Should -Be 2
        $report.Summary.RowOk | Should -Be 3
        $report.IsAlert | Should -BeFalse
    }

    It 'shows the area and the section in the dashboard, with what was verified' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VerifiedRow)))
        $html | Should -Match 'Office Online Server - Link with SharePoint'
        $html | Should -Match '<h4>Web applications</h4>'
        $html | Should -Not -Match '<h4>Office Online Server</h4>'
        $html | Should -Match '1 verified'
        $html | Should -Match '<div class="vsent">The discovery was reached from 2 servers'
        $html | Should -Match 'Verified'
        $html | Should -Match 'discovery was reached from 2 servers'
        $html | Should -Match 'proof key matches'
    }

    It 'says how many rows were verified without a sentence when there are several, since a sentence would speak for one only' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VerifiedRow), (New-VerifiedRow -Target 'SharePoint' -Detail 'AllowOAuthOverHttp is off.')))
        $html | Should -Match '2 verified'
        $html | Should -Not -Match '<div class="vsent">'
    }

    It 'speaks French in the dashboard and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @((New-VerifiedRow))) -Language 'fr-FR'
        $html | Should -Match 'Office Online Server - Liaison avec SharePoint'
        $html | Should -Match 'Verified'
    }

    It 'does not put a Verified row in the short alert email: nothing is wrong' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-VerifiedRow))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Not -Match 'Office Online Server'
        $html | Should -Not -Match 'Web applications'
        $html | Should -Not -Match 'Verified'
    }

    It 'lists a failure next to Verified rows in the email, and only the failure' {
        $rows = @((New-OosRow), (New-VerifiedRow))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match 'Web applications &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Not -Match 'Verified'
    }

    It 'does not list a Verified row as an item to watch in the cockpit' {
        $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
        New-Item -Path $res -ItemType Directory -Force | Out-Null
        $now = [datetime]'2026-12-03T09:00:00'
        $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
        [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject (New-ReportWith -Rows @((New-VerifiedRow), (New-OosRow))) -Depth 6))
        (Get-Item -LiteralPath $file).LastWriteTime = $now.AddHours(-1)
        $data = InModuleScope SPSWeather.Common -Parameters @{ R = $res; N = $now } {
            param($R, $N)
            Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now $N -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
        }
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'OfficeOnlineStatus' })
        $items.Count | Should -Be 1
        $items[0].name | Should -Be 'SRVWFE2 / DiscoveryUnreachable / oos.contoso.com'
    }
}

Describe 'Dashboard with Office Online Server rows' {
    It 'shows the area and the section with their names, and the rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-OosRow))
        $html | Should -Match 'Office Online Server - Link with SharePoint'
        $html | Should -Match '<h4>Web applications</h4>'
        $html | Should -Not -Match '<h4>Office Online Server</h4>'
        $html | Should -Match 'SRVWFE2'
        $html | Should -Match 'DiscoveryUnreachable'
        $html | Should -Match 'oos\.contoso\.com'
        $html | Should -Match 'Check that the address answers from this server'
    }

    It 'gives the area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-OosRow))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $links | Should -Contain 'd-OfficeOnlineStatus'
        $sections | Should -Contain 'd-OfficeOnlineStatus'
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-OosRow)) -Language 'fr-FR'
        $html | Should -Match 'Office Online Server - Liaison avec SharePoint'
        $html | Should -Match 'DiscoveryUnreachable'
        $html | Should -Not -Match 'Link with SharePoint'
    }

    It 'adds nothing for a farm with no row: no area card, no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'Link with SharePoint'
        $quiet | Should -Not -Match '<h4>Web applications</h4>'
        $quiet.Length | Should -Be $absent.Length
    }

    It 'counts a failing row in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-OosRow -Check 'ZoneMismatch' -IsInfo $true -Server ''))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-OosRow))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }
}

Describe 'Short alert email with Office Online Server rows' {
    It 'lists the row among the alerts, under the Web applications area, with the server, the target and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-OosRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128273; Web applications &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>SRVWFE2 / oos\.contoso\.com</b>'
        $html | Should -Match 'HTTP 503'
    }

    It 'names only the target for a row of the farm, which has no server' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-OosRow -Server '' -Check 'ProofKeyMismatch')) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>oos\.contoso\.com</b>'
    }

    It 'says nothing about it when there is no row' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Not -Match 'Office Online Server'
    }

    It 'puts the failures before the warnings of the same area, so that a cap never hides a failure' {
        $rows = @((New-OosRow -Server '' -Check 'ZoneMismatch' -IsInfo $true -Target 'WARNTARGET'), (New-OosRow -Target 'FAILTARGET'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('FAILTARGET') | Should -BeLessThan $html.IndexOf('WARNTARGET')
    }
}

Describe 'Identity of an Office Online Server row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'OfficeOnlineStatus' -Row $R }
        }
    }

    It 'is the server, the check and the target, whatever the detail, so that a status that changes stays the same item' {
        $a = Get-Identity -Row (New-OosRow)
        $b = Get-Identity -Row (New-OosRow -Detail 'This server did not get the discovery of the Office Online Server at https://oos.contoso.com/hosting/discovery: HTTP 500.')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'OfficeOnlineStatus|srvwfe2|discoveryunreachable|oos.contoso.com'
        $a.Name | Should -Be 'SRVWFE2 / DiscoveryUnreachable / oos.contoso.com'
    }

    It 'has no server in its name for a row of the farm' {
        (Get-Identity -Row (New-OosRow -Server '' -Check 'ProofKeyMismatch')).Name | Should -Be 'ProofKeyMismatch / oos.contoso.com'
    }

    It 'tells two servers, two checks and two targets apart' {
        (Get-Identity -Row (New-OosRow -Server 'A')).Id | Should -Not -Be (Get-Identity -Row (New-OosRow -Server 'B')).Id
        (Get-Identity -Row (New-OosRow -Check 'ProofKeyMismatch')).Id | Should -Not -Be (Get-Identity -Row (New-OosRow -Check 'ZoneMismatch')).Id
        (Get-Identity -Row (New-OosRow -Target 'x.contoso.com')).Id | Should -Not -Be (Get-Identity -Row (New-OosRow -Target 'y.contoso.com')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        (Get-Identity -Row (New-OosRow -Detail 'HTTP 503 from the discovery' -Recommendation 'Check the address')).Detail | Should -Be 'HTTP 503 from the discovery'
    }
}

Describe 'Cockpit dataset with Office Online Server rows' {
    BeforeAll {
        function script:Get-OosData {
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

    It 'lists a difference as an item to watch, with its name, its section and its severity' {
        $data = Get-OosData -Snapshot (New-ReportWith -Rows @((New-OosRow), (New-OosRow -Server '' -Check 'ZoneMismatch' -IsInfo $true -Detail 'SharePoint uses the WOPI zone internal-https; the Office Online Server answers for external-https.')))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'OfficeOnlineStatus' })
        $items.Count | Should -Be 2
        @($items | Where-Object { $_.area -eq 'WebApplications' }).Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'SRVWFE2 / DiscoveryUnreachable / oos.contoso.com' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'ZoneMismatch / oos.contoso.com' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -eq 'ZoneMismatch / oos.contoso.com' }).cause | Should -Match 'WOPI zone'
    }

    It 'lists nothing when the farm has no row' {
        $data = Get-OosData -Snapshot (New-ReportWith -Rows @())
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'OfficeOnlineStatus' }).Count | Should -Be 0
    }
}

Describe 'The run journal with the Office Online Server settings' {
    It 'is taken by the run setting, which shows the checks that are off next to the exclusions' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('ZoneMismatch'); Exceptions = @(@{ Check = 'ClassicAuthentication'; Target = 'Legacy' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('OfficeOnlineStatus') } -OfficeOnlineSetting $setting
        $run.Record.thresholds.'OfficeOnline.Exceptions'.value | Should -Be 1
        @($run.Record.exclusionRules) | Should -Contain 'OfficeOnline.ZoneMismatch'
        @($run.Record.exclusionRules) | Should -Contain 'OfficeOnlineStatus'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'OfficeOnline.Exceptions'
    }
}

Describe 'Texts of the Office Online Server check' {
    It 'exist in both languages, and the French section is not the English one' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($key in 'Area_WebApplications', 'Section_OfficeOnlineStatus') {
                $en[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -BeNullOrEmpty
            }
            $fr['Section_OfficeOnlineStatus'] | Should -Not -Be $en['Section_OfficeOnlineStatus']
        }
    }

    It 'shows the settings of the check in the cockpit as counts, not as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw
        $js | Should -Match "name\.indexOf\('OfficeOnline\.'\) === 0\) return n0\(v\)"
    }
}
