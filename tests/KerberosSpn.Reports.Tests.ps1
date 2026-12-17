# Tests of the Kerberos SPN rows (KerberosSpnStatus) in what a run produces (#156): the severity model, the dashboard, the short alert email,
# the identity that follows an item from one run to the next, the cockpit dataset, the run journal and the texts in both languages.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-SpnRow {
        param([string]$WebApplication = 'Intranet', [string]$Spn = 'HTTP/portal.contoso.com', [string]$Check = 'SpnOnOtherAccount', [string]$Account = 'CONTOSO\svcpool', [bool]$IsInfo = $false, [string]$Detail = 'HTTP/portal.contoso.com is registered on svcother (contoso.com) and not on CONTOSO\svcpool.', [string]$Recommendation = 'Kerberos for this name cannot work: remove it from the other account')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; WebApplication = $WebApplication; Spn = $Spn; Check = $Check; Account = $Account; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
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
        if ($null -ne $Rows) { $report | Add-Member -MemberType NoteProperty -Name KerberosSpnStatus -Value @($Rows) }
        $report
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'A Kerberos SPN row in the severity model' {
    It 'is a failure for a failing check, a warning when it has a recommendation, and information when it has none' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'SpnDuplicate'; IsInfo = $false; Recommendation = 'x' }) | Should -Be 'fail'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'SpnMissing'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'NotChecked'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'SpnDuplicateUnused'; IsInfo = $true; Recommendation = '' }) | Should -Be 'ok'
        }
    }

    It 'counts in the summary of the report like any other check, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus   = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            KerberosSpnStatus = @((New-SpnRow), (New-SpnRow -Check 'SpnMissing' -IsInfo $true -Spn 'HTTP/other.contoso.com'))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Fail | Should -Be 1
        $with.Summary.Warn | Should -Be 0
        $with.Summary.Ok | Should -Be 1
        $with.Summary.RowFail | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 1
        $with.IsAlert | Should -BeTrue
        $sections.KerberosSpnStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Fail | Should -Be 0
        $none.Summary.Warn | Should -Be 0
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'Dashboard with Kerberos SPN rows' {
    It 'shows the area and the section with their names, and the rows' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-SpnRow))
        $html | Should -Match 'Kerberos - SPNs of the web applications'
        $html | Should -Match '<h4>Web applications</h4>'
        $html | Should -Match 'Intranet'
        $html | Should -Match 'SpnOnOtherAccount'
        $html | Should -Match 'HTTP/portal\.contoso\.com'
        $html | Should -Match 'remove it from the other account'
    }

    It 'gives the area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-SpnRow))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $links | Should -Contain 'd-KerberosSpnStatus'
        $sections | Should -Contain 'd-KerberosSpnStatus'
    }

    It 'speaks French when asked, and keeps the values untouched' {
        $html = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-SpnRow)) -Language 'fr-FR'
        $html | Should -Match 'Kerberos - SPN des applications web'
        $html | Should -Match 'SpnOnOtherAccount'
        $html | Should -Not -Match 'SPNs of the web applications'
    }

    It 'adds nothing for a farm with no row: no area card, no section, and the page of before' {
        $quiet = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $absent = Get-DashboardHtml -Report (New-ReportWith -Rows $null)
        $quiet | Should -Not -Match 'SPNs of the web applications'
        $quiet | Should -Not -Match '<h4>Web applications</h4>'
        $quiet.Length | Should -Be $absent.Length
    }

    It 'counts a failing row in the donut and a warning as a warning, never as healthy' {
        $warn = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-SpnRow -Check 'SpnMissing' -IsInfo $true))
        $fail = Get-DashboardHtml -Report (New-ReportWith -Rows @(New-SpnRow))
        $healthy = Get-DashboardHtml -Report (New-ReportWith -Rows @())
        $warn | Should -Not -Be $healthy
        $fail | Should -Not -Be $warn
    }
}

Describe 'Short alert email with Kerberos SPN rows' {
    It 'lists the row among the alerts, under its own area, with the web application, the SPN, the check and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @(New-SpnRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128273; Web applications &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>Intranet / HTTP/portal\.contoso\.com / SpnOnOtherAccount</b>'
        $html | Should -Match 'registered on svcother'
    }

    It 'names only the check for a row of the farm, which has no web application and no SPN' {
        $row = New-SpnRow -WebApplication '' -Spn '' -Check 'NotChecked' -IsInfo $true -Account '' -Detail 'The directory could not be read (no answer).'
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @($row)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '<b>NotChecked</b>'
    }

    It 'says nothing about it when there is no row, and nothing for information that has no recommendation' {
        $none = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $none | Should -Not -Match 'Kerberos'
        $info = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows @((New-SpnRow -Check 'SpnDuplicateUnused' -IsInfo $true -Recommendation ''))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $info | Should -Not -Match 'SpnDuplicateUnused'
    }

    It 'puts the failures before the warnings of the same area, so that a cap never hides a failure' {
        $rows = @((New-SpnRow -Check 'SpnMissing' -IsInfo $true -Spn 'HTTP/warn.contoso.com'), (New-SpnRow -Spn 'HTTP/fail.contoso.com'))
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -Rows $rows) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html.IndexOf('fail.contoso.com') | Should -BeLessThan $html.IndexOf('warn.contoso.com')
    }
}

Describe 'Identity of a Kerberos SPN row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'KerberosSpnStatus' -Row $R }
        }
    }

    It 'is the check, the web application and the SPN, whatever the detail, so that a holder that changes stays the same item' {
        $a = Get-Identity -Row (New-SpnRow)
        $b = Get-Identity -Row (New-SpnRow -Detail 'HTTP/portal.contoso.com is registered on svcthird (contoso.com) and not on CONTOSO\svcpool.')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'KerberosSpnStatus|spnonotheraccount|intranet|http/portal.contoso.com'
        $a.Name | Should -Be 'SpnOnOtherAccount / Intranet / HTTP/portal.contoso.com'
    }

    It 'has only the check in its name for a row of the farm' {
        $row = New-SpnRow -WebApplication '' -Spn '' -Check 'NotChecked' -Account ''
        (Get-Identity -Row $row).Name | Should -Be 'NotChecked'
    }

    It 'tells two checks, two web applications and two SPNs apart' {
        (Get-Identity -Row (New-SpnRow -Check 'SpnDuplicate')).Id | Should -Not -Be (Get-Identity -Row (New-SpnRow -Check 'SpnOnOtherAccount')).Id
        (Get-Identity -Row (New-SpnRow -WebApplication 'A')).Id | Should -Not -Be (Get-Identity -Row (New-SpnRow -WebApplication 'B')).Id
        (Get-Identity -Row (New-SpnRow -Spn 'HTTP/x.contoso.com')).Id | Should -Not -Be (Get-Identity -Row (New-SpnRow -Spn 'HTTP/y.contoso.com')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        (Get-Identity -Row (New-SpnRow -Detail 'registered on svcother' -Recommendation 'Remove it')).Detail | Should -Be 'registered on svcother'
    }
}

Describe 'Cockpit dataset with Kerberos SPN rows' {
    BeforeAll {
        function script:Get-SpnData {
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
        $data = Get-SpnData -Snapshot (New-ReportWith -Rows @((New-SpnRow), (New-SpnRow -Check 'SpnMissing' -IsInfo $true -Spn 'HTTP/other.contoso.com' -Detail 'HTTP/other.contoso.com is registered on no account.')))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'KerberosSpnStatus' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'SpnOnOtherAccount / Intranet / HTTP/portal.contoso.com' }).severity | Should -Be 'fail'
        ($items | Where-Object { $_.name -eq 'SpnMissing / Intranet / HTTP/other.contoso.com' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -eq 'SpnMissing / Intranet / HTTP/other.contoso.com' }).cause | Should -Match 'registered on no account'
    }

    It 'lists nothing when the farm has no row' {
        $data = Get-SpnData -Snapshot (New-ReportWith -Rows @())
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'KerberosSpnStatus' }).Count | Should -Be 0
    }
}

Describe 'The run journal with the Kerberos SPN settings' {
    It 'is taken by the run setting, which shows the checks that are off next to the exclusions' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = @('SpnMissing'); MaxQueries = 50; Exceptions = @(@{ Check = 'SpnDuplicate'; WebApplication = 'Legacy' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('KerberosSpnStatus') } -KerberosSpnSetting $setting
        $run.Record.thresholds.'KerberosSpn.Exceptions'.value | Should -Be 1
        $run.Record.thresholds.'KerberosSpn.MaxQueries'.value | Should -Be 50
        @($run.Record.exclusionRules) | Should -Contain 'KerberosSpn.SpnMissing'
        @($run.Record.exclusionRules) | Should -Contain 'KerberosSpnStatus'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'KerberosSpn.Exceptions'
    }

    It 'takes KerberosSpnStatus as a known exclusion' {
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('KerberosSpnStatus') }
        @($run.Messages | Where-Object { $_ -match 'KerberosSpnStatus' }).Count | Should -Be 0
        @($run.Record.exclusionRules) | Should -Contain 'KerberosSpnStatus'
    }
}

Describe 'Texts of the Kerberos SPN check' {
    It 'exist in both languages, and the French section is not the English one' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($key in 'Area_WebApplications', 'Section_KerberosSpnStatus') {
                $en[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -BeNullOrEmpty
            }
            $fr['Section_KerberosSpnStatus'] | Should -Not -Be $en['Section_KerberosSpnStatus']
        }
    }

    It 'shows the settings of the check in the cockpit as counts, not as days' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw
        $js | Should -Match "name\.indexOf\('KerberosSpn\.'\) === 0\) return n0\(v\)"
    }
}
