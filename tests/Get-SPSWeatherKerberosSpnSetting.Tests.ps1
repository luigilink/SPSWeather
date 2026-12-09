# Tests of the configuration of the Kerberos SPN check (#156): Get-SPSWeatherKerberosSpnSetting. The check is on by default; the KerberosSpn
# block turns checks off, lists exceptions and sets the number of directory queries. A bad value is reported in Messages and ignored, and
# never throws.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:checks = @('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate', 'SpnDuplicateUnused')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherKerberosSpnSetting: the defaults' {
    It 'turns nothing off, has no exception and allows 200 queries, without the block, whatever the configuration (<Name>)' -ForEach @(
        @{ Name = 'empty'; Config = @{} }
        @{ Name = 'null'; Config = $null }
        @{ Name = 'an empty block'; Config = @{ KerberosSpn = @{} } }
        @{ Name = 'another key'; Config = @{ Limits = @{} } }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
        $setting.MaxQueries | Should -Be 200
        @($setting.Checks) | Should -Be $checks
    }

    It 'records no exception, no check that is off, and the default number of queries' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{}
        $setting.Record.thresholds.'KerberosSpn.Exceptions'.value | Should -Be 0
        $setting.Record.thresholds.'KerberosSpn.Exceptions'.source | Should -Be 'default'
        $setting.Record.thresholds.'KerberosSpn.MaxQueries'.value | Should -Be 200
        $setting.Record.thresholds.'KerberosSpn.MaxQueries'.source | Should -Be 'default'
        @($setting.Record.disabled).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherKerberosSpnSetting: MaxQueries' {
    It 'takes a whole number from 10 to 1000, as a number or as text (<Raw>)' -ForEach @(
        @{ Raw = 10; Expected = 10 }
        @{ Raw = 1000; Expected = 1000 }
        @{ Raw = 50; Expected = 50 }
        @{ Raw = ' 75 '; Expected = 75 }
        @{ Raw = [long]300; Expected = 300 }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ MaxQueries = $Raw } }
        $setting.MaxQueries | Should -Be $Expected
        @($setting.Messages).Count | Should -Be 0
        $setting.Record.thresholds.'KerberosSpn.MaxQueries'.value | Should -Be $Expected
        $setting.Record.thresholds.'KerberosSpn.MaxQueries'.source | Should -Be 'config'
    }

    It 'reports a value that cannot be used and keeps 200 (<Name>)' -ForEach @(
        @{ Name = 'too small'; Raw = 9 }
        @{ Name = 'too big'; Raw = 1001 }
        @{ Name = 'zero'; Raw = 0 }
        @{ Name = 'negative'; Raw = -5 }
        @{ Name = 'a fraction'; Raw = 20.5 }
        @{ Name = 'a huge number'; Raw = 1e100 }
        @{ Name = 'a huge negative number'; Raw = -1e100 }
        @{ Name = 'infinity'; Raw = [double]::PositiveInfinity }
        @{ Name = 'a huge decimal'; Raw = [decimal]::MaxValue }
        @{ Name = 'a number beyond a long, as text'; Raw = '99999999999999999999' }
        @{ Name = 'text'; Raw = 'many' }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a boolean'; Raw = $true }
        @{ Name = 'a list'; Raw = @(50) }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ MaxQueries = $Raw } }
        $setting.MaxQueries | Should -Be 200
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'KerberosSpn\.MaxQueries must be a whole number from 10 to 1000'
        $setting.Record.thresholds.'KerberosSpn.MaxQueries'.source | Should -Be 'default'
    }
}

Describe 'Get-SPSWeatherKerberosSpnSetting: Disabled' {
    It 'turns off the checks that are listed, whatever the case, once each' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = @('SpnMissing', 'spnduplicateunused', 'SpnMissing') } }
        @($setting.Disabled) | Should -Be @('SpnMissing', 'SpnDuplicateUnused')
        @($setting.Messages).Count | Should -Be 0
        @($setting.Record.disabled) | Should -Be @('KerberosSpn.SpnMissing', 'KerberosSpn.SpnDuplicateUnused')
    }

    It 'takes a single name as a list of one' {
        @((Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = 'SpnDuplicate' } }).Disabled) | Should -Be @('SpnDuplicate')
    }

    It 'reports what is not a check, and keeps the rest (<Name>)' -ForEach @(
        @{ Name = 'an unknown name'; Raw = @('Nope', 'SpnMissing') }
        @{ Name = 'NotChecked, which cannot be turned off'; Raw = @('NotChecked', 'SpnMissing') }
        @{ Name = 'a number'; Raw = @(5, 'SpnMissing') }
        @{ Name = 'a boolean'; Raw = @($true, 'SpnMissing') }
        @{ Name = 'null'; Raw = @($null, 'SpnMissing') }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = $Raw } }
        @($setting.Disabled) | Should -Be @('SpnMissing')
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Disabled holds'
    }

    It 'reports a Disabled that is not a list, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a number'; Raw = 3 }
        @{ Name = 'null'; Raw = $null }
        @{ Name = 'a table'; Raw = @{ SpnMissing = $true } }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disabled = $Raw } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Disabled must be a list'
    }
}

Describe 'Get-SPSWeatherKerberosSpnSetting: Exceptions' {
    It 'keeps a valid exception with its parts and the case that was typed' {
        $config = @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'spnmissing'; Spn = ' HTTP/Portal.Contoso.com '; WebApplication = ' Intranet '; Reason = 'planned' }) } }
        $setting = Get-SPSWeatherKerberosSpnSetting -Config $config
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $exception = $setting.Exceptions[0]
        $exception.Check | Should -Be 'SpnMissing'
        $exception.Spn | Should -Be 'HTTP/Portal.Contoso.com'
        $exception.WebApplication | Should -Be 'Intranet'
        $exception.Reason | Should -Be 'planned'
    }

    It 'adds HTTP/ to an SPN that is given as a host name only' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = 'portal.contoso.com' }) } }
        $setting.Exceptions[0].Spn | Should -Be 'HTTP/portal.contoso.com'
    }

    It 'keeps another service class as it is' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnDuplicateUnused'; Spn = 'MSSQLSvc/sql1.contoso.com:1433' }) } }
        $setting.Exceptions[0].Spn | Should -Be 'MSSQLSvc/sql1.contoso.com:1433'
    }

    It 'takes a single table as a list of one' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @{ Check = 'SpnMissing'; WebApplication = 'Intranet' } } }
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'accepts an exception on one part only (<Part>)' -ForEach @(
        @{ Part = 'Spn'; Exception = @{ Check = 'SpnDuplicate'; Spn = 'HTTP/portal.contoso.com' } }
        @{ Part = 'WebApplication'; Exception = @{ Check = 'SpnMissing'; WebApplication = 'Legacy web application' } }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @($Exception) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'ignores and reports an exception that cannot be used (<Name>)' -ForEach @(
        @{ Name = 'no check'; Exception = @{ Spn = 'HTTP/portal.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'an unknown check'; Exception = @{ Check = 'Nope'; Spn = 'HTTP/portal.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'NotChecked'; Exception = @{ Check = 'NotChecked'; Spn = 'HTTP/portal.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'a check that is not text'; Exception = @{ Check = 5; Spn = 'HTTP/portal.contoso.com' }; Message = 'no valid Check' }
        @{ Name = 'nothing to narrow it'; Exception = @{ Check = 'SpnMissing' }; Message = 'no Spn or WebApplication' }
        @{ Name = 'only a reason'; Exception = @{ Check = 'SpnMissing'; Reason = 'why' }; Message = 'no Spn or WebApplication' }
        @{ Name = 'blank parts'; Exception = @{ Check = 'SpnMissing'; Spn = '  '; WebApplication = '' }; Message = 'no Spn or WebApplication' }
        @{ Name = 'an SPN that is only a class'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/' }; Message = 'Spn must be' }
        @{ Name = 'an SPN with no class'; Exception = @{ Check = 'SpnMissing'; Spn = '/portal' }; Message = 'Spn must be' }
        @{ Name = 'an SPN that is not text'; Exception = @{ Check = 'SpnMissing'; Spn = 5 }; Message = 'Spn must be text' }
        @{ Name = 'a web application that is not text'; Exception = @{ Check = 'SpnMissing'; WebApplication = @('a') }; Message = 'WebApplication must be text' }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterOrEqual 1
        ($setting.Messages -join ' ') | Should -Match $Message
    }

    It 'reports an exception that is not a table, and keeps the valid ones' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @('portal', @{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com' }, 7) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 2
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Exceptions\[1\]'
        $setting.Messages[1] | Should -Match 'KerberosSpn\.Exceptions\[3\]'
    }

    It 'reports an Exceptions that is not a list of tables (<Name>)' -ForEach @(
        @{ Name = 'text'; Raw = 'portal' }
        @{ Name = 'a number'; Raw = 4 }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = $Raw } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Exceptions must be a list of tables'
    }

    It 'ignores an exception as a whole when it holds a key that is not known, and says so (<Name>)' -ForEach @(
        @{ Name = 'a key that is no setting'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; Why = 'x' }; Key = 'Why' }
        @{ Name = 'a WebApplication written WebApplicaton'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; WebApplicaton = 'https://portal.contoso.com' }; Key = 'WebApplicaton' }
        @{ Name = 'an Spn written Spnn'; Exception = @{ Check = 'SpnMissing'; Spnn = 'HTTP/portal.contoso.com' }; Key = 'Spnn' }
        @{ Name = 'a Reason written Raison'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; Raison = 'x' }; Key = 'Raison' }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @($Exception) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -BeGreaterThan 0
        $setting.Messages[0] | Should -Match ([regex]::Escape("KerberosSpn.Exceptions[1].$Key is not a known setting"))
        $setting.Messages[0] | Should -Match 'the exception is ignored'
        $setting.Record.thresholds.'KerberosSpn.Exceptions'.value | Should -Be 0
    }

    It 'does not widen an exception whose narrowing key is misspelled: the exception is gone, it is not applied to every server' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; WebApplicaton = 'https://portal.contoso.com' }) } }
        @($setting.Exceptions | Where-Object -FilterScript { $_.Check -eq 'SpnMissing' }).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Exceptions\[1\]\.WebApplicaton is not a known setting'
    }

    It 'keeps the exceptions of the list that are valid, in their order, around one that holds a key that is not known' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com' }, @{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; WebApplicaton = 'https://portal.contoso.com' }, @{ Check = 'SpnMissing'; WebApplication = 'https://portal.contoso.com' }) } }
        @($setting.Exceptions).Count | Should -Be 2
        $setting.Exceptions[0].Check | Should -Be 'SpnMissing'
        $setting.Exceptions[1].Check | Should -Be 'SpnMissing'
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Exceptions\[2\]\.WebApplicaton is not a known setting'
    }

    It 'gives one message for each key that is not known, and ignores the exception once' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; Nope = 1; Neither = 2 }) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'is not a known setting' }).Count | Should -Be 2
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Nope' }).Count | Should -Be 1
        @($setting.Messages | Where-Object -FilterScript { $_ -match 'Neither' }).Count | Should -Be 1
    }

    It 'still uses an exception that holds the Reason key, which is known, without a message' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = 'HTTP/portal.contoso.com'; Reason = 'monitoring' }) } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherKerberosSpnSetting: the block itself' {
    It 'reports a KerberosSpn that is not a table, and uses the defaults (<Name>)' -ForEach @(
        @{ Name = 'a list'; Raw = @('SpnMissing') }
        @{ Name = 'text'; Raw = 'off' }
        @{ Name = 'a boolean'; Raw = $false }
        @{ Name = 'null'; Raw = $null }
    ) {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = $Raw }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        $setting.MaxQueries | Should -Be 200
        $setting.Messages[0] | Should -Match 'KerberosSpn must be a table'
    }

    It 'reports a setting that is not known and ignores it' {
        $setting = Get-SPSWeatherKerberosSpnSetting -Config @{ KerberosSpn = @{ Disable = @('SpnMissing') } }
        @($setting.Disabled).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'KerberosSpn\.Disable is not a known setting'
    }

    It 'never throws, whatever the configuration' {
        foreach ($config in @(
                @{ KerberosSpn = @{ Disabled = @(@{ a = 1 }); Exceptions = @(@(1, 2), @{ Check = @('x') }); MaxQueries = @(1) } }
                @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; Spn = $null }) } }
                @{ KerberosSpn = @{ Exceptions = @($null) } }
                @{ KerberosSpn = @{ MaxQueries = [double]::NaN } }
                @{ KerberosSpn = @{ MaxQueries = 1e100 } }
                @{ KerberosSpn = @{ MaxQueries = [double]::NegativeInfinity } }
                @{ KerberosSpn = @{ MaxQueries = [decimal]::MinValue } }
                'text'
                42
            )) {
            { Get-SPSWeatherKerberosSpnSetting -Config $config } | Should -Not -Throw
        }
    }
}

Describe 'Get-SPSWeatherKerberosSpnSetting: the record of the run journal' {
    It 'counts the exceptions and names the checks that are off, and holds no SPN, web application or reason' {
        $config = @{ KerberosSpn = @{ Disabled = @('SpnMissing'); Exceptions = @(@{ Check = 'SpnDuplicate'; Spn = 'HTTP/secret.contoso.com'; WebApplication = 'Secret web application'; Reason = 'secret reason' }, @{ Check = 'SpnMissing'; WebApplication = 'Secret again' }) } }
        $record = (Get-SPSWeatherKerberosSpnSetting -Config $config).Record
        $record.thresholds.'KerberosSpn.Exceptions'.value | Should -Be 2
        $record.thresholds.'KerberosSpn.Exceptions'.source | Should -Be 'config'
        @($record.disabled) | Should -Be @('KerberosSpn.SpnMissing')
        ($record | ConvertTo-Json -Depth 6) | Should -Not -Match 'secret|Secret'
    }
}
