# Tests of the configuration of the Office Online Server check (#155): Get-SPSWeatherOfficeOnlineSetting. The check is on by default; the
# OfficeOnline block turns checks off, lists exceptions and can ask for the discovery to be tested from every server. A bad value is
# reported in Messages and ignored, and never throws.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:checks = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: the defaults' {
    It 'turns nothing off, has no exception and tests the expected servers only, without the block, whatever the configuration (<Name>)' -ForEach @(
        @{ Name = 'empty'; Config = @{} }
        @{ Name = 'null'; Config = $null }
        @{ Name = 'an empty block'; Config = @{ OfficeOnline = @{} } }
        @{ Name = 'another key'; Config = @{ Limits = @{} } }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
        $setting.AllServers | Should -BeFalse
        @($setting.Checks) | Should -Be $checks
    }

    It 'records no exception and no check that is off' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{}
        $setting.Record.thresholds.'OfficeOnline.Exceptions'.value | Should -Be 0
        $setting.Record.thresholds.'OfficeOnline.Exceptions'.source | Should -Be 'default'
        @($setting.Record.disabled).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: AllServers' {
    It 'is read as a boolean, or as the text true or false, whatever the case' -ForEach @(
        @{ Raw = $true; Expected = $true }
        @{ Raw = $false; Expected = $false }
        @{ Raw = 'True'; Expected = $true }
        @{ Raw = ' false '; Expected = $false }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ AllServers = $Raw } }
        $setting.AllServers | Should -Be $Expected
        @($setting.Messages).Count | Should -Be 0
    }

    It 'reports a value that is not a boolean and keeps the default (<Name>)' -ForEach @(
        @{ Name = 'a number'; Raw = 1 }
        @{ Name = 'text'; Raw = 'yes' }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a list'; Raw = @($true) }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ AllServers = $Raw } }
        $setting.AllServers | Should -BeFalse
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'OfficeOnline\.AllServers must be \$true or \$false'
    }
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: Disabled' {
    It 'turns off the checks that are listed, whatever the case, once each' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('ZoneMismatch', 'oauthoverhttp', 'ZoneMismatch') } }
        @($setting.Disabled) | Should -Be @('ZoneMismatch', 'OAuthOverHttp')
        @($setting.Messages).Count | Should -Be 0
        @($setting.Record.disabled) | Should -Be @('OfficeOnline.ZoneMismatch', 'OfficeOnline.OAuthOverHttp')
    }

    It 'takes a single name as a list of one' {
        @((Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = 'ClassicAuthentication' } }).Disabled) | Should -Be @('ClassicAuthentication')
    }

    It 'reports what is not a check, and keeps the rest (<Name>)' -ForEach @(
        @{ Name = 'an unknown name'; Raw = @('Nope', 'ZoneMismatch') }
        @{ Name = 'a number'; Raw = @(5, 'ZoneMismatch') }
        @{ Name = 'a boolean'; Raw = @($true, 'ZoneMismatch') }
        @{ Name = 'null'; Raw = @($null, 'ZoneMismatch') }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = $Raw } }
        @($setting.Disabled) | Should -Be @('ZoneMismatch')
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Disabled holds'
    }

    It 'reports a Disabled that is not a list, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a number'; Raw = 3 }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a table'; Raw = @{ ZoneMismatch = $true } }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = $Raw } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Disabled must be a list'
    }
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: Exceptions' {
    It 'keeps a valid exception with its parts, the server without its domain, and the case that was typed' {
        $config = @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'discoveryunreachable'; Server = 'SRVAPP1.contoso.com'; Target = ' Oos.Contoso.com '; Reason = 'maintenance' }) } }
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config $config
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $exception = $setting.Exceptions[0]
        $exception.Check | Should -Be 'DiscoveryUnreachable'
        $exception.Server | Should -Be 'SRVAPP1'
        $exception.Target | Should -Be 'Oos.Contoso.com'
        $exception.Reason | Should -Be 'maintenance'
    }

    It 'takes a single table as a list of one' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com' } } }
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'accepts an exception on one part only (<Part>)' -ForEach @(
        @{ Part = 'Server'; Exception = @{ Check = 'DiscoveryUnreachable'; Server = 'SRVAPP1' } }
        @{ Part = 'Target'; Exception = @{ Check = 'ClassicAuthentication'; Target = 'Legacy web application' } }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @($Exception) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'ignores and reports an exception that cannot be used (<Name>)' -ForEach @(
        @{ Name = 'no check'; Exception = @{ Target = 'oos.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'an unknown check'; Exception = @{ Check = 'Nope'; Target = 'oos.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'a check that is not text'; Exception = @{ Check = 5; Target = 'oos.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'nothing to narrow it'; Exception = @{ Check = 'ZoneMismatch' }; Message = 'no Server or Target' }
        @{ Name = 'only a reason'; Exception = @{ Check = 'ZoneMismatch'; Reason = 'why' }; Message = 'no Server or Target' }
        @{ Name = 'blank parts'; Exception = @{ Check = 'ZoneMismatch'; Target = '  '; Server = '' }; Message = 'no Server or Target' }
        @{ Name = 'a target that is not text'; Exception = @{ Check = 'ZoneMismatch'; Target = 5 }; Message = 'Target must be text' }
        @{ Name = 'a server that is not text'; Exception = @{ Check = 'ZoneMismatch'; Server = @('a') }; Message = 'Server must be text' }
        @{ Name = 'a server that is only a domain'; Exception = @{ Check = 'ZoneMismatch'; Server = '.contoso.com' }; Message = 'Server must be a server name' }
        @{ Name = 'a server that is only a dot'; Exception = @{ Check = 'ZoneMismatch'; Server = '.' }; Message = 'Server must be a server name' }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterOrEqual 1
        ($setting.Messages -join ' ') | Should -Match $Message
    }

    It 'reports an exception that is not a table, and keeps the valid ones' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @('oos', @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com' }, 7) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 2
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Exceptions\[1\]'
        $setting.Messages[1] | Should -Match 'OfficeOnline\.Exceptions\[3\]'
    }

    It 'reports an Exceptions that is not a list of tables (<Name>)' -ForEach @(
        @{ Name = 'text'; Raw = 'oos' }
        @{ Name = 'a number'; Raw = 4 }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = $Raw } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Exceptions must be a list of tables'
    }

    It 'ignores an exception as a whole when it holds a key that is not known, and says so (<Name>)' -ForEach @(
        @{ Name = 'a key that is no setting'; Exception = @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com'; Why = 'x' }; Key = 'Why' }
        @{ Name = 'a Server written Sevrer'; Exception = @{ Check = 'ZoneMismatch'; Target = 'wac.contoso.com'; Sevrer = 'WFE1' }; Key = 'Sevrer' }
        @{ Name = 'a Target written Targt'; Exception = @{ Check = 'ZoneMismatch'; Targt = 'wac.contoso.com' }; Key = 'Targt' }
        @{ Name = 'a Reason written Raison'; Exception = @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com'; Raison = 'x' }; Key = 'Raison' }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterThan 0
        $setting.Messages[0] | Should -Match ([regex]::Escape("OfficeOnline.Exceptions[1].$Key is not a known setting"))
        $setting.Messages[0] | Should -Match 'the exception is ignored'
        $setting.Record.thresholds.'OfficeOnline.Exceptions'.value | Should -Be 0
    }

    It 'does not widen an exception whose narrowing key is misspelled: the exception is gone, it is not applied to every server' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ZoneMismatch'; Target = 'wac.contoso.com'; Sevrer = 'WFE1' }) } }
        @($setting.Exceptions | Where-Object -FilterScript { $_.Check -eq 'ZoneMismatch' }).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Exceptions\[1\]\.Sevrer is not a known setting'
    }

    It 'keeps the exceptions of the list that are valid, in their order, around one that holds a key that is not known' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com' }, @{ Check = 'ZoneMismatch'; Target = 'wac.contoso.com'; Sevrer = 'WFE1' }, @{ Check = 'ProofKeyMismatch'; Server = 'OOS2' }) } }
        @($setting.Exceptions).Count | Should -Be 2
        $setting.Exceptions[0].Check | Should -Be 'ZoneMismatch'
        $setting.Exceptions[1].Check | Should -Be 'ProofKeyMismatch'
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Exceptions\[2\]\.Sevrer is not a known setting'
    }

    It 'gives one message for each key that is not known, and ignores the exception once' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com'; Nope = 1; Neither = 2 }) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'is not a known setting' }).Count | Should -Be 2
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Nope' }).Count | Should -Be 1
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Neither' }).Count | Should -Be 1
    }

    It 'still uses an exception that holds the Reason key, which is known, without a message' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com'; Reason = 'monitoring' }) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: the block itself' {
    It 'reports an OfficeOnline that is not a table, and uses the defaults (<Name>)' -ForEach @(
        @{ Name = 'a list'; Raw = @('ZoneMismatch') }
        @{ Name = 'text'; Raw = 'off' }
        @{ Name = 'a boolean'; Raw = $false }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = $Raw }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        $setting.AllServers | Should -BeFalse
        $setting.Messages[0] | Should -Match 'OfficeOnline must be a table'
    }

    It 'reports a setting that is not known and ignores it' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disable = @('ZoneMismatch') } }
        @($setting.Disabled).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'OfficeOnline\.Disable is not a known setting'
    }

    It 'never throws, whatever the configuration' {
        foreach ($config in @(
                @{ OfficeOnline = @{ Disabled = @(@{ a = 1 }); Exceptions = @(@(1, 2), @{ Check = @('x') }); AllServers = @(1) } }
                @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ZoneMismatch'; Target = $null }) } }
                @{ OfficeOnline = @{ Exceptions = @($null) } }
                'text'
                42
            )) {
            { Get-SPSWeatherOfficeOnlineSetting -Config $config } | Should -Not -Throw
        }
    }
}

Describe 'Get-SPSWeatherOfficeOnlineSetting: the record of the run journal' {
    It 'counts the exceptions and names the checks that are off, and holds no server, target or reason' {
        $config = @{ OfficeOnline = @{ Disabled = @('ZoneMismatch'); Exceptions = @(@{ Check = 'DiscoveryUnreachable'; Server = 'SECRETSRV'; Target = 'secret.contoso.com'; Reason = 'secret reason' }, @{ Check = 'ClassicAuthentication'; Target = 'Secret web application' }) } }
        $record = (Get-SPSWeatherOfficeOnlineSetting -Config $config).Record
        $record.thresholds.'OfficeOnline.Exceptions'.value | Should -Be 2
        $record.thresholds.'OfficeOnline.Exceptions'.source | Should -Be 'config'
        @($record.disabled) | Should -Be @('OfficeOnline.ZoneMismatch')
        ($record | ConvertTo-Json -Depth 6) | Should -Not -Match 'secret|SECRETSRV'
    }
}
