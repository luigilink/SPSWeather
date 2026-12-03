# Tests of the configuration of the Search crawl settings check (#161): Get-SPSWeatherSearchCrawlSetting. The check is on by default; the
# SearchCrawl block turns checks off, lists exceptions by content source and sets the two thresholds. A bad value is reported in Messages
# and ignored, and never throws.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:checks = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl', 'TooManyContentSources')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherSearchCrawlSetting: the defaults' {
    It 'turns nothing off, has no exception and uses 7 days and 1 source, without the block, whatever the configuration (<Name>)' -ForEach @(
        @{ Name = 'empty'; Config = @{} }
        @{ Name = 'null'; Config = $null }
        @{ Name = 'an empty block'; Config = @{ SearchCrawl = @{} } }
        @{ Name = 'another key'; Config = @{ Limits = @{} } }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
        $setting.StaleAfterDays | Should -Be 7
        $setting.MaxContentSourcesPerType | Should -Be 1
        @($setting.Checks) | Should -Be $checks
    }

    It 'records the thresholds as default, no exception and no check that is off' {
        $record = (Get-SPSWeatherSearchCrawlSetting -Config @{}).Record
        $record.thresholds.'SearchCrawl.StaleAfterDays'.value | Should -Be 7
        $record.thresholds.'SearchCrawl.StaleAfterDays'.source | Should -Be 'default'
        $record.thresholds.'SearchCrawl.MaxContentSourcesPerType'.value | Should -Be 1
        $record.thresholds.'SearchCrawl.Exceptions'.value | Should -Be 0
        $record.thresholds.'SearchCrawl.Exceptions'.source | Should -Be 'default'
        @($record.disabled).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherSearchCrawlSetting: the thresholds' {
    It 'reads a whole number in its range, as a number or as text (<Setting> = <Raw>)' -ForEach @(
        @{ Setting = 'StaleAfterDays'; Raw = 30; Expected = 30 }
        @{ Setting = 'StaleAfterDays'; Raw = ' 14 '; Expected = 14 }
        @{ Setting = 'StaleAfterDays'; Raw = 1; Expected = 1 }
        @{ Setting = 'StaleAfterDays'; Raw = 365; Expected = 365 }
        @{ Setting = 'MaxContentSourcesPerType'; Raw = 3; Expected = 3 }
        @{ Setting = 'MaxContentSourcesPerType'; Raw = 100; Expected = 100 }
    ) {
        $resolved = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ $Setting = $Raw } }
        @($resolved.Messages).Count | Should -Be 0
        $resolved.$Setting | Should -Be $Expected
        $resolved.Record.thresholds."SearchCrawl.$Setting".source | Should -Be 'config'
        $resolved.Record.thresholds."SearchCrawl.$Setting".value | Should -Be $Expected
    }

    It 'reports a value that cannot be used and keeps the default (<Setting>: <Name>)' -ForEach @(
        @{ Setting = 'StaleAfterDays'; Name = '0'; Raw = 0; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'negative'; Raw = -3; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'above the range'; Raw = 366; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'a fraction'; Raw = 1.5; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'a boolean'; Raw = $true; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'text'; Raw = 'a week'; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'null'; Raw = $null; Default = 7 }
        @{ Setting = 'StaleAfterDays'; Name = 'a list'; Raw = @(7); Default = 7 }
        @{ Setting = 'MaxContentSourcesPerType'; Name = '0'; Raw = 0; Default = 1 }
        @{ Setting = 'MaxContentSourcesPerType'; Name = 'above the range'; Raw = 101; Default = 1 }
        @{ Setting = 'MaxContentSourcesPerType'; Name = 'a boolean'; Raw = $false; Default = 1 }
    ) {
        $resolved = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ $Setting = $Raw } }
        @($resolved.Messages).Count | Should -Be 1
        $resolved.Messages[0] | Should -Match "SearchCrawl\.$Setting must be a whole number"
        $resolved.$Setting | Should -Be $Default
        $resolved.Record.thresholds."SearchCrawl.$Setting".source | Should -Be 'default'
    }

    It 'keeps a valid threshold when the other one is bad' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ StaleAfterDays = 21; MaxContentSourcesPerType = 'many' } }
        $setting.StaleAfterDays | Should -Be 21
        $setting.MaxContentSourcesPerType | Should -Be 1
        @($setting.Messages).Count | Should -Be 1
    }
}

Describe 'Get-SPSWeatherSearchCrawlSetting: Disabled' {
    It 'turns off the checks that are listed, whatever the case, once each' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = @('StaleCrawl', 'continuouscrawloff', 'StaleCrawl') } }
        @($setting.Disabled) | Should -Be @('StaleCrawl', 'ContinuousCrawlOff')
        @($setting.Messages).Count | Should -Be 0
        @($setting.Record.disabled) | Should -Be @('SearchCrawl.StaleCrawl', 'SearchCrawl.ContinuousCrawlOff')
    }

    It 'takes a single name as a list of one' {
        @((Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = 'NoCrawlSchedule' } }).Disabled) | Should -Be @('NoCrawlSchedule')
    }

    It 'reports what is not a check, and keeps the rest (<Name>)' -ForEach @(
        @{ Name = 'an unknown name'; Raw = @('Nope', 'StaleCrawl') }
        @{ Name = 'a number'; Raw = @(5, 'StaleCrawl') }
        @{ Name = 'a boolean'; Raw = @($true, 'StaleCrawl') }
        @{ Name = 'null'; Raw = @($null, 'StaleCrawl') }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = $Raw } }
        @($setting.Disabled) | Should -Be @('StaleCrawl')
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'SearchCrawl\.Disabled holds'
    }

    It 'reports a Disabled that is not a list, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a number'; Raw = 3 }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a table'; Raw = @{ StaleCrawl = $true } }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = $Raw } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'SearchCrawl\.Disabled must be a list'
    }
}

Describe 'Get-SPSWeatherSearchCrawlSetting: Exceptions' {
    It 'keeps a valid exception with its parts and the case that was typed' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = @(@{ Check = 'stalecrawl'; Source = ' Archive '; Reason = 'crawled by hand' }) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Check | Should -Be 'StaleCrawl'
        $setting.Exceptions[0].Source | Should -Be 'Archive'
        $setting.Exceptions[0].Reason | Should -Be 'crawled by hand'
    }

    It 'takes a single table as a list of one, and records only the number of exceptions' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = @{ Check = 'NoCrawlSchedule'; Source = 'Archive'; Reason = 'secret reason' } } }
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Record.thresholds.'SearchCrawl.Exceptions'.value | Should -Be 1
        $setting.Record.thresholds.'SearchCrawl.Exceptions'.source | Should -Be 'config'
        (ConvertTo-Json -InputObject $setting.Record -Depth 6) | Should -Not -Match 'Archive|secret reason'
    }

    It 'ignores and reports an exception that cannot be used (<Name>)' -ForEach @(
        @{ Name = 'no check'; Exception = @{ Source = 'Archive' }; Message = 'no valid Check' }
        @{ Name = 'an unknown check'; Exception = @{ Check = 'Nope'; Source = 'Archive' }; Message = 'no valid Check' }
        @{ Name = 'a check that is not text'; Exception = @{ Check = 5; Source = 'Archive' }; Message = 'no valid Check' }
        @{ Name = 'no source'; Exception = @{ Check = 'StaleCrawl' }; Message = 'no Source' }
        @{ Name = 'a blank source'; Exception = @{ Check = 'StaleCrawl'; Source = '  ' }; Message = 'no Source' }
        @{ Name = 'only a reason'; Exception = @{ Check = 'StaleCrawl'; Reason = 'why' }; Message = 'no Source' }
        @{ Name = 'a source that is not text'; Exception = @{ Check = 'StaleCrawl'; Source = 5 }; Message = 'Source must be text' }
        @{ Name = 'a reason that is not text'; Exception = @{ Check = 'StaleCrawl'; Source = 'Archive'; Reason = 5 }; Message = 'Reason must be text' }
        @{ Name = 'not a table'; Exception = 'Archive'; Message = 'must be a table' }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterOrEqual 1
        ($setting.Messages -join "`n") | Should -Match $Message
    }

    It 'reports a key that is not known, in the block and in an exception, and keeps the valid exception' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Foo = 1; Exceptions = @(@{ Check = 'StaleCrawl'; Source = 'Archive'; Bar = 2 }) } }
        @($setting.Exceptions).Count | Should -Be 1
        ($setting.Messages -join "`n") | Should -Match 'SearchCrawl\.Foo is not a known setting'
        ($setting.Messages -join "`n") | Should -Match 'Exceptions\[1\]\.Bar is not a known setting'
    }

    It 'reports Exceptions that is not a list of tables, and has none (<Name>)' -ForEach @(
        @{ Name = 'text'; Raw = 'Archive' }
        @{ Name = 'a number'; Raw = 3 }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Exceptions = $Raw } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'SearchCrawl\.Exceptions must be a list of tables'
    }
}

Describe 'Get-SPSWeatherSearchCrawlSetting: the block itself' {
    It 'reports a block that is not a table and uses the defaults (<Name>)' -ForEach @(
        @{ Name = 'text'; Raw = 'yes' }
        @{ Name = 'a list'; Raw = @('StaleCrawl') }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = $Raw }
        $setting.Messages[0] | Should -Match 'SearchCrawl must be a table of settings'
        $setting.StaleAfterDays | Should -Be 7
        @($setting.Disabled).Count | Should -Be 0
    }

    It 'gives a result that converts to JSON without loss, as plain values and lists' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = @('StaleCrawl'); StaleAfterDays = 10; Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Archive' }) } }
        $back = ConvertTo-Json -InputObject $setting -Depth 6 | ConvertFrom-Json
        $back.StaleAfterDays | Should -Be 10
        @($back.Disabled) | Should -Be @('StaleCrawl')
        @($back.Exceptions)[0].Source | Should -Be 'Archive'
    }
}
