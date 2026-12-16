# Behavioural tests for the judgement of the SQL MAXDOP check (#195): Get-SPSSqlMaxDopRow (private, pure). The facts are the ones that
# Get-SPSSqlStatus reads for each SQL server: the value of the instance (configured and in use) and the last change that the error log keeps.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Log {
        param([string]$State = 'Read', [string]$When = '2026-12-10 14:02', [string]$From = '1', [string]$To = '4', [string]$Error = '')
        [PSCustomObject]@{ State = $State; When = $When; From = $From; To = $To; Error = $Error }
    }
    function script:New-Fact {
        param([string]$SqlServer = 'SQL1', $InUse = 1, $Configured = 1, $Log = $null, [string]$Error = '')
        [PSCustomObject]@{ SqlServer = $SqlServer; Error = $Error; Configured = $Configured; InUse = $InUse; Log = $Log }
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ Row = $Row } { param($Row) Get-SPSWeatherRowSeverity -Row $Row }
    }
    function script:Get-Rows {
        param($Fact)
        InModuleScope SPSWeather.Common -Parameters @{ Fact = $Fact } { param($Fact) , @(Get-SPSSqlMaxDopRow -Farm 'CONTENT' -Fact $Fact) }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSqlMaxDopRow' {
    It 'says Verified, and nothing else, for an instance at 1 that is configured at 1' {
        $rows = Get-Rows -Fact (New-Fact)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -BeNullOrEmpty
        $rows[0].Detail | Should -Match 'configured and in use'
        (Get-Severity -Row $rows[0]) | Should -Be 'ok'
    }

    It 'gives no row for no fact' {
        (Get-Rows -Fact @()).Count | Should -Be 0
        (Get-Rows -Fact $null).Count | Should -Be 0
    }

    It 'fails a MAXDOP other than 1, with the date and the values of the change when the log tells them' {
        $rows = Get-Rows -Fact (New-Fact -InUse 4 -Configured 4 -Log (New-Log))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Instance'
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Value | Should -Be 4
        $rows[0].Changed | Should -Be '2026-12-10 14:02'
        $rows[0].Detail | Should -Match 'changed from 1 to 4 on 2026-12-10 14:02'
        $rows[0].Recommendation | Should -Match "sp_configure 'max degree of parallelism', 1"
        $rows[0].Recommendation | Should -Match 'RECONFIGURE applies every other setting'
        $rows[0].Recommendation | Should -Not -Match "'show advanced options', 1"
        (Get-Severity -Row $rows[0]) | Should -Be 'fail'
    }

    It 'fails a MAXDOP of 0 (all the processors), which is not 1 either' {
        $rows = Get-Rows -Fact (New-Fact -InUse 0 -Configured 0 -Log (New-Log -From '1' -To '0'))
        $rows[0].Check | Should -Be 'Instance'
        $rows[0].IsInfo | Should -BeFalse
    }

    It 'says that the date is not known, and why, for a log that cannot be read' {
        $rows = Get-Rows -Fact (New-Fact -InUse 4 -Configured 4 -Log (New-Log -State 'Unreadable' -When '' -Error 'Caller does not have permissions'))
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Changed | Should -BeNullOrEmpty
        $rows[0].Detail | Should -Match 'could not be read \(Caller does not have permissions\)'
        $rows[0].Detail | Should -Not -Match 'changed from'
    }

    It 'never takes a log with no such message for a proof of no change' {
        $rows = Get-Rows -Fact (New-Fact -InUse 4 -Configured 4 -Log (New-Log -State 'NotFound' -When ''))
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Changed | Should -BeNullOrEmpty
        $rows[0].Detail | Should -Match 'recycled'
        $rows[0].Detail | Should -Match 'not a proof'
    }

    It 'still fails when the fact has no log at all' {
        $rows = Get-Rows -Fact (New-Fact -InUse 4 -Configured 4 -Log $null)
        $rows[0].Check | Should -Be 'Instance'
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Detail | Should -Match 'not known'
    }

    It 'fails a value that waits for RECONFIGURE when it is not 1, while the value in use is 1' {
        $rows = Get-Rows -Fact (New-Fact -InUse 1 -Configured 4)
        @($rows | Where-Object { $_.Check -eq 'Pending' }).Count | Should -Be 1
        $pending = $rows | Where-Object { $_.Check -eq 'Pending' }
        $pending.IsInfo | Should -BeFalse
        $pending.Detail | Should -Match 'configured to 4 and waits for RECONFIGURE \(in use: 1\)'
        $pending.Recommendation | Should -Not -Match 'RECONFIGURE;'
    }

    It 'warns, and does not fail, when the fix waits for RECONFIGURE' {
        $rows = Get-Rows -Fact (New-Fact -InUse 4 -Configured 1 -Log (New-Log))
        ($rows | Where-Object { $_.Check -eq 'Instance' }).IsInfo | Should -BeFalse
        $pending = $rows | Where-Object { $_.Check -eq 'Pending' }
        $pending.IsInfo | Should -BeTrue
        $pending.Recommendation | Should -Match 'RECONFIGURE'
        (Get-Severity -Row $pending) | Should -Be 'warn'
    }

    It 'says what could not be read, as a warning, and never as a pass' {
        $rows = Get-Rows -Fact (New-Fact -InUse $null -Configured $null -Error 'Login failed')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'Login failed'
        (Get-Severity -Row $rows[0]) | Should -Be 'warn'
    }

    It 'sorts the failures first, then by SQL server' {
        $rows = Get-Rows -Fact @((New-Fact -SqlServer 'SQL1'), (New-Fact -SqlServer 'SQL3' -InUse 4 -Configured 4), (New-Fact -SqlServer 'SQL2' -InUse 4 -Configured 4))
        @($rows | ForEach-Object { "$($_.SqlServer):$($_.Check)" }) | Should -Be @('SQL2:Instance', 'SQL3:Instance', 'SQL1:Verified')
    }

    It 'writes the same columns on every row, with the farm' {
        $rows = Get-Rows -Fact @((New-Fact), (New-Fact -SqlServer 'SQL2' -InUse 4 -Configured 1 -Log (New-Log)), (New-Fact -SqlServer 'SQL3' -Error 'x'))
        $expected = @('Farm', 'SqlServer', 'Check', 'Value', 'Changed', 'Detail', 'Recommendation', 'IsInfo')
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be $expected
            $row.Farm | Should -Be 'CONTENT'
        }
    }
}
