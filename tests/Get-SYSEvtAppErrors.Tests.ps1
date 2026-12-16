# Tests of the read of the event log (#151): Get-SYSEvtAppErrors. Without the EventLog block it keeps its behaviour (the Error events of
# the last 24 hours, one row for each event ID). With it, it asks each server only for the IDs that are listed, hands the events over
# as facts and judges them here (Get-SPSEventLogRow), so that no threshold reaches the servers. The remote session is mocked and
# Get-WinEvent is a fake that records what it is asked.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:spf = 'Microsoft-SharePoint Products-SharePoint Foundation'

    # Like the real cmdlet: an error is non-terminating, so it follows -ErrorAction. Nothing found is the error NoMatchingEventsFound
    function global:Get-WinEvent {
        [CmdletBinding()]
        param($FilterHashTable, $MaxEvents)
        [void]$global:EvtTest.Calls.Add(@{ Filter = $FilterHashTable; MaxEvents = $MaxEvents })
        if ($global:EvtTest.Throw) { throw 'the log is not available' }
        if ($global:EvtTest.ReadError) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('Access to the log is denied.'), 'UnauthorizedAccess,Microsoft.PowerShell.Commands.GetWinEventCommand', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null))
            return
        }
        if (@($global:EvtTest.Events).Count -eq 0) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('No events were found that match the specified selection criteria.'), 'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand', [System.Management.Automation.ErrorCategory]::ObjectNotFound, $null))
            return
        }
        $global:EvtTest.Events
    }
    function script:New-LogEvent {
        param([int]$Id = 1000, [string]$Provider = 'Contoso-Provider', [string]$Level = 'Error', $Strings = @(), [string]$Message = 'a message', [datetime]$Time = [datetime]::Now.AddMinutes(-30))
        [PSCustomObject]@{ Id = $Id; ProviderName = $Provider; LevelDisplayName = $Level; TimeCreated = $Time; Properties = @($Strings | ForEach-Object -Process { [PSCustomObject]@{ Value = $_ } }); Message = $Message }
    }
    function script:New-EndpointLogEvent {
        param([string]$Url = 'http://srvapp2.contoso.com:32843/11111111111111111111111111111111/ProfileService.svc', [string]$Process = 'OWSTIMER')
        New-LogEvent -Id 8313 -Provider $script:spf -Strings @('EndpointFailure', $Process, '5700', 'DefaultDomain', '1', 'urn:schemas-microsoft-com:sharepoint:service:2222#authority=https://srvapp1.contoso.com:32844/Topology/topology.svc', '3', '1', $Url) -Message "A failure was reported when trying to invoke a service application: EndpointFailure`r`nProcess Name: $Process"
    }
    function script:Set-Log {
        param($Events = @(), [switch]$Throw, [switch]$ReadError)
        $global:EvtTest = @{ Events = @($Events); Throw = [bool]$Throw; ReadError = [bool]$ReadError; Calls = New-Object -TypeName System.Collections.ArrayList; Remote = $null; ScriptBlock = $null; Arguments = $null }
    }
    function script:Invoke-Collector {
        param($Setting = $null, [string[]]$Servers = @('localhost'), [switch]$Unreachable)
        $global:EvtTestUnreachable = [bool]$Unreachable
        $global:EvtTestSetting = $Setting
        $global:EvtTestServers = $Servers
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand {
                if ($global:EvtTestUnreachable) { throw 'unreachable' }
                $global:EvtTest.ScriptBlock = $ScriptBlock; $global:EvtTest.Arguments = $Arguments; $global:EvtTest.ErrorAction = $ErrorActionPreference
                $remoteArguments = @($Arguments)
                $result = & $ScriptBlock @remoteArguments
                $global:EvtTest.Remote = $result
                $result
            }
            $arguments = @{ Server = 'localhost'; InstallAccount = $Cred; Farm = 'CONTENT'; Servers = $global:EvtTestServers }
            if ($null -ne $global:EvtTestSetting) { $arguments.Setting = $global:EvtTestSetting }
            Get-SYSEvtAppErrors @arguments
        }
    }
    function script:Get-Setting { param($Config) Get-SPSWeatherEventLogSetting -Config $Config }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
}

AfterAll {
    Remove-Item -Path 'Function:\global:Get-WinEvent' -ErrorAction SilentlyContinue
    Remove-Variable -Name EvtTest, EvtTestUnreachable, EvtTestSetting, EvtTestServers -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SYSEvtAppErrors without the EventLog block' {
    It 'asks for the Error events of the Application log of the last 24 hours, with no limit on their number' {
        Set-Log -Events @()
        $null = Invoke-Collector
        $global:EvtTest.Calls.Count | Should -Be 1
        $filter = $global:EvtTest.Calls[0].Filter
        $filter.LogName | Should -Be 'Application'
        $filter.Level | Should -Be 2
        $filter.ContainsKey('Id') | Should -BeFalse
        ([datetime]::Now - $filter.StartTime).TotalHours | Should -BeGreaterThan 23.9
        ([datetime]::Now - $filter.StartTime).TotalHours | Should -BeLessThan 24.1
        $global:EvtTest.Calls[0].MaxEvents | Should -BeNullOrEmpty
    }

    It 'has one row for each event ID, as before' {
        Set-Log -Events @((New-LogEvent -Id 5586), (New-LogEvent -Id 5586), (New-LogEvent -Id 5586), (New-LogEvent -Id 8306 -Provider 'Contoso-Other'))
        $rows = @(Invoke-Collector)
        $rows.Count | Should -Be 2
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'ID', 'Severity', 'Name', 'Count')
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Server | Should -Be 'localhost'
        $rows[0].ID | Should -Be 5586
        $rows[0].Severity | Should -Be 'Error'
        $rows[0].Name | Should -Be 'Contoso-Provider'
        $rows[0].Count | Should -Be 3
        $rows[1].ID | Should -Be 8306
        $rows[1].Count | Should -Be 1
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'says there is no error when there is none' {
        Set-Log -Events @()
        $rows = @(Invoke-Collector)
        $rows.Count | Should -Be 1
        $rows[0].ID | Should -Be 'Non Applicable'
        $rows[0].Severity | Should -Be 'Non Applicable'
        $rows[0].Name | Should -Be 'No error found the last 24h'
        $rows[0].Count | Should -Be '0'
        Get-Severity -Row $rows[0] | Should -Be 'ok'
    }

    It 'asks the remote read to stop on an error that is only written, so that it is not lost (#153, <Name>)' -ForEach @(
        @{ Name = 'without the block'; Setting = $null }
        @{ Name = 'with the block'; Setting = @{ EventLog = @{ Alert = @(1000) } } }
    ) {
        Set-Log -Events @((New-LogEvent -Id 1000))
        $setting = if ($null -eq $Setting) { $null } else { Get-Setting -Config $Setting }
        $null = Invoke-Collector -Setting $setting
        "$($global:EvtTest.ErrorAction)" | Should -Be 'Stop'
    }

    It 'gives the Unreachable row when the log cannot be read, and not the row that says there is no error (#153)' -ForEach @(
        @{ Name = 'a terminating error'; Make = { Set-Log -Events @() -Throw } }
        @{ Name = 'an error that is not terminating'; Make = { Set-Log -Events @() -ReadError } }
    ) {
        & $Make
        $rows = @(Invoke-Collector)
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'Unreachable'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'has the rows of each server' {
        Set-Log -Events @((New-LogEvent -Id 5586))
        $rows = @(Invoke-Collector -Servers @('localhost', '127.0.0.1'))
        $rows.Count | Should -Be 2
        $global:EvtTest.Calls.Count | Should -Be 2
    }

    It 'gives the Unreachable row, with no extra column, when a server cannot be reached' {
        Set-Log -Events @()
        $rows = @(Invoke-Collector -Unreachable)
        $rows.Count | Should -Be 1
        $rows[0].Server | Should -Be 'localhost'
        $rows[0].Name | Should -Be 'Unreachable'
        $rows[0].IsInfo | Should -BeFalse
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'ID', 'Severity', 'Name', 'Count', 'IsInfo')
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'is the same with the setting of an empty block' {
        Set-Log -Events @((New-LogEvent -Id 5586))
        $with = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{} }))
        Set-Log -Events @((New-LogEvent -Id 5586))
        $without = @(Invoke-Collector)
        ($with | ConvertTo-Json -Compress) | Should -Be ($without | ConvertTo-Json -Compress)
    }

    It 'reads the window of the configuration and leaves out the IDs to exclude' {
        Set-Log -Events @((New-LogEvent -Id 5586), (New-LogEvent -Id 8306))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ LookbackHours = 48; Exclude = @(5586) } }))
        ([datetime]::Now - $global:EvtTest.Calls[0].Filter.StartTime).TotalHours | Should -BeGreaterThan 47.9
        ([datetime]::Now - $global:EvtTest.Calls[0].Filter.StartTime).TotalHours | Should -BeLessThan 48.1
        $rows.Count | Should -Be 1
        $rows[0].ID | Should -Be 8306
    }

    It 'leaves out an exclusion that names a provider only for that provider' {
        Set-Log -Events @((New-LogEvent -Id 5586 -Provider 'Contoso-Provider'), (New-LogEvent -Id 5586 -Provider 'Contoso-Provider'), (New-LogEvent -Id 5586 -Provider 'Other-Provider'))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Exclude = @(@{ Id = 5586; Provider = 'Contoso-Provider' }) } }))
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'Other-Provider'
        $rows[0].Count | Should -Be 1
    }

    It 'says the window when there is no error' {
        Set-Log -Events @()
        (@(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ LookbackHours = 6 } }))[0]).Name | Should -Be 'No error found the last 6h'
    }
}

Describe 'Get-SYSEvtAppErrors with the EventLog block' {
    It 'asks only for the IDs that are listed and not excluded, of any level, in the window, with a limit' {
        Set-Log -Events @()
        $null = Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313, 6398); Warning = @(1000, 2000); Exclude = @(2000); LookbackHours = 12 } })
        $global:EvtTest.Calls.Count | Should -Be 1
        $filter = $global:EvtTest.Calls[0].Filter
        $filter.LogName | Should -Be 'Application'
        @($filter.Id | Sort-Object) | Should -Be @(1000, 6398, 8313)
        $filter.ContainsKey('Level') | Should -BeFalse
        ([datetime]::Now - $filter.StartTime).TotalHours | Should -BeGreaterThan 11.9
        ([datetime]::Now - $filter.StartTime).TotalHours | Should -BeLessThan 12.1
        $global:EvtTest.Calls[0].MaxEvents | Should -Be 500
    }

    It 'does not read the log at all when every listed ID is excluded' {
        Set-Log -Events @((New-LogEvent -Id 8313))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313); Exclude = @(8313) } }))
        $global:EvtTest.Calls.Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].ID | Should -Be 'Non Applicable'
    }

    It 'does not read the log for an ID that is excluded whatever its provider, even when it is listed for one provider' {
        Set-Log -Events @((New-LogEvent -Id 1000 -Provider 'Contoso-Provider'))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(@{ Id = 1000; Provider = 'Contoso-Provider' }); Exclude = @(1000) } }))
        $global:EvtTest.Calls.Count | Should -Be 0
        $rows[0].ID | Should -Be 'Non Applicable'
    }

    It 'judges the events here: an alert, with the detail of the endpoint' {
        Set-Log -Events @((New-EndpointLogEvent), (New-EndpointLogEvent -Process 'w3wp'))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }))
        $rows.Count | Should -Be 1
        $rows[0].Severity | Should -Be 'Error'
        $rows[0].ID | Should -Be 8313
        $rows[0].Count | Should -Be 2
        $rows[0].Detail | Should -Be 'OWSTIMER/w3wp: ProfileService.svc on srvapp2.contoso.com (active 3, failed 1)'
        $rows[0].Server | Should -Be 'localhost'
        $rows[0].Farm | Should -Be 'CONTENT'
    }

    It 'is a warning when the events are fewer than AlertFromCount' {
        Set-Log -Events @((New-EndpointLogEvent))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313); AlertFromCount = 3 } }))
        $rows[0].Severity | Should -Be 'Warning'
    }

    It 'matches the provider here, since the log can only be filtered on the ID' {
        Set-Log -Events @((New-LogEvent -Id 1000 -Provider 'Contoso-Provider'), (New-LogEvent -Id 1000 -Provider 'Other-Provider'))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(@{ Id = 1000; Provider = 'Contoso-Provider' }) } }))
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'Contoso-Provider'
    }

    It 'says so when no listed event was found' {
        Set-Log -Events @()
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }))
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'No watched event found the last 24h'
    }

    It 'says it when the 500 latest events were read' {
        Set-Log -Events @(1..500 | ForEach-Object -Process { New-LogEvent -Id 1000 })
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }))
        $rows.Count | Should -Be 2
        ($rows | Where-Object -FilterScript { $_.ID -eq 1000 }).Count | Should -Be 500
        ($rows | Where-Object -FilterScript { $_.ID -eq 'Non Applicable' }).Name | Should -Match '500'
    }

    It 'does not say it when fewer events were read' {
        Set-Log -Events @(1..499 | ForEach-Object -Process { New-LogEvent -Id 1000 })
        @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } })).Count | Should -Be 1
    }

    It 'has the same columns in every row, the Unreachable row too' {
        Set-Log -Events @((New-LogEvent -Id 1000))
        $setting = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
        $expected = @('Farm', 'Server', 'ID', 'Severity', 'Name', 'Count', 'Detail', 'LastSeen', 'FindingKey')
        foreach ($row in @(Invoke-Collector -Setting $setting)) { @($row.PSObject.Properties.Name) | Should -Be $expected }
        Set-Log -Events @()
        foreach ($row in @(Invoke-Collector -Setting $setting)) { @($row.PSObject.Properties.Name) | Should -Be $expected }
        $unreachable = @(Invoke-Collector -Setting $setting -Unreachable)
        $unreachable.Count | Should -Be 1
        $unreachable[0].Name | Should -Be 'Unreachable'
        $unreachable[0].IsInfo | Should -BeFalse
        @($unreachable[0].PSObject.Properties.Name | Where-Object -FilterScript { $_ -ne 'IsInfo' }) | Should -Be $expected
        Get-Severity -Row $unreachable[0] | Should -Be 'fail'
    }

    It 'judges each server on its own events' {
        Set-Log -Events @((New-LogEvent -Id 1000), (New-LogEvent -Id 1000))
        $rows = @(Invoke-Collector -Servers @('localhost', '127.0.0.1') -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000); AlertFromCount = 3 } }))
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.Severity }) | Should -Be @('Warning', 'Warning')
        @($rows | ForEach-Object -Process { $_.Count }) | Should -Be @(2, 2)
    }
}

Describe 'What reaches the servers' {
    It 'hands over compact facts: the ID, the provider, the level, the time, at most 12 strings of 300 characters and one line of message' {
        $long = 'x' * 1000
        Set-Log -Events @((New-LogEvent -Id 1000 -Strings @(1..20 | ForEach-Object -Process { $long }) -Message "$long`r`nsecond line"))
        $null = Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } })
        $remote = $global:EvtTest.Remote
        $facts = @($remote.Events)
        $facts.Count | Should -Be 1
        $facts[0].Id | Should -Be 1000
        $facts[0].Provider | Should -Be 'Contoso-Provider'
        $facts[0].Level | Should -Be 'Error'
        $facts[0].Time | Should -BeOfType [datetime]
        @($facts[0].Strings).Count | Should -Be 12
        @($facts[0].Strings | Where-Object -FilterScript { $_.Length -gt 300 }).Count | Should -Be 0
        $facts[0].Message.Length | Should -BeLessOrEqual 300
        $facts[0].Message | Should -Not -Match '\r|\n|second line'
        $remote.Truncated | Should -BeFalse
    }

    It 'hands over the first line of the message and nothing of the others' {
        Set-Log -Events @((New-LogEvent -Id 1000 -Message "short first line`r`nsecond line"))
        $null = Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } })
        @($global:EvtTest.Remote.Events)[0].Message | Should -Be 'short first line'
    }

    It 'reads the strings of the event, not its message' {
        Set-Log -Events @((New-EndpointLogEvent))
        $null = Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } })
        @($global:EvtTest.Remote.Events)[0].Strings[8] | Should -Be 'http://srvapp2.contoso.com:32843/11111111111111111111111111111111/ProfileService.svc'
    }

    It 'never sends a threshold, a list of IDs to judge or an object: only plain values' {
        Set-Log -Events @()
        $null = Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(8313); Warning = @(1000); AlertFromCount = 7; Exclude = @(1026) } })
        $global:EvtTest.ScriptBlock.ToString() | Should -Not -Match 'AlertFromCount|Warning\s*='
        foreach ($argument in @($global:EvtTest.Arguments)) {
            ($argument -is [string] -or $argument -is [int] -or $argument -is [bool] -or $argument -is [datetime] -or $argument -is [int[]] -or $argument -is [object[]]) | Should -BeTrue
            $argument -is [System.Collections.IDictionary] | Should -BeFalse
            $argument -is [System.Management.Automation.PSCustomObject] | Should -BeFalse
        }
        @($global:EvtTest.Arguments | ForEach-Object -Process { $_ }) | Should -Not -Contain 7
    }

    It 'gives the Unreachable row when the log cannot be read, and not the row that says nothing was found' -ForEach @(
        @{ Name = 'a terminating error'; Make = { Set-Log -Events @() -Throw } }
        @{ Name = 'an error that is not terminating'; Make = { Set-Log -Events @() -ReadError } }
    ) {
        & $Make
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }))
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'Unreachable'
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Name | Should -Not -Match 'No watched event'
    }

    It 'takes the error of nothing found for an empty log, whatever the other settings' {
        Set-Log -Events @()
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(2000); LookbackHours = 6 } }))
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'No watched event found the last 6h'
    }

    It 'reads a server that has events as before, with the error action that stops on the others' {
        Set-Log -Events @((New-LogEvent -Id 1000), (New-LogEvent -Id 1000))
        $rows = @(Invoke-Collector -Setting (Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }))
        $rows.Count | Should -Be 1
        $rows[0].Count | Should -Be 2
    }

    It 'keeps the read of before when there is no block: nothing found stays quiet, as it was' {
        Set-Log -Events @()
        $rows = @(Invoke-Collector)
        $rows.Count | Should -Be 1
        $rows[0].Name | Should -Be 'No error found the last 24h'
    }
}
