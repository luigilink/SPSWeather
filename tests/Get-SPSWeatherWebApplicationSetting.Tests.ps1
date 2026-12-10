# Tests of the configuration of the web applications check (#166): Get-SPSWeatherWebApplicationSetting. The check is on by default; the optional
# WebApplications block turns checks off, lists deliberate differences and says what the SharePoint Designer settings should be. A value that cannot be
# used is reported and ignored (the exception as a whole, since kept without its misspelled key it would apply to more than it was written for), and it
# never stops a run. The record of the run journal holds counts and names of checks, never a web application, an account or a value.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    function script:Get-Setting { param($Config) Get-SPSWeatherWebApplicationSetting -Config $Config }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWeatherWebApplicationSetting: the defaults' {
    It 'turns nothing off, has no exception and expects no Designer value, with no message (<Name>)' -ForEach @(
        @{ Name = 'no configuration'; Config = $null }
        @{ Name = 'an empty configuration'; Config = @{} }
        @{ Name = 'no block'; Config = @{ Other = 1 } }
        @{ Name = 'an empty block'; Config = @{ WebApplications = @{} } }
        @{ Name = 'a configuration that is not a table'; Config = 'text' }
    ) {
        $setting = Get-Setting -Config $Config
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Designer.Keys).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 0
    }

    It 'knows the three checks that can be turned off, and not NotChecked' {
        $setting = Get-Setting -Config @{}
        @($setting.Checks) | Should -Be @('ListViewThresholdRaised', 'ObjectCacheAccounts', 'DesignerPolicy')
        @($setting.Checks) | Should -Not -Contain 'NotChecked'
    }

    It 'records the defaults as such in the journal' {
        $record = (Get-Setting -Config @{}).Record
        $record.thresholds.'WebApplications.Exceptions'.value | Should -Be 0
        $record.thresholds.'WebApplications.Exceptions'.source | Should -Be 'default'
        $record.thresholds.'WebApplications.DesignerValues'.value | Should -Be 0
        $record.thresholds.'WebApplications.DesignerValues'.source | Should -Be 'default'
        @($record.disabled).Count | Should -Be 0
    }

    It 'says so when the block is not a table, and uses the defaults' {
        $setting = Get-Setting -Config @{ WebApplications = 'yes' }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'WebApplications must be a table of settings \(got ''yes''\)'
        @($setting.Disabled).Count | Should -Be 0
    }

    It 'says so for a setting that is not known, and goes on' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Foo = 1; Disabled = @('DesignerPolicy') } }
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'WebApplications\.Foo is not a known setting'
        @($setting.Disabled) | Should -Be @('DesignerPolicy')
    }
}

Describe 'Get-SPSWeatherWebApplicationSetting: Disabled' {
    It 'turns a check off whatever its case, once, and gives it back with the case of the list' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Disabled = @('objectcacheaccounts', 'ObjectCacheAccounts', ' DesignerPolicy ') } }
        @($setting.Disabled) | Should -Be @('ObjectCacheAccounts', 'DesignerPolicy')
        @($setting.Messages).Count | Should -Be 0
    }

    It 'takes a single name as a list of one' {
        @((Get-Setting -Config @{ WebApplications = @{ Disabled = 'ListViewThresholdRaised' } }).Disabled) | Should -Be @('ListViewThresholdRaised')
    }

    It 'ignores what is not the name of a check, says so, and keeps the others (<Name>)' -ForEach @(
        @{ Name = 'a name that is not a check'; Item = 'NoSuchCheck' }
        @{ Name = 'NotChecked, which cannot be turned off'; Item = 'NotChecked' }
        @{ Name = 'a number'; Item = 42 }
        @{ Name = 'a table'; Item = @{ a = 1 } }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Disabled = @($Item, 'DesignerPolicy') } }
        @($setting.Disabled) | Should -Be @('DesignerPolicy')
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match 'WebApplications\.Disabled holds'
    }

    It 'says so when Disabled is not a list, and turns nothing off (<Name>)' -ForEach @(
        @{ Name = 'a table'; Value = @{ a = 1 } }
        @{ Name = 'a null'; Value = $null }
        @{ Name = 'a number'; Value = 3 }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Disabled = $Value } }
        @($setting.Disabled).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'WebApplications\.Disabled must be a list of check names'
    }

    It 'records the checks that are off with the name of the block, in the journal' {
        $record = (Get-Setting -Config @{ WebApplications = @{ Disabled = @('ObjectCacheAccounts', 'DesignerPolicy') } }).Record
        @($record.disabled) | Should -Be @('WebApplications.ObjectCacheAccounts', 'WebApplications.DesignerPolicy')
    }
}

Describe 'Get-SPSWeatherWebApplicationSetting: Exceptions' {
    It 'reads an exception with a web application, with a setting, or with both, and its reason' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(
                    @{ Check = 'ObjectCacheAccounts'; WebApplication = 'Team sites'; Reason = 'no publishing' }
                    @{ Check = 'listviewthresholdraised'; Setting = 'MaxItemsPerThrottledOperation' }
                    @{ Check = 'ListViewThresholdRaised'; WebApplication = 'Archive'; Setting = 'MaxItemsPerThrottledOperationWarningLevel' }) } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 3
        $setting.Exceptions[0].Check | Should -Be 'ObjectCacheAccounts'
        $setting.Exceptions[0].WebApplication | Should -Be 'Team sites'
        $setting.Exceptions[0].Setting | Should -Be ''
        $setting.Exceptions[0].Reason | Should -Be 'no publishing'
        $setting.Exceptions[1].Check | Should -Be 'ListViewThresholdRaised'
        $setting.Exceptions[1].WebApplication | Should -Be ''
        $setting.Exceptions[2].Setting | Should -Be 'MaxItemsPerThrottledOperationWarningLevel'
        @($setting.Exceptions[0].PSObject.Properties.Name) | Should -Be @('Check', 'WebApplication', 'Setting', 'Reason')
    }

    It 'ignores the spaces around the text of an exception' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = ' DesignerPolicy '; WebApplication = '  Team sites '; Setting = ' AllowDesigner '; Reason = ' deliberate ' }) } }
        @($setting.Messages).Count | Should -Be 0
        $setting.Exceptions[0].Check | Should -Be 'DesignerPolicy'
        $setting.Exceptions[0].WebApplication | Should -Be 'Team sites'
        $setting.Exceptions[0].Setting | Should -Be 'AllowDesigner'
        $setting.Exceptions[0].Reason | Should -Be 'deliberate'
    }

    It 'takes a single table as a list of one' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @{ Check = 'DesignerPolicy'; WebApplication = 'Intranet' } } }
        @($setting.Exceptions).Count | Should -Be 1
        @($setting.Messages).Count | Should -Be 0
    }

    It 'ignores as a whole an exception that has a key that is not known, and says which: kept without it, it would apply to every web application (<Key>)' -ForEach @(
        @{ Key = 'Webapp' }, @{ Key = 'WebApplications' }, @{ Key = 'Settings' }, @{ Key = 'Target' }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'ObjectCacheAccounts'; $Key = 'Team sites' }) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 1
        $setting.Messages[0] | Should -Match "WebApplications\.Exceptions\[1\]\.$Key is not a known setting"
        $setting.Messages[0] | Should -Match 'the exception is ignored, since without it the exception would apply more widely than written'
    }

    It 'ignores an exception that has nothing to narrow it, and says to turn the check off instead' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'DesignerPolicy'; Reason = 'only a reason' }) } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'has no WebApplication or Setting to narrow it: use WebApplications\.Disabled to turn the check DesignerPolicy off'
    }

    It 'ignores an exception whose check is not valid (<Name>)' -ForEach @(
        @{ Name = 'no check'; Table = @{ WebApplication = 'Intranet' } }
        @{ Name = 'a check that does not exist'; Table = @{ Check = 'NoSuchCheck'; WebApplication = 'Intranet' } }
        @{ Name = 'NotChecked'; Table = @{ Check = 'NotChecked'; WebApplication = 'Intranet' } }
        @{ Name = 'a check that is not text'; Table = @{ Check = 5; WebApplication = 'Intranet' } }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @($Table) } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'has no valid Check'
    }

    It 'ignores an exception that has a part that is not text (<Part>), and keeps the next one' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'DesignerPolicy'; $Part = 5 }, @{ Check = 'DesignerPolicy'; WebApplication = 'Intranet' }) } }
        @($setting.Exceptions).Count | Should -Be 1
        $setting.Messages[0] | Should -Match "WebApplications\.Exceptions\[1\]\.$Part must be text"
    } -ForEach @(@{ Part = 'WebApplication' }, @{ Part = 'Setting' }, @{ Part = 'Reason' })

    It 'ignores the whole exception when a part is not text, even when another part would narrow it' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'DesignerPolicy'; WebApplication = 5; Setting = 'AllowDesigner' }, @{ Check = 'DesignerPolicy'; WebApplication = 'Intranet'; Reason = 5 }) } }
        @($setting.Exceptions).Count | Should -Be 0
        @($setting.Messages).Count | Should -Be 2
    }

    It 'says so when an item is not a table, or when Exceptions is not a list (<Name>)' -ForEach @(
        @{ Name = 'an item that is text'; Value = @('Intranet'); Match = 'WebApplications\.Exceptions\[1\] must be a table' }
        @{ Name = 'a text'; Value = 'Intranet'; Match = 'WebApplications\.Exceptions must be a list of tables' }
        @{ Name = 'a null'; Value = $null; Match = 'WebApplications\.Exceptions must be a list of tables' }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = $Value } }
        @($setting.Exceptions).Count | Should -Be 0
        $setting.Messages[0] | Should -Match $Match
    }

    It 'counts the exceptions in the journal, and never names a web application, an account or a reason' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'Secret web application'; Reason = 'secret reason' }, @{ Check = 'DesignerPolicy'; WebApplication = 'X' }) } }
        $setting.Record.thresholds.'WebApplications.Exceptions'.value | Should -Be 2
        $setting.Record.thresholds.'WebApplications.Exceptions'.source | Should -Be 'config'
        $json = $setting.Record | ConvertTo-Json -Depth 6 -Compress
        $json | Should -Not -Match 'Secret web application'
        $json | Should -Not -Match 'secret reason'
    }
}

Describe 'Get-SPSWeatherWebApplicationSetting: Designer' {
    It 'reads the expected values, whatever the case of the name, and gives them back with the name of the setting, in the order that they were written' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = [ordered]@{ allowdesigner = $false; AllowMasterPageEditing = $true; RequiredDesignerVersion = '15.0.0.0' } } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Designer.Keys) | Should -Be @('AllowDesigner', 'AllowMasterPageEditing', 'RequiredDesignerVersion')
        $setting.Designer['AllowDesigner'] | Should -BeFalse
        $setting.Designer['AllowMasterPageEditing'] | Should -BeTrue
        $setting.Designer['RequiredDesignerVersion'] | Should -Be '15.0.0.0'
    }

    It 'knows the six Boolean settings and the version of Designer' {
        $all = [ordered]@{ AllowDesigner = $true; AllowRevertFromTemplate = $true; AllowMasterPageEditing = $true; ShowURLStructure = $true; AllowCreateDeclarativeWorkflow = $true; AllowSavePublishDeclarativeWorkflow = $true; RequiredDesignerVersion = '16.0' }
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = $all } }
        @($setting.Messages).Count | Should -Be 0
        @($setting.Designer.Keys).Count | Should -Be 7
    }

    It 'ignores a setting that is not a Designer setting that can be judged, says so, and keeps the others' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = [ordered]@{ AllowDesigner = $false; Bad = $true; AllowManageWebSite = $false } } }
        @($setting.Designer.Keys) | Should -Be @('AllowDesigner')
        @($setting.Messages).Count | Should -Be 2
        $setting.Messages[0] | Should -Match 'WebApplications\.Designer\.Bad is not a Designer setting that can be judged'
    }

    It 'ignores a Boolean setting that is not $true or $false (<Name>)' -ForEach @(
        @{ Name = 'a text'; Value = 'no' }
        @{ Name = 'the text false'; Value = 'false' }
        @{ Name = 'a number'; Value = 0 }
        @{ Name = 'a null'; Value = $null }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = @{ AllowDesigner = $Value } } }
        @($setting.Designer.Keys).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'WebApplications\.Designer\.AllowDesigner must be \$true or \$false'
    }

    It 'keeps a version without the spaces around it' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = @{ RequiredDesignerVersion = ' 16.0.0.0 ' } } }
        @($setting.Messages).Count | Should -Be 0
        $setting.Designer['RequiredDesignerVersion'] | Should -BeExactly '16.0.0.0'
    }

    It 'ignores a version that is not a version (<Name>)' -ForEach @(
        @{ Name = 'a text'; Value = 'latest' }
        @{ Name = 'a number'; Value = 15 }
        @{ Name = 'one component'; Value = '15' }
        @{ Name = 'five components'; Value = '15.0.0.0.0' }
        @{ Name = 'a component too large'; Value = '99999999999.0' }
        @{ Name = 'a Boolean'; Value = $true }
    ) {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = @{ RequiredDesignerVersion = $Value } } }
        @($setting.Designer.Keys).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'WebApplications\.Designer\.RequiredDesignerVersion must be a version such as 15\.0\.0\.0'
    }

    It 'says so when Designer is not a table, and judges no Designer setting' {
        $setting = Get-Setting -Config @{ WebApplications = @{ Designer = @('AllowDesigner') } }
        @($setting.Designer.Keys).Count | Should -Be 0
        $setting.Messages[0] | Should -Match 'WebApplications\.Designer must be a table of expected values'
    }

    It 'counts the expected values in the journal, and never a value' {
        $record = (Get-Setting -Config @{ WebApplications = @{ Designer = @{ AllowDesigner = $false; RequiredDesignerVersion = '15.0.0.0' } } }).Record
        $record.thresholds.'WebApplications.DesignerValues'.value | Should -Be 2
        $record.thresholds.'WebApplications.DesignerValues'.source | Should -Be 'config'
        ($record | ConvertTo-Json -Depth 6 -Compress) | Should -Not -Match '15\.0\.0\.0'
    }
}
