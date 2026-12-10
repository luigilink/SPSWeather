# Tests of the configuration of the version baseline check (#172): Get-SPSWeatherVersionBaselineSetting. The check is on by default; the
# VersionBaseline block turns checks off, lists exceptions, sets the two delays and the lowest severity of a CVE. A bad value is reported in
# Messages and ignored, and never throws.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:checks = @('LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding', 'BelowMinimum', 'NotInBaseline', 'BaselineStale')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherVersionBaselineSetting: the defaults' {
    It 'turns nothing off, has no exception, warns 90 days before an end of support, calls the file old after 60 days and judges the Critical CVE, without the block, whatever the configuration (<Name>)' -ForEach @(
        @{ Name = 'empty'; Config = @{} }
        @{ Name = 'null'; Config = $null }
        @{ Name = 'an empty block'; Config = @{ VersionBaseline = @{} } }
        @{ Name = 'another key'; Config = @{ KerberosSpn = @{} } }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
        $setting.WarnBeforeEndDays | Should -Be 90
        $setting.StaleAfterDays | Should -Be 60
        $setting.MinSeverity | Should -Be 'Critical'
        @($setting.Checks) | Should -Be $checks
    }

    It 'records no exception, the two default delays and no check that is off' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{}
        $setting.Record.thresholds.'VersionBaseline.Exceptions'.value | Should -Be 0
        $setting.Record.thresholds.'VersionBaseline.Exceptions'.source | Should -Be 'default'
        $setting.Record.thresholds.'VersionBaseline.WarnBeforeEndDays'.value | Should -Be 90
        $setting.Record.thresholds.'VersionBaseline.WarnBeforeEndDays'.source | Should -Be 'default'
        $setting.Record.thresholds.'VersionBaseline.StaleAfterDays'.value | Should -Be 60
        $setting.Record.thresholds.'VersionBaseline.StaleAfterDays'.source | Should -Be 'default'
        @($setting.Record.disabled).Count | Should -Be 0
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: the delays' {
    It 'takes WarnBeforeEndDays <Name>' -ForEach @(
        @{ Name = 'as a number'; Value = 30; Expected = 30 }
        @{ Name = 'as a text'; Value = ' 45 '; Expected = 45 }
        @{ Name = 'as zero, which warns only when the end has passed'; Value = 0; Expected = 0 }
        @{ Name = 'as 3650'; Value = 3650; Expected = 3650 }
        @{ Name = 'as a whole double'; Value = 120.0; Expected = 120 }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ WarnBeforeEndDays = $Value } }
        @($setting.Messages).Count | Should -Be 0
        $setting.WarnBeforeEndDays | Should -Be $Expected
        $setting.Record.thresholds.'VersionBaseline.WarnBeforeEndDays'.source | Should -Be 'config'
    }

    It 'takes StaleAfterDays <Name>' -ForEach @(
        @{ Name = 'as a number'; Value = 30; Expected = 30 }
        @{ Name = 'as a text'; Value = '14'; Expected = 14 }
        @{ Name = 'as 1'; Value = 1; Expected = 1 }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ StaleAfterDays = $Value } }
        @($setting.Messages).Count | Should -Be 0
        $setting.StaleAfterDays | Should -Be $Expected
        $setting.Record.thresholds.'VersionBaseline.StaleAfterDays'.source | Should -Be 'config'
    }

    It 'shows the number that it refuses, not its type' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ WarnBeforeEndDays = -5 } }
        $setting.Messages[0] | Should -Match 'got -5\)'
        $setting.Messages[0] | Should -Not -Match 'Int32'
    }

    It 'reports a delay that is not usable and keeps the default (<Key> = <Name>)' -ForEach @(
        @{ Key = 'WarnBeforeEndDays'; Name = 'negative'; Value = -1; Default = 90 }
        @{ Key = 'WarnBeforeEndDays'; Name = 'too big'; Value = 3651; Default = 90 }
        @{ Key = 'WarnBeforeEndDays'; Name = 'a fraction'; Value = 1.5; Default = 90 }
        @{ Key = 'WarnBeforeEndDays'; Name = 'a text that is not a number'; Value = 'soon'; Default = 90 }
        @{ Key = 'WarnBeforeEndDays'; Name = 'null'; Value = $null; Default = 90 }
        @{ Key = 'WarnBeforeEndDays'; Name = 'a boolean'; Value = $true; Default = 90 }
        @{ Key = 'StaleAfterDays'; Name = 'zero'; Value = 0; Default = 60 }
        @{ Key = 'StaleAfterDays'; Name = 'too big'; Value = 99999; Default = 60 }
        @{ Key = 'StaleAfterDays'; Name = 'a text that is not a number'; Value = 'old'; Default = 60 }
        @{ Key = 'StaleAfterDays'; Name = 'a very big text, which must not overflow'; Value = '99999999999999999999'; Default = 60 }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ $Key = $Value } }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match "VersionBaseline\.$Key must be a whole number of days"
        $setting.$Key | Should -Be $Default
        $setting.Record.thresholds."VersionBaseline.$Key".source | Should -Be 'default'
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: MinSeverity' {
    It 'takes <Value> as <Expected>' -ForEach @(
        @{ Value = 'Important'; Expected = 'Important' }
        @{ Value = 'low'; Expected = 'Low' }
        @{ Value = ' MODERATE '; Expected = 'Moderate' }
        @{ Value = 'Critical'; Expected = 'Critical' }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ MinSeverity = $Value } }
        @($setting.Messages).Count | Should -Be 0
        $setting.MinSeverity | Should -Be $Expected
    }

    It 'reports a severity that does not exist and keeps Critical (<Name>)' -ForEach @(
        @{ Name = 'a word'; Value = 'Huge' }
        @{ Name = 'a number'; Value = 3 }
        @{ Name = 'null'; Value = $null }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ MinSeverity = $Value } }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'VersionBaseline\.MinSeverity must be one of'
        $setting.MinSeverity | Should -Be 'Critical'
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: Disabled' {
    It 'turns off the checks that it names, whatever their case, once each' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('lifecycleended', ' BelowMinimum ', 'LifecycleEnded') } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @('LifecycleEnded', 'BelowMinimum')
        @($setting.Record.disabled) | Should -Be @('VersionBaseline.LifecycleEnded', 'VersionBaseline.BelowMinimum')
    }

    It 'takes one name as a list of one' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = 'BaselineStale' } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @('BaselineStale')
    }

    It 'can turn off each of the eight checks (<Check>)' -ForEach @(
        @{ Check = 'LifecycleEnded' }, @{ Check = 'LifecycleEnding' }, @{ Check = 'AdvisoryNotFixed' }, @{ Check = 'BuildOutOfSupport' }
        @{ Check = 'BuildSupportEnding' }, @{ Check = 'BelowMinimum' }, @{ Check = 'NotInBaseline' }, @{ Check = 'BaselineStale' }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @($Check) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @($Check)
    }

    It 'refuses to turn off NotChecked, which says that something could not be read, and says so' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('NotChecked', 'Verified') } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 2
        $setting.Messages[0] | Should -Match 'NotChecked'
        $setting.Messages[0] | Should -Match 'ignored'
    }

    It 'reports a Disabled that is not a list of check names, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a table'; Value = @{ A = 1 } }
        @{ Name = 'null'; Value = $null }
        @{ Name = 'a number'; Value = 4 }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = $Value } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'VersionBaseline\.Disabled must be a list of check names'
    }

    It 'reports a name that is not a check, or not a text, and keeps the valid ones' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('BelowMinimum', 'Nope', 7) } }
        @($setting.Disabled) | Should -Be @('BelowMinimum')
        @($setting.Messages).Count | Should -Be 2
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: Exceptions' {
    It 'reads an exception with a Check and what narrows it, and gives the product its name (<Name>)' -ForEach @(
        @{ Name = 'Target'; Item = @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' }; Target = 'WindowsServer2016'; Product = ''; Server = '' }
        @{ Name = 'Product by its name'; Item = @{ Check = 'BelowMinimum'; Product = 'Workflow Manager client' }; Target = ''; Product = 'Workflow Manager client'; Server = '' }
        @{ Name = 'Product by its key, whatever the case'; Item = @{ Check = 'AdvisoryNotFixed'; Product = 'dotnetframework' }; Target = ''; Product = '.NET Framework'; Server = '' }
        @{ Name = 'Server'; Item = @{ Check = 'AdvisoryNotFixed'; Server = 'WFE9' }; Target = ''; Product = ''; Server = 'WFE9' }
        @{ Name = 'all three'; Item = @{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Product = '.NET Framework'; Server = 'WFE1.contoso.com' }; Target = 'CVE-2026-142748'; Product = '.NET Framework'; Server = 'WFE1.contoso.com' }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @($Item) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Check | Should -Be $Item.Check
        $setting.Exceptions[0].Target | Should -Be $Target
        $setting.Exceptions[0].Product | Should -Be $Product
        $setting.Exceptions[0].Server | Should -Be $Server
        $setting.Record.thresholds.'VersionBaseline.Exceptions'.value | Should -Be 1
        $setting.Record.thresholds.'VersionBaseline.Exceptions'.source | Should -Be 'config'
    }

    It 'takes a single table as a list of one' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @{ Check = 'BelowMinimum'; Target = 'X' } } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'ignores an exception that is not usable, says why, and keeps the valid ones (<Name>)' -ForEach @(
        @{ Name = 'no Check'; Item = @{ Target = 'X' }; Expected = 'no valid Check' }
        @{ Name = 'a Check that does not exist'; Item = @{ Check = 'Nope'; Target = 'X' }; Expected = 'no valid Check' }
        @{ Name = 'NotChecked, which cannot be turned off'; Item = @{ Check = 'NotChecked'; Target = 'X' }; Expected = 'no valid Check' }
        @{ Name = 'nothing to narrow it'; Item = @{ Check = 'BelowMinimum' }; Expected = 'no Target, Product or Server to narrow it' }
        @{ Name = 'a Product that is not known'; Item = @{ Check = 'BelowMinimum'; Product = 'Excel' }; Expected = 'Product must be one of' }
        @{ Name = 'a Target that is not text'; Item = @{ Check = 'BelowMinimum'; Target = 5 }; Expected = 'Target must be text' }
        @{ Name = 'a Reason that is not text'; Item = @{ Check = 'BelowMinimum'; Target = 'X'; Reason = 5 }; Expected = 'Reason must be text' }
        @{ Name = 'a key that does not exist'; Item = @{ Check = 'BelowMinimum'; Target = 'X'; Colour = 'red' }; Expected = 'Colour is not a known setting' }
        @{ Name = 'a text instead of a table'; Item = 'BelowMinimum'; Expected = 'must be a table' }
    ) {
        $good = @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016' }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @($Item, $good) } }
        @($setting.Messages | Where-Object -FilterScript { $_ -match $Expected }).Count | Should -BeGreaterOrEqual 1
        @($setting.Exceptions | Where-Object -FilterScript { $_.Target -eq 'WindowsServer2016' }).Count | Should -Be 1
    }

    It 'rejects the whole exception when it holds a key that is not known, instead of keeping it with a part that is missing (<Name>)' -ForEach @(
        @{ Name = 'a misspelled Server'; Item = @{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Sevrer = 'WFE1' }; Key = 'Sevrer' }
        @{ Name = 'a misspelled Product'; Item = @{ Check = 'BelowMinimum'; Target = 'X'; Prodcut = 'SharePoint Server' }; Key = 'Prodcut' }
        @{ Name = 'a misspelled Target'; Item = @{ Check = 'LifecycleEnded'; Server = 'WFE1'; Targt = 'WindowsServer2016' }; Key = 'Targt' }
        @{ Name = 'a key of another block'; Item = @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Spn = 'HTTP/x' }; Key = 'Spn' }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @($Item) } }
        @($setting.Exceptions).Count | Should -Be 0 -Because 'an exception that lost the part that narrows it would hide the finding on every server'
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match "$Key is not a known setting"
        $setting.Messages[0] | Should -Match 'the exception is ignored'
        $setting.Record.thresholds.'VersionBaseline.Exceptions'.value | Should -Be 0
    }

    It 'keeps the other exceptions when one is rejected for a key that is not known' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Target = 'X'; Colour = 'red' }, @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016' }) } }
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Target | Should -Be 'WindowsServer2016'
    }

    It 'reports an Exceptions that is not a list of tables (<Name>)' -ForEach @(
        @{ Name = 'a text'; Value = 'x' }
        @{ Name = 'null'; Value = $null }
        @{ Name = 'a number'; Value = 3 }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = $Value } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'VersionBaseline\.Exceptions must be a list of tables'
    }

    It 'never puts a server, a CVE or a reason in the record of the journal' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Target = 'CVE-2026-142748'; Server = 'WFE1'; Reason = 'secret reason' }) } }
        $json = $setting.Record | ConvertTo-Json -Depth 6
        $json | Should -Not -Match 'CVE-2026'
        $json | Should -Not -Match 'WFE1'
        $json | Should -Not -Match 'secret'
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: what is not a setting' {
    It 'reports a block that is not a table, and uses the defaults (<Name>)' -ForEach @(
        @{ Name = 'a text'; Value = 'on' }
        @{ Name = 'a list'; Value = @(1, 2) }
        @{ Name = 'null'; Value = $null }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = $Value }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'VersionBaseline must be a table of settings'
        $setting.WarnBeforeEndDays | Should -Be 90
    }

    It 'reports a key that is not a setting and ignores it' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Warn = 5; StaleAfterDays = 10 } }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'VersionBaseline\.Warn is not a known setting'
        $setting.StaleAfterDays | Should -Be 10
    }

    It 'works for a configuration read from a .psd1 file, whose keys keep their case' {
        $file = Join-Path -Path $TestDrive -ChildPath 'cfg.psd1'
        Set-Content -LiteralPath $file -Value "@{ VersionBaseline = @{ Disabled = @('BaselineStale'); WarnBeforeEndDays = 30; MinSeverity = 'Important'; Exceptions = @( @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' } ) } }"
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Import-PowerShellDataFile -Path $file)
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @('BaselineStale')
        $setting.WarnBeforeEndDays | Should -Be 30
        $setting.MinSeverity | Should -Be 'Important'
        @($setting.Exceptions).Count | Should -Be 1
    }
}

Describe 'Get-SPSWeatherVersionBaselineSetting: an application that the baseline file declares' {
    BeforeAll {
        $script:apps = @([PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } })
        function script:New-ConfigFolder {
            param($Products = $null, [string]$Raw = '')
            $path = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $path
            $repoRoot = Split-Path -Path $PSScriptRoot -Parent
            Copy-Item -LiteralPath (Join-Path -Path $repoRoot -ChildPath 'src/Config/VersionBaseline.json') -Destination $path
            if ($null -ne $Products) {
                $doc = [ordered]@{ SchemaVersion = 1; UpdatedOn = '2026-12-09'; Products = @($Products) }
                [System.IO.File]::WriteAllText((Join-Path -Path $path -ChildPath 'VersionBaseline.custom.json'), ($doc | ConvertTo-Json -Depth 6), (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
            }
            if ($Raw) { [System.IO.File]::WriteAllText((Join-Path -Path $path -ChildPath 'VersionBaseline.custom.json'), $Raw, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false)) }
            $path
        }
        function script:Get-ExceptionConfig { param([string]$Product) @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = $Product; Reason = 'pinned' }) } } }
    }

    It 'lets an exception name an application by its name or by its key, and gives it the name (<Value>)' -ForEach @(
        @{ Value = 'Notepad++' }, @{ Value = 'notepad++' }, @{ Value = 'NotepadPlusPlus' }, @{ Value = 'NOTEPADPLUSPLUS' }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product $Value) -DeclaredProduct $script:apps
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Exceptions[0].Product | Should -Be 'Notepad++'
    }

    It 'ignores an exception whose Product is the key of one application and the name of another, instead of choosing the first, and says which' {
        $declared = @([PSCustomObject]@{ Key = 'Npp'; Name = 'Editor' }, [PSCustomObject]@{ Key = 'Editor'; Name = 'Other app' })
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'editor') -DeclaredProduct $declared
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match "Product 'editor' is the key or the name of more than one product \(Editor \(Npp\), Other app \(Editor\)\)"
        $setting.Messages[0] | Should -Match 'the exception is ignored'
    }

    It 'still resolves a product that its key and its name both name, and an exception that names the other application unambiguously' {
        $declared = @([PSCustomObject]@{ Key = 'Npp'; Name = 'Editor' }, [PSCustomObject]@{ Key = 'Editor'; Name = 'Other app' })
        foreach ($case in @(@{ Value = 'Npp'; Name = 'Editor' }, @{ Value = 'Other app'; Name = 'Other app' })) {
            $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product $case.Value) -DeclaredProduct $declared
            @($setting.Messages).Count | Should -Be 0
            $setting.Exceptions[0].Product | Should -Be $case.Name
        }
        $same = @([PSCustomObject]@{ Key = 'Same'; Name = 'Same' })
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'same') -DeclaredProduct $same
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 1
    }

    It 'does not know the application without it, and says which products are known (<Name>)' -ForEach @(
        @{ Name = 'no declared product'; Arguments = @{} }
        @{ Name = 'an empty list'; Arguments = @{ DeclaredProduct = @() } }
        @{ Name = 'null'; Arguments = @{ DeclaredProduct = $null } }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'Notepad++') @Arguments
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'Product must be one of Windows Server, \.NET Framework, SharePoint Server, Workflow Manager client, SQL Server \(got ''Notepad\+\+''\)'
    }

    It 'lists the applications among the products that an exception can name, when the product is not one of them' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'Excel') -DeclaredProduct $script:apps
        $setting.Messages[0] | Should -Match 'SQL Server, Notepad\+\+ \(got ''Excel''\)'
    }

    It 'still gives the products that SPSWeather judges by itself their own name, with an application declared' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'sqlserver') -DeclaredProduct $script:apps
        @($setting.Messages).Count | Should -Be 0
        $setting.Exceptions[0].Product | Should -Be 'SQL Server'
    }

    It 'ignores a declared product that is not usable, and does not fail (<Name>)' -ForEach @(
        @{ Name = 'a null'; Declared = @($null) }
        @{ Name = 'no name'; Declared = @([PSCustomObject]@{ Key = 'A' }) }
        @{ Name = 'no key'; Declared = @([PSCustomObject]@{ Name = 'A' }) }
        @{ Name = 'a name that is empty'; Declared = @([PSCustomObject]@{ Key = 'A'; Name = ' ' }) }
        @{ Name = 'a key that is only spaces'; Declared = @([PSCustomObject]@{ Key = '   '; Name = 'A' }) }
        @{ Name = 'text'; Declared = @('Notepad++') }
    ) {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'A') -DeclaredProduct $Declared
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'Product must be one of'
    }

    It 'gives a declared product the name and the key without the spaces around them, so that the exception of the file matches it' {
        $declared = @([PSCustomObject]@{ Key = ' NotepadPlusPlus '; Name = '  Notepad++ ' })
        foreach ($value in 'Notepad++', 'NotepadPlusPlus') {
            $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product $value) -DeclaredProduct $declared
            @($setting.Messages).Count | Should -Be 0
            $setting.Exceptions[0].Product | Should -Be 'Notepad++'
        }
    }

    It 'reads the applications that the files of a folder declare, and lets an exception name one' {
        $folder = New-ConfigFolder -Products @([ordered]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [ordered]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } })
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'Notepad++') -ConfigFolder $folder
        @($setting.Messages).Count | Should -Be 0
        $setting.Exceptions[0].Product | Should -Be 'Notepad++'
    }

    It 'says nothing about what is wrong with the files: only the names are used, and what is wrong is said when the versions are checked (<Name>)' -ForEach @(
        @{ Name = 'an entry that is not valid'; Raw = '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Products": [ { "Key": "A b" } ] }' }
        @{ Name = 'a file that is not JSON'; Raw = '{ not json' }
    ) {
        $folder = New-ConfigFolder -Raw $Raw
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Disabled = @('BaselineStale') } } -ConfigFolder $folder
        @($setting.Messages).Count | Should -Be 0
        @($setting.Disabled) | Should -Be @('BaselineStale')
    }

    It 'knows no application, and does not fail, for a folder that does not exist or has no baseline file' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'nothing-here'
        $empty = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $empty
        foreach ($folder in $missing, $empty, '', $null) {
            $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'Notepad++') -ConfigFolder $folder
            @($setting.Exceptions).Count | Should -Be 0
            $setting.Messages[0] | Should -Match 'Product must be one of'
        }
    }

    It 'takes the applications that it is given, and does not read the folder, when it is given some (even none)' {
        $folder = New-ConfigFolder -Products @([ordered]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [ordered]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } })
        $setting = Get-SPSWeatherVersionBaselineSetting -Config (Get-ExceptionConfig -Product 'Notepad++') -DeclaredProduct @() -ConfigFolder $folder
        @($setting.Exceptions).Count | Should -Be 0
    }

    It 'gives the same settings, apart from the exceptions that name an application, with or without a folder' {
        $config = @{ VersionBaseline = @{ Disabled = @('NotInBaseline'); WarnBeforeEndDays = 30; MinSeverity = 'Important' } }
        $folder = New-ConfigFolder -Products @([ordered]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [ordered]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad\+\+' } })
        $without = Get-SPSWeatherVersionBaselineSetting -Config $config
        $with = Get-SPSWeatherVersionBaselineSetting -Config $config -ConfigFolder $folder
        ($with | ConvertTo-Json -Depth 6) | Should -Be ($without | ConvertTo-Json -Depth 6)
    }
}
