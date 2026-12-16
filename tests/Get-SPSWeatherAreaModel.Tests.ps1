# Behavioural tests for the nine areas of the report (#189): Get-SPSWeatherRowArea (the area of a row), Get-SPSWeatherAreaId (their order) and
# Get-SPSWeatherAreaModel (the one counting and grouping of a report, used by the dashboard, the emails and the cockpit).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Report {
        param([hashtable]$Section)
        $report = [PSCustomObject]@{}
        foreach ($name in $Section.Keys) { $report | Add-Member -MemberType NoteProperty -Name $name -Value @($Section[$name]) }
        $report
    }
    function script:New-Row {
        param([bool]$IsInfo = $true, [string]$Recommendation = '', $Extra = @{})
        $row = [ordered]@{ Farm = 'F'; IsInfo = $IsInfo; Recommendation = $Recommendation }
        foreach ($key in $Extra.Keys) { $row[$key] = $Extra[$key] }
        [PSCustomObject]$row
    }
    function script:Get-Model {
        param($Report)
        InModuleScope SPSWeather.Common -Parameters @{ Report = $Report } { param($Report) Get-SPSWeatherAreaModel -Report $Report }
    }
    function script:Get-Area {
        param([string]$Section, $Row)
        InModuleScope SPSWeather.Common -Parameters @{ Section = $Section; Row = $Row } { param($Section, $Row) Get-SPSWeatherRowArea -Section $Section -Row $Row }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The nine areas' {
    It 'are listed in one order, and each has a label in both languages' {
        $ids = @(InModuleScope SPSWeather.Common { Get-SPSWeatherAreaId })
        $ids | Should -Be @('FarmHealth', 'Search', 'WebApplications', 'IIS', 'Security', 'Versions', 'Servers', 'SQLServer', 'Databases')
        foreach ($language in 'en-US', 'fr-FR') {
            $table = InModuleScope SPSWeather.Common -Parameters @{ Language = $language } { param($Language) Get-SPSWeatherResource -Language $Language }
            foreach ($id in $ids) { $table["Area_$id"] | Should -Not -BeNullOrEmpty }
        }
    }
}

Describe 'Get-SPSWeatherRowArea' {
    It 'puts <Section> in <Area>' -ForEach @(
        @{ Section = 'SPUpgradeStatus'; Area = 'FarmHealth' }
        @{ Section = 'SPHealthAnalyzer'; Area = 'FarmHealth' }
        @{ Section = 'SPSearchCrawlLogs'; Area = 'Search' }
        @{ Section = 'OfficeOnlineStatus'; Area = 'WebApplications' }
        @{ Section = 'KerberosSpnStatus'; Area = 'WebApplications' }
        @{ Section = 'IISDriftStatus'; Area = 'IIS' }
        @{ Section = 'IISWebSiteCertStatus'; Area = 'Security' }
        @{ Section = 'VersionWindowsServerStatus'; Area = 'Versions' }
        @{ Section = 'SYSEventViewerAppErrors'; Area = 'Servers' }
        @{ Section = 'SQLMaxDopStatus'; Area = 'SQLServer' }
        @{ Section = 'SQLDatabaseStatus'; Area = 'Databases' }
    ) {
        Get-Area -Section $Section -Row ([PSCustomObject]@{ IsInfo = $true }) | Should -Be $Area
    }

    It 'gives no area to a section that has none' {
        Get-Area -Section 'SomethingNew' -Row ([PSCustomObject]@{ IsInfo = $true }) | Should -BeNullOrEmpty
    }

    It 'puts a limit in the area of the object it judges' -ForEach @(
        @{ Limit = 'ApplicationPoolsPerServer'; Area = 'IIS' }
        @{ Limit = 'ContentDatabaseSize'; Area = 'Databases' }
        @{ Limit = 'ContentDatabasesPerFarm'; Area = 'Databases' }
        @{ Limit = 'SiteCountPerDatabase'; Area = 'Databases' }
        @{ Limit = 'DistributedCacheSize'; Area = 'FarmHealth' }
        @{ Limit = 'ManagedPaths'; Area = 'WebApplications' }
        @{ Limit = 'WebApplicationsPerFarm'; Area = 'WebApplications' }
        @{ Limit = 'SearchTopology'; Area = 'Search' }
        @{ Limit = 'ALimitOfALaterVersion'; Area = 'FarmHealth' }
    ) {
        Get-Area -Section 'SPSLimitStatus' -Row ([PSCustomObject]@{ Limit = $Limit; IsInfo = $true }) | Should -Be $Area
    }

    It 'puts the pool of a web application in Web applications and the other pools in IIS' -ForEach @(
        @{ Kind = 'WebApplication'; Area = 'WebApplications' }
        @{ Kind = 'CentralAdministration'; Area = 'WebApplications' }
        @{ Kind = 'ServiceApplication'; Area = 'IIS' }
        @{ Kind = 'IISOnly'; Area = 'IIS' }
        @{ Kind = ''; Area = 'IIS' }
    ) {
        Get-Area -Section 'IISApplicationPoolStatus' -Row ([PSCustomObject]@{ Kind = $Kind; IsInfo = $true }) | Should -Be $Area
    }

    It 'puts the end of support and a CVE of a version section in Security, and the other checks in Versions' -ForEach @(
        @{ Check = 'LifecycleEnded'; Area = 'Security' }
        @{ Check = 'LifecycleEnding'; Area = 'Security' }
        @{ Check = 'AdvisoryNotFixed'; Area = 'Security' }
        @{ Check = 'BuildOutOfSupport'; Area = 'Security' }
        @{ Check = 'BuildSupportEnding'; Area = 'Security' }
        @{ Check = 'BelowMinimum'; Area = 'Versions' }
        @{ Check = 'Verified'; Area = 'Versions' }
        @{ Check = 'NotChecked'; Area = 'Versions' }
    ) {
        Get-Area -Section 'VersionSqlServerStatus' -Row ([PSCustomObject]@{ Check = $Check; IsInfo = $true }) | Should -Be $Area
    }
}

Describe 'Get-SPSWeatherAreaModel' {
    It 'counts one unit for a section, with its worst status, whatever the number of its rows' {
        $failing = 1..33 | ForEach-Object { New-Row -IsInfo $false }
        $report = New-Report @{
            SQLDatabaseStatus = $failing + @(New-Row)
            SQLDiskStatus     = @(New-Row; New-Row -Recommendation 'Free space')
            SQLAliasStatus    = @(New-Row; New-Row)
        }
        $model = Get-Model $report
        $model.Fail | Should -Be 1
        $model.Warn | Should -Be 1
        $model.Ok | Should -Be 1
        $model.RowFail | Should -Be 33
        $model.RowWarn | Should -Be 1
        $model.RowOk | Should -Be 4
        @($model.Items).Count | Should -Be 34
    }

    It 'does not count a section that has only information as a unit, nor its rows as OK' {
        $report = New-Report @{
            SYSLastRebootStatus = @([PSCustomObject]@{ Farm = 'F'; Server = 'APP1'; LastReboot = '2026-12-01' })
            SQLAliasStatus      = @(New-Row)
        }
        $model = Get-Model $report
        $model.Ok | Should -Be 1
        $model.RowOk | Should -Be 1
    }

    It 'counts nothing for no report' {
        $model = Get-Model $null
        $model.Ok | Should -Be 0
        @($model.Areas).Count | Should -Be 0
    }

    It 'splits a section between the areas that its rows belong to, and counts it once' {
        $report = New-Report @{
            SPSLimitStatus = @(
                (New-Row -Extra @{ Limit = 'ContentDatabaseSize' })
                (New-Row -IsInfo $false -Extra @{ Limit = 'ApplicationPoolsPerServer' })
                (New-Row -Extra @{ Limit = 'SearchTopology' }))
        }
        $model = Get-Model $report
        $model.Fail | Should -Be 1
        $model.Ok | Should -Be 0
        @($model.Areas | ForEach-Object { $_.Id }) | Should -Be @('Search', 'IIS', 'Databases')
        (@($model.Areas) | Where-Object { $_.Id -eq 'IIS' }).Status | Should -Be 'fail'
        (@($model.Areas) | Where-Object { $_.Id -eq 'Databases' }).Status | Should -Be 'ok'
    }

    It 'lists the areas in order, only the ones that have a row, and the sections of an area in order' {
        $report = New-Report @{
            SQLDatabaseStatus  = @(New-Row)
            SPHealthAnalyzer   = @([PSCustomObject]@{ severity = '2 - Warning'; title = 'x' })
            SPUpgradeStatus    = @(New-Row)
            SYSLastRebootStatus = @(New-Row)
        }
        $model = Get-Model $report
        @($model.Areas | ForEach-Object { $_.Id }) | Should -Be @('FarmHealth', 'Servers', 'Databases')
        @($model.Areas[0].Groups | ForEach-Object { $_.Section }) | Should -Be @('SPUpgradeStatus', 'SPHealthAnalyzer')
        $model.Areas[0].Status | Should -Be 'warn'
    }

    It 'says what was verified: the rows whose Check or Status is Verified, with their sentence' {
        $report = New-Report @{
            KerberosSpnStatus = @(New-Row -Extra @{ Check = 'Verified'; Detail = 'HTTP/portal is registered on its account.' })
            SPSLimitStatus    = @(New-Row -Extra @{ Limit = 'ManagedPaths'; Status = 'Verified'; Note = '2 managed paths were judged.' })
            WebApplicationsStatus = @((New-Row -Extra @{ Check = 'Verified'; Detail = 'a' }), (New-Row -IsInfo $false -Extra @{ Check = 'Setting'; Detail = 'b' }))
        }
        $model = Get-Model $report
        $web = $model.Areas | Where-Object { $_.Id -eq 'WebApplications' }
        $kerberos = $web.Groups | Where-Object { $_.Section -eq 'KerberosSpnStatus' }
        $kerberos.Verified.Count | Should -Be 1
        $kerberos.Verified[0].Detail | Should -Match 'registered'
        ($web.Groups | Where-Object { $_.Section -eq 'SPSLimitStatus' }).Verified.Count | Should -Be 1
        $settings = $web.Groups | Where-Object { $_.Section -eq 'WebApplicationsStatus' }
        $settings.Fail | Should -Be 1
        $settings.Verified.Count | Should -Be 1
    }

    It 'keeps a section that has no area in the units but in no area' {
        $report = New-Report @{ SomethingNew = @(New-Row -IsInfo $false) }
        $model = Get-Model $report
        $model.Fail | Should -Be 1
        @($model.Areas).Count | Should -Be 0
        @($model.Items).Count | Should -Be 1
        $model.Items[0].Area | Should -BeNullOrEmpty
    }
}
