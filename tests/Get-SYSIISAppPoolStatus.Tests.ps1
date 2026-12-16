# Tests of the read of the IIS application pools of each server (#193): Get-SYSIISAppPoolStatus. SharePoint is read once, the pools that IIS
# holds are read on each server, and the rows come from the judgement (Get-SPSIisAppPoolRow, tested on its own). The remote session is
# mocked and Get-WebAppPoolState is a fake.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # The cmdlet of the WebAdministration module: one object for each pool, with the state and the path of the pool in the configuration
    function global:Get-WebAppPoolState {
        [CmdletBinding()]
        param()
        $server = $global:PoolStatusTest.CurrentServer
        if ($global:PoolStatusTest.Break -contains $server) { throw 'The WebAdministration module cannot be loaded' }
        foreach ($pool in $global:PoolStatusTest.Pools[$server]) {
            [PSCustomObject]@{ Value = $pool.State; ItemXPath = "/system.applicationHost/applicationPools/add[@name='$($pool.Name)']" }
        }
    }

    function script:New-Fact {
        [PSCustomObject]@{
            Farm            = 'CONTENT'; Error = ''
            WebApplications = @([PSCustomObject]@{ Name = 'SharePoint'; Pool = 'PAMYSITE'; Administration = $false })
            ServicePools    = @([PSCustomObject]@{ Id = '32eda849-67ae-4f6e-8f59-5a03629ad2f2'; Name = 'SecurityTokenServiceApplicationPool' })
            Server          = @(
                [PSCustomObject]@{ Name = 'WFE1'; WebApplicationOnline = $true; CentralAdministrationOnline = $false }
                [PSCustomObject]@{ Name = 'WFE2'; WebApplicationOnline = $true; CentralAdministrationOnline = $false }
            )
        }
    }
    function script:New-Pool { param([string]$Name, [string]$State = 'Started') [PSCustomObject]@{ Name = $Name; State = $State } }
    function script:Invoke-Status {
        param($Fact, $Pools, [string[]]$Servers = @('WFE1', 'WFE2'), [string[]]$Break = @(), [switch]$FactThrows, [switch]$ErrorRecordAnswer)
        $global:PoolStatusTest = @{ Pools = $Pools; Break = $Break; CurrentServer = '' }
        $arguments = @{ Cred = $script:cred; Fact = $Fact; Servers = $Servers; FactThrows = [bool]$FactThrows; ErrorRecordAnswer = [bool]$ErrorRecordAnswer }
        $found = InModuleScope SPSWeather.Common -Parameters $arguments {
            param($Cred, $Fact, $Servers, $FactThrows, $ErrorRecordAnswer)
            $global:PoolStatusFactThrows = $FactThrows
            $global:PoolStatusFact = $Fact
            Mock Get-SPSIisAppPoolFact { if ($global:PoolStatusFactThrows) { throw 'the farm does not answer' }; $global:PoolStatusFact }
            Mock Get-SPSServerFqdn { if ("$Server" -match '\.') { "$Server" } else { "$Server.contoso.com" } }
            Mock Invoke-SPSCommand {
                $global:PoolStatusTest.CurrentServer = ($Server -split '\.')[0]
                $global:PoolStatusTest.Called += @($Server)
                if ($global:PoolStatusErrorRecord) { return [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('Access is denied'), 'Denied', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null) }
                & $ScriptBlock @($Arguments)
            }
            $global:PoolStatusErrorRecord = $ErrorRecordAnswer
            $global:PoolStatusTest.Called = @()
            @(Get-SYSIISAppPoolStatus -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT' -Servers $Servers -WarningAction SilentlyContinue)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array, empty when there is no row
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
}

AfterAll {
    Remove-Item -Path 'Function:\Get-WebAppPoolState' -ErrorAction SilentlyContinue
    Remove-Variable -Name PoolStatusTest, PoolStatusFact, PoolStatusFactThrows, PoolStatusErrorRecord -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SYSIISAppPoolStatus: the rows of the section' {
    It 'reads SharePoint once and each server once, and gives the rows of the pools of SharePoint' {
        $pools = @{
            WFE1 = @((New-Pool 'PAMYSITE'), (New-Pool 'SecurityTokenServiceApplicationPool'), (New-Pool 'SharePoint Web Services Root' 'Stopped'), (New-Pool 'DefaultAppPool'))
            WFE2 = @((New-Pool 'PAMYSITE' 'Stopped'), (New-Pool 'SecurityTokenServiceApplicationPool'))
        }
        $rows = Invoke-Status -Fact (New-Fact) -Pools $pools
        @($rows | ForEach-Object { "$($_.Server)|$($_.ApplicationPool)|$($_.Status)|$($_.IsInfo)" }) | Should -Be @(
            'WFE1|PAMYSITE|Started|True'
            'WFE1|Service application pools|Started|True'
            'WFE2|PAMYSITE|Stopped|False'
            'WFE2|Service application pools|Started|True'
        )
        @($rows | ForEach-Object { $_.Pools }) | Should -Be @(4, 4, 2, 2)
        @($rows | ForEach-Object { $_.Farm } | Select-Object -Unique) | Should -Be @('CONTENT')
    }

    It 'reads the pools of each server with a session of its own, on its FQDN' {
        $pools = @{ WFE1 = @((New-Pool 'PAMYSITE')); WFE2 = @((New-Pool 'PAMYSITE')) }
        $null = Invoke-Status -Fact (New-Fact) -Pools $pools
        @($global:PoolStatusTest.Called) | Should -Be @('WFE1.contoso.com', 'WFE2.contoso.com')
    }

    It 'reads a server that has a single pool, which IIS gives as one object and not as a list' {
        $rows = Invoke-Status -Fact (New-Fact) -Pools @{ WFE1 = @((New-Pool 'PAMYSITE')) } -Servers @('WFE1')
        $rows.Count | Should -Be 1
        $rows[0].ApplicationPool | Should -Be 'PAMYSITE'
        $rows[0].Pools | Should -Be 1
    }

    It 'uses the entry point when no server is given' {
        $rows = Invoke-Status -Fact (New-Fact) -Pools @{ 'APP1' = @((New-Pool 'DefaultAppPool')) } -Servers @()
        @($global:PoolStatusTest.Called) | Should -Be @('APP1.contoso.com')
        @($rows | Where-Object { $_.Status -ne 'NotChecked' }).Count | Should -Be 0
    }
}

Describe 'Get-SYSIISAppPoolStatus: what cannot be read' {
    It 'gives an Unreachable row to a server that cannot be read, and reads the others' {
        $pools = @{ WFE1 = @((New-Pool 'PAMYSITE')); WFE2 = @((New-Pool 'PAMYSITE')) }
        $rows = Invoke-Status -Fact (New-Fact) -Pools $pools -Break @('WFE1')
        @($rows | ForEach-Object { "$($_.Server)|$($_.ApplicationPool)|$($_.IsInfo)" }) | Should -Be @('WFE1|Unreachable|False', 'WFE2|PAMYSITE|True')
    }

    It 'gives an Unreachable row when the remote side hands back an error and no answer' {
        $rows = Invoke-Status -Fact (New-Fact) -Pools @{ WFE1 = @() } -Servers @('WFE1') -ErrorRecordAnswer
        $rows.Count | Should -Be 1
        $rows[0].ApplicationPool | Should -Be 'Unreachable'
        $rows[0].Detail | Should -Be ''
    }

    It 'gives a NotChecked row for each server, and still reads them, when SharePoint cannot be read (<Name>)' -ForEach @(
        @{ Name = 'an error'; Make = { $fact = New-Fact; $fact.Error = 'access denied'; $fact }; Throws = $false }
        @{ Name = 'a failure of the call'; Make = { New-Fact }; Throws = $true }
    ) {
        $pools = @{ WFE1 = @((New-Pool 'PAMYSITE'), (New-Pool 'DefaultAppPool')); WFE2 = @((New-Pool 'PAMYSITE')) }
        $rows = if ($Throws) { Invoke-Status -Fact (& $Make) -Pools $pools -FactThrows } else { Invoke-Status -Fact (& $Make) -Pools $pools }
        @($rows | ForEach-Object { "$($_.Server)|$($_.Status)|$($_.Pools)" }) | Should -Be @('WFE1|NotChecked|2', 'WFE2|NotChecked|1')
        @($rows | ForEach-Object { $_.IsInfo } | Select-Object -Unique) | Should -Be @($true)
    }
}
