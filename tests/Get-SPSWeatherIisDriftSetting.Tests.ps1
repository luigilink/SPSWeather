# Tests of the configuration of the IIS drift check (#138): Get-SPSWeatherIisDriftSetting. The check is on by default; the IisDrift block
# turns checks off and lists exceptions. A bad value is reported in Messages and ignored, and never throws.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:checks = @('MissingSite', 'MissingBinding', 'UnknownBinding', 'PoolMismatch', 'UnexpectedSite', 'AmbiguousBinding', 'ServerDifference', 'PoolIdentity', 'AuthenticationMismatch', 'CertificateCoverage', 'UrlNotBound', 'LoopbackCheck', 'ConfigurationHistory')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherIisDriftSetting: the defaults' {
    It 'turns nothing off and has no exception without the block, whatever the configuration (<Name>)' -ForEach @(
        @{ Name = 'empty'; Config = @{} }
        @{ Name = 'null'; Config = $null }
        @{ Name = 'an empty block'; Config = @{ IisDrift = @{} } }
        @{ Name = 'another key'; Config = @{ Limits = @{} } }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
        @($setting.Checks) | Should -Be $checks
    }

    It 'records no exception and no check that is off' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{}
        $setting.Record.thresholds.'IisDrift.Exceptions'.value | Should -Be 0
        $setting.Record.thresholds.'IisDrift.Exceptions'.source | Should -Be 'default'
        @($setting.Record.disabled).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherIisDriftSetting: Disabled' {
    It 'turns off the checks that are listed, whatever the case, once each' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @('PoolMismatch', 'servERdifference', 'PoolMismatch') } }
        @($setting.Disabled) | Should -Be @('PoolMismatch', 'ServerDifference')
        @($setting.Messages).Count | Should -Be 0
        @($setting.Record.disabled) | Should -Be @('IisDrift.PoolMismatch', 'IisDrift.ServerDifference')
    }

    It 'turns off each of the checks of the second batch, whatever the case (<Name>)' -ForEach @(
        @{ Name = 'PoolIdentity' }
        @{ Name = 'AuthenticationMismatch' }
        @{ Name = 'CertificateCoverage' }
        @{ Name = 'UrlNotBound' }
        @{ Name = 'LoopbackCheck' }
        @{ Name = 'ConfigurationHistory' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @($Name.ToLowerInvariant()) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @($Name)
        @($setting.Record.disabled) | Should -Be @("IisDrift.$Name")
        @($setting.Checks) | Should -Contain $Name
    }

    It 'lists the checks of the second batch in the message about a name that is not a check' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @('Nope') } }
        $setting.Messages[0] | Should -Match 'PoolIdentity, AuthenticationMismatch, CertificateCoverage, UrlNotBound, LoopbackCheck, ConfigurationHistory\)'
    }

    It 'takes a single name as a list of one' {
        @((Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = 'MissingSite' } }).Disabled) | Should -Be @('MissingSite')
    }

    It 'reports what is not a check, and keeps the rest (<Name>)' -ForEach @(
        @{ Name = 'an unknown name'; Raw = @('Nope', 'MissingSite') }
        @{ Name = 'a number'; Raw = @(5, 'MissingSite') }
        @{ Name = 'a boolean'; Raw = @($true, 'MissingSite') }
        @{ Name = 'null'; Raw = @($null, 'MissingSite') }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = $Raw } }
        @($setting.Disabled) | Should -Be @('MissingSite')
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'IisDrift\.Disabled holds'
    }

    It 'reports a Disabled that is not a list, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a number'; Raw = 3 }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a table'; Raw = @{ MissingSite = $true } }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = $Raw } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'IisDrift\.Disabled must be a list'
    }
}

Describe 'Get-SPSWeatherIisDriftSetting: Exceptions' {
    It 'keeps a valid exception with its parts, the server without its domain and the binding in its normal form' {
        $config = @{ IisDrift = @{ Exceptions = @(@{ Check = 'unknownbinding'; Site = ' SharePoint '; Server = 'SRVWFE1.contoso.com'; Binding = ':8081:Probe.Contoso.com'; Reason = 'monitoring' }) } }
        $setting = Get-SPSWeatherIisDriftSetting -Config $config
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $exception = $setting.Exceptions[0]
        $exception.Check | Should -Be 'UnknownBinding'
        $exception.Site | Should -Be 'SharePoint'
        $exception.Server | Should -Be 'SRVWFE1'
        $exception.Binding | Should -Be '*:8081:probe.contoso.com'
        $exception.Reason | Should -Be 'monitoring'
    }

    It 'takes a single table as a list of one' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @{ Check = 'MissingSite'; Server = 'SRVAPP1' } } }
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'accepts an exception on one part only (<Part>)' -ForEach @(
        @{ Part = 'Site'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint' } }
        @{ Part = 'Server'; Exception = @{ Check = 'MissingSite'; Server = 'SRVAPP1' } }
        @{ Part = 'Binding'; Exception = @{ Check = 'UnknownBinding'; Binding = '*:8081:' } }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @($Exception) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'ignores and reports an exception that cannot be used (<Name>)' -ForEach @(
        @{ Name = 'no check'; Exception = @{ Site = 'SharePoint' }; Message = 'no valid Check' }
        @{ Name = 'an unknown check'; Exception = @{ Check = 'Nope'; Site = 'SharePoint' }; Message = 'no valid Check' }
        @{ Name = 'a check that is not text'; Exception = @{ Check = 5; Site = 'SharePoint' }; Message = 'no valid Check' }
        @{ Name = 'nothing to narrow it'; Exception = @{ Check = 'MissingSite' }; Message = 'no Site, Server or Binding' }
        @{ Name = 'only a reason'; Exception = @{ Check = 'MissingSite'; Reason = 'why' }; Message = 'no Site, Server or Binding' }
        @{ Name = 'blank parts'; Exception = @{ Check = 'MissingSite'; Site = '  '; Server = '' }; Message = 'no Site, Server or Binding' }
        @{ Name = 'a site that is not text'; Exception = @{ Check = 'MissingSite'; Site = 5 }; Message = 'Site must be text' }
        @{ Name = 'a server that is not text'; Exception = @{ Check = 'MissingSite'; Server = @('a') }; Message = 'Server must be text' }
        @{ Name = 'a server that is only a domain'; Exception = @{ Check = 'MissingSite'; Server = '.contoso.com' }; Message = 'Server must be a server name' }
        @{ Name = 'a server that is only a dot'; Exception = @{ Check = 'MissingSite'; Server = '.' }; Message = 'Server must be a server name' }
        @{ Name = 'a binding that is not an IIS binding'; Exception = @{ Check = 'UnknownBinding'; Binding = '8081' }; Message = 'address:port:host' }
        @{ Name = 'a port out of range'; Exception = @{ Check = 'UnknownBinding'; Binding = '*:70000:' }; Message = 'port from 1 to 65535' }
        @{ Name = 'a port of 0'; Exception = @{ Check = 'UnknownBinding'; Binding = '*:0:' }; Message = 'port from 1 to 65535' }
        @{ Name = 'a binding on a check that lists none'; Exception = @{ Check = 'MissingSite'; Binding = '*:80:' }; Message = 'not used by the check MissingSite' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterOrEqual 1
        ($setting.Messages -join ' ') | Should -Match $Message
    }

    It 'accepts a Binding for the checks of the second batch that list bindings (<Check>)' -ForEach @(
        @{ Check = 'CertificateCoverage' }
        @{ Check = 'UrlNotBound' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = $Check; Binding = ':443:Portal.Contoso.com' }) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Check | Should -Be $Check
        $setting.Exceptions[0].Binding | Should -Be '*:443:portal.contoso.com'
    }

    It 'does not use a Binding for the checks of the second batch that list none (<Check>)' -ForEach @(
        @{ Check = 'PoolIdentity' }
        @{ Check = 'AuthenticationMismatch' }
        @{ Check = 'LoopbackCheck' }
        @{ Check = 'ConfigurationHistory' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = $Check; Binding = '*:443:' }) } }
        @($setting.Exceptions).Count | Should -Be 0
        ($setting.Messages -join ' ') | Should -Match "not used by the check $Check"
    }

    It 'accepts an exception by Site or by Server for the checks of the second batch (<Check>, <Part>)' -ForEach @(
        @{ Check = 'PoolIdentity'; Part = 'Site' }
        @{ Check = 'AuthenticationMismatch'; Part = 'Site' }
        @{ Check = 'CertificateCoverage'; Part = 'Server' }
        @{ Check = 'UrlNotBound'; Part = 'Site' }
        @{ Check = 'LoopbackCheck'; Part = 'Server' }
        @{ Check = 'ConfigurationHistory'; Part = 'Site' }
        @{ Check = 'ConfigurationHistory'; Part = 'Server' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = $Check; $Part = 'Value' }) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Check | Should -Be $Check
    }

    It 'reports an exception that is not a table, and keeps the valid ones' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @('SharePoint', @{ Check = 'MissingSite'; Site = 'SharePoint' }, 7) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 2
        $setting.Messages[0] | Should -Match 'IisDrift\.Exceptions\[1\]'
        $setting.Messages[1] | Should -Match 'IisDrift\.Exceptions\[3\]'
    }

    It 'reports an Exceptions that is not a list of tables (<Name>)' -ForEach @(
        @{ Name = 'text'; Raw = 'SharePoint' }
        @{ Name = 'a number'; Raw = 4 }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = $Raw } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'IisDrift\.Exceptions must be a list of tables'
    }

    It 'ignores an exception as a whole when it holds a key that is not known, and says so (<Name>)' -ForEach @(
        @{ Name = 'a key that is no setting'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint'; Why = 'x' }; Key = 'Why' }
        @{ Name = 'a Server written Sevrer'; Exception = @{ Check = 'UnexpectedSite'; Site = 'Intranet'; Sevrer = 'WFE1' }; Key = 'Sevrer' }
        @{ Name = 'a Site written Sitee'; Exception = @{ Check = 'MissingSite'; Sitee = 'SharePoint' }; Key = 'Sitee' }
        @{ Name = 'a Binding written Bidning'; Exception = @{ Check = 'UnknownBinding'; Bidning = '*:8081:probe.contoso.com' }; Key = 'Bidning' }
        @{ Name = 'a Reason written Raison'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint'; Raison = 'x' }; Key = 'Raison' }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterThan 0
        $setting.Messages[0] | Should -Match ([regex]::Escape("IisDrift.Exceptions[1].$Key is not a known setting"))
        $setting.Messages[0] | Should -Match 'the exception is ignored'
        $setting.Record.thresholds.'IisDrift.Exceptions'.value | Should -Be 0
    }

    It 'does not widen an exception whose narrowing key is misspelled: the exception is gone, it is not applied to every server' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'UnexpectedSite'; Site = 'Intranet'; Sevrer = 'WFE1' }) } }
        @($setting.Exceptions | Where-Object -FilterScript { $_.Check -eq 'UnexpectedSite' }).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'IisDrift\.Exceptions\[1\]\.Sevrer is not a known setting'
    }

    It 'keeps the exceptions of the list that are valid, in their order, around one that holds a key that is not known' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Site = 'SharePoint' }, @{ Check = 'UnexpectedSite'; Site = 'Intranet'; Sevrer = 'WFE1' }, @{ Check = 'PoolMismatch'; Site = 'Intranet' }) } }
        @($setting.Exceptions).Count | Should -Be 2
        $setting.Exceptions[0].Check | Should -Be 'MissingSite'
        $setting.Exceptions[1].Check | Should -Be 'PoolMismatch'
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'IisDrift\.Exceptions\[2\]\.Sevrer is not a known setting'
    }

    It 'gives one message for each key that is not known, and ignores the exception once' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Site = 'SharePoint'; Nope = 1; Neither = 2 }) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'is not a known setting' }).Count | Should -Be 2
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Nope' }).Count | Should -Be 1
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Neither' }).Count | Should -Be 1
    }

    It 'still uses an exception that holds the Reason key, which is known, without a message' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Site = 'SharePoint'; Reason = 'monitoring' }) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 0
    }

    It 'accepts an IPv6 address and a host in any case in a binding' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'AmbiguousBinding'; Binding = '[::1]:443:Intranet.Contoso.com' }) } }
        @($setting.Messages).Count | Should -Be 0
        $setting.Exceptions[0].Binding | Should -Be '[::1]:443:intranet.contoso.com'
    }
}

Describe 'Get-SPSWeatherIisDriftSetting: the block itself' {
    It 'reports an IisDrift that is not a table, and uses the defaults (<Name>)' -ForEach @(
        @{ Name = 'a list'; Raw = @('MissingSite') }
        @{ Name = 'text'; Raw = 'off' }
        @{ Name = 'a boolean'; Raw = $false }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = $Raw }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'IisDrift must be a table'
    }

    It 'reports a setting that is not known and ignores it' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disable = @('MissingSite') } }
        @($setting.Disabled).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'IisDrift\.Disable is not a known setting'
    }

    It 'never throws, whatever the configuration' {
        foreach ($config in @(
                @{ IisDrift = @{ Disabled = @(@{ a = 1 }); Exceptions = @(@(1, 2), @{ Check = @('x') }) } }
                @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Site = $null }) } }
                @{ IisDrift = @{ Exceptions = @($null) } }
                'text'
                42
            )) {
            { Get-SPSWeatherIisDriftSetting -Config $config } | Should -Not -Throw
        }
    }
}

Describe 'Get-SPSWeatherIisDriftSetting: the record of the run journal' {
    It 'counts the exceptions and names the checks that are off, and holds no site, server or binding' {
        $config = @{ IisDrift = @{ Disabled = @('PoolMismatch'); Exceptions = @(@{ Check = 'UnknownBinding'; Site = 'SecretSite'; Server = 'SECRETSRV'; Binding = '*:8081:secret.contoso.com'; Reason = 'secret reason' }, @{ Check = 'MissingSite'; Server = 'SRVAPP1' }) } }
        $record = (Get-SPSWeatherIisDriftSetting -Config $config).Record
        $record.thresholds.'IisDrift.Exceptions'.value | Should -Be 2
        $record.thresholds.'IisDrift.Exceptions'.source | Should -Be 'config'
        @($record.disabled) | Should -Be @('IisDrift.PoolMismatch')
        ($record | ConvertTo-Json -Depth 6) | Should -Not -Match 'secret|SRVAPP1'
    }
}
