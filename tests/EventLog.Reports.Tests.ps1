# Tests of the rows of the Event Log section (SYSEventViewerAppErrors) in what a run produces (#151): the severity model, the
# dashboard, the short alert email, the identity that follows an item from one run to the next, the cockpit dataset, the settings
# recorded by the run and the texts in both languages. Without the EventLog block the rows are the ones of before, and so is what
# is built from them.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    # A row of the legacy shape: one for each event ID
    function script:New-LegacyRow {
        param([string]$Server = 'SRVAPP1', $Id = 5586, [string]$Name = 'Contoso-Provider', $Count = 3)
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; ID = $Id; Severity = 'Error'; Name = $Name; Count = $Count }
    }
    # A row of the shape of the EventLog block
    function script:New-ListedRow {
        param([string]$Server = 'SRVAPP1', [int]$Id = 8313, [string]$Severity = 'Error', [string]$Name = 'Microsoft-SharePoint Products-SharePoint Foundation', [int]$Count = 3,
            [string]$Detail = 'OWSTIMER: ProfileService.svc on srvapp2.contoso.com (active 3, failed 1)', [string]$LastSeen = '2026-12-02 05:45', [string]$FindingKey = 'srvapp2.contoso.com|ProfileService.svc')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; ID = $Id; Severity = $Severity; Name = $Name; Count = $Count; Detail = $Detail; LastSeen = $LastSeen; FindingKey = $FindingKey }
    }
    function script:Get-DashboardHtml {
        param($Report, [string]$Language = 'en-US')
        $file = Join-Path -Path $TestDrive -ChildPath ('dash-' + [guid]::NewGuid().ToString('N') + '.html')
        [void](Export-SPSWeatherReport -InputObject $Report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Version '3.7.0' -ExecutedBy 'DOM\jc' -Duration '00:01:00' -History @() -Language $Language)
        [System.IO.File]::ReadAllText($file)
    }
    function script:New-ReportWith {
        param($Rows)
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name SYSEventViewerAppErrors -Value @($Rows) }
        $report
    }
    function script:Get-Identity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section SYSEventViewerAppErrors -Row $R }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'An event row in the severity model' {
    It 'is a failure for Error, a warning for Warning and nothing for a row that says there is nothing' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Server = 'S'; ID = 8313; Severity = 'Error'; Name = 'P'; Count = 3; Detail = 'x'; LastSeen = ''; FindingKey = 'k' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Server = 'S'; ID = 8313; Severity = 'Warning'; Name = 'P'; Count = 1; Detail = 'x'; LastSeen = ''; FindingKey = 'k' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Server = 'S'; ID = 'Non Applicable'; Severity = 'Non Applicable'; Name = 'No watched event found the last 24h'; Count = '0'; Detail = ''; LastSeen = ''; FindingKey = '' }) | Should -Be 'ok'
        }
    }

    It 'counts in the summary: an alert is a failure and a watched warning is a warning, one unit for the section with its worst status' {
        $rows = @((New-ListedRow -Severity 'Error'), (New-ListedRow -Id 6398 -Severity 'Warning' -Detail 'a' -FindingKey ''))
        $summary = ConvertTo-SPSWeatherReport -Section ([ordered]@{ SYSEventViewerAppErrors = $rows })
        $summary.Summary.Fail | Should -Be 1
        $summary.Summary.Warn | Should -Be 0
        $summary.Summary.RowFail | Should -Be 1
        $summary.Summary.RowWarn | Should -Be 1
        $summary.IsAlert | Should -BeTrue
        $warnOnly = ConvertTo-SPSWeatherReport -Section ([ordered]@{ SYSEventViewerAppErrors = @($rows[1]) })
        $warnOnly.Summary.Fail | Should -Be 0
        $warnOnly.Summary.Warn | Should -Be 1
    }
}

Describe 'Dashboard with event rows' {
    It 'shows the detail and the last time of the event, and never the key that follows the item' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-ListedRow))
        $html | Should -Match '<th>Detail</th>'
        $html | Should -Match '<th>LastSeen</th>'
        $html | Should -Match 'ProfileService\.svc on srvapp2\.contoso\.com \(active 3, failed 1\)'
        $html | Should -Match '2026-12-02 05:45'
        $html | Should -Not -Match 'FindingKey'
        $html | Should -Not -Match 'srvapp2\.contoso\.com\|ProfileService'
    }

    It 'escapes what an event says' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-ListedRow -Id 1000 -Detail '<img src=x onerror=alert(1)> & "quoted"' -FindingKey ''))
        $html | Should -Not -Match '<img src=x'
        $html | Should -Match '&lt;img src=x onerror=alert\(1\)&gt;'
    }

    It 'has no Detail column for rows of the legacy shape' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-LegacyRow))
        $html | Should -Not -Match '<th>Detail</th>'
        $html | Should -Not -Match '<th>LastSeen</th>'
        $html | Should -Match 'Contoso-Provider'
    }

    It 'counts an alert in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-ListedRow -Severity 'Warning'))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-ListedRow -Severity 'Error'))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }

    It 'speaks French when asked, and keeps what the event says untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-ListedRow)) -Language 'fr-FR'
        $html | Should -Match 'Erreurs du journal'
        $html | Should -Match 'ProfileService\.svc on srvapp2\.contoso\.com \(active 3, failed 1\)'
    }
}

Describe 'Short alert email with event rows' {
    It 'names the server and the ID, says what the event reports, and how many times' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-ListedRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>SRVAPP1 / 8313</b>'
        $html | Should -Match 'ProfileService\.svc on srvapp2\.contoso\.com \(active 3, failed 1\) (·|&#183;) 3 times'
        $html | Should -Not -Match 'FindingKey'
    }

    It 'says one time for one event, and speaks French when asked' {
        $one = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-ListedRow -Count 1 -Severity 'Warning')) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $one | Should -Match '(·|&#183;) 1 time<'
        $fr = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-ListedRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Language 'fr-FR'
        $fr | Should -Match '(·|&#183;) 3 fois<'
    }

    It 'escapes what an event says' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-ListedRow -Detail '<script>alert(1)</script>' -FindingKey '')) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match '&lt;script&gt;alert\(1\)&lt;/script&gt;'
    }

    It 'keeps the line of a row of the legacy shape as it was: the server and the provider, then the count' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-LegacyRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>SRVAPP1 / Contoso-Provider</b> <span style="color:#6b7280;font-size:12px;">&mdash; 3</span>'
        $html | Should -Not -Match 'times'
    }

    It 'keeps the server and Unreachable for a server that cannot be reached, in the new shape too' {
        $row = [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = 'SRVAPP1'; ID = 'Non Applicable'; Severity = 'Error'; Name = 'Unreachable'; Count = '0'; Detail = ''; LastSeen = ''; FindingKey = ''; IsInfo = $false }
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @($row)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>SRVAPP1 / Unreachable</b>'
        $html | Should -Not -Match 'times'
    }

    It 'puts the alerts before the warnings of the same area, so that a cap never hides an alert' {
        $rows = @((New-ListedRow -Server 'SRVW' -Severity 'Warning' -Id 6398 -Detail 'warn' -FindingKey ''), (New-ListedRow -Server 'SRVF' -Severity 'Error'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('SRVF / 8313') | Should -BeLessThan $html.IndexOf('SRVW / 6398')
    }
}

Describe 'Identity of an event row from one run to the next' {
    It 'is the one of before for a row of the legacy shape' {
        (Get-Identity -Row (New-LegacyRow)).Id | Should -Be 'SYSEventViewerAppErrors|srvapp1|5586|contoso-provider'
        (Get-Identity -Row (New-LegacyRow)).Name | Should -Be 'SRVAPP1 / 5586 / Contoso-Provider'
    }

    It 'is the server, the ID, the provider and the finding, whatever the count, the numbers of endpoints and the process' {
        $before = Get-Identity -Row (New-ListedRow)
        $after = Get-Identity -Row (New-ListedRow -Count 9 -LastSeen '2026-12-03 01:00' -Detail 'w3wp: ProfileService.svc on srvapp2.contoso.com (active 1, failed 3)')
        $after.Id | Should -Be $before.Id
        $before.Id | Should -Be 'SYSEventViewerAppErrors|srvapp1|8313|microsoft-sharepoint products-sharepoint foundation|srvapp2.contoso.com|profileservice.svc'
    }

    It 'tells two services of one server apart, and two servers of one service' {
        $profile = (Get-Identity -Row (New-ListedRow)).Id
        $search = (Get-Identity -Row (New-ListedRow -FindingKey 'srvapp2.contoso.com|SearchService.svc' -Detail 'OWSTIMER: SearchService.svc on srvapp2.contoso.com')).Id
        $other = (Get-Identity -Row (New-ListedRow -FindingKey 'srvapp3.contoso.com|ProfileService.svc')).Id
        @($profile, $search, $other | Select-Object -Unique).Count | Should -Be 3
    }

    It 'does not put the key in the name, and gives the detail and the cause of the event' {
        $identity = Get-Identity -Row (New-ListedRow)
        $identity.Name | Should -Be 'SRVAPP1 / 8313 / Microsoft-SharePoint Products-SharePoint Foundation'
        $identity.Detail | Should -Be 'OWSTIMER: ProfileService.svc on srvapp2.contoso.com (active 3, failed 1)'
        $identity.Cause | Should -Be 'OWSTIMER: ProfileService.svc on srvapp#.contoso.com (active #, failed #)'
    }
}

Describe 'Cockpit dataset with event rows' {
    BeforeAll {
        function script:Get-EventData {
            param($Snapshot)
            $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $res -ItemType Directory -Force | Out-Null
            $now = [datetime]'2026-12-02T09:00:00'
            $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
            [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $Snapshot -Depth 6))
            (Get-Item -LiteralPath $file).LastWriteTime = $now.AddHours(-1)
            InModuleScope SPSWeather.Common -Parameters @{ R = $res; N = $now } {
                param($R, $N)
                Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now $N -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
            }
        }
    }

    It 'lists each service that fails as an item to watch, with its severity and what the event reports' {
        $rows = @(
            (New-ListedRow -Severity 'Error'),
            (New-ListedRow -Severity 'Warning' -Count 1 -FindingKey 'srvapp2.contoso.com|SearchService.svc' -Detail 'OWSTIMER: SearchService.svc on srvapp2.contoso.com (active 1, failed 1)')
        )
        $data = Get-EventData -Snapshot (New-ReportWith -Rows $rows)
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'SYSEventViewerAppErrors' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.severity -eq 'fail' }).cause | Should -Match 'ProfileService'
        ($items | Where-Object { $_.severity -eq 'warn' }).cause | Should -Match 'SearchService'
    }

    It 'lists nothing when no watched event was found' {
        $none = [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = 'SRVAPP1'; ID = 'Non Applicable'; Severity = 'Non Applicable'; Name = 'No watched event found the last 24h'; Count = '0'; Detail = ''; LastSeen = ''; FindingKey = '' }
        $data = Get-EventData -Snapshot (New-ReportWith -Rows @($none))
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'SYSEventViewerAppErrors' }).Count | Should -Be 0
    }
}

Describe 'The settings of the event log in the record of the run' {
    It 'records the window, the threshold and the number of IDs, next to the other settings' {
        $setting = Get-SPSWeatherEventLogSetting -Config @{ EventLog = @{ LookbackHours = 48; Alert = @(8313, 6398); Exclude = @(1026) } }
        $record = (Get-SPSWeatherRunSetting -Config @{} -ConfigFile 'C:\x\zebes-PROD.psd1' -EventLogSetting $setting).Record
        $record.thresholds.'EventLog.LookbackHours'.value | Should -Be 48
        $record.thresholds.'EventLog.LookbackHours'.source | Should -Be 'config'
        $record.thresholds.'EventLog.AlertFromCount'.value | Should -Be 1
        $record.thresholds.'EventLog.AlertIds'.value | Should -Be 2
        $record.thresholds.'EventLog.ExcludedIds'.value | Should -Be 1
        $record.thresholds.SQLDiskFreeThresholdPercent.value | Should -Be 15
    }

    It 'is the record of before without it, and never holds an ID' {
        $without = Get-SPSWeatherRunSetting -Config @{} -ConfigFile 'C:\x\zebes-PROD.psd1'
        @($without.Record.thresholds.PSObject.Properties.Name | Where-Object -FilterScript { $_ -like 'EventLog.*' }).Count | Should -Be 0
        $setting = Get-SPSWeatherEventLogSetting -Config @{ EventLog = @{ Alert = @(4242) } }
        $json = (Get-SPSWeatherRunSetting -Config @{} -ConfigFile 'C:\x\zebes-PROD.psd1' -EventLogSetting $setting).Record | ConvertTo-Json -Depth 6
        $json | Should -Not -Match '4242'
    }
}

Describe 'Texts of the event log' {
    It 'exist in both languages, and the French ones are not the English ones' {
        InModuleScope SPSWeather.Common {
            foreach ($key in 'EventTimesOne', 'EventTimesMany', 'CockpitHoursShort') {
                $en = (Get-SPSWeatherResource -Language 'en-US')[$key]
                $fr = (Get-SPSWeatherResource -Language 'fr-FR')[$key]
                $en | Should -Not -BeNullOrEmpty
                $fr | Should -Not -BeNullOrEmpty
            }
            (Get-SPSWeatherResource -Language 'fr-FR')['EventTimesMany'] | Should -Not -Be (Get-SPSWeatherResource -Language 'en-US')['EventTimesMany']
            (Get-SPSWeatherResource -Language 'en-US')['EventTimesMany'] | Should -Match '\{0\}'
        }
    }
}
