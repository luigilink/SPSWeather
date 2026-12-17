# Tests of the IIS drift rows (IISDriftStatus) in what a run produces: the severity model, the dashboard, the short alert email, the
# identity that follows an item from one run to the next, the cockpit dataset and the texts in both languages.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-DriftRow {
        param([string]$Server = 'SRVWFE2', [string]$Check = 'MissingBinding', [string]$Site = 'SharePoint', [bool]$IsInfo = $false, [string]$Detail = 'SharePoint expects, and IIS does not have: https *:443:intranet.contoso.com', [string]$Recommendation = 'Provision the site again')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Check = $Check; Site = $Site; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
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
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name IISDriftStatus -Value @($Rows) }
        $report
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'An IIS drift row in the severity model' {
    It 'is a failure for a failing check and a warning for the others, since a warning has a recommendation' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'MissingSite'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'UnknownBinding'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
        }
    }

    It 'counts in the summary of the report like any other check, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            IISDriftStatus  = @((New-DriftRow), (New-DriftRow -Check 'UnknownBinding' -IsInfo $true -Server 'SRVWFE1'))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 0
        $with.Summary.Ok | Should -Be 1
        $with.Summary.RowFail | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 1
        $with.IsAlert | Should -BeTrue
        $sections.IISDriftStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'Dashboard with IIS drift rows' {
    It 'shows the section in the IIS area, with its name and its rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-DriftRow))
        $html | Should -Match 'IIS - Drift from SharePoint'
        $html | Should -Match 'SRVWFE2'
        $html | Should -Match 'MissingBinding'
        $html | Should -Match 'intranet\.contoso\.com'
        $html | Should -Match 'Provision the site again'
    }

    It 'gives the IIS area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-DriftRow))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $links | Should -Contain 'd-IISDriftStatus'
        $sections | Should -Contain 'd-IISDriftStatus'
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-DriftRow)) -Language 'fr-FR'
        $html | Should -Match 'IIS - (É|&#201;)carts avec SharePoint'
        $html | Should -Match 'MissingBinding'
        $html | Should -Not -Match 'Drift from SharePoint'
    }

    It 'adds nothing for a farm with no difference: no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'Drift from SharePoint'
        $quiet.Length | Should -Be $absent.Length
    }

    It 'counts a failing row in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-DriftRow -Check 'UnknownBinding' -IsInfo $true))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-DriftRow))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }
}

Describe 'Short alert email with IIS drift rows' {
    It 'lists the row among the alerts, under the IIS area, with its server, its site and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-DriftRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match 'SRVWFE2'
        $html | Should -Match 'SharePoint'
        $html | Should -Match 'intranet\.contoso\.com'
        $html | Should -Match '&#128421; IIS &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>SRVWFE2 / SharePoint</b>'
    }

    It 'says nothing about it when there is no row' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Not -Match 'intranet\.contoso\.com'
    }

    It 'puts the failures before the warnings of the same area, so that a cap never hides a failure' {
        $rows = @((New-DriftRow -Server 'WARNSRV' -Check 'UnknownBinding' -IsInfo $true), (New-DriftRow -Server 'FAILSRV'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('FAILSRV') | Should -BeLessThan $html.IndexOf('WARNSRV')
    }
}

Describe 'Identity of an IIS drift row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'IISDriftStatus' -Row $R }
        }
    }

    It 'is the server, the check and the site, whatever the detail, so that a binding that changes stays the same item' {
        $a = Get-Identity -Row (New-DriftRow)
        $b = Get-Identity -Row (New-DriftRow -Detail 'SharePoint expects, and IIS does not have: http *:80:intranet.contoso.com')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'IISDriftStatus|srvwfe2|missingbinding|sharepoint'
        $a.Name | Should -Be 'SRVWFE2 / MissingBinding / SharePoint'
    }

    It 'tells two servers, two checks and two sites apart' {
        (Get-Identity -Row (New-DriftRow -Server 'A')).Id | Should -Not -Be (Get-Identity -Row (New-DriftRow -Server 'B')).Id
        (Get-Identity -Row (New-DriftRow -Check 'MissingSite')).Id | Should -Not -Be (Get-Identity -Row (New-DriftRow -Check 'MissingBinding')).Id
        (Get-Identity -Row (New-DriftRow -Site 'X')).Id | Should -Not -Be (Get-Identity -Row (New-DriftRow -Site 'Y')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        $identity = Get-Identity -Row (New-DriftRow -Detail 'Missing in IIS: https *:443:intranet.contoso.com' -Recommendation 'Provision the site again')
        $identity.Detail | Should -Be 'Missing in IIS: https *:443:intranet.contoso.com'
    }
}

Describe 'Cockpit dataset with IIS drift rows' {
    BeforeAll {
        function script:Get-DriftData {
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

    It 'lists a difference as an item to watch, with its name, its section and its severity' {
        $data = Get-DriftData -Snapshot (New-ReportWith -Rows @((New-DriftRow), (New-DriftRow -Server 'SRVWFE1' -Check 'UnknownBinding' -IsInfo $true -Detail 'IIS has, and SharePoint does not know: http *:8081:')))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'IISDriftStatus' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'SRVWFE2 / MissingBinding / SharePoint' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'SRVWFE1 / UnknownBinding / SharePoint' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -eq 'SRVWFE2 / MissingBinding / SharePoint' }).cause | Should -Match 'intranet'
    }

    It 'lists nothing when the farm has no difference' {
        $data = Get-DriftData -Snapshot (New-ReportWith -Rows @())
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'IISDriftStatus' }).Count | Should -Be 0
    }
}

Describe 'Texts of the IIS drift check' {
    It 'exist in both languages, and the French one is not the English one' {
        InModuleScope SPSWeather.Common {
            $en = (Get-SPSWeatherResource -Language 'en-US')['Section_IISDriftStatus']
            $fr = (Get-SPSWeatherResource -Language 'fr-FR')['Section_IISDriftStatus']
            $en | Should -Not -BeNullOrEmpty
            $fr | Should -Not -BeNullOrEmpty
            $fr | Should -Not -Be $en
        }
    }

    It 'shows the settings of the check in the cockpit as counts, not as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw
        $js | Should -Match "name\.indexOf\('IisDrift\.'\) === 0\) return n0\(v\)"
    }
}

Describe 'The run journal with the IIS drift settings' {
    It 'is taken by the run setting, which shows the checks that are off next to the exclusions' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @('PoolMismatch'); Exceptions = @(@{ Check = 'MissingSite'; Server = 'SRVAPP1' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('IISDriftStatus') } -IisDriftSetting $setting
        $run.Record.thresholds.'IisDrift.Exceptions'.value | Should -Be 1
        @($run.Record.exclusionRules) | Should -Contain 'IisDrift.PoolMismatch'
        @($run.Record.exclusionRules) | Should -Contain 'IISDriftStatus'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'IisDrift.Exceptions'
    }
}
