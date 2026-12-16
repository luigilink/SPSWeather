# Tests of the web applications rows (WebApplicationsStatus) in what a run produces (#166): the severity model, the dashboard, the short alert email, the
# identity that follows an item from one run to the next, the cockpit dataset, the run journal and the texts in both languages. The section shares its area with
# the Kerberos SPN section, which moved from the Kerberos area: what they show together is tested here.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-WebRow {
        param([string]$WebApplication = 'Intranet', [string]$Check = 'ListViewThresholdRaised', [string]$Setting = 'MaxItemsPerThrottledOperation', [bool]$IsInfo = $true,
            [string]$Detail = 'The list view threshold of ''Intranet'' is 20000, above the 5000 that Microsoft documents (MaxItemsPerThrottledOperation).', [string]$Recommendation = 'Keep the value if the raise is deliberate and add an exception for this web application.')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; WebApplication = $WebApplication; Check = $Check; Setting = $Setting; Detail = $Detail; Recommendation = $Recommendation; IsInfo = $IsInfo }
    }
    function script:New-SpnRow {
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; WebApplication = 'Intranet'; Spn = 'HTTP/portal.contoso.com'; Check = 'SpnOnOtherAccount'; Account = 'CONTOSO\svcpool'; Detail = 'HTTP/portal.contoso.com is registered on svcother.'; Recommendation = 'Remove it from the other account.'; IsInfo = $false }
    }
    function script:Get-DashboardHtml {
        param($Report, [string]$Language = 'en-US')
        $file = Join-Path -Path $TestDrive -ChildPath ('dash-' + [guid]::NewGuid().ToString('N') + '.html')
        [void](Export-SPSWeatherReport -InputObject $Report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Version '3.10.0' -ExecutedBy 'DOM\jc' -Duration '00:01:00' -History @() -Language $Language)
        [System.IO.File]::ReadAllText($file)
    }
    function script:New-ReportWith {
        param($WebRows = $null, $SpnRows = $null)
        $report = [PSCustomObject]@{}
        $report | Add-Member -MemberType NoteProperty -Name SPAPIHttpStatus -Value @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'https://sp'; HTTPCode = 200; Status = 'OK'; IsInfo = $true })
        if ($null -ne $SpnRows) { $report | Add-Member -MemberType NoteProperty -Name KerberosSpnStatus -Value @($SpnRows) }
        if ($null -ne $WebRows) { $report | Add-Member -MemberType NoteProperty -Name WebApplicationsStatus -Value @($WebRows) }
        $report
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'A web applications row in the severity model' {
    It 'is a warning when it has a recommendation, healthy when it is for information, and NotChecked is a warning' {
        InModuleScope SPSWeather.Common {
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'ListViewThresholdRaised'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'ObjectCacheAccounts'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'NotChecked'; IsInfo = $true; Recommendation = 'x' }) | Should -Be 'warn'
            Get-SPSWeatherRowSeverity -Row ([PSCustomObject]@{ Check = 'DesignerPolicy'; IsInfo = $true; Recommendation = '' }) | Should -Be 'ok'
        }
    }

    It 'counts in the summary of the report like any other check, and a farm with no row is the report of before' {
        $sections = [ordered]@{
            SPAPIHttpStatus       = @([PSCustomObject]@{ Farm = 'CONTENT'; Title = 'Root'; Url = 'u'; Status = 'OK'; IsInfo = $true })
            WebApplicationsStatus = @((New-WebRow), (New-WebRow -Check 'DesignerPolicy' -Setting 'AllowDesigner' -Recommendation ''))
        }
        $with = ConvertTo-SPSWeatherReport -Section $sections
        $with.Summary.Warn | Should -Be 1
        $with.Summary.Fail | Should -Be 0
        $with.Summary.Ok | Should -Be 1
        $with.Summary.RowWarn | Should -Be 1
        $with.Summary.RowOk | Should -Be 2
        $with.IsAlert | Should -BeTrue
        $sections.WebApplicationsStatus = @()
        $none = ConvertTo-SPSWeatherReport -Section $sections
        $none.Summary.Warn | Should -Be 0
        $none.IsAlert | Should -BeFalse
    }
}

Describe 'Dashboard with web applications rows' {
    It 'shows the area and the section with their names, and the rows (<Language>)' -ForEach @(
        @{ Language = 'en-US'; Area = 'Web applications'; Title = 'Web applications - Settings' }
        @{ Language = 'fr-FR'; Area = 'Applications web'; Title = 'Applications web - Param' }
    ) {
        $html = Get-DashboardHtml -Report (New-ReportWith -WebRows @(New-WebRow)) -Language $Language
        $html | Should -Match "<h4>$Area</h4>"
        $html | Should -Match ([regex]::Escape($Title))
        $html | Should -Match 'Intranet'
        $html | Should -Match 'ListViewThresholdRaised'
        $html | Should -Match 'MaxItemsPerThrottledOperation'
        $html | Should -Match 'above the 5000 that Microsoft documents'
    }

    It 'shares one area with the Kerberos section, which is no longer an area of its own, and keeps both sections' {
        $html = Get-DashboardHtml -Report (New-ReportWith -WebRows @(New-WebRow) -SpnRows @(New-SpnRow))
        ([regex]::Matches($html, '<h4>Web applications</h4>')).Count | Should -Be 1
        $html | Should -Not -Match '<h4>Kerberos</h4>'
        $html | Should -Match 'Kerberos - SPNs of the web applications'
        $html | Should -Match 'Web applications - Settings'
        $html | Should -Match 'id="d-KerberosSpnStatus"'
        $html | Should -Match 'id="d-WebApplicationsStatus"'
        $html.IndexOf('id="d-WebApplicationsStatus"') | Should -BeLessThan $html.IndexOf('id="d-KerberosSpnStatus"')
    }

    It 'shows the area for the Kerberos rows alone, as the page of before, under its new name' {
        $html = Get-DashboardHtml -Report (New-ReportWith -SpnRows @(New-SpnRow))
        $html | Should -Match '<h4>Web applications</h4>'
        $html | Should -Match 'Kerberos - SPNs of the web applications'
        $html | Should -Not -Match 'Web applications - Settings'
    }

    It 'adds nothing for a farm with no row: no area, no section' {
        $none = Get-DashboardHtml -Report (New-ReportWith -WebRows @() -SpnRows @())
        $none | Should -Not -Match '<h4>Web applications</h4>'
        $none | Should -Not -Match 'Web applications - Settings'
        $none | Should -Not -Match 'id="d-WebApplicationsStatus"'
    }

    It 'gives the area a link to a section that exists on the page' {
        $html = Get-DashboardHtml -Report (New-ReportWith -WebRows @(New-WebRow))
        $links = @([regex]::Matches($html, '<div class="foot"><a href="#(d-[A-Za-z0-9_-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $sections = @([regex]::Matches($html, '<details class="sec" id="(d-[A-Za-z0-9_-]+)"') | ForEach-Object { $_.Groups[1].Value })
        $links | Should -Contain 'd-WebApplicationsStatus'
        $sections | Should -Contain 'd-WebApplicationsStatus'
    }

    It 'counts a warning as a warning and a row for information as healthy' {
        $html = Get-DashboardHtml -Report (New-ReportWith -WebRows @((New-WebRow), (New-WebRow -Check 'DesignerPolicy' -Setting 'AllowDesigner' -Recommendation '' -Detail 'info')))
        $detail = [regex]::Match($html, '(?s)id="d-WebApplicationsStatus".*?</details>').Value
        $detail | Should -Match '1 warning'
    }
}

Describe 'Short alert email with web applications rows' {
    It 'lists the row among the alerts, under its own area, with the web application, the check, the setting and what it reports' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -WebRows @(New-WebRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $html | Should -Match '&#128273; Web applications &nbsp;&middot;&nbsp; 1 item'
        $html | Should -Match '<b>Intranet / ListViewThresholdRaised / MaxItemsPerThrottledOperation</b>'
        $html | Should -Match 'above the 5000 that Microsoft documents'
    }

    It 'lists the Kerberos and the web applications rows under one area, and names it in French' {
        $html = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -WebRows @(New-WebRow) -SpnRows @(New-SpnRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        ([regex]::Matches($html, '&#128273; Web applications')).Count | Should -Be 1
        $html | Should -Match '&#128273; Web applications &nbsp;&middot;&nbsp; 2 items'
        $fr = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -WebRows @(New-WebRow)) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Language 'fr-FR'
        $fr | Should -Match '&#128273; Applications web'
    }

    It 'puts the Kerberos area of before, now Web applications, after Search and before IIS and Versions' {
        $order = @(InModuleScope SPSWeather.Common { Get-SPSWeatherAreaId })
        $order.IndexOf('WebApplications') | Should -BeGreaterThan $order.IndexOf('Search')
        $order.IndexOf('WebApplications') | Should -BeLessThan $order.IndexOf('IIS')
        $order.IndexOf('WebApplications') | Should -BeLessThan $order.IndexOf('Versions')
        $order | Should -Not -Contain 'Kerberos'
    }

    It 'says nothing when there is no row, and nothing for a row that is for information with no recommendation' {
        $none = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -WebRows @()) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $none | Should -Not -Match 'Web applications'
        $info = ConvertTo-SPSWeatherEmailBody -InputObject (New-ReportWith -WebRows @((New-WebRow -Check 'DesignerPolicy' -Setting 'AllowDesigner' -Recommendation ''))) -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD'
        $info | Should -Not -Match 'DesignerPolicy'
    }
}

Describe 'Identity of a web applications row from one run to the next' {
    BeforeAll {
        function script:Get-Identity {
            param($Row)
            InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherItemIdentity -Section 'WebApplicationsStatus' -Row $R }
        }
    }

    It 'is the check, the web application and the setting, whatever the detail, so that a value that changes stays the same item' {
        $a = Get-Identity -Row (New-WebRow)
        $b = Get-Identity -Row (New-WebRow -Detail 'The list view threshold of ''Intranet'' is 30000, above the 5000 that Microsoft documents.')
        $a.Id | Should -Be $b.Id
        $a.Id | Should -Be 'WebApplicationsStatus|listviewthresholdraised|intranet|maxitemsperthrottledoperation'
        $a.Name | Should -Be 'ListViewThresholdRaised / Intranet / MaxItemsPerThrottledOperation'
    }

    It 'has only the check in its name for a row of the farm' {
        (Get-Identity -Row (New-WebRow -WebApplication '' -Setting '' -Check 'NotChecked')).Name | Should -Be 'NotChecked'
    }

    It 'tells two checks, two web applications and two settings apart' {
        (Get-Identity -Row (New-WebRow -Check 'ObjectCacheAccounts')).Id | Should -Not -Be (Get-Identity -Row (New-WebRow -Check 'ListViewThresholdRaised')).Id
        (Get-Identity -Row (New-WebRow -WebApplication 'A')).Id | Should -Not -Be (Get-Identity -Row (New-WebRow -WebApplication 'B')).Id
        (Get-Identity -Row (New-WebRow -Setting 'portalsuperuseraccount')).Id | Should -Not -Be (Get-Identity -Row (New-WebRow -Setting 'portalsuperreaderaccount')).Id
    }

    It 'tells what the row reports with its Detail, not with the recommendation that only depends on the check' {
        (Get-Identity -Row (New-WebRow -Detail 'the value is 20000' -Recommendation 'Keep it')).Detail | Should -Be 'the value is 20000'
    }

    It 'does not change the identity of a Kerberos item that moved to the area' {
        $identity = InModuleScope SPSWeather.Common -Parameters @{ R = (New-SpnRow) } { param($R) Get-SPSWeatherItemIdentity -Section 'KerberosSpnStatus' -Row $R }
        $identity.Id | Should -Be 'KerberosSpnStatus|spnonotheraccount|intranet|http/portal.contoso.com'
    }
}

Describe 'Cockpit dataset with web applications rows' {
    BeforeAll {
        function script:Get-WebData {
            param($Snapshot)
            $res = Join-Path -Path $TestDrive -ChildPath ('res-' + [guid]::NewGuid().ToString('N'))
            New-Item -Path $res -ItemType Directory -Force | Out-Null
            $now = [datetime]'2026-12-10T09:00:00'
            $file = Join-Path -Path $res -ChildPath 'zebes-PROD-CONTENT.json'
            [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $Snapshot -Depth 6))
            (Get-Item -LiteralPath $file).LastWriteTime = $now.AddHours(-1)
            InModuleScope SPSWeather.Common -Parameters @{ R = $res; N = $now } {
                param($R, $N)
                Get-SPSWeatherCockpitData -ResultsFolder $R -Application 'zebes' -Environment 'PROD' -FarmName @('CONTENT') -RetentionDays 30 -Now $N -MaxItemsPerFarm 300 -MaxSnapshotsPerFarm 400 -WarningAction SilentlyContinue
            }
        }
    }

    It 'lists a difference as an item to watch, with its name, its section and its severity, and none for information with no recommendation... which is healthy' {
        $data = Get-WebData -Snapshot (New-ReportWith -WebRows @((New-WebRow), (New-WebRow -WebApplication 'Archive' -Check 'ObjectCacheAccounts' -Setting 'portalsuperreaderaccount' -Detail 'The Portal Super Reader of ''Archive'' is not set.' -Recommendation 'Set it.')))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'WebApplicationsStatus' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.name -eq 'ListViewThresholdRaised / Intranet / MaxItemsPerThrottledOperation' }).severity | Should -Be 'warn'
        ($items | Where-Object { $_.name -eq 'ObjectCacheAccounts / Archive / portalsuperreaderaccount' }).cause | Should -Match 'Super Reader'
    }

    It 'keeps each cause of the object cache accounts as an item of its own, with its own detail, when one account has no policy and is both accounts' {
        $rows = InModuleScope SPSWeather.Common {
            $app = [PSCustomObject]@{ Name = 'Archive'; IsCentralAdministration = $false; Claims = $true; Throttle = [PSCustomObject]@{ Threshold = 5000; WarningLevel = 3000 }; ThrottleError = ''
                ObjectCache = [PSCustomObject]@{ SuperUser = 'i:0#.w|contoso\svcsuper'; SuperReader = 'i:0#.w|contoso\svcsuper'; SuperUserPolicy = @(); SuperReaderPolicy = @() }; ObjectCacheError = ''; Designer = $null; DesignerError = '' }
            , @(Get-SPSWebApplicationRow -Farm 'CONTENT' -Setting (Get-SPSWeatherWebApplicationSetting -Config $null) -Fact ([PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @($app); Error = '' }))
        }
        $data = Get-WebData -Snapshot (New-ReportWith -WebRows $rows)
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'WebApplicationsStatus' })
        $items.Count | Should -Be 3
        foreach ($text in 'same account', 'no Full Control user policy', 'no Full Read user policy') { @($items | Where-Object { $_.detail -match $text }).Count | Should -Be 1 }
    }

    It 'keeps the Kerberos items with their section and their identity, whatever the area that they are shown in' {
        $data = Get-WebData -Snapshot (New-ReportWith -WebRows @(New-WebRow) -SpnRows @(New-SpnRow))
        $items = @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'KerberosSpnStatus' })
        $items.Count | Should -Be 1
        $items[0].name | Should -Be 'SpnOnOtherAccount / Intranet / HTTP/portal.contoso.com'
        $items[0].severity | Should -Be 'fail'
    }

    It 'lists nothing when the farm has no row' {
        $data = Get-WebData -Snapshot (New-ReportWith -WebRows @())
        @(@($data.farms)[0].attention | Where-Object { $_.section -eq 'WebApplicationsStatus' }).Count | Should -Be 0
    }
}

Describe 'The run journal with the web applications settings' {
    It 'is taken by the run setting, which shows the checks that are off next to the exclusions, with counts and no name' {
        $setting = Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Disabled = @('ObjectCacheAccounts'); Designer = @{ AllowDesigner = $false; AllowMasterPageEditing = $false }; Exceptions = @(@{ Check = 'ListViewThresholdRaised'; WebApplication = 'Secret web application' }) } }
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('WebApplicationsStatus') } -WebApplicationSetting $setting
        $run.Record.thresholds.'WebApplications.Exceptions'.value | Should -Be 1
        $run.Record.thresholds.'WebApplications.DesignerValues'.value | Should -Be 2
        @($run.Record.exclusionRules) | Should -Contain 'WebApplications.ObjectCacheAccounts'
        @($run.Record.exclusionRules) | Should -Contain 'WebApplicationsStatus'
        ($run.Record | ConvertTo-Json -Depth 8 -Compress) | Should -Not -Match 'Secret web application'
        $none = Get-SPSWeatherRunSetting -Config @{}
        $none.Record.thresholds.PSObject.Properties.Name | Should -Not -Contain 'WebApplications.Exceptions'
    }

    It 'takes WebApplicationsStatus as a known exclusion' {
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('WebApplicationsStatus') }
        @($run.Messages | Where-Object { $_ -match 'WebApplicationsStatus' }).Count | Should -Be 0
        @($run.Record.exclusionRules) | Should -Contain 'WebApplicationsStatus'
    }

    It 'shows the two counts as numbers in the cockpit' {
        $js = Get-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'src/Modules/SPSWeather.Common/Assets/Cockpit.js') -Raw -Encoding UTF8
        $js | Should -Match "name\.indexOf\('WebApplications\.'\) === 0\) return n0\(v\)"
    }
}

Describe 'Texts of the web applications check' {
    It 'exist in both languages, the area has a French name of its own, and the Kerberos area of before is gone' {
        InModuleScope SPSWeather.Common {
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($key in 'Area_WebApplications', 'Section_WebApplicationsStatus', 'Section_KerberosSpnStatus') {
                $en[$key] | Should -Not -BeNullOrEmpty
                $fr[$key] | Should -Not -BeNullOrEmpty
            }
            $en['Area_WebApplications'] | Should -Be 'Web applications'
            $fr['Area_WebApplications'] | Should -Be 'Applications web'
            $fr['Section_WebApplicationsStatus'] | Should -Not -Be $en['Section_WebApplicationsStatus']
            $en.ContainsKey('Area_Kerberos') | Should -BeFalse
            $fr.ContainsKey('Area_Kerberos') | Should -BeFalse
        }
    }
}
