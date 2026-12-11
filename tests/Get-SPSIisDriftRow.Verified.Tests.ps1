# Behavioural tests for the Verified rows of the IIS drift section (Get-SPSIisDriftRow, private, pure): a site that a server should host,
# that is in its IIS and that no check found anything about is said to be fine, so that a healthy site is counted as OK. The row only says
# what an enabled check judged, and a finding (even one that an exception drops) takes the row away. The names are neutral.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Bind {
        param([string]$Protocol = 'https', [string]$Ip = '', [int]$Port = 443, [string]$HostName = 'portal.contoso.com', [string]$Thumbprint = 'AAAA')
        [PSCustomObject]@{ Protocol = $Protocol; Ip = $Ip; Port = $Port; Host = $HostName; Thumbprint = $(if ($Protocol -eq 'https') { $Thumbprint } else { '' }); SslFlags = 0 }
    }
    function script:New-Want {
        param([string]$Name = 'SharePoint - 80', [string]$Kind = 'WebApplication', [string]$Pool = 'SharePoint - 80', $Bindings = $null)
        if ($null -eq $Bindings) { $Bindings = @((New-Bind -Protocol 'http' -Port 80), (New-Bind)) }
        [PSCustomObject]@{ Name = $Name; Kind = $Kind; Pool = $Pool; Bindings = @($Bindings) }
    }
    function script:New-Site {
        param([string]$Name = 'SharePoint - 80', [string]$State = 'Started', [string]$Pool = 'SharePoint - 80', $Bindings = $null, [int]$Id = 100)
        if ($null -eq $Bindings) { $Bindings = @((New-Bind -Protocol 'http' -Port 80), (New-Bind)) }
        [PSCustomObject]@{ Name = $Name; Id = $Id; State = $State; Pool = $Pool; Bindings = @($Bindings) }
    }
    function script:New-Srv {
        param([string]$Name = 'SRVWFE1', [bool]$Web = $true, [bool]$Admin = $false, $Sites = $null, [bool]$Read = $true)
        if ($null -eq $Sites) { $Sites = @((New-Site)) }
        [PSCustomObject]@{ Name = $Name; WebApplicationOnline = $Web; CentralAdministrationOnline = $Admin; Read = $Read; Sites = @($Sites) }
    }
    function script:Get-Setting { param($Config = @{}) Get-SPSWeatherIisDriftSetting -Config $Config }
    function script:Get-Rows {
        param($Want = @((New-Want)), $Servers = @((New-Srv)), $Setting = $null)
        if ($null -eq $Setting) { $Setting = Get-Setting }
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'CONTENT'; Setting = $Setting; Expected = @($Want); Server = @($Servers) } } {
            param($A)
            @(Get-SPSIisDriftRow @A)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    # The Server/Site of the Verified rows, in the order they come
    function script:Get-FineKey { param($Rows) @($Rows | Where-Object -FilterScript { $_.Check -eq 'Verified' } | ForEach-Object -Process { "$($_.Server)/$($_.Site)" }) }
    function script:Get-Disabled { param([string[]]$Check) Get-Setting -Config @{ IisDrift = @{ Disabled = @($Check) } } }
    function script:Get-Excepting { param($Exception) Get-Setting -Config @{ IisDrift = @{ Exceptions = @($Exception) } } }

    $script:bindings = 'http *:80:portal.contoso.com; https *:443:portal.contoso.com'
    $script:columns = @('Farm', 'Server', 'Check', 'Site', 'Detail', 'Recommendation', 'IsInfo')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisDriftRow: the Verified row of a site that is fine' {
    It 'says in one sentence what was checked and found fine' {
        $rows = Get-Rows
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly "The site is in IIS, its 2 bindings are the ones SharePoint expects ($script:bindings), and its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'has the columns of the other rows, in the same order, and the values of a row that is fine' {
        $row = (Get-Rows)[0]
        @($row.PSObject.Properties.Name) | Should -Be $columns
        $row.Farm | Should -Be 'CONTENT'
        $row.Server | Should -Be 'SRVWFE1'
        $row.Check | Should -Be 'Verified'
        $row.Site | Should -Be 'SharePoint - 80'
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -BeExactly ''
        $row.Recommendation | Should -BeOfType [string]
    }

    It 'is counted as ok by the severity model of the dashboard and the email' {
        Get-Severity -Row (Get-Rows)[0] | Should -Be 'ok'
    }

    It 'writes the site as IIS names it, whatever the case of the expected name' {
        $rows = Get-Rows -Want @((New-Want -Name 'sharepoint - 80')) -Servers @((New-Srv -Sites @((New-Site -Name 'SharePoint - 80'))))
        $rows[0].Site | Should -BeExactly 'SharePoint - 80'
    }

    It 'says a binding in the singular, and no binding when SharePoint expects none' {
        $one = Get-Rows -Want @((New-Want -Bindings @((New-Bind)))) -Servers @((New-Srv -Sites @((New-Site -Bindings @((New-Bind))))))
        $one[0].Detail | Should -BeExactly "The site is in IIS, its binding is the one SharePoint expects (https *:443:portal.contoso.com), and its application pool is 'SharePoint - 80', the one of the web application."
        $none = Get-Rows -Want @((New-Want -Bindings @())) -Servers @((New-Srv -Sites @((New-Site -Bindings @()))))
        $none[0].Detail | Should -Match 'it has no binding, which is what SharePoint expects'
    }

    It 'says the pool as IIS has it when only its case differs, and does not mention a pool that SharePoint does not give' {
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site -Pool 'sharepoint - 80'))))
        $rows[0].Detail | Should -CMatch "application pool is 'sharepoint - 80'"
        $none = Get-Rows -Want @((New-Want -Pool '')) -Servers @((New-Srv -Sites @((New-Site -Pool 'Anything'))))
        $none[0].Detail | Should -BeExactly "The site is in IIS and its 2 bindings are the ones SharePoint expects ($script:bindings)."
    }

    It 'does not look at the state of the site, nor at its other protocols' {
        $net = [PSCustomObject]@{ Protocol = 'net.tcp'; Ip = ''; Port = 32845; Host = ''; Thumbprint = ''; SslFlags = 0 }
        $site = New-Site -State 'Stopped' -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind), $net)
        $rows = Get-Rows -Servers @((New-Srv -Sites @($site)))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'net\.tcp'
    }

    It 'is written for Central Administration on the servers that host it, with its own pool' {
        $wants = @((New-Want), (New-Want -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Pool 'PoolAdmin' -Bindings @((New-Bind -HostName 'admin.contoso.com'))))
        $admin = New-Site -Name 'SharePoint Central Administration v4' -Pool 'PoolAdmin' -Id 200 -Bindings @((New-Bind -HostName 'admin.contoso.com'))
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Name 'SRVAPP1' -Web $false -Admin $true -Sites @($admin)), (New-Srv -Name 'SRVWFE1'))
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVAPP1/SharePoint Central Administration v4', 'SRVWFE1/SharePoint - 80')
        $rows[0].Detail | Should -Match "pool is 'PoolAdmin'"
    }
}

Describe 'Get-SPSIisDriftRow: one Verified row for each server and site' {
    It 'gives one row for each of 2 servers and 2 sites, unique by Server, Check and Site' {
        $wants = @((New-Want), (New-Want -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Bindings @((New-Bind -HostName 'portal2.contoso.com'))))
        $sites = @((New-Site), (New-Site -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Id 101 -Bindings @((New-Bind -HostName 'portal2.contoso.com'))))
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Name 'SRVWFE2' -Sites $sites), (New-Srv -Name 'SRVWFE1' -Sites $sites))
        @($rows).Count | Should -Be 4
        @($rows | ForEach-Object -Process { "$($_.Server)|$($_.Check)|$($_.Site)" } | Select-Object -Unique).Count | Should -Be 4
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE1/SharePoint - 80', 'SRVWFE1/SharePoint - Portal', 'SRVWFE2/SharePoint - 80', 'SRVWFE2/SharePoint - Portal')
    }

    It 'gives one row when the same expected site is given twice' {
        $rows = Get-Rows -Want @((New-Want), (New-Want)) -Servers @((New-Srv))
        @($rows).Count | Should -Be 1
    }

    It 'gives none to a server that should not host the site, nor to a site that SharePoint does not manage' {
        $other = New-Site -Name 'Contoso Tool' -Id 400 -Pool 'PoolTool' -Bindings @((New-Bind -Protocol 'http' -Port 8081 -HostName 'tool.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site), $other)), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site))), (New-Srv -Name 'SRVAPP2' -Web $false -Sites @()))
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE1/SharePoint - 80')
        @($rows | Where-Object -FilterScript { $_.Check -eq 'UnexpectedSite' }).Count | Should -Be 1
    }

    It 'gives none for Central Administration to a server that does not host it' {
        $wants = @((New-Want -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Pool 'PoolAdmin'))
        $admin = New-Site -Name 'SharePoint Central Administration v4' -Pool 'PoolAdmin' -Id 200
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Name 'SRVWFE1' -Sites @($admin)))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 0
    }

    It 'gives none to a server that could not be read, and judges the others' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Read $false), (New-Srv -Name 'SRVWFE2'))
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80')
    }

    It 'gives none to a site that is not in IIS (it is a failure, not a pass)' {
        $rows = Get-Rows -Servers @((New-Srv -Sites @()))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'MissingSite'
    }

    It 'gives no row at all with no expected site or no server' {
        $none = InModuleScope SPSWeather.Common -Parameters @{ W = @(); S = @([PSCustomObject]@{ Name = 'SRVWFE1'; WebApplicationOnline = $true; Read = $true; Sites = @() }) } {
            param($W, $S)
            @(Get-SPSIisDriftRow -Farm 'CONTENT' -Setting (Get-SPSWeatherIisDriftSetting -Config @{}) -Expected $W -Server $S)
        }
        @($none | Where-Object -FilterScript { $_ }).Count | Should -Be 0
        $empty = Get-Rows -Servers @()
        @($empty).Count | Should -Be 0
    }
}

Describe 'Get-SPSIisDriftRow: a finding takes the Verified row of its site away' {
    BeforeAll {
        # Two sites on three servers; the case changes the first site of SRVWFE1 only
        function script:Get-Farm {
            param([scriptblock]$Change)
            $portal = { New-Site -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Id 101 -Bindings @((New-Bind -HostName 'portal2.contoso.com')) }
            $wants = @((New-Want), (New-Want -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Bindings @((New-Bind -HostName 'portal2.contoso.com'))))
            $first = & $Change
            $servers = @((New-Srv -Name 'SRVWFE1' -Sites @($first, (& $portal))), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site), (& $portal))), (New-Srv -Name 'SRVWFE3' -Sites @((New-Site), (& $portal))))
            @{ Want = $wants; Servers = $servers }
        }
        $script:others = @('SRVWFE1/SharePoint - Portal', 'SRVWFE2/SharePoint - 80', 'SRVWFE2/SharePoint - Portal', 'SRVWFE3/SharePoint - 80', 'SRVWFE3/SharePoint - Portal')
    }

    It '<Check>: no Verified row for the site that has it, and the others keep theirs' -ForEach @(
        @{ Check = 'MissingBinding'; Change = { New-Site -Bindings @((New-Bind)) } }
        @{ Check = 'UnknownBinding'; Change = { New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName '')) } }
        @{ Check = 'PoolMismatch'; Change = { New-Site -Pool 'Other' } }
        @{ Check = 'ServerDifference'; Change = { New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind -Thumbprint 'BBBB')) } }
    ) {
        $farm = Get-Farm -Change $Change
        $rows = Get-Rows -Want $farm.Want -Servers $farm.Servers
        @($rows | Where-Object -FilterScript { $_.Check -eq $Check -and $_.Server -eq 'SRVWFE1' -and $_.Site -eq 'SharePoint - 80' }).Count | Should -Be 1
        @(Get-FineKey -Rows $rows) | Should -Be $others
    }

    It 'AmbiguousBinding (failure): no Verified row for either site that answers the same binding' {
        $farm = Get-Farm -Change { New-Site }
        $clash = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Ip '*' -Thumbprint 'CCCC'))
        $farm.Servers[0].Sites = @($farm.Servers[0].Sites) + $clash
        $rows = Get-Rows -Want $farm.Want -Servers $farm.Servers
        @($rows | Where-Object -FilterScript { $_.Check -eq 'AmbiguousBinding' }).Count | Should -Be 2
        @(Get-FineKey -Rows $rows) | Should -Be $others
    }

    It 'AmbiguousBinding (warning): no Verified row for the site that answers any host header, and the SharePoint site keeps its own' {
        $farm = Get-Farm -Change { New-Site }
        $default = New-Site -Name 'Default Web Site' -Id 1 -Pool 'DefaultAppPool' -Bindings @((New-Bind -Ip '*' -HostName '' -Thumbprint 'DDDD'))
        $farm.Servers[0].Sites = @($farm.Servers[0].Sites) + $default
        $rows = Get-Rows -Want $farm.Want -Servers $farm.Servers
        @($rows | Where-Object -FilterScript { $_.Check -eq 'AmbiguousBinding' -and $_.Site -eq 'Default Web Site' }).Count | Should -Be 1
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq 'Default Web Site' }).Count | Should -Be 0
        (Get-FineKey -Rows $rows) -contains 'SRVWFE1/SharePoint - 80' | Should -BeTrue
    }

    It 'MissingSite: nothing is said of a site that is not in IIS, and the other sites of the server are still verified' {
        $farm = Get-Farm -Change { $null }
        $farm.Servers[0].Sites = @($farm.Servers[0].Sites | Where-Object -FilterScript { $_.Name -ne 'SharePoint - 80' })
        $rows = Get-Rows -Want $farm.Want -Servers $farm.Servers
        @($rows | Where-Object -FilterScript { $_.Check -eq 'MissingSite' }).Count | Should -Be 1
        @(Get-FineKey -Rows $rows) | Should -Be $others
    }

    It 'does not let a finding of another server or another site take the row away' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'Other'))), (New-Srv -Name 'SRVWFE2'))
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80')
    }
}

Describe 'Get-SPSIisDriftRow: an exception drops the finding and the Verified row alike' {
    BeforeAll {
        function script:Get-ExceptedRows {
            param($Exception, $Site)
            Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @($Site)), (New-Srv -Name 'SRVWFE2')) -Setting (Get-Excepting -Exception $Exception)
        }
    }

    It '<Name>: the finding is gone and the site is not said to be fine, which is a deliberate difference and not a pass' -ForEach @(
        @{ Name = 'MissingBinding by site'; Exception = @{ Check = 'MissingBinding'; Site = 'SharePoint - 80' }; Site = { New-Site -Bindings @((New-Bind)) } }
        @{ Name = 'MissingBinding by binding'; Exception = @{ Check = 'MissingBinding'; Binding = '*:80:portal.contoso.com' }; Site = { New-Site -Bindings @((New-Bind)) } }
        @{ Name = 'UnknownBinding by server'; Exception = @{ Check = 'UnknownBinding'; Server = 'srvwfe1' }; Site = { New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName '')) } }
        @{ Name = 'UnknownBinding by binding'; Exception = @{ Check = 'UnknownBinding'; Binding = '*:8081:' }; Site = { New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName '')) } }
        @{ Name = 'PoolMismatch by server'; Exception = @{ Check = 'PoolMismatch'; Server = 'SRVWFE1' }; Site = { New-Site -Pool 'Other' } }
        @{ Name = 'PoolMismatch by site and server'; Exception = @{ Check = 'PoolMismatch'; Site = 'SharePoint - 80'; Server = 'SRVWFE1' }; Site = { New-Site -Pool 'Other' } }
    ) {
        $rows = Get-ExceptedRows -Exception $Exception -Site (& $Site)
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80')
    }

    It 'AmbiguousBinding by binding: the finding is gone and neither site is said to be fine' {
        $clash = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Ip '*' -Thumbprint 'CCCC'))
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site), $clash)), (New-Srv -Name 'SRVWFE2')) -Setting (Get-Excepting -Exception @{ Check = 'AmbiguousBinding'; Binding = ':443:portal.contoso.com' })
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80')
    }

    It 'ServerDifference by binding: the finding is gone and the server that differs is not said to be fine' {
        $diff = New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind -Thumbprint 'BBBB'))
        $setting = Get-Excepting -Exception @{ Check = 'ServerDifference'; Binding = '*:443:portal.contoso.com' }
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @($diff)), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3')) -Setting $setting
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80', 'SRVWFE3/SharePoint - 80')
    }

    It 'an exception that does not match leaves the finding, and still no Verified row' {
        $rows = Get-ExceptedRows -Exception @{ Check = 'PoolMismatch'; Server = 'SRVOTHER' } -Site (New-Site -Pool 'Other')
        @($rows | Where-Object -FilterScript { $_.Check -eq 'PoolMismatch' }).Count | Should -Be 1
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE2/SharePoint - 80')
    }

    It 'an exception on a check does not stop a site that has no finding of it from being verified' {
        $rows = Get-ExceptedRows -Exception @{ Check = 'PoolMismatch' } -Site (New-Site)
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE1/SharePoint - 80', 'SRVWFE2/SharePoint - 80')
    }
}

Describe 'Get-SPSIisDriftRow: a check that is turned off says nothing' {
    It 'MissingSite disabled: the row does not say that the site is in IIS' {
        $rows = Get-Rows -Setting (Get-Disabled -Check 'MissingSite')
        $rows[0].Detail | Should -BeExactly "Its 2 bindings are the ones SharePoint expects ($script:bindings) and its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'MissingBinding disabled: the row does not say that the bindings are the expected ones' {
        $rows = Get-Rows -Setting (Get-Disabled -Check 'MissingBinding')
        $rows[0].Detail | Should -BeExactly "The site is in IIS and its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'UnknownBinding disabled: the row does not say that the bindings are the expected ones' {
        $rows = Get-Rows -Setting (Get-Disabled -Check 'UnknownBinding')
        $rows[0].Detail | Should -BeExactly "The site is in IIS and its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'PoolMismatch disabled: the row does not say anything of the pool' {
        $rows = Get-Rows -Setting (Get-Disabled -Check 'PoolMismatch')
        $rows[0].Detail | Should -BeExactly "The site is in IIS and its 2 bindings are the ones SharePoint expects ($script:bindings)."
    }

    It 'both binding checks disabled: only the site and its pool are said' {
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingBinding', 'UnknownBinding'))
        $rows[0].Detail | Should -BeExactly "The site is in IIS and its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'only one statement left: it is said alone' {
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingSite', 'MissingBinding', 'PoolMismatch'))
        @($rows).Count | Should -Be 0
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingSite', 'PoolMismatch', 'UnknownBinding'))
        @($rows).Count | Should -Be 0
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingBinding', 'UnknownBinding', 'PoolMismatch'))
        $rows[0].Detail | Should -BeExactly 'The site is in IIS.'
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingSite', 'MissingBinding', 'UnknownBinding'))
        $rows[0].Detail | Should -BeExactly "Its application pool is 'SharePoint - 80', the one of the web application."
    }

    It 'the four checks disabled: no row at all, since no enabled check judged the site' {
        $rows = Get-Rows -Setting (Get-Disabled -Check @('MissingSite', 'MissingBinding', 'UnknownBinding', 'PoolMismatch'))
        @($rows).Count | Should -Be 0
    }

    It 'never says fine what a disabled check would have reported (<Name>)' -ForEach @(
        @{ Name = 'a pool that differs'; Disabled = 'PoolMismatch'; Site = { New-Site -Pool 'Other' }; Forbidden = 'pool|Other' }
        @{ Name = 'a binding that only IIS has'; Disabled = 'UnknownBinding'; Site = { New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80), (New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName '')) }; Forbidden = 'binding|8081' }
        @{ Name = 'a binding that only SharePoint has'; Disabled = 'MissingBinding'; Site = { New-Site -Bindings @((New-Bind)) }; Forbidden = 'binding' }
    ) {
        $rows = Get-Rows -Servers @((New-Srv -Sites @((& $Site)))) -Setting (Get-Disabled -Check $Disabled)
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match $Forbidden
    }

    It 'a site that is not in IIS gets no row when MissingSite is disabled' {
        $rows = Get-Rows -Servers @((New-Srv -Sites @())) -Setting (Get-Disabled -Check 'MissingSite')
        @($rows).Count | Should -Be 0
    }

    It 'a check that is turned off raises no finding, so the other statements are still made when it is AmbiguousBinding or ServerDifference' {
        $clash = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Ip '*' -Thumbprint 'CCCC'))
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site), $clash))) -Setting (Get-Disabled -Check 'AmbiguousBinding')
        @(Get-FineKey -Rows $rows) | Should -Be @('SRVWFE1/SharePoint - 80')
        $rows[0].Detail | Should -Not -Match 'ambig|same binding|certificate'
    }
}

Describe 'Get-SPSIisDriftRow: the order of the rows' {
    It 'lists the failures first, then the warnings, then the Verified rows, each by server and site' {
        $wants = @((New-Want), (New-Want -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Bindings @((New-Bind -HostName 'portal2.contoso.com'))))
        $portal = New-Site -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Id 101 -Bindings @((New-Bind -HostName 'portal2.contoso.com'))
        $servers = @(
            (New-Srv -Name 'SRVWFE4' -Sites @((New-Site), $portal))
            (New-Srv -Name 'SRVWFE3' -Sites @((New-Site -Pool 'Other'), $portal))
            (New-Srv -Name 'SRVWFE2' -Sites @($portal))
            (New-Srv -Name 'SRVWFE1' -Sites @((New-Site), $portal))
            (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site)))
        )
        $rows = Get-Rows -Want $wants -Servers $servers
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)/$($_.Site)" }) | Should -Be @(
            'MissingSite/SRVWFE2/SharePoint - 80'
            'UnexpectedSite/SRVAPP1/SharePoint - 80'
            'PoolMismatch/SRVWFE3/SharePoint - 80'
            'Verified/SRVWFE1/SharePoint - 80'
            'Verified/SRVWFE1/SharePoint - Portal'
            'Verified/SRVWFE2/SharePoint - Portal'
            'Verified/SRVWFE3/SharePoint - Portal'
            'Verified/SRVWFE4/SharePoint - 80'
            'Verified/SRVWFE4/SharePoint - Portal'
        )
        @($rows | ForEach-Object -Process { Get-Severity -Row $_ } | Select-Object -Unique) | Should -Be @('fail', 'warn', 'ok')
    }

    It 'gives the same rows in the same order whatever the order of the servers' {
        $a = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3'))
        $b = Get-Rows -Servers @((New-Srv -Name 'SRVWFE3'), (New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'))
        @($a | ForEach-Object -Process { $_.Server }) | Should -Be @($b | ForEach-Object -Process { $_.Server })
    }

    It 'gives the same columns to the Verified rows and to the rows of the findings' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @()), (New-Srv -Name 'SRVWFE2'))
        @($rows).Count | Should -Be 2
        foreach ($row in $rows) { @($row.PSObject.Properties.Name) | Should -Be $columns }
    }
}
