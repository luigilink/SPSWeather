# Behavioural tests for the judgement of the IIS configuration of a farm (#138): Get-SPSIisDriftRow (private, pure). The facts are the
# ones that the readers hand over: what SharePoint expects (Expected) and, for each server, its role and the sites of its IIS (Server).
# The names are neutral. The shapes follow what a Subscription Edition lab farm shows: a site that is host-named and secure has an empty
# address (':443:host'), the site of a web application has the same name on every server, and the certificate of the SharePoint Web
# Services site is not the same on each server. A site that is fine gives a Verified row (the tests of those rows are in
# Get-SPSIisDriftRow.Verified.Tests.ps1); here they are told apart from the findings by Get-Findings and Get-Fine.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Bind {
        param([string]$Protocol = 'https', [string]$Ip = '', [int]$Port = 443, [string]$HostName = 'intranet.contoso.com', [string]$Thumbprint = 'AAAA', [int]$SslFlags = 85)
        [PSCustomObject]@{ Protocol = $Protocol; Ip = $Ip; Port = $Port; Host = $HostName; Thumbprint = $(if ($Protocol -eq 'https') { $Thumbprint } else { '' }); SslFlags = $(if ($Protocol -eq 'https') { $SslFlags } else { 0 }) }
    }
    # What SharePoint expects of a site: the same binding shape, without a certificate
    function script:New-Want {
        param([string]$Name = 'SharePoint - Intranet', [string]$Kind = 'WebApplication', [string]$Pool = 'PoolIntranet', $Bindings = $null)
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
        [PSCustomObject]@{ Name = $Name; Kind = $Kind; Pool = $Pool; Bindings = @($Bindings) }
    }
    function script:New-Site {
        param([string]$Name = 'SharePoint - Intranet', [string]$State = 'Started', [string]$Pool = 'PoolIntranet', $Bindings = $null, [int]$Id = 100)
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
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
    function script:Get-Findings { param($Rows) , @($Rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
    function script:Get-Fine { param($Rows) , @($Rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }) }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    $script:columns = @('Farm', 'Server', 'Check', 'Site', 'Detail', 'Recommendation', 'IsInfo')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisDriftRow: nothing differs' {
    It 'gives no finding, and a Verified row for each server, when SharePoint and IIS agree on every server' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows).Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.Server }) | Should -Be @('SRVWFE1', 'SRVWFE2')
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('Verified')
    }

    It 'gives no row for no facts, and never throws (<Name>)' -ForEach @(
        @{ Name = 'no expected site'; Want = @(); Servers = @('x') }
        @{ Name = 'no server'; Want = @('x'); Servers = @() }
        @{ Name = 'null expected'; Want = $null; Servers = $null }
    ) {
        $found = $null
        {
            $script:found = InModuleScope SPSWeather.Common -Parameters @{ W = $Want; S = $Servers } {
                param($W, $S)
                @(Get-SPSIisDriftRow -Farm 'CONTENT' -Setting (Get-SPSWeatherIisDriftSetting -Config @{}) -Expected $W -Server $S)
            }
        } | Should -Not -Throw
        @($script:found | Where-Object -FilterScript { $_ }).Count | Should -Be 0
    }

    It 'treats an empty address and * as the same address, and ignores the case of a host name and of a name' {
        $want = New-Want -Name 'SharePoint - Intranet' -Bindings @((New-Bind -Ip '' -HostName 'Intranet.Contoso.com'))
        $site = New-Site -Name 'sharepoint - intranet' -Bindings @((New-Bind -Ip '*' -HostName 'intranet.contoso.com'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site)))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        (Get-Fine -Rows $rows).Count | Should -Be 1
    }

    It 'does not look at the other protocols of a site, nor at its state' {
        $site = New-Site -State 'Stopped' -Bindings @((New-Bind), [PSCustomObject]@{ Protocol = 'net.tcp'; Ip = ''; Port = 32845; Host = ''; Thumbprint = ''; SslFlags = 0 })
        $rows = Get-Rows -Servers @((New-Srv -Sites @($site)))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        (Get-Fine -Rows $rows).Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'net\.tcp'
    }

    It 'does not judge a server that could not be read, and does not say that it is fine' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Read $false -Sites @()), (New-Srv -Name 'SRVWFE2'))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows | ForEach-Object -Process { $_.Server }) | Should -Be @('SRVWFE2')
    }
}

Describe 'Get-SPSIisDriftRow: a server that should host the web application' {
    It 'MissingSite: is a failure when the site is not in IIS' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @()))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'MissingSite'
        $rows[0].Server | Should -Be 'SRVWFE1'
        $rows[0].Site | Should -Be 'SharePoint - Intranet'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'writes a binding in its normal form, whatever the way it was given: lower case, and * for no address' {
        $want = New-Want -Bindings @((New-Bind -Ip '' -HostName 'Intranet.Contoso.com'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @((New-Site -Bindings @()))))
        $rows[0].Check | Should -Be 'MissingBinding'
        $rows[0].Detail | Should -CMatch 'https \*:443:intranet\.contoso\.com'
    }

    It 'MissingBinding: is a failure when a binding of SharePoint is not in the site, and lists it' {
        $want = New-Want -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 80 -HostName 'intranet.contoso.com'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @((New-Site -Bindings @((New-Bind))))))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'MissingBinding'
        $rows[0].Detail | Should -Match 'http \*:80:intranet\.contoso\.com'
        $rows[0].Detail | Should -Not -Match 'https'
        $rows[0].IsInfo | Should -BeFalse
    }

    It 'UnknownBinding: is a warning when IIS has a binding that SharePoint does not know, and lists it' {
        $site = New-Site -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName ''))
        $rows = Get-Rows -Servers @((New-Srv -Sites @($site)))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'UnknownBinding'
        $rows[0].Detail | Should -Match 'http \*:8081:'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'PoolMismatch: is a warning when the pool of the site is not the one of the web application, whatever the case' {
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site -Pool 'SomeOtherPool'))))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolMismatch'
        $rows[0].Detail | Should -Match 'SomeOtherPool'
        $rows[0].Detail | Should -Match 'PoolIntranet'
        Get-Severity -Row $rows[0] | Should -Be 'warn'
        $same = Get-Rows -Servers @((New-Srv -Sites @((New-Site -Pool 'poolintranet'))))
        (Get-Findings -Rows $same).Count | Should -Be 0
        (Get-Fine -Rows $same).Count | Should -Be 1
    }

    It 'does not check the pool when SharePoint does not give one, and does not say that it is fine' {
        $want = New-Want -Pool ''
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @((New-Site -Pool 'Anything'))))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Not -Match 'pool'
    }

    It 'gives one row for each check, server and site, whatever the number of bindings' {
        $want = New-Want -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 80), (New-Bind -Protocol 'http' -Port 81))
        $site = New-Site -Bindings @((New-Bind -Protocol 'http' -Port 90), (New-Bind -Protocol 'http' -Port 91), (New-Bind -Protocol 'http' -Port 92))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site)))
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('MissingBinding', 'UnknownBinding')
    }

    It 'reports a site for each web application and for Central Administration alike' {
        $wants = @((New-Want -Name 'SharePoint - Intranet'), (New-Want -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Pool 'PoolAdmin' -Bindings @((New-Bind -HostName 'admin.contoso.com'))))
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Admin $true -Sites @((New-Site))))
        @($rows).Count | Should -Be 2
        $rows[0].Check | Should -Be 'MissingSite'
        $rows[0].Site | Should -Be 'SharePoint Central Administration v4'
        $rows[1].Check | Should -Be 'Verified'
        $rows[1].Site | Should -Be 'SharePoint - Intranet'
    }
}

Describe 'Get-SPSIisDriftRow: a server that does not host the web application (MinRole)' {
    It 'says nothing when it has no site (an application server, a search server, a cache server)' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @()))
        @($rows | ForEach-Object -Process { $_.Server }) | Should -Be @('SRVWFE1')
    }

    It 'UnexpectedSite: is a warning when it has the site, and says nothing about its bindings or its pool' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site -Pool 'Other' -Bindings @((New-Bind -Port 8443))))))
        (Get-Findings -Rows $rows).Count | Should -Be 1
        (Get-Fine -Rows $rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'UnexpectedSite'
        $rows[0].Server | Should -Be 'SRVAPP1'
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'follows the service instance, not the name of a role: a server that hosts it is expected whatever it is called' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVSEARCH1' -Web $true -Sites @()))
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('MissingSite')
    }

    It 'expects Central Administration only where its service instance is online' {
        $wants = @((New-Want -Name 'SharePoint - Intranet'), (New-Want -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Pool 'PoolAdmin' -Bindings @((New-Bind -HostName 'admin.contoso.com'))))
        $admin = New-Site -Name 'SharePoint Central Administration v4' -Pool 'PoolAdmin' -Id 200 -Bindings @((New-Bind -HostName 'admin.contoso.com'))
        $good = Get-Rows -Want $wants -Servers @((New-Srv -Name 'SRVAPP1' -Web $false -Admin $true -Sites @($admin)), (New-Srv -Name 'SRVWFE1'))
        (Get-Findings -Rows $good).Count | Should -Be 0
        @($good | ForEach-Object -Process { "$($_.Server)/$($_.Site)" }) | Should -Be @('SRVAPP1/SharePoint Central Administration v4', 'SRVWFE1/SharePoint - Intranet')
        $leftover = Get-Rows -Want $wants -Servers @((New-Srv -Name 'SRVAPP1' -Web $false -Admin $true -Sites @($admin)), (New-Srv -Name 'SRVWFE1' -Sites @((New-Site), $admin)))
        (Get-Findings -Rows $leftover).Count | Should -Be 1
        (Get-Fine -Rows $leftover).Count | Should -Be 2
        $leftover[0].Check | Should -Be 'UnexpectedSite'
        $leftover[0].Server | Should -Be 'SRVWFE1'
        $leftover[0].Site | Should -Be 'SharePoint Central Administration v4'
    }

    It 'does not compare the bindings of a site with the ones of another server that is not expected to have it' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'BBBB'))))))
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)" }) | Should -Be @('UnexpectedSite/SRVAPP1', 'Verified/SRVWFE1')
    }
}

Describe 'Get-SPSIisDriftRow: ambiguous bindings' {
    It 'AmbiguousBinding: is a failure when two sites of a server have the same binding, one row for each site' {
        $other = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Ip '*' -HostName 'INTRANET.contoso.com' -Thumbprint 'CCCC'))
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site), $other)))
        $ambiguous = @($rows | Where-Object -FilterScript { $_.Check -eq 'AmbiguousBinding' })
        $ambiguous.Count | Should -Be 2
        @($ambiguous | ForEach-Object -Process { $_.Site } | Sort-Object) | Should -Be @('Contoso Monitoring', 'SharePoint - Intranet')
        foreach ($row in $ambiguous) { $row.IsInfo | Should -BeFalse; Get-Severity -Row $row | Should -Be 'fail' }
        $ambiguous[0].Detail | Should -Match 'https \*:443:intranet\.contoso\.com'
    }

    It 'AmbiguousBinding: is a warning when a site that SharePoint does not know has no host header on a port that a SharePoint site uses with one' {
        $default = New-Site -Name 'Default Web Site' -Id 1 -Pool 'DefaultAppPool' -Bindings @((New-Bind -Protocol 'https' -Ip '*' -Port 443 -HostName '' -Thumbprint 'DDDD'))
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site), $default)))
        @($rows).Count | Should -Be 2
        $rows[0].Check | Should -Be 'AmbiguousBinding'
        $rows[0].Site | Should -Be 'Default Web Site'
        $rows[1].Check | Should -Be 'Verified'
        $rows[1].Site | Should -Be 'SharePoint - Intranet'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'does not call it ambiguous when the site is stopped, is a site of SharePoint, or uses another port or protocol' -ForEach @(
        @{ Name = 'a stopped site'; Site = { New-Site -Name 'Default Web Site' -Id 1 -State 'Stopped' -Bindings @((New-Bind -Ip '*' -HostName '' -Thumbprint 'DDDD')) } }
        @{ Name = 'another port'; Site = { New-Site -Name 'Default Web Site' -Id 1 -Bindings @((New-Bind -Ip '*' -Port 8443 -HostName '' -Thumbprint 'DDDD')) } }
        @{ Name = 'another protocol'; Site = { New-Site -Name 'Default Web Site' -Id 1 -Bindings @((New-Bind -Protocol 'http' -Port 443 -HostName '')) } }
        @{ Name = 'a site that is host-named too'; Site = { New-Site -Name 'Default Web Site' -Id 1 -Bindings @((New-Bind -Ip '*' -HostName 'www.contoso.com' -Thumbprint 'DDDD')) } }
    ) {
        $other = & $Site
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site), $other)))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows | ForEach-Object -Process { $_.Site }) | Should -Be @('SharePoint - Intranet')
    }

    It 'does not call two SharePoint sites ambiguous when one has no host header and the other has one' {
        $wants = @((New-Want -Name 'SharePoint - Intranet'), (New-Want -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Bindings @((New-Bind -Protocol 'http' -Port 80 -HostName ''))))
        $sites = @((New-Site -Bindings @((New-Bind -Protocol 'http' -Port 80 -HostName 'intranet.contoso.com')) ), (New-Site -Name 'SharePoint - Portal' -Pool 'PoolPortal' -Id 101 -Bindings @((New-Bind -Protocol 'http' -Port 80 -HostName ''))))
        $wants[0] = New-Want -Name 'SharePoint - Intranet' -Bindings @((New-Bind -Protocol 'http' -Port 80 -HostName 'intranet.contoso.com'))
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Sites $sites))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        (Get-Fine -Rows $rows).Count | Should -Be 2
    }

    It 'looks at every site of the server, the SharePoint Web Services site included' {
        $services = New-Site -Name 'SharePoint Web Services' -Id 1 -Pool 'SharePoint Web Services Root' -Bindings @((New-Bind -Protocol 'https' -Ip '*' -Port 32844 -HostName '' -SslFlags 64 -Thumbprint 'EEEE'))
        $clash = New-Site -Name 'Contoso Tool' -Id 400 -Pool 'PoolTool' -Bindings @((New-Bind -Protocol 'https' -Ip '*' -Port 32844 -HostName '' -Thumbprint 'FFFF'))
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site), $services, $clash)))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'AmbiguousBinding' }).Count | Should -Be 2
    }
}

Describe 'Get-SPSIisDriftRow: addresses that overlap, and IPv6' {
    BeforeAll {
        function script:Get-Wild {
            param([string]$ManagedIp, [string]$OtherIp, [string]$OtherHost = '')
            $want = New-Want -Bindings @((New-Bind -Ip $ManagedIp -HostName 'intranet.contoso.com'))
            $managed = New-Site -Bindings @((New-Bind -Ip $ManagedIp -HostName 'intranet.contoso.com'))
            $other = New-Site -Name 'Default Web Site' -Id 1 -Pool 'DefaultAppPool' -Bindings @((New-Bind -Ip $OtherIp -HostName $OtherHost -Thumbprint 'DDDD'))
            # The findings only: the SharePoint site that is not concerned gets its Verified row, which is not what these tests look at
            $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($managed, $other)))
            Get-Findings -Rows $rows
        }
    }

    It 'AmbiguousBinding: an address of * and a specific address overlap, whichever site has the *' -ForEach @(
        @{ Name = 'a site that answers one address, a SharePoint site on all of them'; Managed = ''; Other = '10.0.0.10' }
        @{ Name = 'a site that answers all the addresses, a SharePoint site on one'; Managed = '10.0.0.10'; Other = '*' }
        @{ Name = 'a site on the same address'; Managed = '10.0.0.10'; Other = '10.0.0.10' }
    ) {
        $rows = Get-Wild -ManagedIp $Managed -OtherIp $Other
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AmbiguousBinding'
        $rows[0].Site | Should -Be 'Default Web Site'
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'does not call two different specific addresses ambiguous' {
        (Get-Wild -ManagedIp '10.0.0.10' -OtherIp '10.0.0.11').Count | Should -Be 0
    }

    It 'reads an IPv6 address whole: the host header is what follows its port, never a part of the address' {
        $rows = Get-Wild -ManagedIp '[::1]' -OtherIp '[::1]'
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AmbiguousBinding'
        $rows[0].Detail | Should -Match 'https \[::1\]:443:'
    }

    It 'tells an IPv6 binding with a host header from one without, and two IPv6 addresses from each other' {
        (Get-Wild -ManagedIp '[::1]' -OtherIp '[::1]' -OtherHost 'www.contoso.com').Count | Should -Be 0
        (Get-Wild -ManagedIp '[::1]' -OtherIp '[2001:db8::2]').Count | Should -Be 0
        (Get-Wild -ManagedIp '' -OtherIp '[2001:db8::2]').Count | Should -Be 1
    }
}

Describe 'Get-SPSIisDriftRow: one row for each check, server and site' {
    BeforeAll {
        function script:Get-DuplicateRows {
            param($Setting = $null)
            $managed = New-Site
            $default = New-Site -Name 'Default Web Site' -Id 1 -Pool 'DefaultAppPool' -Bindings @((New-Bind -Ip '*' -HostName 'intranet.contoso.com' -Thumbprint 'DDDD'), (New-Bind -Ip '*' -HostName '' -Thumbprint 'DDDD'))
            Get-Rows -Servers @((New-Srv -Sites @($managed, $default))) -Setting $Setting
        }
    }

    It 'gives one failure, with the two sets of bindings, to a site that is ambiguous for two reasons' {
        $rows = Get-DuplicateRows
        $mine = @($rows | Where-Object -FilterScript { $_.Site -eq 'Default Web Site' })
        $mine.Count | Should -Be 1
        $mine[0].Check | Should -Be 'AmbiguousBinding'
        $mine[0].IsInfo | Should -BeFalse
        $mine[0].Detail | Should -Match 'https \*:443:intranet\.contoso\.com'
        $mine[0].Detail | Should -Match 'https \*:443:(?!intranet)'
        $mine[0].Detail | Should -Match 'does not manage'
        Get-Severity -Row $mine[0] | Should -Be 'fail'
    }

    It 'keeps the SharePoint site, which has only the first reason, as its own row' {
        $rows = Get-DuplicateRows
        $theirs = @($rows | Where-Object -FilterScript { $_.Site -eq 'SharePoint - Intranet' })
        $theirs.Count | Should -Be 1
        $theirs[0].Check | Should -Be 'AmbiguousBinding'
    }

    It 'applies the exceptions first, then keeps the highest severity that is left, with the bindings that are left' {
        $setting = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'AmbiguousBinding'; Binding = '*:443:intranet.contoso.com' }) } }
        $rows = Get-DuplicateRows -Setting $setting
        $mine = @($rows | Where-Object -FilterScript { $_.Site -eq 'Default Web Site' })
        $mine.Count | Should -Be 1
        $mine[0].IsInfo | Should -BeTrue
        Get-Severity -Row $mine[0] | Should -Be 'warn'
        $mine[0].Detail | Should -Not -Match 'intranet\.contoso\.com'
        $mine[0].Detail | Should -Match 'https \*:443:'
        @($rows | Where-Object -FilterScript { $_.Site -eq 'SharePoint - Intranet' }).Count | Should -Be 0
    }

    It 'does not merge rows of two checks, two servers or two sites' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'Other'))), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Pool 'Other'))))
        @($rows).Count | Should -Be 2
    }
}

Describe 'Get-SPSIisDriftRow: the certificate between servers' {
    It 'ServerDifference: is a warning, for the server that differs, when a binding has another certificate on one server' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'BBBB'))))))
        (Get-Findings -Rows $rows).Count | Should -Be 1
        @($rows).Count | Should -Be 3
        $rows[0].Check | Should -Be 'ServerDifference'
        $rows[0].Server | Should -Be 'SRVWFE3'
        $rows[0].Detail | Should -Match 'https \*:443:intranet\.contoso\.com'
        Get-Severity -Row $rows[0] | Should -Be 'warn'
        @($rows | Select-Object -Skip 1 | ForEach-Object -Process { "$($_.Check)/$($_.Server)" }) | Should -Be @('Verified/SRVWFE1', 'Verified/SRVWFE2')
    }

    It 'names the certificate that differs, and the one that the other servers use, so that it can be found in the store' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'bbbb'))))))
        $rows[0].Detail | Should -CMatch 'certificate BBBB, the other servers use AAAA'
        $none = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'BBBB'))))))
        $none[0].Detail | Should -Match 'none is the most used'
    }

    It 'reports every server when there is no majority, since none can be told to be right' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'BBBB'))))))
        @($rows | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('SRVWFE1', 'SRVWFE2')
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('ServerDifference')
    }

    It 'ignores the case of a thumbprint, a binding with no certificate, and one server only' {
        $case = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'aaaa'))))))
        (Get-Findings -Rows $case).Count | Should -Be 0
        (Get-Fine -Rows $case).Count | Should -Be 2
        $none = @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint ''))))), (New-Srv -Name 'SRVWFE2'))
        (Get-Findings -Rows (Get-Rows -Servers $none)).Count | Should -Be 0
        (Get-Findings -Rows (Get-Rows -Servers @((New-Srv -Name 'SRVWFE1')))).Count | Should -Be 0
    }

    It 'does not compare the servers that are not expected to host the site' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @()))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows | ForEach-Object -Process { $_.Server }) | Should -Be @('SRVWFE1', 'SRVWFE2')
    }

    It 'never compares the certificate of a site that SharePoint does not describe (the SharePoint Web Services site)' {
        $services = { param($thumb) New-Site -Name 'SharePoint Web Services' -Id 1 -Pool 'SharePoint Web Services Root' -Bindings @((New-Bind -Protocol 'https' -Ip '*' -Port 32844 -HostName '' -SslFlags 64 -Thumbprint $thumb)) }
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site), (& $services 'AAA1'))), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site), (& $services 'AAA2'))), (New-Srv -Name 'SRVWFE3' -Sites @((New-Site), (& $services 'AAA3'))))
        (Get-Findings -Rows $rows).Count | Should -Be 0
        (Get-Fine -Rows $rows).Count | Should -Be 3
    }
}

Describe 'Get-SPSIisDriftRow: the setting' {
    It 'leaves out the checks that are disabled' -ForEach @('MissingSite', 'MissingBinding', 'UnknownBinding', 'PoolMismatch') {
        $disabledCheck = $_
        $setting = Get-Setting -Config @{ IisDrift = @{ Disabled = @($_) } }
        $want = New-Want -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 80))
        $servers = @((New-Srv -Name 'SRVWFE1' -Sites @()), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Pool 'Other' -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName ''))))))
        $rows = Get-Rows -Want @($want) -Servers $servers -Setting $setting
        @($rows | Where-Object -FilterScript { $_.Check -eq $disabledCheck }).Count | Should -Be 0
        @($rows).Count | Should -BeGreaterThan 0
    }

    It 'leaves out UnexpectedSite, AmbiguousBinding and ServerDifference when they are disabled' {
        $other = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Thumbprint 'CCCC'))
        $servers = @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site), $other)), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3'), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site))))
        $all = Get-Rows -Servers $servers
        @($all | ForEach-Object -Process { $_.Check } | Sort-Object -Unique) | Should -Be @('AmbiguousBinding', 'UnexpectedSite', 'Verified')
        $none = Get-Rows -Servers $servers -Setting (Get-Setting -Config @{ IisDrift = @{ Disabled = @('AmbiguousBinding', 'UnexpectedSite') } })
        (Get-Findings -Rows $none).Count | Should -Be 0
    }

    It 'leaves out a row for an exception, by site, by server, or by both (<Name>)' -ForEach @(
        @{ Name = 'site'; Exception = @{ Check = 'MissingSite'; Site = 'sharepoint - intranet' }; Left = 0 }
        @{ Name = 'server'; Exception = @{ Check = 'MissingSite'; Server = 'srvwfe1' }; Left = 0 }
        @{ Name = 'site and server'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint - Intranet'; Server = 'SRVWFE1' }; Left = 0 }
        @{ Name = 'another server'; Exception = @{ Check = 'MissingSite'; Server = 'SRVWFE9' }; Left = 1 }
        @{ Name = 'another site'; Exception = @{ Check = 'MissingSite'; Site = 'Other' }; Left = 1 }
        @{ Name = 'right site, wrong server'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint - Intranet'; Server = 'SRVWFE9' }; Left = 1 }
        @{ Name = 'another check'; Exception = @{ Check = 'PoolMismatch'; Site = 'SharePoint - Intranet' }; Left = 1 }
    ) {
        $setting = Get-Setting -Config @{ IisDrift = @{ Exceptions = @($Exception) } }
        @($setting.Messages).Count | Should -Be 0
        (Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @())) -Setting $setting).Count | Should -Be $Left
    }

    It 'takes an exception on a binding out of the binding, and drops the row when nothing is left' {
        $site = New-Site -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName ''), (New-Bind -Protocol 'http' -Port 8082 -HostName ''))
        $one = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'UnknownBinding'; Binding = '*:8081:'; Reason = 'monitoring' }) } }
        $rows = Get-Rows -Servers @((New-Srv -Sites @($site))) -Setting $one
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match '8082'
        $rows[0].Detail | Should -Not -Match '8081'
        $both = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'UnknownBinding'; Binding = '*:8081:' }, @{ Check = 'UnknownBinding'; Binding = ':8082:' }) } }
        (Get-Rows -Servers @((New-Srv -Sites @($site))) -Setting $both).Count | Should -Be 0
    }

    It 'takes an exception on a binding that is both site and binding, whatever the case of the host' {
        $site = New-Site -Bindings @((New-Bind), (New-Bind -Protocol 'http' -Port 8081 -HostName 'Probe.Contoso.com'))
        $setting = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'UnknownBinding'; Site = 'SharePoint - Intranet'; Binding = '*:8081:probe.contoso.com' }) } }
        (Get-Rows -Servers @((New-Srv -Sites @($site))) -Setting $setting).Count | Should -Be 0
        $other = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'UnknownBinding'; Site = 'Another site'; Binding = '*:8081:probe.contoso.com' }) } }
        (Get-Rows -Servers @((New-Srv -Sites @($site))) -Setting $other).Count | Should -Be 1
    }

    It 'lets an exception on a binding clear an ambiguity and a certificate difference, and does not touch a row that has no binding' {
        $dup = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Thumbprint 'CCCC'))
        $setting = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'AmbiguousBinding'; Binding = ':443:intranet.contoso.com' }) } }
        (Get-Rows -Servers @((New-Srv -Sites @((New-Site), $dup))) -Setting $setting).Count | Should -Be 0
        $diff = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'ServerDifference'; Binding = '*:443:intranet.contoso.com' }) } }
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'), (New-Srv -Name 'SRVWFE3' -Sites @((New-Site -Bindings @((New-Bind -Thumbprint 'BBBB')))))) -Setting $diff
        (Get-Findings -Rows $rows).Count | Should -Be 0
        @($rows | ForEach-Object -Process { $_.Server }) | Should -Be @('SRVWFE1', 'SRVWFE2')
        $miss = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Binding = '*:443:intranet.contoso.com' }) } }
        (Get-Rows -Servers @((New-Srv -Sites @())) -Setting $miss).Count | Should -Be 1
    }

    It 'does not let an exception on a binding touch a row that has no binding, even when the setting was not resolved' {
        $setting = [PSCustomObject]@{ Checks = @('MissingSite'); Disabled = @(); Exceptions = @([PSCustomObject]@{ Check = 'MissingSite'; Site = ''; Server = ''; Binding = '*:443:intranet.contoso.com'; Reason = '' }) }
        (Get-Rows -Servers @((New-Srv -Sites @())) -Setting $setting).Count | Should -Be 1
    }

    It 'shows the reason of an exception nowhere in a row that is still reported' {
        $setting = Get-Setting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'MissingSite'; Server = 'SRVOTHER'; Reason = 'monitoring' }) } }
        $rows = Get-Rows -Servers @((New-Srv -Sites @())) -Setting $setting
        ($rows[0].PSObject.Properties.Value -join '|') | Should -Not -Match 'monitoring'
    }
}

Describe 'Get-SPSIisDriftRow: the shape of the rows' {
    It 'has the same columns, in the same order, in every row' {
        $other = New-Site -Name 'Contoso Monitoring' -Id 300 -Pool 'PoolMon' -Bindings @((New-Bind -Thumbprint 'CCCC'))
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'Other'), $other)), (New-Srv -Name 'SRVWFE2' -Sites @()), (New-Srv -Name 'SRVAPP1' -Web $false -Sites @((New-Site))))
        @($rows).Count | Should -BeGreaterThan 3
        foreach ($row in $rows) {
            @($row.PSObject.Properties.Name) | Should -Be $columns
            $row.Farm | Should -Be 'CONTENT'
            $row.Recommendation | Should -Not -BeNullOrEmpty
        }
    }

    It 'lists the failures first, then the warnings, then by server and site' {
        $servers = @((New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'Other'))), (New-Srv -Name 'SRVWFE2' -Sites @()))
        $rows = Get-Rows -Servers $servers
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Server)" }) | Should -Be @('MissingSite/SRVWFE2', 'PoolMismatch/SRVWFE1')
    }

    It 'gives a warning a recommendation and a failure one too, since the email and the cockpit show it' {
        foreach ($row in (Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Sites @()), (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Pool 'Other')))))) {
            $row.Recommendation | Should -Not -BeNullOrEmpty
            $row.Detail | Should -Not -BeNullOrEmpty
        }
    }

    It 'asks nothing of a farm of one server that has everything: it only says what was verified' {
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1'))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Recommendation | Should -Be ''
    }
}
