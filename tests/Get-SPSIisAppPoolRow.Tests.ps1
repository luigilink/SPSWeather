# Tests of the judgement of the IIS application pools (#193): Get-SPSIisAppPoolRow. The pools are told apart by what SharePoint says they are
# (a web application, Central Administration, a service application, or nothing of SharePoint's). It is pure, so no farm is needed.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    $script:stsId = '32eda849-67ae-4f6e-8f59-5a03629ad2f2'
    $script:systemId = '4f7e1609-8043-4537-ba1d-3882fbaee5a2'
    $script:serviceId = '54f68059-fb45-4c46-b25b-98e6a0c9f4ad'

    function script:New-Fact {
        param($WebApplications = $null, $ServicePools = $null, $Servers = $null, [string]$Error = '')
        if ($null -eq $WebApplications) {
            $WebApplications = @(
                [PSCustomObject]@{ Name = 'SharePoint'; Pool = 'PAMYSITE'; Administration = $false }
                [PSCustomObject]@{ Name = 'SharePoint Central Administration v4'; Pool = 'SharePoint Central Administration v4'; Administration = $true }
            )
        }
        if ($null -eq $ServicePools) {
            $ServicePools = @(
                [PSCustomObject]@{ Id = $script:stsId; Name = 'SecurityTokenServiceApplicationPool' }
                [PSCustomObject]@{ Id = $script:systemId; Name = 'SharePoint Web Services System' }
                [PSCustomObject]@{ Id = $script:serviceId; Name = 'SharePointServiceApplications' }
            )
        }
        if ($null -eq $Servers) {
            $Servers = @(
                [PSCustomObject]@{ Name = 'APP1'; WebApplicationOnline = $true; CentralAdministrationOnline = $true }
                [PSCustomObject]@{ Name = 'WFE1'; WebApplicationOnline = $true; CentralAdministrationOnline = $false }
                [PSCustomObject]@{ Name = 'SRCH1'; WebApplicationOnline = $false; CentralAdministrationOnline = $false }
            )
        }
        [PSCustomObject]@{ Farm = 'F'; WebApplications = @($WebApplications); ServicePools = @($ServicePools); Server = @($Servers); Error = $Error }
    }
    function script:New-Pool { param([string]$Name, [string]$State = 'Started') [PSCustomObject]@{ Name = $Name; State = $State } }
    function script:New-Read {
        param([string]$Server, $Pools = $null, [string]$Error = '')
        if ($null -eq $Pools) {
            $Pools = @(
                (New-Pool 'PAMYSITE'), (New-Pool 'SecurityTokenServiceApplicationPool'), (New-Pool 'SharePoint Central Administration v4'),
                (New-Pool 'SharePoint Web Services Root' 'Stopped'), (New-Pool 'SharePoint Web Services System'), (New-Pool 'SharePointServiceApplications')
            )
        }
        [PSCustomObject]@{ Server = $Server; Pools = @($Pools); Error = $Error }
    }
    function script:Get-Rows {
        param($Fact, $Read)
        $found = InModuleScope SPSWeather.Common -Parameters @{ Fact = $Fact; Read = @($Read) } {
            param($Fact, $Read)
            @(Get-SPSIisAppPoolRow -Farm 'F' -Fact $Fact -Read $Read)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    function script:Find-Row { param($Rows, [string]$Server, [string]$Pool) , @($Rows | Where-Object -FilterScript { $_.Server -eq $Server -and $_.ApplicationPool -eq $Pool }) }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisAppPoolRow: the pools of a healthy server' {
    It 'gives a row to the pool of the web application and to Central Administration, and one row for the service application pools' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1')
        @($rows | ForEach-Object { "$($_.ApplicationPool)|$($_.Kind)|$($_.Status)" }) | Should -Be @(
            'PAMYSITE|WebApplication|Started'
            'SharePoint Central Administration v4|CentralAdministration|Started'
            'Service application pools|ServiceApplication|Started'
        )
        @($rows | Where-Object { -not $_.IsInfo }).Count | Should -Be 0
        @($rows | ForEach-Object { Get-Severity -Row $_ } | Select-Object -Unique) | Should -Be @('ok')
    }

    It 'gives no row of its own to a system pool that is started, nor to the root pool of the web services that is stopped' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1')
        foreach ($name in 'SecurityTokenServiceApplicationPool', 'SharePoint Web Services System', 'SharePointServiceApplications', 'SharePoint Web Services Root') {
            @($rows | Where-Object { $_.ApplicationPool -eq $name }).Count | Should -Be 0
        }
    }

    It 'says how many service application pools there are, and that the Security Token Service pool is one of them' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1')
        $summary = (Find-Row -Rows $rows -Server 'APP1' -Pool 'Service application pools')[0]
        $summary.Detail | Should -Be '3 application pools of service applications are started (the Security Token Service pool included).'
    }

    It 'does not name the Security Token Service pool when the server has none, and says "is" for one pool' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'SharePointServiceApplications')))
        (Find-Row -Rows $rows -Server 'APP1' -Pool 'Service application pools')[0].Detail | Should -Be '1 application pool of service applications is started.'
    }

    It 'carries the number of pools that IIS holds on the server in every row, the ones that have no row included' {
        $pools = @((New-Pool 'PAMYSITE'), (New-Pool 'DefaultAppPool'), (New-Pool 'Other1'), (New-Pool 'SharePoint Web Services Root' 'Stopped'))
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools $pools)
        $rows.Count | Should -Be 1
        $rows[0].Pools | Should -Be 4
    }

    It 'has the same columns in every row, a row of an unreachable server included' {
        $rows = Get-Rows -Fact (New-Fact) -Read @((New-Read -Server 'APP1'), (New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE' 'Stopped'))), (New-Read -Server 'WFE2' -Error 'no route'))
        $sets = @($rows | ForEach-Object { $_.PSObject.Properties.Name -join ',' } | Select-Object -Unique)
        $sets.Count | Should -Be 1
        $sets[0] | Should -Be 'Farm,Server,ApplicationPool,Kind,Status,Detail,Pools,IsInfo,Recommendation'
    }
}

Describe 'Get-SPSIisAppPoolRow: the pool of a web application' {
    It 'is a failure when the pool is stopped, with how to start it' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE' 'Stopped')))
        $row = (Find-Row -Rows $rows -Server 'WFE1' -Pool 'PAMYSITE')[0]
        $row.Status | Should -Be 'Stopped'
        $row.IsInfo | Should -BeFalse
        Get-Severity -Row $row | Should -Be 'fail'
        $row.Recommendation | Should -Match "Start-WebAppPool -Name 'PAMYSITE'"
        $row.Detail | Should -Match "web application 'SharePoint'"
    }

    It 'is a failure when a server that hosts the web application has no such pool in IIS' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'SecurityTokenServiceApplicationPool')))
        $row = (Find-Row -Rows $rows -Server 'WFE1' -Pool 'PAMYSITE')[0]
        $row.Status | Should -Be 'Missing'
        $row.Kind | Should -Be 'WebApplication'
        Get-Severity -Row $row | Should -Be 'fail'
    }

    It 'says nothing of the pool on a server that does not host the web application, present or not' {
        $present = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'SRCH1' -Pools @((New-Pool 'PAMYSITE' 'Stopped')))
        @($present | Where-Object { $_.ApplicationPool -eq 'PAMYSITE' }).Count | Should -Be 0
        $absent = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'SRCH1' -Pools @((New-Pool 'DefaultAppPool')))
        @($absent | Where-Object { $_.ApplicationPool -eq 'DefaultAppPool' }).Count | Should -Be 0
        @($absent | Where-Object { $_.Status -ne 'NotChecked' }).Count | Should -Be 0
    }

    It 'matches the name of the pool without regard to case' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'pamysite')))
        $rows.Count | Should -Be 1
        $rows[0].Status | Should -Be 'Started'
    }

    It 'gives one row to a pool that two web applications share, and names both' {
        $apps = @(
            [PSCustomObject]@{ Name = 'Intranet'; Pool = 'PoolShared'; Administration = $false }
            [PSCustomObject]@{ Name = 'Extranet'; Pool = 'PoolShared'; Administration = $false }
        )
        $rows = Get-Rows -Fact (New-Fact -WebApplications $apps) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PoolShared')))
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Be "Application pool of the web applications 'Intranet' and 'Extranet'."
    }
}

Describe 'Get-SPSIisAppPoolRow: Central Administration' {
    It 'has its own row on the servers that host it, with its own kind' {
        $rows = Get-Rows -Fact (New-Fact) -Read @((New-Read -Server 'APP1'), (New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'SharePoint Central Administration v4'))))
        (Find-Row -Rows $rows -Server 'APP1' -Pool 'SharePoint Central Administration v4')[0].Kind | Should -Be 'CentralAdministration'
        (Find-Row -Rows $rows -Server 'WFE1' -Pool 'SharePoint Central Administration v4').Count | Should -Be 0
    }

    It 'is a failure when its pool is stopped' {
        $pools = @((New-Pool 'PAMYSITE'), (New-Pool 'SharePoint Central Administration v4' 'Stopped'))
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1' -Pools $pools)
        $row = (Find-Row -Rows $rows -Server 'APP1' -Pool 'SharePoint Central Administration v4')[0]
        $row.Status | Should -Be 'Stopped'
        Get-Severity -Row $row | Should -Be 'fail'
        $row.Detail | Should -Be 'Application pool of Central Administration.'
    }

    It 'is a failure when its pool is missing on a server that hosts it' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'APP1' -Pools @((New-Pool 'PAMYSITE')))
        (Find-Row -Rows $rows -Server 'APP1' -Pool 'SharePoint Central Administration v4')[0].Status | Should -Be 'Missing'
    }
}

Describe 'Get-SPSIisAppPoolRow: the pools of the service applications and the root pool' {
    It 'gives a row to a service application pool that is not started, and no summary row for that server' {
        $pools = @((New-Pool 'PAMYSITE'), (New-Pool 'SecurityTokenServiceApplicationPool'), (New-Pool 'SharePointServiceApplications' 'Stopped'))
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools $pools)
        $row = (Find-Row -Rows $rows -Server 'WFE1' -Pool 'SharePointServiceApplications')[0]
        $row.Kind | Should -Be 'ServiceApplication'
        $row.Status | Should -Be 'Stopped'
        Get-Severity -Row $row | Should -Be 'fail'
        (Find-Row -Rows $rows -Server 'WFE1' -Pool 'Service application pools').Count | Should -Be 0
        (Find-Row -Rows $rows -Server 'WFE1' -Pool 'SecurityTokenServiceApplicationPool').Count | Should -Be 0
    }

    It 'is a failure when the Security Token Service pool is stopped' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'SecurityTokenServiceApplicationPool' 'Stopped')))
        (Find-Row -Rows $rows -Server 'WFE1' -Pool 'SecurityTokenServiceApplicationPool')[0].IsInfo | Should -BeFalse
    }

    It 'knows a service application pool that IIS names by its Id, and shows its name' {
        $pools = @((New-Pool 'PAMYSITE'), (New-Pool $script:serviceId.ToUpperInvariant() 'Stopped'))
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools $pools)
        $row = (Find-Row -Rows $rows -Server 'WFE1' -Pool 'SharePointServiceApplications')[0]
        $row.Status | Should -Be 'Stopped'
        $row.Recommendation | Should -BeLike "*Start-WebAppPool -Name '$($script:serviceId.ToUpperInvariant())'*"
    }

    It 'is a failure when the root pool of the web services is started, and says nothing while it is stopped' {
        $started = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'SharePoint Web Services Root' 'Started')))
        $row = (Find-Row -Rows $started -Server 'WFE1' -Pool 'SharePoint Web Services Root')[0]
        $row.Kind | Should -Be 'IISOnly'
        Get-Severity -Row $row | Should -Be 'fail'
        $stopped = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'SharePoint Web Services Root' 'Stopped')))
        @($stopped | Where-Object { $_.Kind -eq 'IISOnly' }).Count | Should -Be 0
    }

    It 'does not judge a pool that is not SharePoint''s, whatever its state' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'DefaultAppPool' 'Stopped')))
        @($rows | Where-Object { $_.ApplicationPool -eq 'DefaultAppPool' }).Count | Should -Be 0
    }

    It 'keeps the number of pools of a server that holds no pool of SharePoint''s, in one row that judges nothing' {
        $pools = 1..11 | ForEach-Object { New-Pool "Other$_" 'Stopped' }
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'SRCH1' -Pools $pools)
        $rows.Count | Should -Be 1
        $rows[0].Pools | Should -Be 11
        $rows[0].Status | Should -Be 'NotChecked'
        $rows[0].IsInfo | Should -BeTrue
    }
}

Describe 'Get-SPSIisAppPoolRow: what cannot be read is never a pass' {
    It 'gives an Unreachable row, with no pool, to a server that could not be read, and goes on with the others' {
        $rows = Get-Rows -Fact (New-Fact) -Read @((New-Read -Server 'WFE2' -Error 'the server does not answer'), (New-Read -Server 'APP1'))
        $row = (Find-Row -Rows $rows -Server 'WFE2' -Pool 'Unreachable')[0]
        $row.IsInfo | Should -BeFalse
        $row.Pools | Should -Be 0
        $row.Detail | Should -Be ''
        (Find-Row -Rows $rows -Server 'APP1' -Pool 'PAMYSITE').Count | Should -Be 1
    }

    It 'gives a NotChecked row to each server, which is a warning, when SharePoint could not be read, and keeps the number of pools' -ForEach @(
        @{ Name = 'an error'; Fact = { New-Fact -Error 'access denied' }; Reason = 'access denied' }
        @{ Name = 'no answer'; Fact = { $null }; Reason = 'no answer' }
    ) {
        $rows = Get-Rows -Fact (& $Fact) -Read @((New-Read -Server 'APP1'), (New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'), (New-Pool 'DefaultAppPool'))))
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object { $_.Status } | Select-Object -Unique) | Should -Be @('NotChecked')
        Get-Severity -Row $rows[0] | Should -Be 'warn'
        $rows[0].Detail | Should -Match ([regex]::Escape("($Reason)"))
        $rows[0].Pools | Should -Be 6
        $rows[1].Pools | Should -Be 2
    }

    It 'gives one NotChecked row for the farm to a web application whose pool could not be read, and does not look for it on the servers' {
        $apps = @(
            [PSCustomObject]@{ Name = 'SharePoint'; Pool = 'PAMYSITE'; Administration = $false }
            [PSCustomObject]@{ Name = 'Intranet'; Pool = ''; Administration = $false }
        )
        $rows = Get-Rows -Fact (New-Fact -WebApplications $apps) -Read @((New-Read -Server 'WFE1' -Pools @((New-Pool 'PAMYSITE'))), (New-Read -Server 'WFE2' -Pools @((New-Pool 'PAMYSITE'))))
        $notChecked = @($rows | Where-Object { $_.Status -eq 'NotChecked' -and $_.Server -eq '' })
        $notChecked.Count | Should -Be 1
        $notChecked[0].Server | Should -Be ''
        $notChecked[0].Detail | Should -Match "'Intranet'"
        Get-Severity -Row $notChecked[0] | Should -Be 'warn'
    }

    It 'judges the pools that a server has when it is not in the list of the servers of SharePoint, and expects no pool of a web application there' {
        $rows = Get-Rows -Fact (New-Fact) -Read @(New-Read -Server 'UNKNOWN9' -Pools @((New-Pool 'PAMYSITE' 'Stopped'), (New-Pool 'SharePointServiceApplications' 'Stopped')))
        @($rows | Where-Object { $_.ApplicationPool -eq 'PAMYSITE' }).Count | Should -Be 0
        (Find-Row -Rows $rows -Server 'UNKNOWN9' -Pool 'SharePointServiceApplications')[0].IsInfo | Should -BeFalse
    }
}
