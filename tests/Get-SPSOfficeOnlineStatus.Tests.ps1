# Tests of the collector of the Office Online Server check (#155): Get-SPSOfficeOnlineStatus. The readers are mocked: what it reads and when
# (a farm with no binding reads nothing more, the checks that need the discovery are the only reason to open a session to a server), which
# servers it asks (the ones that should host the web application, MinRole, or all of them), the Unreachable row, the NotChecked row when what it
# needs cannot be read (#165), and that it never stops a run. Invoke-Status gives the findings; Invoke-Status -All also gives the Verified rows.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:url = 'https://oos.contoso.com/hosting/discovery'

    function script:New-Fact {
        param($Server = $null, $Bindings = $null, $ProofKey = $null, [string]$ProofKeyError = '', [string]$Error = '', $OAuth = $false, $WebApplications = $null, [string]$Zone = 'external-https')
        if ($null -eq $Server) { $Server = @([PSCustomObject]@{ Name = 'WFE1'; WebApplicationOnline = $true }, [PSCustomObject]@{ Name = 'WFE2'; WebApplicationOnline = $true }, [PSCustomObject]@{ Name = 'APP1'; WebApplicationOnline = $false }) }
        if ($null -eq $Bindings) { $Bindings = @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 3 }, [PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'internal-http'; Count = 3 }) }
        if ($null -eq $ProofKey) { $ProofKey = @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = 'AAAAAAAAAAAA1111'; Old = 'BBBBBBBBBBBB2222' }) }
        if ($null -eq $WebApplications) { $WebApplications = @([PSCustomObject]@{ Name = 'SharePoint'; Claims = $true }) }
        [PSCustomObject]@{ Farm = 'CONTENT'; Bindings = @($Bindings); Zone = $Zone; AllowOAuthOverHttp = $OAuth; ProofKey = @($ProofKey); ProofKeyError = $ProofKeyError; WebApplications = @($WebApplications); Server = @($Server); Error = $Error }
    }
    function script:New-Ep {
        param([string]$Endpoint = $script:url, [int]$Status = 200, [string]$Current = 'AAAAAAAAAAAA1111')
        [PSCustomObject]@{ Endpoint = $Endpoint; Reached = $true; Status = $Status; Ms = 100; Valid = ($Status -eq 200); Apps = $(if ($Status -eq 200) { 10 } else { 0 }); Zones = @('internal-http', 'external-https'); ProofCurrent = $Current; ProofOld = 'BBBBBBBBBBBB2222'; Error = '' }
    }
    function script:Invoke-Status {
        param($Fact = (New-Fact), $Setting = $null, [string[]]$Servers = @('WFE1', 'WFE2', 'APP1'), [switch]$FactThrows, $Unreachable = @(), $Endpoints = @{}, [switch]$JudgeThrows, [switch]$All)
        $global:OosStatusTest = @{ Fact = $Fact; FactThrows = [bool]$FactThrows; Unreachable = @($Unreachable); Endpoints = $Endpoints; JudgeThrows = [bool]$JudgeThrows; NewEp = (Get-Command -Name New-Ep).ScriptBlock; FactCalls = 0; ProbeCalls = New-Object -TypeName System.Collections.ArrayList; Warnings = @() }
        $global:OosStatusSetting = $Setting
        $global:OosStatusServers = $Servers
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Get-SPSServerFqdn { "$Server.contoso.com" }
            Mock Get-SPSOfficeOnlineFact { $global:OosStatusTest.FactCalls++; if ($global:OosStatusTest.FactThrows) { throw 'no CredSSP' }; $global:OosStatusTest.Fact }
            Mock Get-SPSOfficeOnlineProbe {
                [void]$global:OosStatusTest.ProbeCalls.Add(@{ Server = $Server; Endpoint = @($Endpoint) })
                $short = ($Server -split '\.')[0]
                if ($global:OosStatusTest.Unreachable -contains $short) { throw 'unreachable' }
                [PSCustomObject]@{ Endpoints = @($Endpoint | ForEach-Object -Process { if ($global:OosStatusTest.Endpoints.ContainsKey("$_")) { $global:OosStatusTest.Endpoints["$_"] } else { & $global:OosStatusTest.NewEp -Endpoint $_ } }) }
            }
            if ($global:OosStatusTest.JudgeThrows) { Mock Get-SPSOfficeOnlineRow { throw 'broken' } }
            Mock Write-Warning { $global:OosStatusTest.Warnings += @($Message) }
            $arguments = @{ Server = 'APP1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT'; Servers = $global:OosStatusServers }
            if ($null -ne $global:OosStatusSetting) { $arguments.Setting = $global:OosStatusSetting }
            @(Get-SPSOfficeOnlineStatus @arguments)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        if (-not $All) { $list = @($list | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
        , $list
    }
}

AfterAll {
    Remove-Variable -Name OosStatusTest, OosStatusSetting, OosStatusServers -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSOfficeOnlineStatus: what it reads' {
    It 'gives no row when SharePoint and the Office Online Server agree, so that the run does not change' {
        (Invoke-Status).Count | Should -Be 0
        $global:OosStatusTest.FactCalls | Should -Be 1
    }

    It 'asks the servers that should host the web application, once each, for the address that SharePoint used, with their FQDN' {
        $null = Invoke-Status
        @($global:OosStatusTest.ProbeCalls | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('WFE1.contoso.com', 'WFE2.contoso.com')
        foreach ($call in $global:OosStatusTest.ProbeCalls) { @($call.Endpoint) | Should -Be @($script:url) }
    }

    It 'asks every server of the farm when AllServers says so' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ AllServers = $true } }
        $null = Invoke-Status -Setting $setting
        @($global:OosStatusTest.ProbeCalls | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('APP1.contoso.com', 'WFE1.contoso.com', 'WFE2.contoso.com')
    }

    It 'asks only for the servers that it is given, and never for one that SharePoint does not list' {
        $null = Invoke-Status -Servers @('WFE2', 'APP1', 'GHOST')
        @($global:OosStatusTest.ProbeCalls | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE2.contoso.com')
    }

    It 'never asks a server that SharePoint does not list, even when every server is asked' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ AllServers = $true } }
        $rows = Invoke-Status -Setting $setting -Servers @('WFE2', 'GHOST')
        @($global:OosStatusTest.ProbeCalls | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE2.contoso.com')
        $rows.Count | Should -Be 0
    }

    It 'asks for an address once, however many keys SharePoint holds for it and whatever its case' {
        $fact = New-Fact -ProofKey @(
            [PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = 'AAAAAAAAAAAA1111'; Old = 'BBBBBBBBBBBB2222' }
            [PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url.ToUpperInvariant(); Current = 'AAAAAAAAAAAA1111'; Old = 'BBBBBBBBBBBB2222' })
        $null = Invoke-Status -Fact $fact
        @($global:OosStatusTest.ProbeCalls[0].Endpoint).Count | Should -Be 1
    }

    It 'asks for the address of the binding when SharePoint has no key for that Office Online Server, once for the two zones' {
        $fact = New-Fact -ProofKey @([PSCustomObject]@{ Server = 'other.contoso.com'; Endpoint = 'https://other.contoso.com/hosting/discovery'; Current = 'X'; Old = 'Y' })
        $null = Invoke-Status -Fact $fact
        $endpoints = @($global:OosStatusTest.ProbeCalls[0].Endpoint | Sort-Object)
        $endpoints | Should -Be @('https://oos.contoso.com/hosting/discovery', 'https://other.contoso.com/hosting/discovery')
    }

    It 'asks for the address of the binding when the key that SharePoint holds for that Office Online Server has no usable address (<Name>)' -ForEach @(
        @{ Name = 'an empty one'; Endpoint = '' }
        @{ Name = 'a blank one'; Endpoint = '   ' }
        @{ Name = 'none'; Endpoint = $null }
    ) {
        $fact = New-Fact -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $Endpoint; Current = 'X'; Old = 'Y' })
        $null = Invoke-Status -Fact $fact
        @($global:OosStatusTest.ProbeCalls[0].Endpoint) | Should -Be @('https://oos.contoso.com/hosting/discovery')
    }

    It 'keeps the address that SharePoint stored when it has one, whatever the WOPI zone' {
        $fact = New-Fact -Zone 'internal-http' -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = 'AAAAAAAAAAAA1111'; Old = 'BBBBBBBBBBBB2222' })
        $null = Invoke-Status -Fact $fact
        @($global:OosStatusTest.ProbeCalls[0].Endpoint) | Should -Be @($script:url)
    }

    It 'follows the WOPI zone for the address of a binding that SharePoint holds no address for: HTTP for an HTTP zone (<Zone>), HTTPS otherwise' -ForEach @(
        @{ Zone = 'internal-http'; Scheme = 'http' }
        @{ Zone = 'external-http'; Scheme = 'http' }
        @{ Zone = 'EXTERNAL-HTTP'; Scheme = 'http' }
        @{ Zone = 'internal-https'; Scheme = 'https' }
        @{ Zone = 'external-https'; Scheme = 'https' }
        @{ Zone = ''; Scheme = 'https' }
    ) {
        $fact = New-Fact -Zone $Zone -ProofKey @() -ProofKeyError 'the proof keys of SharePoint could not be read: the type was not found'
        $null = Invoke-Status -Fact $fact
        @($global:OosStatusTest.ProbeCalls[0].Endpoint) | Should -Be @("${Scheme}://oos.contoso.com/hosting/discovery")
    }

    It 'reads nothing more than SharePoint when there is no WOPI binding: no session to a server' {
        $rows = Invoke-Status -Fact (New-Fact -Bindings @() -OAuth $true)
        $rows.Count | Should -Be 0
        $global:OosStatusTest.FactCalls | Should -Be 1
        $global:OosStatusTest.ProbeCalls.Count | Should -Be 0
    }

    It 'opens no session to a server when the checks that need the discovery are all off, and still reports the others' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch') } }
        $fact = New-Fact -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Invoke-Status -Fact $fact -Setting $setting
        $global:OosStatusTest.ProbeCalls.Count | Should -Be 0
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('ClassicAuthentication', 'OAuthOverHttp')
    }

    It 'reads nothing when every check is turned off' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        (Invoke-Status -Setting $setting).Count | Should -Be 0
        $global:OosStatusTest.FactCalls | Should -Be 0
        $global:OosStatusTest.ProbeCalls.Count | Should -Be 0
    }

    It 'reads only the entry point when no server is given' {
        $fact = New-Fact -Server @([PSCustomObject]@{ Name = 'APP1'; WebApplicationOnline = $true })
        $null = Invoke-Status -Fact $fact -Servers @()
        @($global:OosStatusTest.ProbeCalls | ForEach-Object -Process { $_.Server }) | Should -Be @('APP1.contoso.com')
    }
}

Describe 'Get-SPSOfficeOnlineStatus: what it reports' {
    It 'shows that everything is fine, with a Verified row for each Office Online Server and one for the settings, so that a healthy farm is not silent' {
        $rows = Invoke-Status -All
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Target)" }) | Should -Be @('Verified/oos.contoso.com', 'Verified/SharePoint')
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Detail | Should -Match 'discovery was reached from 2 servers \(WFE1, WFE2\)'
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'shows nothing for a farm with no WOPI binding, even with -All' {
        (Invoke-Status -All -Fact (New-Fact -Bindings @() -OAuth $true)).Count | Should -Be 0
    }

    It 'shows nothing when every check is turned off, even with -All' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        (Invoke-Status -All -Setting $setting).Count | Should -Be 0
    }

    It 'does not say that the discovery was reached from a server that could not test' {
        $rows = Invoke-Status -All -Unreachable @('WFE2')
        $verified = $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos.contoso.com' }
        $verified.Detail | Should -Match 'from 1 server \(WFE1\)'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Unreachable' }).Count | Should -Be 1
    }

    It 'reports what differs, with the farm and the columns of the section' {
        $rows = Invoke-Status -Endpoints @{ $script:url = (New-Ep -Current 'CCCCCCCCCCCC3333') }
        $rows.Count | Should -Be 1
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Check | Should -Be 'ProofKeyMismatch'
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'gives an Unreachable failure for a server that could not test, and judges the others' {
        $rows = Invoke-Status -Unreachable @('WFE2') -Endpoints @{ $script:url = (New-Ep -Status 503) }
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)" } | Sort-Object) | Should -Be @('DiscoveryUnreachable/WFE1', 'Unreachable/WFE2')
        $unreachable = @($rows | Where-Object -FilterScript { $_.Check -eq 'Unreachable' })[0]
        $unreachable.IsInfo | Should -BeFalse
        $unreachable.Target | Should -Be ''
        $unreachable.Recommendation | Should -Not -BeNullOrEmpty
        InModuleScope SPSWeather.Common -Parameters @{ R = $unreachable } { param($R) Get-SPSWeatherRowSeverity -Row $R } | Should -Be 'fail'
        @($unreachable.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'applies the configuration: an exception' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ProofKeyMismatch'; Target = 'oos.contoso.com' }) } }
        (Invoke-Status -Setting $setting -Endpoints @{ $script:url = (New-Ep -Current 'CCCCCCCCCCCC3333') }).Count | Should -Be 0
    }
}

Describe 'Get-SPSOfficeOnlineStatus: when it cannot read, it never stops the run' {
    It 'gives a NotChecked warning row, and a warning in the transcript, when SharePoint cannot be read (<Name>)' -ForEach @(
        @{ Name = 'an error of the read'; Arguments = @{ Fact = ([PSCustomObject]@{ Farm = 'CONTENT'; Bindings = @(); Zone = ''; AllowOAuthOverHttp = $null; ProofKey = @(); ProofKeyError = ''; WebApplications = @(); Server = @(); Error = 'the farm is not reachable' }) }; Reason = 'the farm is not reachable' }
        @{ Name = 'a session that fails'; Arguments = @{ Fact = $null; FactThrows = $true }; Reason = 'no CredSSP' }
        @{ Name = 'no answer'; Arguments = @{ Fact = $null }; Reason = 'no answer' }
    ) {
        $rows = Invoke-Status @Arguments
        $global:OosStatusTest.ProbeCalls.Count | Should -Be 0
        @($global:OosStatusTest.Warnings).Count | Should -Be 1
        $global:OosStatusTest.Warnings[0] | Should -Match "Office Online Server of farm 'CONTENT'"
        $rows.Count | Should -Be 1
        $row = $rows[0]
        @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
        $row.Farm | Should -Be 'CONTENT'
        $row.Check | Should -Be 'NotChecked'
        $row.Server | Should -Be ''
        $row.Target | Should -Be ''
        $row.IsInfo | Should -BeTrue
        $row.Detail | Should -Match $Reason
        $row.Detail | Should -Match 'not checked'
        $row.Recommendation | Should -Not -BeNullOrEmpty
        InModuleScope SPSWeather.Common -Parameters @{ R = $row } { param($R) Get-SPSWeatherRowSeverity -Row $R } | Should -Be 'warn'
    }

    It 'gives no NotChecked row when every check is turned off, since nothing was to be read' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        (Invoke-Status -Fact $null -Setting $setting).Count | Should -Be 0
    }

    It 'cannot be turned off or excepted: NotChecked is not the name of a check' {
        $setting = Get-SPSWeatherOfficeOnlineSetting -Config @{ OfficeOnline = @{ Disabled = @('NotChecked'); Exceptions = @(@{ Check = 'NotChecked'; Target = 'x' }) } }
        @($setting.Disabled).Count | Should -Be 0
        @($setting.Exceptions).Count | Should -Be 0
        (Invoke-Status -Fact $null -Setting $setting)[0].Check | Should -Be 'NotChecked'
    }

    It 'says in a warning that the proof keys could not be read, and goes on with the rest' {
        $fact = New-Fact -ProofKey @() -ProofKeyError 'the proof keys of SharePoint could not be read: the type was not found'
        $rows = Invoke-Status -Fact $fact -Endpoints @{ $script:url = (New-Ep -Status 503) }
        @($global:OosStatusTest.Warnings) | Should -Match 'proof keys'
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('DiscoveryUnreachable')
    }

    It 'never stops the run when the judgement fails, and keeps the Unreachable rows' {
        $rows = Invoke-Status -Unreachable @('WFE2') -JudgeThrows
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('NotChecked', 'Unreachable')
        @($global:OosStatusTest.Warnings) | Should -Match 'could not be judged'
    }

    It 'says in a NotChecked row that the link could not be judged, with the reason, and not that it is fine' {
        $rows = Invoke-Status -JudgeThrows -All
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Target | Should -Be ''
        $rows[0].Detail | Should -Match 'could not be judged'
        $rows[0].Detail | Should -Match 'broken'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Recommendation | Should -Not -BeNullOrEmpty
    }
}
