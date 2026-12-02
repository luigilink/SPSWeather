# Behavioural tests for the EventLog block of the configuration (#151): Get-SPSWeatherEventLogSetting resolves the event IDs to
# watch (as alerts or as warnings), the IDs to leave out, the window and the number of events from which an alert is an alert. A bad
# value never stops a run: it is reported in Messages and ignored.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:Get-Setting { param($Config) Get-SPSWeatherEventLogSetting -Config $Config }
    function script:Get-Ids { param($List) , @(@($List) | ForEach-Object -Process { $_.Id }) }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherEventLogSetting' {
    Context 'defaults' {
        It 'keeps the behaviour of today when the block is absent, empty or the configuration has none (<Name>)' -ForEach @(
            @{ Name = 'absent'; Config = @{} }
            @{ Name = 'empty'; Config = @{ EventLog = @{} } }
            @{ Name = 'a null configuration'; Config = $null }
            @{ Name = 'an ordered table'; Config = [ordered]@{ Other = 1 } }
        ) {
            $s = Get-Setting -Config $Config
            @($s.Messages).Count | Should -Be 0
            $s.Mode | Should -Be 'All'
            $s.LookbackHours | Should -Be 24
            $s.AlertFromCount | Should -Be 1
            $s.LookbackHoursSource | Should -Be 'default'
            $s.AlertFromCountSource | Should -Be 'default'
            @($s.Alert).Count | Should -Be 0
            @($s.Warning).Count | Should -Be 0
            @($s.Exclude).Count | Should -Be 0
        }
    }

    Context 'values' {
        It 'reads the lists, the window and the threshold' {
            $s = Get-Setting -Config @{ EventLog = @{ LookbackHours = 48; AlertFromCount = 3; Alert = @(8313, 6398); Warning = @(1000); Exclude = @(1026) } }
            @($s.Messages).Count | Should -Be 0
            $s.Mode | Should -Be 'Listed'
            $s.LookbackHours | Should -Be 48
            $s.LookbackHoursSource | Should -Be 'config'
            $s.AlertFromCount | Should -Be 3
            $s.AlertFromCountSource | Should -Be 'config'
            (Get-Ids -List $s.Alert) | Should -Be @(8313, 6398)
            (Get-Ids -List $s.Warning) | Should -Be @(1000)
            (Get-Ids -List $s.Exclude) | Should -Be @(1026)
            @($s.Alert)[0].Provider | Should -Be ''
        }

        It 'is in Listed mode as soon as one valid ID is to be watched, in either list (<Name>)' -ForEach @(
            @{ Name = 'an alert'; Config = @{ EventLog = @{ Alert = @(1) } } }
            @{ Name = 'a warning'; Config = @{ EventLog = @{ Warning = @(1) } } }
        ) {
            (Get-Setting -Config $Config).Mode | Should -Be 'Listed'
        }

        It 'stays in All mode when only IDs to leave out are given' {
            $s = Get-Setting -Config @{ EventLog = @{ Exclude = @(1026, 1000) } }
            $s.Mode | Should -Be 'All'
            (Get-Ids -List $s.Exclude) | Should -Be @(1026, 1000)
        }

        It 'takes a single value or a single table as a list of one' {
            (Get-Ids -List (Get-Setting -Config @{ EventLog = @{ Alert = 8313 } }).Alert) | Should -Be @(8313)
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @{ Id = 1000; Provider = 'Contoso-Provider' } } }
            @($s.Messages).Count | Should -Be 0
            (Get-Ids -List $s.Alert) | Should -Be @(1000)
            @($s.Alert)[0].Provider | Should -Be 'Contoso-Provider'
        }

        It 'reads an ID written as text, and an ID of a table with a provider' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @('8313', @{ Id = '1000'; Provider = 'Contoso-Provider' }) } }
            @($s.Messages).Count | Should -Be 0
            (Get-Ids -List $s.Alert) | Should -Be @(8313, 1000)
            @($s.Alert)[1].Provider | Should -Be 'Contoso-Provider'
        }

        It 'accepts the limits of the window and of the ID range (<Name>)' -ForEach @(
            @{ Name = 'one hour'; Config = @{ EventLog = @{ LookbackHours = 1 } }; Hours = 1 }
            @{ Name = 'a week'; Config = @{ EventLog = @{ LookbackHours = 168 } }; Hours = 168 }
            @{ Name = 'text'; Config = @{ EventLog = @{ LookbackHours = '48' } }; Hours = 48 }
        ) {
            $s = Get-Setting -Config $Config
            @($s.Messages).Count | Should -Be 0
            $s.LookbackHours | Should -Be $Hours
            (Get-Ids -List (Get-Setting -Config @{ EventLog = @{ Alert = @(1, 65535) } }).Alert) | Should -Be @(1, 65535)
        }

        It 'keeps one entry for an ID given several times in a list, whatever the case of its provider' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313, '8313', 8313, @{ Id = 1000; Provider = 'Contoso-Provider' }, @{ Id = 1000; Provider = 'CONTOSO-PROVIDER' }) } }
            @($s.Messages).Count | Should -Be 0
            (Get-Ids -List $s.Alert) | Should -Be @(8313, 1000)
        }
    }

    Context 'invalid values' {
        It 'ignores the window <Value> and uses the default, with a message' -ForEach @(
            @{ Value = 0 }, @{ Value = -1 }, @{ Value = 169 }, @{ Value = 'abc' }, @{ Value = $true }, @{ Value = 1.5 }, @{ Value = '' }, @{ Value = $null }
        ) {
            $s = Get-Setting -Config @{ EventLog = @{ LookbackHours = $Value } }
            $s.LookbackHours | Should -Be 24
            $s.LookbackHoursSource | Should -Be 'default'
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.LookbackHours'
        }

        It 'ignores the threshold <Value> and uses the default, with a message' -ForEach @(
            @{ Value = 0 }, @{ Value = -1 }, @{ Value = 'abc' }, @{ Value = $true }, @{ Value = 1.5 }, @{ Value = '' }, @{ Value = $null }
        ) {
            $s = Get-Setting -Config @{ EventLog = @{ AlertFromCount = $Value } }
            $s.AlertFromCount | Should -Be 1
            $s.AlertFromCountSource | Should -Be 'default'
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.AlertFromCount'
        }

        It 'ignores the ID <Name> in a list, with a message, and stays in All mode' -ForEach @(
            @{ Name = 'zero'; Entry = 0 }
            @{ Name = 'negative'; Entry = -1 }
            @{ Name = 'above 65535'; Entry = 65536 }
            @{ Name = 'text'; Entry = 'abc' }
            @{ Name = 'a boolean'; Entry = $true }
            @{ Name = 'a decimal'; Entry = 1.5 }
            @{ Name = 'null'; Entry = $null }
            @{ Name = 'an empty table'; Entry = @{} }
            @{ Name = 'a table with a bad Id'; Entry = @{ Id = 'x' } }
            @{ Name = 'a table without Id'; Entry = @{ Provider = 'Contoso-Provider' } }
            @{ Name = 'a table with an empty provider'; Entry = @{ Id = 1000; Provider = '' } }
            @{ Name = 'a table with a provider that is not text'; Entry = @{ Id = 1000; Provider = 5 } }
        ) {
            foreach ($list in 'Alert', 'Warning', 'Exclude') {
                $s = Get-Setting -Config @{ EventLog = @{ $list = @($Entry) } }
                @($s.$list).Count | Should -Be 0
                $s.Mode | Should -Be 'All'
                @($s.Messages).Count | Should -Be 1
                $s.Messages[0] | Should -Match "EventLog\.$list\[1\]"
            }
        }

        It 'ignores the Id <Id> of a table, as it does for a plain entry' -ForEach @(
            @{ Id = 0 }, @{ Id = 65536 }, @{ Id = -5 }, @{ Id = 'x' }
        ) {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(@{ Id = $Id; Provider = 'Contoso-Provider' }) } }
            @($s.Alert).Count | Should -Be 0
            @($s.Messages).Count | Should -Be 1
        }

        It 'keeps the valid IDs that stand next to an invalid one' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313, 'abc', 6398) } }
            (Get-Ids -List $s.Alert) | Should -Be @(8313, 6398)
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.Alert\[2\]'
        }

        It 'reports an unknown setting of the block and ignores it' {
            $s = Get-Setting -Config @{ EventLog = @{ Foo = 1; Alert = @(8313) } }
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.Foo is not a known setting'
            (Get-Ids -List $s.Alert) | Should -Be @(8313)
        }

        It 'reports an unknown setting of an entry and still uses the entry' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(@{ Id = 1000; Foo = 1 }) } }
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.Alert\[1\]\.Foo is not a known setting'
            (Get-Ids -List $s.Alert) | Should -Be @(1000)
        }

        It 'reports a block that is not a table (<Name>) and uses the defaults' -ForEach @(
            @{ Name = 'text'; Block = 'x' }
            @{ Name = 'a list'; Block = @(1, 2) }
            @{ Name = 'a boolean'; Block = $true }
            @{ Name = 'null'; Block = $null }
        ) {
            $s = Get-Setting -Config @{ EventLog = $Block }
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog must be a table'
            $s.Mode | Should -Be 'All'
            $s.LookbackHours | Should -Be 24
        }

        It 'reports a list that is not a list (<Name>)' -ForEach @(
            @{ Name = 'a boolean'; Value = $true }
            @{ Name = 'null'; Value = $null }
        ) {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = $Value } }
            @($s.Messages).Count | Should -BeGreaterOrEqual 1
            @($s.Alert).Count | Should -Be 0
        }

        It 'never throws, whatever the block holds' -ForEach @(
            @{ Block = @{ Alert = @{ Id = @(1, 2) } } }
            @{ Block = @{ Alert = @(@(1, 2), @(3)) } }
            @{ Block = @{ Exclude = [ordered]@{ 1 = 2 } } }
            @{ Block = @{ LookbackHours = @(1, 2); AlertFromCount = @{ a = 1 } } }
            @{ Block = @{ Alert = 'x'; Warning = 'y'; Exclude = 'z' } }
        ) {
            { Get-Setting -Config @{ EventLog = $Block } } | Should -Not -Throw
        }
    }

    Context 'numbers that are too large' {
        It 'ignores <Name> for the window and for the threshold, with a message, and never throws' -ForEach @(
            @{ Name = '1e20'; Value = 1e20 }
            @{ Name = '-1e20'; Value = -1e20 }
            @{ Name = '1e300'; Value = 1e300 }
            @{ Name = 'the largest double'; Value = [double]::MaxValue }
            @{ Name = 'the largest decimal'; Value = [decimal]::MaxValue }
            @{ Name = '9.3e18, just above the largest whole number'; Value = 9.3e18 }
            @{ Name = 'infinity'; Value = [double]::PositiveInfinity }
            @{ Name = 'not a number'; Value = [double]::NaN }
            @{ Name = 'a text of 20 digits'; Value = '99999999999999999999' }
        ) {
            foreach ($setting in 'LookbackHours', 'AlertFromCount') {
                $s = $null
                { $script:s = Get-Setting -Config @{ EventLog = @{ $setting = $Value } } } | Should -Not -Throw
                $script:s.Mode | Should -Be 'All'
                @($script:s.Messages).Count | Should -Be 1
                $script:s.Messages[0] | Should -Match "EventLog\.$setting"
            }
        }

        It 'ignores <Name> in a list, as a plain entry and as the Id of a table, with one message' -ForEach @(
            @{ Name = '1e20'; Value = 1e20 }, @{ Name = 'the largest double'; Value = [double]::MaxValue }, @{ Name = '9.3e18'; Value = 9.3e18 }
        ) {
            foreach ($entry in @($Value), @(@{ Id = $Value; Provider = 'Contoso-Provider' })) {
                $s = $null
                { $script:s = Get-Setting -Config @{ EventLog = @{ Alert = $entry } } } | Should -Not -Throw
                @($script:s.Alert).Count | Should -Be 0
                @($script:s.Messages).Count | Should -Be 1
            }
        }

        It 'does not throw when the caller stops on every error' {
            $previous = $ErrorActionPreference
            $ErrorActionPreference = 'Stop'
            try { { Get-Setting -Config @{ EventLog = @{ LookbackHours = 1e20; AlertFromCount = 1e20; Alert = @(1e20) } } } | Should -Not -Throw }
            finally { $ErrorActionPreference = $previous }
        }

        It 'still accepts a whole number written as a decimal, and the edges of the ranges' {
            (Get-Setting -Config @{ EventLog = @{ LookbackHours = 24.0 } }).LookbackHours | Should -Be 24
            (Get-Setting -Config @{ EventLog = @{ LookbackHours = 168.0 } }).LookbackHours | Should -Be 168
            (Get-Setting -Config @{ EventLog = @{ LookbackHours = 169.0 } }).LookbackHours | Should -Be 24
            (Get-Setting -Config @{ EventLog = @{ AlertFromCount = [double][int]::MaxValue } }).AlertFromCount | Should -Be ([int]::MaxValue)
            (Get-Setting -Config @{ EventLog = @{ AlertFromCount = ([double][int]::MaxValue + 1) } }).AlertFromCount | Should -Be 1
        }
    }

    Context 'the check turned off' {
        It 'says so when IDs are listed but EvtViewerStatus is in ExclusionRules, which turns the whole check off' -ForEach @('Alert', 'Warning') {
            $s = Get-Setting -Config @{ ExclusionRules = @('SPSiteHttpStatus', 'EvtViewerStatus'); EventLog = @{ $_ = @(8313) } }
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EvtViewerStatus'
            $s.Messages[0] | Should -Match 'ExclusionRules'
            $s.Mode | Should -Be 'Listed'
        }

        It 'says nothing when nothing is listed, or when the check is not turned off (<Name>)' -ForEach @(
            @{ Name = 'only IDs to leave out'; Config = @{ ExclusionRules = @('EvtViewerStatus'); EventLog = @{ Exclude = @(1026) } } }
            @{ Name = 'no block'; Config = @{ ExclusionRules = @('EvtViewerStatus') } }
            @{ Name = 'another exclusion'; Config = @{ ExclusionRules = @('IISW3WPStatus'); EventLog = @{ Alert = @(8313) } } }
            @{ Name = 'None'; Config = @{ ExclusionRules = @('None'); EventLog = @{ Alert = @(8313) } } }
            @{ Name = 'no exclusion rules'; Config = @{ EventLog = @{ Alert = @(8313) } } }
            @{ Name = 'a null list of exclusions'; Config = @{ ExclusionRules = $null; EventLog = @{ Alert = @(8313) } } }
            @{ Name = 'another case, which the entry script does not turn off'; Config = @{ ExclusionRules = @('evtviewerstatus'); EventLog = @{ Alert = @(8313) } } }
        ) {
            @((Get-Setting -Config $Config).Messages).Count | Should -Be 0
        }

        It 'never throws on a strange ExclusionRules' -ForEach @(
            @{ Rules = 'EvtViewerStatus' }, @{ Rules = 5 }, @{ Rules = @{ a = 1 } }, @{ Rules = $true }
        ) {
            { Get-Setting -Config @{ ExclusionRules = $Rules; EventLog = @{ Alert = @(8313) } } } | Should -Not -Throw
        }
    }

    Context 'an ID in several lists' {
        It 'leaves the ID out of Alert when it is also in Exclude, and says so' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313, 6398); Exclude = @(8313) } }
            (Get-Ids -List $s.Alert) | Should -Be @(6398)
            (Get-Ids -List $s.Exclude) | Should -Be @(8313)
            @($s.Messages).Count | Should -Be 1
            $s.Messages[0] | Should -Match 'EventLog\.Alert'
            $s.Messages[0] | Should -Match '8313'
            $s.Messages[0] | Should -Match 'Exclude'
        }

        It 'leaves the ID out of Warning when it is also in Alert or in Exclude, and says so' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313); Warning = @(8313, 1000); Exclude = @(1000) } }
            @($s.Warning).Count | Should -Be 0
            (Get-Ids -List $s.Alert) | Should -Be @(8313)
            @($s.Messages).Count | Should -Be 2
        }

        It 'does not call it a duplicate when the provider differs' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(@{ Id = 1000; Provider = 'Contoso-Provider' }) } }
            @($s.Messages).Count | Should -Be 0
            (Get-Ids -List $s.Alert) | Should -Be @(1000)
            (Get-Ids -List $s.Warning) | Should -Be @(1000)
        }

        It 'stays in Listed mode when the only ID to watch is lost to Exclude' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313); Exclude = @(8313) } }
            $s.Mode | Should -Be 'Listed'
            @($s.Alert).Count | Should -Be 0
        }
    }

    Context 'the record of the run' {
        It 'records the window, the threshold and the number of IDs, with their origin' {
            $r = (Get-Setting -Config @{ EventLog = @{ LookbackHours = 48; Alert = @(4242, 4243); Exclude = @(4244) } }).Record
            $r.thresholds.'EventLog.LookbackHours'.value | Should -Be 48
            $r.thresholds.'EventLog.LookbackHours'.source | Should -Be 'config'
            $r.thresholds.'EventLog.AlertFromCount'.value | Should -Be 1
            $r.thresholds.'EventLog.AlertFromCount'.source | Should -Be 'default'
            $r.thresholds.'EventLog.AlertIds'.value | Should -Be 2
            $r.thresholds.'EventLog.AlertIds'.source | Should -Be 'config'
            $r.thresholds.'EventLog.WarningIds'.value | Should -Be 0
            $r.thresholds.'EventLog.WarningIds'.source | Should -Be 'default'
            $r.thresholds.'EventLog.ExcludedIds'.value | Should -Be 1
            $r.thresholds.'EventLog.ExcludedIds'.source | Should -Be 'config'
        }

        It 'records the defaults when there is no block' {
            $r = (Get-Setting -Config @{}).Record
            $r.thresholds.'EventLog.LookbackHours'.value | Should -Be 24
            $r.thresholds.'EventLog.AlertIds'.value | Should -Be 0
            $r.thresholds.'EventLog.AlertIds'.source | Should -Be 'default'
        }

        It 'never records an ID or the name of a provider' {
            $json = (Get-Setting -Config @{ EventLog = @{ Alert = @(4242, @{ Id = 4243; Provider = 'Contoso-Secret-Provider' }); Warning = @(4245); Exclude = @(4244) } }).Record | ConvertTo-Json -Depth 6
            $json | Should -Not -Match '424[2-5]'
            $json | Should -Not -Match 'Contoso-Secret-Provider'
        }

        It 'counts the IDs that are really watched, after an ID is lost to another list' {
            $r = (Get-Setting -Config @{ EventLog = @{ Alert = @(1, 2); Exclude = @(1) } }).Record
            $r.thresholds.'EventLog.AlertIds'.value | Should -Be 1
            $r.thresholds.'EventLog.ExcludedIds'.value | Should -Be 1
        }
    }
}
