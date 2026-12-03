# Behavioural tests for the judgement of the Office Online Server check (#155): Get-SPSOfficeOnlineRow (private, pure). The facts are the
# ones that the readers hand over: what SharePoint holds (Fact: the WOPI bindings, the zone, AllowOAuthOverHttp, the proof keys as short
# fingerprints, the web applications) and what each tested server got from the discovery of the Office Online Server (Probe). The names are
# neutral. The shapes follow what a Subscription Edition lab farm shows: the key of SharePoint is the one that the discovery publishes, and
# the discovery lists the zones internal-http and external-https. Get-Rows gives the findings only; Get-Rows -All also gives the Verified rows
# (#165: what was judged and found fine, so that a healthy Office Online Server is visible).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    $script:url = 'https://oos.contoso.com/hosting/discovery'
    $script:keyA = 'AAAAAAAAAAAA1111111111111111111111111111111111111111111111111111'
    $script:keyB = 'BBBBBBBBBBBB2222222222222222222222222222222222222222222222222222'
    $script:keyC = 'CCCCCCCCCCCC3333333333333333333333333333333333333333333333333333'

    function script:New-Fact {
        param($Bindings = $null, [string]$Zone = 'external-https', $OAuth = $false, $ProofKey = $null, [string]$ProofKeyError = '', $WebApplications = $null, [string]$Error = '')
        if ($null -eq $Bindings) { $Bindings = @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 660 }) }
        if ($null -eq $ProofKey) { $ProofKey = @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = $script:keyA; Old = $script:keyB }) }
        if ($null -eq $WebApplications) { $WebApplications = @([PSCustomObject]@{ Name = 'SharePoint'; Claims = $true }) }
        [PSCustomObject]@{ Bindings = @($Bindings); Zone = $Zone; AllowOAuthOverHttp = $OAuth; ProofKey = @($ProofKey); ProofKeyError = $ProofKeyError; WebApplications = @($WebApplications); Error = $Error }
    }
    function script:New-Ep {
        param([string]$Endpoint = $script:url, [bool]$Reached = $true, [int]$Status = 200, [bool]$Valid = $true, [int]$Apps = 10, $Zones = @('internal-http', 'external-https'), [string]$Current = $script:keyA, [string]$Old = $script:keyB, [string]$Error = '')
        [PSCustomObject]@{ Endpoint = $Endpoint; Reached = $Reached; Status = $Status; Ms = 200; Valid = $Valid; Apps = $Apps; Zones = @($Zones); ProofCurrent = $Current; ProofOld = $Old; Error = $Error }
    }
    function script:New-Probe {
        param([string]$Server = 'SRVWFE1', [bool]$Read = $true, $Endpoints = $null)
        if ($null -eq $Endpoints) { $Endpoints = @((New-Ep)) }
        [PSCustomObject]@{ Server = $Server; Read = $Read; Endpoints = @($Endpoints) }
    }
    function script:Get-Setting { param($Config = @{}) Get-SPSWeatherOfficeOnlineSetting -Config $Config }
    function script:Get-Rows {
        param($Fact = (New-Fact), $Probe = @((New-Probe), (New-Probe -Server 'SRVWFE2')), $Setting = $null, [switch]$All)
        if ($null -eq $Setting) { $Setting = Get-Setting }
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'CONTENT'; Setting = $Setting; Fact = $Fact; Probe = @($Probe) } } {
            param($A)
            @(Get-SPSOfficeOnlineRow @A)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        if (-not $All) { $list = @($list | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
        , $list
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    $script:columns = @('Farm', 'Server', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
    $script:checks = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSOfficeOnlineRow: what is verified' {
    It 'gives a Verified row for each Office Online Server and one for the settings of SharePoint when everything is fine' {
        $rows = Get-Rows -All
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)/$($_.Target)" }) | Should -Be @('Verified//oos.contoso.com', 'Verified//SharePoint')
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be $columns
            $row.Farm | Should -Be 'CONTENT'
            $row.IsInfo | Should -BeTrue
            $row.Recommendation | Should -Be ''
            Get-Severity -Row $row | Should -Be 'ok'
        }
    }

    It 'says what was verified for an Office Online Server: the servers that reached the discovery, the key by its fingerprint, the zone' {
        $row = (Get-Rows -All)[0]
        $row.Detail | Should -MatchExactly '^The discovery was reached from 2 servers \(SRVWFE1, SRVWFE2\); the proof key matches \(AAAAAAAAAAAA\); the WOPI zone external-https is one that the Office Online Server answers for\.$'
        $row.Detail | Should -Match 'discovery was reached from 2 servers \(SRVWFE1, SRVWFE2\)'
        $row.Detail | Should -Match 'proof key matches \(AAAAAAAAAAAA\)'
        $row.Detail | Should -Match 'WOPI zone external-https is one that the Office Online Server answers for'
        $row.Detail | Should -Not -Match $script:keyA
    }

    It 'says what was verified for the settings of SharePoint' {
        $row = (Get-Rows -All)[1]
        $row.Detail | Should -MatchExactly '^AllowOAuthOverHttp is off; 1 web application uses claims authentication\.$'
        $row.Detail | Should -Match 'AllowOAuthOverHttp is off'
        $row.Detail | Should -Match '1 web application uses claims authentication'
    }

    It 'gives a row for each Office Online Server' {
        $other = 'https://oos2.contoso.com/hosting/discovery'
        $fact = New-Fact -Bindings @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 3 }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Zone = 'external-https'; Count = 3 }) -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = $script:keyA; Old = $script:keyB }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Endpoint = $other; Current = $script:keyB; Old = '' })
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep), (New-Ep -Endpoint $other -Current $script:keyB))))
        $rows = Get-Rows -All -Fact $fact -Probe $probe
        @($rows | ForEach-Object -Process { $_.Target }) | Should -Be @('oos.contoso.com', 'oos2.contoso.com', 'SharePoint')
        $rows[1].Detail | Should -Match 'BBBBBBBBBBBB'
        $rows[1].Detail | Should -Match 'from 1 server \(SRVWFE1\)'
    }

    It 'judges each Office Online Server on its own: a finding for one does not stop the other from being verified' {
        $other = 'https://oos2.contoso.com/hosting/discovery'
        $fact = New-Fact -Zone 'internal-https' -Bindings @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 3 }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Zone = 'external-https'; Count = 3 }) -ProofKey @()
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Zones @('internal-http')), (New-Ep -Endpoint $other -Zones @('internal-https')))))
        $rows = Get-Rows -All -Fact $fact -Probe $probe
        @($rows | Where-Object -FilterScript { $_.Check -eq 'ZoneMismatch' }).Count | Should -Be 1
        $first = $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos.contoso.com' }
        $second = $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos2.contoso.com' }
        $first.Detail | Should -Not -Match 'WOPI zone'
        $second.Detail | Should -Match 'WOPI zone internal-https is one that the Office Online Server answers for'
    }

    It 'lists a server once when it got two discovery documents from the same Office Online Server' {
        $http = 'http://oos.contoso.com/hosting/discovery'
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep), (New-Ep -Endpoint $http))))
        (Get-Rows -All -Probe $probe)[0].Detail | Should -Match 'from 1 server \(SRVWFE1\)'
    }

    It 'does not say that the discovery was reached when the probe gives no name for the server that reached it' {
        $probe = @((New-Probe -Server '' -Endpoints @((New-Ep))))
        $detail = (Get-Rows -All -Probe $probe)[0].Detail
        $detail | Should -Not -Match 'discovery was reached'
        $detail | Should -Match 'proof key matches'
    }

    It 'gives no Verified row for a farm with no WOPI binding, a fact with an error or no fact' {
        (Get-Rows -All -Fact (New-Fact -Bindings @())).Count | Should -Be 0
        (Get-Rows -All -Fact (New-Fact -Error 'the farm is not reachable')).Count | Should -Be 0
        (Get-Rows -All -Fact $null).Count | Should -Be 0
    }

    It 'says only what the facts allow when no server tested: the settings, and nothing about the discovery, the key or the zone' {
        $rows = Get-Rows -All -Probe @()
        $rows.Count | Should -Be 1
        $rows[0].Target | Should -Be 'SharePoint'
        $rows[0].Detail | Should -Not -Match 'discovery|proof key|zone'
    }

    It 'does not say that the discovery was reached from a server that could not be read' {
        $probe = @((New-Probe -Server 'SRVWFE1' -Read $false -Endpoints @()), (New-Probe -Server 'SRVWFE2'))
        (Get-Rows -All -Probe $probe)[0].Detail | Should -Match 'from 1 server \(SRVWFE2\)'
    }

    It 'does not verify what has a finding, and keeps verifying the rest (<Name>)' -ForEach @(
        @{ Name = 'the discovery'; Probe = 'discovery'; Missing = 'discovery was reached'; Kept = @('proof key matches', 'WOPI zone') }
        @{ Name = 'the proof key'; Probe = 'key'; Missing = 'proof key matches'; Kept = @('discovery was reached', 'WOPI zone') }
        @{ Name = 'the zone'; Probe = 'zone'; Missing = 'WOPI zone'; Kept = @('discovery was reached', 'proof key matches') }
    ) {
        $probe = switch ($Probe) {
            'discovery' { @((New-Probe -Server 'SRVWFE1'), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503)))) }
            'key' { @((New-Probe -Endpoints @((New-Ep -Current $script:keyC)))) }
            'zone' { @((New-Probe -Endpoints @((New-Ep -Zones @('internal-http'))))) }
        }
        $fact = if ($Probe -eq 'zone') { New-Fact -Zone 'internal-https' } else { New-Fact }
        $rows = Get-Rows -All -Fact $fact -Probe $probe
        $hostRow = $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos.contoso.com' }
        $hostRow.Detail | Should -Not -Match $Missing
        foreach ($text in $Kept) { $hostRow.Detail | Should -Match $text }
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -BeGreaterThan 0
    }

    It 'gives no row for an Office Online Server when every check of it has a finding' {
        $fact = New-Fact -Zone 'internal-https'
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC -Zones @('internal-http')))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503))))
        $rows = Get-Rows -All -Fact $fact -Probe $probe
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos.contoso.com' }).Count | Should -Be 0
    }

    It 'does not verify what an exception drops, since a finding was there (<Check>)' -ForEach @(
        @{ Check = 'ProofKeyMismatch'; Missing = 'proof key matches' }
        @{ Check = 'ZoneMismatch'; Missing = 'WOPI zone' }
        @{ Check = 'DiscoveryUnreachable'; Missing = 'discovery was reached' }
    ) {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = $Check; Target = 'oos.contoso.com' }) } }
        $fact = New-Fact -Zone 'internal-https'
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC -Zones @('internal-http')))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Current $script:keyC -Zones @('internal-http')))))
        if ($Check -eq 'DiscoveryUnreachable') { $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Status 503)))) }
        $rows = Get-Rows -All -Fact $fact -Probe $probe -Setting $setting
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' -and $_.Check -eq $Check }).Count | Should -Be 0
        $hostRow = $rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'oos.contoso.com' }
        if ($hostRow) { $hostRow.Detail | Should -Not -Match $Missing }
    }

    It 'does not verify a check that is turned off (<Check>)' -ForEach @(
        @{ Check = 'DiscoveryUnreachable'; Target = 'oos.contoso.com'; Missing = 'discovery was reached' }
        @{ Check = 'ProofKeyMismatch'; Target = 'oos.contoso.com'; Missing = 'proof key matches' }
        @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com'; Missing = 'WOPI zone' }
        @{ Check = 'OAuthOverHttp'; Target = 'SharePoint'; Missing = 'AllowOAuthOverHttp' }
        @{ Check = 'ClassicAuthentication'; Target = 'SharePoint'; Missing = 'claims authentication' }
    ) {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @($Check) } }
        $row = (Get-Rows -All -Setting $setting) | Where-Object -FilterScript { $_.Target -eq $Target }
        $row.Detail | Should -Not -Match $Missing
    }

    It 'gives no Verified row when every check is turned off' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = $script:checks } }
        (Get-Rows -All -Setting $setting).Count | Should -Be 0
    }

    It 'says that the proof keys were not compared when SharePoint could not read them, with the reason, and does not say that they match' {
        $fact = New-Fact -ProofKey @() -ProofKeyError 'the proof keys of SharePoint could not be read: the type was not found'
        $row = (Get-Rows -All -Fact $fact)[0]
        $row.Detail | Should -Not -Match 'proof key matches'
        $row.Detail | Should -Match 'proof key was not compared'
        $row.Detail | Should -Match 'the type was not found'
        $row.Detail | Should -Match 'discovery was reached'
    }

    It 'says that the proof key was not compared when one side has none, and does not say that it matches (<Name>)' -ForEach @(
        @{ Name = 'SharePoint holds none'; Fact = 'none'; Ep = 'key' }
        @{ Name = 'the Office Online Server publishes none'; Fact = 'key'; Ep = 'none' }
    ) {
        $fact = if ($Fact -eq 'none') { New-Fact -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = ''; Old = '' }) } else { New-Fact }
        $ep = if ($Ep -eq 'none') { New-Ep -Current '' -Old '' } else { New-Ep }
        $row = (Get-Rows -All -Fact $fact -Probe @((New-Probe -Endpoints @($ep))))[0]
        $row.Detail | Should -Not -Match 'proof key matches'
        $row.Detail | Should -Match 'proof key was not compared'
    }

    It 'does not say that the proof key was not compared when the check is turned off' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('ProofKeyMismatch') } }
        $row = (Get-Rows -All -Fact (New-Fact -ProofKey @() -ProofKeyError 'x') -Setting $setting)[0]
        $row.Detail | Should -Not -Match 'proof key'
    }

    It 'gives a NotChecked warning row, and not silence, when only the proof key is checked and it could not be compared (<Name>)' -ForEach @(
        @{ Name = 'SharePoint could not read the keys'; Case = 'error'; Detail = 'the type was not found'; Advice = 'reflection' }
        @{ Name = 'SharePoint holds none'; Case = 'sharepoint'; Detail = 'SharePoint holds no key'; Advice = 'Update-SPWOPIProofKey' }
        @{ Name = 'the Office Online Server publishes none'; Case = 'oos'; Detail = 'Office Online Server published no key'; Advice = 'Office Online Server farm' }
    ) {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        $fact = switch ($Case) {
            'error' { New-Fact -ProofKey @() -ProofKeyError 'the proof keys of SharePoint could not be read: the type was not found' }
            'sharepoint' { New-Fact -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = $script:url; Current = ''; Old = '' }) }
            'oos' { New-Fact }
        }
        $ep = if ($Case -eq 'oos') { New-Ep -Current '' -Old '' } else { New-Ep }
        $rows = Get-Rows -All -Fact $fact -Probe @((New-Probe -Endpoints @($ep))) -Setting $setting
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'NotChecked'
        $row.Target | Should -Be 'oos.contoso.com'
        $row.Server | Should -Be ''
        $row.IsInfo | Should -BeTrue
        @($row.PSObject.Properties.Name) | Should -Be $columns
        Get-Severity -Row $row | Should -Be 'warn'
        $row.Detail | Should -Match 'proof key was not compared'
        $row.Detail | Should -Match $Detail
        $row.Recommendation | Should -Match $Advice
        $row.Recommendation | Should -Match 'ProofKeyMismatch'
    }

    It 'says that SharePoint holds no key for this address when the key that it holds is for another address of the same Office Online Server' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        $fact = New-Fact -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = 'https://oos.contoso.com/other/discovery'; Current = $script:keyA; Old = '' })
        $rows = Get-Rows -All -Fact $fact -Setting $setting
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'SharePoint holds no key for this Office Online Server'
    }

    It 'gives a Verified row, and no NotChecked, when only the proof key is checked and it matches' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ZoneMismatch', 'OAuthOverHttp', 'ClassicAuthentication') } }
        $rows = Get-Rows -All -Setting $setting
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -MatchExactly '^The proof key matches \(AAAAAAAAAAAA\)\.$'
    }

    It 'does not add a NotChecked row for the proof key of an Office Online Server whose discovery was not reached, since DiscoveryUnreachable says it' {
        $fact = New-Fact -ProofKey @() -ProofKeyError 'the proof keys of SharePoint could not be read: the type was not found'
        $rows = Get-Rows -All -Fact $fact -Probe @((New-Probe -Endpoints @((New-Ep -Status 503))))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Count | Should -Be 0
        @($rows | Where-Object -FilterScript { $_.Check -eq 'DiscoveryUnreachable' }).Count | Should -Be 1
    }

    It 'gives a NotChecked warning row, and not silence, when no server reached the discovery and the check that reports it is turned off (<Name>)' -ForEach @(
        @{ Name = 'the proof key and the zone are checked'; Disabled = @('DiscoveryUnreachable'); Match = 'its proof key and its WOPI zone could not be checked'; Not = '' }
        @{ Name = 'only the proof key is checked'; Disabled = @('DiscoveryUnreachable', 'ZoneMismatch'); Match = 'its proof key could not be checked'; Not = 'zone' }
        @{ Name = 'only the zone is checked'; Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch'); Match = 'its WOPI zone could not be checked'; Not = 'proof key' }
    ) {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = $Disabled } }
        $rows = Get-Rows -All -Probe @((New-Probe -Endpoints @((New-Ep -Status 503)))) -Setting $setting
        $row = $rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }
        @($row).Count | Should -Be 1
        $row.Target | Should -Be 'oos.contoso.com'
        $row.IsInfo | Should -BeTrue
        Get-Severity -Row $row | Should -Be 'warn'
        $row.Detail | Should -Match 'No server reached the discovery'
        $row.Detail | Should -Match $Match
        if ($Not) { $row.Detail | Should -Not -Match $Not }
        $row.Recommendation | Should -Match 'DiscoveryUnreachable'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'DiscoveryUnreachable' }).Count | Should -Be 0
    }

    It 'says nothing for an Office Online Server whose discovery was not reached when nothing that needs it is checked, or when a server reached it' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch') } }
        @((Get-Rows -All -Probe @((New-Probe -Endpoints @((New-Ep -Status 503)))) -Setting $setting) | Where-Object -FilterScript { $_.Target -eq 'oos.contoso.com' }).Count | Should -Be 0
        $partial = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable') } }
        $probe = @((New-Probe -Server 'SRVWFE1'), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503))))
        @((Get-Rows -All -Probe $probe -Setting $partial) | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Count | Should -Be 0
    }

    It 'does not ask about the zone when SharePoint does not give it, even when no server reached the discovery and DiscoveryUnreachable is off' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Disabled = @('DiscoveryUnreachable', 'ProofKeyMismatch') } }
        @((Get-Rows -All -Fact (New-Fact -Zone '') -Probe @((New-Probe -Endpoints @((New-Ep -Status 503)))) -Setting $setting) | Where-Object -FilterScript { $_.Target -eq 'oos.contoso.com' }).Count | Should -Be 0
    }

    It 'says nothing about the zone when SharePoint does not give it or the discovery lists none' {
        (Get-Rows -All -Fact (New-Fact -Zone ''))[0].Detail | Should -Not -Match 'zone'
        (Get-Rows -All -Probe @((New-Probe -Endpoints @((New-Ep -Zones @())))))[0].Detail | Should -Not -Match 'zone'
    }

    It 'says that AllowOAuthOverHttp is on when it is, and the zone is not an HTTPS one (<Name>)' -ForEach @(
        @{ Name = 'on, HTTP zone'; OAuth = $true; Zone = 'internal-http'; Expected = 'AllowOAuthOverHttp is on' }
        @{ Name = 'off'; OAuth = $false; Zone = 'external-https'; Expected = 'AllowOAuthOverHttp is off' }
        @{ Name = 'off, HTTP zone'; OAuth = $false; Zone = 'internal-http'; Expected = 'AllowOAuthOverHttp is off' }
    ) {
        $row = (Get-Rows -All -Fact (New-Fact -OAuth $OAuth -Zone $Zone))[-1]
        $row.Target | Should -Be 'SharePoint'
        $row.Detail | Should -Match $Expected
    }

    It 'says nothing about AllowOAuthOverHttp when it is on and the zone is an HTTPS one (a finding), or not known' {
        $on = Get-Rows -All -Fact (New-Fact -OAuth $true)
        ($on | Where-Object -FilterScript { $_.Target -eq 'SharePoint' }).Detail | Should -Not -Match 'AllowOAuthOverHttp'
        $unknown = Get-Rows -All -Fact (New-Fact -OAuth $null -Zone 'internal-http')
        ($unknown | Where-Object -FilterScript { $_.Target -eq 'SharePoint' }).Detail | Should -Not -Match 'AllowOAuthOverHttp'
        $noZone = Get-Rows -All -Fact (New-Fact -OAuth $true -Zone '')
        ($noZone | Where-Object -FilterScript { $_.Target -eq 'SharePoint' }).Detail | Should -Not -Match 'AllowOAuthOverHttp'
    }

    It 'counts only the web applications that use claims, and not the ones that have a finding or an exception' {
        $apps = @([PSCustomObject]@{ Name = 'A'; Claims = $true }, [PSCustomObject]@{ Name = 'B'; Claims = $true }, [PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Get-Rows -All -Fact (New-Fact -WebApplications $apps)
        ($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'SharePoint' }).Detail | Should -Match '2 web applications use claims authentication'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'ClassicAuthentication' }).Count | Should -Be 1
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ClassicAuthentication'; Target = 'Legacy' }) } }
        $dropped = Get-Rows -All -Fact (New-Fact -WebApplications $apps) -Setting $setting
        ($dropped | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'SharePoint' }).Detail | Should -Match '2 web applications use claims authentication'
        $unknown = Get-Rows -All -Fact (New-Fact -WebApplications @([PSCustomObject]@{ Name = 'A'; Claims = $true }, [PSCustomObject]@{ Name = 'Unknown'; Claims = $null }))
        ($unknown | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'SharePoint' }).Detail | Should -Match '1 web application uses claims authentication'
        $classic = Get-Rows -All -Fact (New-Fact -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false }))
        ($classic | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'SharePoint' }).Detail | Should -Not -Match 'claims authentication'
    }

    It 'gives no settings row when nothing about the settings can be said' {
        $fact = New-Fact -OAuth $null -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        @((Get-Rows -All -Fact $fact) | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Target -eq 'SharePoint' }).Count | Should -Be 0
    }

    It 'lists the Verified rows after the failures and the warnings' {
        $fact = New-Fact -Zone 'internal-https' -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Get-Rows -All -Fact $fact -Probe @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC))))
        $order = @($rows | ForEach-Object -Process { if ($_.Check -eq 'Verified') { 'ok' } elseif ($_.IsInfo) { 'warn' } else { 'fail' } })
        $order | Should -Contain 'ok'
        $firstOk = [array]::IndexOf($order, 'ok')
        @($order[$firstOk..($order.Count - 1)] | Where-Object -FilterScript { $_ -ne 'ok' }).Count | Should -Be 0
        $order[0] | Should -Be 'fail'
    }

    It 'never shows more than a fingerprint of a key' {
        ((Get-Rows -All) | ForEach-Object -Process { $_.PSObject.Properties.Value -join '|' }) -join '|' | Should -Not -Match '1111111111|2222222222'
    }
}

Describe 'Get-SPSOfficeOnlineRow: nothing differs' {
    It 'gives no row when SharePoint and the Office Online Server agree' {
        (Get-Rows).Count | Should -Be 0
    }

    It 'gives no row for a farm with no WOPI binding, whatever else the facts say' {
        $fact = New-Fact -Bindings @() -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Classic'; Claims = $false })
        (Get-Rows -Fact $fact -Probe @((New-Probe -Endpoints @((New-Ep -Status 503))))).Count | Should -Be 0
    }

    It 'gives no row for no facts, and never throws (<Name>)' -ForEach @(
        @{ Name = 'no fact'; Fact = $null; Probe = @('x') }
        @{ Name = 'no probe'; Fact = 'x'; Probe = @() }
        @{ Name = 'null probe'; Fact = $null; Probe = $null }
        @{ Name = 'a fact with an error'; Fact = [PSCustomObject]@{ Bindings = @(1); Zone = 'external-https'; AllowOAuthOverHttp = $true; ProofKey = @(); ProofKeyError = ''; WebApplications = @(); Error = 'the farm is not reachable' }; Probe = @() }
    ) {
        $found = $null
        {
            $script:found = InModuleScope SPSWeather.Common -Parameters @{ F = $Fact; P = $Probe } {
                param($F, $P)
                @(Get-SPSOfficeOnlineRow -Farm 'CONTENT' -Setting (Get-SPSWeatherOfficeOnlineSetting -Config @{}) -Fact $F -Probe $P)
            }
        } | Should -Not -Throw
        @($script:found | Where-Object -FilterScript { $_ }).Count | Should -Be 0
    }

    It 'does not judge a server that could not be read' {
        $probe = @((New-Probe -Server 'SRVWFE1' -Read $false -Endpoints @()), (New-Probe -Server 'SRVWFE2'))
        (Get-Rows -Probe $probe).Count | Should -Be 0
    }
}

Describe 'Get-SPSOfficeOnlineRow: the discovery' {
    It 'DiscoveryUnreachable: is a failure for the server that cannot get it, with the reason (<Name>)' -ForEach @(
        @{ Name = 'no answer'; Endpoint = @{ Reached = $false; Status = 0; Valid = $false; Apps = 0; Error = 'The operation has timed out' }; Match = 'timed out' }
        @{ Name = 'an HTTP error'; Endpoint = @{ Status = 503; Valid = $false; Apps = 0 }; Match = 'HTTP 503' }
        @{ Name = 'not a discovery document'; Endpoint = @{ Valid = $false; Apps = 0 }; Match = 'not a discovery document' }
        @{ Name = 'no application'; Endpoint = @{ Apps = 0 }; Match = 'no application' }
    ) {
        $ep = New-Ep @Endpoint
        $rows = Get-Rows -Probe @((New-Probe -Server 'SRVWFE1'), (New-Probe -Server 'SRVWFE2' -Endpoints @($ep)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'DiscoveryUnreachable'
        $rows[0].Server | Should -Be 'SRVWFE2'
        $rows[0].Target | Should -Be 'oos.contoso.com'
        $rows[0].Detail | Should -Match $Match
        $rows[0].Detail | Should -Match 'oos\.contoso\.com'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'gives one row for each server and each Office Online Server that cannot be reached' {
        $other = 'https://oos2.contoso.com/hosting/discovery'
        $fact = New-Fact -Bindings @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 3 }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Zone = 'external-https'; Count = 3 }) -ProofKey @()
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Status 500), (New-Ep -Endpoint $other))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 500), (New-Ep -Endpoint $other -Status 404))))
        $rows = Get-Rows -Fact $fact -Probe $probe
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Target)" } | Sort-Object) | Should -Be @('SRVWFE1/oos.contoso.com', 'SRVWFE2/oos.contoso.com', 'SRVWFE2/oos2.contoso.com')
    }

    It 'does not look at the proof key or the zone of a discovery that could not be read' {
        $fact = New-Fact -Zone 'internal-https'
        $rows = Get-Rows -Fact $fact -Probe @((New-Probe -Endpoints @((New-Ep -Status 503 -Current 'x' -Zones @()))))
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('DiscoveryUnreachable')
    }
}

Describe 'Get-SPSOfficeOnlineRow: the proof key' {
    It 'ProofKeyMismatch: is a failure when the key that SharePoint holds is not the one that is published, with the fingerprints and not the keys' {
        $probe = @((New-Probe -Endpoints @((New-Ep -Current $script:keyC -Old $script:keyA))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Current $script:keyC -Old $script:keyA))))
        $rows = Get-Rows -Probe $probe
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ProofKeyMismatch'
        $rows[0].Server | Should -Be ''
        $rows[0].Target | Should -Be 'oos.contoso.com'
        $rows[0].Detail | Should -Match 'AAAAAAAAAAAA'
        $rows[0].Detail | Should -Match 'CCCCCCCCCCCC'
        $rows[0].Detail | Should -Not -Match 'AAAAAAAAAAAA1'
        $rows[0].Detail | Should -Not -Match 'CCCCCCCCCCCC3'
        $rows[0].Recommendation | Should -Match 'Update-SPWOPIProofKey -ServerName oos\.contoso\.com'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'says that SharePoint holds the previous key when it is the one that the Office Online Server publishes as its old key' {
        $rows = Get-Rows -Probe @((New-Probe -Endpoints @((New-Ep -Current $script:keyC -Old $script:keyA))))
        $rows[0].Detail | Should -Match 'previous key'
        $other = Get-Rows -Probe @((New-Probe -Endpoints @((New-Ep -Current $script:keyC -Old $script:keyB))))
        $other[0].Detail | Should -Not -Match 'previous key'
    }

    It 'compares the keys without regard to case' {
        (Get-Rows -Probe @((New-Probe -Endpoints @((New-Ep -Current $script:keyA.ToLowerInvariant()))))).Count | Should -Be 0
    }

    It 'is one row when the servers tested all get the same other key, and says so when they do not get the same key' {
        $same = Get-Rows -Probe @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Current $script:keyC))))
        $same.Count | Should -Be 1
        $differ = Get-Rows -Probe @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyA))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Current $script:keyC))))
        $differ.Count | Should -Be 1
        $differ[0].Check | Should -Be 'ProofKeyMismatch'
        $differ[0].Detail | Should -Match 'do not get the same key'
        $differ[0].Detail | Should -Match 'SRVWFE2'
    }

    It 'says nothing when it cannot compare (<Name>)' -ForEach @(
        @{ Name = 'no key stored for that server'; Fact = @{ ProofKey = @([PSCustomObject]@{ Server = 'another.contoso.com'; Endpoint = 'https://another.contoso.com/hosting/discovery'; Current = 'AAAA'; Old = '' }) }; Ep = @{} }
        @{ Name = 'the internal type was not found'; Fact = @{ ProofKey = @(); ProofKeyError = 'the type of the proof keys was not found' }; Ep = @{ Current = 'ZZZZ' } }
        @{ Name = 'the discovery has no proof key'; Fact = @{}; Ep = @{ Current = ''; Old = '' } }
        @{ Name = 'the keys could not be read, whatever was returned with the error'; Fact = @{ ProofKey = @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = 'https://oos.contoso.com/hosting/discovery'; Current = 'DDDD'; Old = '' }); ProofKeyError = 'the proof keys of SharePoint could not be read' }; Ep = @{} }
    ) {
        $fact = New-Fact @Fact
        (Get-Rows -Fact $fact -Probe @((New-Probe -Endpoints @((New-Ep @Ep))))).Count | Should -Be 0
    }

    It 'matches the endpoint without regard to case, and compares each Office Online Server with its own key' {
        $fact = New-Fact -Bindings @([PSCustomObject]@{ Server = 'oos.contoso.com'; Zone = 'external-https'; Count = 3 }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Zone = 'external-https'; Count = 3 }) -ProofKey @([PSCustomObject]@{ Server = 'oos.contoso.com'; Endpoint = 'HTTPS://OOS.contoso.com/hosting/discovery'; Current = $script:keyA; Old = '' }, [PSCustomObject]@{ Server = 'oos2.contoso.com'; Endpoint = 'https://oos2.contoso.com/hosting/discovery'; Current = $script:keyB; Old = '' })
        $probe = @((New-Probe -Endpoints @((New-Ep -Current $script:keyA), (New-Ep -Endpoint 'https://oos2.contoso.com/hosting/discovery' -Current $script:keyC))))
        $rows = Get-Rows -Fact $fact -Probe $probe
        $rows.Count | Should -Be 1
        $rows[0].Target | Should -Be 'oos2.contoso.com'
    }
}

Describe 'Get-SPSOfficeOnlineRow: the zone' {
    It 'ZoneMismatch: is a warning when the zone of SharePoint is not one that the Office Online Server answers for, and lists them' {
        $rows = Get-Rows -Fact (New-Fact -Zone 'internal-https')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ZoneMismatch'
        $rows[0].Server | Should -Be ''
        $rows[0].Target | Should -Be 'oos.contoso.com'
        $rows[0].Detail | Should -Match 'internal-https'
        $rows[0].Detail | Should -Match 'internal-http'
        $rows[0].Detail | Should -Match 'external-https'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'does not call it a mismatch for a zone that is in the list, whatever the case, or when it cannot tell' {
        (Get-Rows -Fact (New-Fact -Zone 'EXTERNAL-HTTPS')).Count | Should -Be 0
        (Get-Rows -Fact (New-Fact -Zone '')).Count | Should -Be 0
        (Get-Rows -Fact (New-Fact -Zone 'internal-https') -Probe @((New-Probe -Endpoints @((New-Ep -Zones @()))))).Count | Should -Be 0
    }

    It 'judges each server: one that gets the zone does not hide one that does not, and the row names the servers that do not' {
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Zones @('internal-http')))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Zones @('internal-https')))))
        $rows = Get-Rows -Fact (New-Fact -Zone 'internal-https') -Probe $probe
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'ZoneMismatch'
        $rows[0].Server | Should -Be ''
        $rows[0].Target | Should -Be 'oos.contoso.com'
        $rows[0].Detail | Should -Match 'SRVWFE1'
        $rows[0].Detail | Should -Match 'internal-http'
        $rows[0].Detail | Should -Not -Match 'SRVWFE2'
        $rows[0].Detail | Should -Match 'answers for internal-http when asked from SRVWFE1, not from every server tested\.$'
    }

    It 'names no server when none of the servers that read the zones gets the zone of SharePoint' {
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Zones @('internal-http')))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Zones @('external-http', 'internal-http')))))
        $rows = Get-Rows -Fact (New-Fact -Zone 'internal-https') -Probe $probe
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match 'external-http'
        $rows[0].Detail | Should -Not -Match 'SRVWFE'
        $rows[0].Detail | Should -Not -Match 'every server'
    }

    It 'leaves out a server whose discovery lists no zone: it says nothing, for or against' {
        $silent = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Zones @()))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Zones @('internal-https')))))
        (Get-Rows -Fact (New-Fact -Zone 'internal-https') -Probe $silent).Count | Should -Be 0
        $against = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Zones @()))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Zones @('internal-http')))))
        $rows = Get-Rows -Fact (New-Fact -Zone 'internal-https') -Probe $against
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'every server'
    }
}

Describe 'Get-SPSOfficeOnlineRow: the settings of SharePoint' {
    It 'OAuthOverHttp: is a warning when OAuth over HTTP is allowed while the WOPI zone is an HTTPS one' {
        $rows = Get-Rows -Fact (New-Fact -OAuth $true)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'OAuthOverHttp'
        $rows[0].Server | Should -Be ''
        $rows[0].Target | Should -Be 'AllowOAuthOverHttp'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'does not report OAuth over HTTP that is off, that is not known, or that a zone over HTTP needs (<Name>)' -ForEach @(
        @{ Name = 'off'; Fact = @{ OAuth = $false } }
        @{ Name = 'not known'; Fact = @{ OAuth = $null } }
        @{ Name = 'an HTTP zone'; Fact = @{ OAuth = $true; Zone = 'internal-http' } }
    ) {
        $fact = New-Fact @Fact
        (Get-Rows -Fact $fact -Probe @((New-Probe -Endpoints @((New-Ep -Zones @('internal-http', 'external-https', 'internal-https')))))).Count | Should -Be 0
    }

    It 'ClassicAuthentication: is a warning for each web application that does not use claims authentication' {
        $apps = @([PSCustomObject]@{ Name = 'SharePoint'; Claims = $true }, [PSCustomObject]@{ Name = 'Legacy'; Claims = $false }, [PSCustomObject]@{ Name = 'Old portal'; Claims = $false })
        $rows = Get-Rows -Fact (New-Fact -WebApplications $apps)
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('ClassicAuthentication')
        @($rows | ForEach-Object -Process { $_.Target } | Sort-Object) | Should -Be @('Legacy', 'Old portal')
        $rows[0].Server | Should -Be ''
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'says nothing of the settings of SharePoint when no server could read the discovery: they do not depend on it' {
        $apps = @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Get-Rows -Fact (New-Fact -OAuth $true -WebApplications $apps) -Probe @()
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('ClassicAuthentication', 'OAuthOverHttp')
    }
}

Describe 'Get-SPSOfficeOnlineRow: the setting' {
    It 'leaves out the checks that are disabled (<Check>)' -ForEach @(
        @{ Check = 'DiscoveryUnreachable' }, @{ Check = 'ProofKeyMismatch' }, @{ Check = 'ZoneMismatch' }, @{ Check = 'OAuthOverHttp' }, @{ Check = 'ClassicAuthentication' }
    ) {
        $fact = New-Fact -Zone 'internal-https' -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $probe = @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503 -Zones @()))))
        $all = Get-Rows -Fact $fact -Probe $probe
        @($all | ForEach-Object -Process { $_.Check } | Sort-Object -Unique) | Should -Be @('ClassicAuthentication', 'DiscoveryUnreachable', 'OAuthOverHttp', 'ProofKeyMismatch', 'ZoneMismatch')
        $rows = Get-Rows -Fact $fact -Probe $probe -Setting (Get-Setting -Config @{ OfficeOnline = @{ Disabled = @($Check) } })
        @($rows | Where-Object -FilterScript { $_.Check -eq $Check }).Count | Should -Be 0
        $rows.Count | Should -BeGreaterThan 0
    }

    It 'leaves out a row for an exception, by server, by target, or by both (<Name>)' -ForEach @(
        @{ Name = 'server'; Exception = @{ Check = 'DiscoveryUnreachable'; Server = 'srvwfe2' }; Left = 0 }
        @{ Name = 'target'; Exception = @{ Check = 'DiscoveryUnreachable'; Target = 'OOS.contoso.com' }; Left = 0 }
        @{ Name = 'server and target'; Exception = @{ Check = 'DiscoveryUnreachable'; Server = 'SRVWFE2'; Target = 'oos.contoso.com' }; Left = 0 }
        @{ Name = 'another server'; Exception = @{ Check = 'DiscoveryUnreachable'; Server = 'SRVWFE9' }; Left = 1 }
        @{ Name = 'another target'; Exception = @{ Check = 'DiscoveryUnreachable'; Target = 'other.contoso.com' }; Left = 1 }
        @{ Name = 'right target, wrong server'; Exception = @{ Check = 'DiscoveryUnreachable'; Target = 'oos.contoso.com'; Server = 'SRVWFE9' }; Left = 1 }
        @{ Name = 'another check'; Exception = @{ Check = 'ZoneMismatch'; Target = 'oos.contoso.com' }; Left = 1 }
    ) {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @($Exception) } }
        @($setting.Messages).Count | Should -Be 0
        $probe = @((New-Probe -Server 'SRVWFE1'), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503))))
        (Get-Rows -Probe $probe -Setting $setting).Count | Should -Be $Left
    }

    It 'matches an exception by the short name of the server, whether SharePoint lists its servers with their domain or not' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'DiscoveryUnreachable'; Server = 'srvwfe2' }) } }
        $probe = @((New-Probe -Server 'SRVWFE1'), (New-Probe -Server 'SRVWFE2.contoso.com' -Endpoints @((New-Ep -Status 503))))
        (Get-Rows -Probe $probe -Setting $setting).Count | Should -Be 0
    }

    It 'takes an exception on a web application, and one on a server does not touch a row of the farm' {
        $apps = @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false }, [PSCustomObject]@{ Name = 'Old portal'; Claims = $false })
        $byTarget = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ClassicAuthentication'; Target = 'legacy' }) } }
        $rows = Get-Rows -Fact (New-Fact -WebApplications $apps) -Setting $byTarget
        $rows.Count | Should -Be 1
        $rows[0].Target | Should -Be 'Old portal'
        $byServer = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'ClassicAuthentication'; Server = 'SRVWFE1' }) } }
        (Get-Rows -Fact (New-Fact -WebApplications $apps) -Setting $byServer).Count | Should -Be 2
    }

    It 'shows the reason of an exception nowhere in a row that is still reported' {
        $setting = Get-Setting -Config @{ OfficeOnline = @{ Exceptions = @(@{ Check = 'DiscoveryUnreachable'; Server = 'SRVOTHER'; Reason = 'maintenance' }) } }
        $rows = Get-Rows -Probe @((New-Probe -Endpoints @((New-Ep -Status 503)))) -Setting $setting
        ($rows[0].PSObject.Properties.Value -join '|') | Should -Not -Match 'maintenance'
    }
}

Describe 'Get-SPSOfficeOnlineRow: the shape of the rows' {
    It 'has the same columns, in the same order, in every row' {
        $fact = New-Fact -Zone 'internal-https' -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Get-Rows -Fact $fact -Probe @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Current $script:keyC))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503))))
        $rows.Count | Should -BeGreaterThan 4
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be $columns
            $row.Farm | Should -Be 'CONTENT'
            $row.Recommendation | Should -Not -BeNullOrEmpty
            $row.Detail | Should -Not -BeNullOrEmpty
        }
    }

    It 'lists the failures first, then the warnings, then by check, server and target' {
        $fact = New-Fact -Zone 'internal-https' -OAuth $true -WebApplications @([PSCustomObject]@{ Name = 'Legacy'; Claims = $false })
        $rows = Get-Rows -Fact $fact -Probe @((New-Probe -Server 'SRVWFE1' -Endpoints @((New-Ep -Status 503 -Zones @()))), (New-Probe -Server 'SRVWFE2' -Endpoints @((New-Ep -Status 503 -Zones @()))))
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)" }) | Should -Be @('DiscoveryUnreachable/SRVWFE1', 'DiscoveryUnreachable/SRVWFE2', 'ClassicAuthentication/', 'OAuthOverHttp/')
    }

    It 'never shows more than a fingerprint of a key' {
        $rows = Get-Rows -Probe @((New-Probe -Endpoints @((New-Ep -Current $script:keyC))))
        ($rows | ForEach-Object -Process { $_.PSObject.Properties.Value -join '|' }) -join '|' | Should -Not -Match '1111111111|3333333333'
    }
}
