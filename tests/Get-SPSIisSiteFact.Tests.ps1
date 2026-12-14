# Tests of what Get-SPSIisSiteFact reads for the checks of batch 2 of the IIS drift (#158): the identity of the pools, the authentication of
# the sites, the store of the certificate of a binding, the certificates of the server and its loopback check. IIS, the stores of
# certificates, the registry, the network and DNS are faked (nothing is read from this machine) and the remote session is mocked: the script
# block runs here, with the arguments that it would receive.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # What the fake environment answers; a test changes only what it is about
    function script:New-Env {
        @{
            Sites          = @()
            Pools          = @{}
            PoolWrapped    = $false
            Auth           = @{}
            AuthAsAttribute = $false
            AuthThrow      = ''
            Stores         = @{}
            StoreErrors    = @{}
            Lsa            = [PSCustomObject]@{ PSPath = 'Lsa' }
            Msv            = [PSCustomObject]@{ PSPath = 'Msv' }
            RegistryThrow  = ''
            ServerAddress  = @('192.0.2.10', 'fe80::1%12')
            ServerAddressThrows = $false
            Dns            = @{}
            Sids           = @{ 'CONTOSO\svcspsiisapp' = 'S-1-5-21-1-2-3-1001'; 'svcspsiisapp@contoso.com' = 'S-1-5-21-1-2-3-1001'; 'CONTOSO\leftover' = 'S-1-5-21-1-2-3-1002' }
            SidCalls       = New-Object -TypeName System.Collections.ArrayList
            DnsCalls       = New-Object -TypeName System.Collections.ArrayList
            AddressCalls   = 0
        }
    }

    function global:Get-Website {
        [CmdletBinding()]
        param()
        $global:IisSiteEnv.Sites
    }
    # Only the IIS and the registry paths are faked: any other path goes to the real cmdlet
    function global:Get-ItemProperty {
        [CmdletBinding()]
        param($Path, $Name)
        $env = $global:IisSiteEnv
        if ("$Path" -match '^IIS:\\AppPools\\(?<pool>.+)$') {
            $pool = $Matches['pool']
            if (-not $env.Pools.ContainsKey($pool)) { throw "the pool '$pool' cannot be read" }
            $model = $env.Pools[$pool]
            if ($env.PoolWrapped) { return [PSCustomObject]@{ processModel = $model } }
            return $model
        }
        if ("$Path" -like 'HKLM:*') {
            if ($env.RegistryThrow -and "$Path" -match $env.RegistryThrow) { throw 'access to the registry denied' }
            if ("$Path" -like '*\Lsa\MSV1_0') { return $env.Msv }
            if ("$Path" -like '*\Lsa') { return $env.Lsa }
            throw "the key '$Path' does not exist"
        }
        Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters
    }
    function global:Get-WebConfigurationProperty {
        [CmdletBinding()]
        param($PSPath, $Filter, $Name)
        $env = $global:IisSiteEnv
        if ($env.AuthThrow -and "$Filter" -match $env.AuthThrow) { throw "the configuration '$Filter' cannot be read" }
        $site = "$PSPath" -replace '^IIS:\\Sites\\', ''
        if (-not $env.Auth.ContainsKey($site)) { throw "the site '$site' has no configuration" }
        $auth = $env.Auth[$site]
        $enabled = { param($Value) if ($env.AuthAsAttribute) { [PSCustomObject]@{ Value = $Value; IsInheritedFromDefaultValue = $false } } else { $Value } }
        switch -Regex ("$Filter") {
            'windowsAuthentication/providers$' { return @($auth.Providers | ForEach-Object -Process { [PSCustomObject]@{ Value = $_ } }) }
            'anonymousAuthentication$' { return (& $enabled $auth.Anonymous) }
            'windowsAuthentication$' { return (& $enabled $auth.Windows) }
            'basicAuthentication$' { return (& $enabled $auth.Basic) }
        }
        throw "unexpected filter '$Filter'"
    }
    function global:Get-ChildItem {
        [CmdletBinding()]
        param($Path)
        $env = $global:IisSiteEnv
        if ("$Path" -like 'Cert:\LocalMachine\*') {
            $store = "$Path" -replace '^Cert:\\LocalMachine\\', ''
            if ($env.StoreErrors.ContainsKey($store)) { throw $env.StoreErrors[$store] }
            if (-not $env.Stores.ContainsKey($store)) { throw [System.Management.Automation.ItemNotFoundException]::new("Cannot find path '$Path' because it does not exist.") }
            return $env.Stores[$store]
        }
        Microsoft.PowerShell.Management\Get-ChildItem @PSBoundParameters
    }
    function global:Get-NetIPAddress {
        [CmdletBinding()]
        param()
        $global:IisSiteEnv.AddressCalls++
        if ($global:IisSiteEnv.ServerAddressThrows) { throw 'the network cannot be read' }
        @($global:IisSiteEnv.ServerAddress | ForEach-Object -Process { [PSCustomObject]@{ IPAddress = $_ } })
    }
    # The remote block uses a function with this name, defined there, when none exists: it is the replaceable part of the DNS read
    function global:Get-SPSHostAddress {
        param([System.String]$Name)
        [void]$global:IisSiteEnv.DnsCalls.Add($Name)
        $answer = $global:IisSiteEnv.Dns[$Name]
        if ($null -eq $answer) { throw "the host '$Name' is unknown" }
        @($answer)
    }

    # The remote block defines a function with this name when none exists: it is the replaceable part of the resolution of an account
    function global:Get-SPSAccountSid {
        param([System.String]$Account)
        [void]$global:IisSiteEnv.SidCalls.Add($Account)
        $sid = $global:IisSiteEnv.Sids[$Account]
        if ($null -eq $sid) { throw 'Some or all identity references could not be translated.' }
        $sid
    }

    function script:New-IisBinding { param([string]$Protocol = 'https', [string]$Info = '*:443:intranet.contoso.com', [string]$Hash = 'ab12', [string]$Store = 'My', $SslFlags = 1) [PSCustomObject]@{ protocol = $Protocol; bindingInformation = $Info; certificateHash = $Hash; certificateStoreName = $Store; sslFlags = $SslFlags } }
    function script:New-IisSite {
        param([string]$Name = 'SharePoint', [int]$Id = 100, [string]$Pool = 'PoolIntranet', $Bindings = $null)
        if ($null -eq $Bindings) { $Bindings = @((New-IisBinding)) }
        [PSCustomObject]@{ Name = $Name; Id = $Id; State = 'Started'; applicationPool = $Pool; Bindings = [PSCustomObject]@{ Collection = @($Bindings) } }
    }
    function script:New-Pool { param([string]$Type = 'SpecificUser', [string]$User = 'CONTOSO\svcspsiisapp') [PSCustomObject]@{ identityType = $Type; userName = $User; password = 'S3cret!Pool'; loadUserProfile = $true } }
    function script:New-Auth { param([bool]$Anonymous = $false, [bool]$Windows = $true, [bool]$Basic = $false, $Providers = @('Negotiate', 'NTLM')) @{ Anonymous = $Anonymous; Windows = $Windows; Basic = $Basic; Providers = $Providers } }

    # The extension of the subject alternative name, as the ASN.1 (DER) bytes that a certificate holds: the tag 0x82 is a DNS name
    function script:New-SanBytes {
        param([string[]]$Dns = @(), [string[]]$Mail = @(), [string[]]$Ip = @())
        $content = New-Object -TypeName System.Collections.Generic.List[byte]
        $add = {
            param([byte]$Tag, [byte[]]$Value)
            $content.Add($Tag)
            if ($Value.Length -lt 128) { $content.Add([byte]$Value.Length) }
            else { $content.Add(0x82); $content.Add([byte]($Value.Length -shr 8)); $content.Add([byte]($Value.Length -band 255)) }
            $content.AddRange($Value)
        }
        foreach ($name in $Dns) { & $add 0x82 ([System.Text.Encoding]::ASCII.GetBytes($name)) }
        foreach ($name in $Mail) { & $add 0x81 ([System.Text.Encoding]::ASCII.GetBytes($name)) }
        foreach ($name in $Ip) { & $add 0x87 ([System.Net.IPAddress]::Parse($name).GetAddressBytes()) }
        $total = $content.Count
        $all = New-Object -TypeName System.Collections.Generic.List[byte]
        $all.Add(0x30)
        if ($total -lt 128) { $all.Add([byte]$total) }
        else { $all.Add(0x82); $all.Add([byte]($total -shr 8)); $all.Add([byte]($total -band 255)) }
        $all.AddRange($content)
        , $all.ToArray()
    }
    function script:New-Certificate {
        param([string]$Thumbprint = 'AB12', [string]$Subject = 'CN=intranet.contoso.com, O=Contoso', $Dns = $null, $RawData = $null, [string]$Formatted = '')
        $extensions = @()
        if ($null -ne $Dns -or $null -ne $RawData) {
            if ($null -eq $RawData) { $RawData = (New-SanBytes -Dns @($Dns)) }
            $extension = [PSCustomObject]@{ Oid = [PSCustomObject]@{ Value = '2.5.29.17' }; RawData = [byte[]]$RawData }
            $extension | Add-Member -MemberType ScriptMethod -Name Format -Value { param($Multiline) $Formatted }.GetNewClosure()
            $extensions += $extension
        }
        # An extension that is not the SAN, which has no name to take
        $extensions += [PSCustomObject]@{ Oid = [PSCustomObject]@{ Value = '2.5.29.15' }; RawData = [byte[]]@(3, 2, 5, 160) }
        [PSCustomObject]@{ Thumbprint = $Thumbprint; Subject = $Subject; Extensions = $extensions }
    }

    function script:Invoke-SiteFact {
        param($Env, $HostName = $null)
        $global:IisSiteEnv = $Env
        $global:IisSiteCaptured = $null
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; HostName = $HostName } {
            param($Cred, $HostName)
            Mock Invoke-SPSCommand { $global:IisSiteCaptured = $Arguments; & $ScriptBlock @($Arguments) }
            if ($null -ne $HostName) { Get-SPSIisSiteFact -Server 'WFE1.contoso.com' -InstallAccount $Cred -HostName $HostName }
            else { Get-SPSIisSiteFact -Server 'WFE1.contoso.com' -InstallAccount $Cred }
        }
    }
    # An environment where everything of the default site can be read
    function script:New-GoodEnv {
        $env = New-Env
        $env.Sites = @((New-IisSite))
        $env.Pools['PoolIntranet'] = (New-Pool)
        $env.Auth['SharePoint'] = (New-Auth)
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Dns @('intranet.contoso.com')))
        $env
    }
}

AfterAll {
    foreach ($name in 'Get-Website', 'Get-ItemProperty', 'Get-WebConfigurationProperty', 'Get-ChildItem', 'Get-NetIPAddress', 'Get-SPSHostAddress', 'Get-SPSAccountSid') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name IisSiteEnv, IisSiteCaptured -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisSiteFact: the host names reach the remote block' {
    It 'passes the host names that it is given through the arguments, which are the only thing the remote block can see' {
        $null = Invoke-SiteFact -Env (New-GoodEnv) -HostName @('intranet.contoso.com', 'portal.contoso.com')
        $global:IisSiteCaptured[0].HostName | Should -Be @('intranet.contoso.com', 'portal.contoso.com')
    }

    It 'passes an empty list when it is given none (<Name>)' -ForEach @(
        @{ Name = 'no parameter'; Names = $null }
        @{ Name = 'only empty names'; Names = @('', ' ') }
    ) {
        $null = Invoke-SiteFact -Env (New-GoodEnv) -HostName $Names
        @($global:IisSiteCaptured[0].HostName).Count | Should -Be 0
    }
}

Describe 'Get-SPSIisSiteFact: the identity of the pool' {
    It 'has the type and the user of a pool that runs as a specific user, and never the password' {
        $fact = Invoke-SiteFact -Env (New-GoodEnv)
        $fact.Sites[0].PoolIdentity.Type | Should -Be 'SpecificUser'
        $fact.Sites[0].PoolIdentity.User | Should -Be 'CONTOSO\svcspsiisapp'
        @($fact.Sites[0].PoolIdentity.PSObject.Properties.Name) | Should -Be @('Type', 'User', 'Sid')
        ($fact | ConvertTo-Json -Depth 8) | Should -Not -Match 'S3cret|password'
    }

    It 'has no user for a pool that does not run as a specific user, even when IIS keeps a name (<Type>)' -ForEach @(
        @{ Type = 'ApplicationPoolIdentity' }
        @{ Type = 'NetworkService' }
        @{ Type = 'LocalService' }
        @{ Type = 'LocalSystem' }
    ) {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -Type $Type -User 'CONTOSO\leftover')
        $identity = (Invoke-SiteFact -Env $env).Sites[0].PoolIdentity
        $identity.Type | Should -Be $Type
        $identity.User | Should -Be ''
    }

    It 'names the type that IIS gives as a number' {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -Type '2' -User '')
        (Invoke-SiteFact -Env $env).Sites[0].PoolIdentity.Type | Should -Be 'NetworkService'
    }

    It 'reads the pool whether the answer holds the element or the property' {
        $env = New-GoodEnv
        $env.PoolWrapped = $true
        (Invoke-SiteFact -Env $env).Sites[0].PoolIdentity.User | Should -Be 'CONTOSO\svcspsiisapp'
    }

    It 'gives $null for the site whose pool cannot be read, and reads the others and the rest of the site' {
        $env = New-GoodEnv
        $env.Sites = @((New-IisSite -Name 'SharePoint' -Pool 'PoolIntranet'), (New-IisSite -Name 'Other' -Id 200 -Pool 'PoolGone'))
        $env.Auth['Other'] = (New-Auth)
        $fact = Invoke-SiteFact -Env $env
        $fact.Error | Should -Be ''
        $fact.Sites[0].PoolIdentity.Type | Should -Be 'SpecificUser'
        $null -eq $fact.Sites[1].PoolIdentity | Should -BeTrue
        $fact.Sites[1].Pool | Should -Be 'PoolGone'
        $fact.Sites[1].Authentication.Windows | Should -BeTrue
    }

    It 'gives $null when IIS gives no type' {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -Type '' -User 'CONTOSO\x')
        $null -eq (Invoke-SiteFact -Env $env).Sites[0].PoolIdentity | Should -BeTrue
    }
}

Describe 'Get-SPSIisSiteFact: the authentication of the site' {
    It 'has anonymous, Windows, basic and the providers (<Name>)' -ForEach @(
        @{ Name = 'a claims site'; Auth = { New-Auth -Anonymous $true -Windows $true -Basic $false -Providers @('Negotiate', 'NTLM') }; Anonymous = $true; Windows = $true; Basic = $false; Providers = @('Negotiate', 'NTLM') }
        @{ Name = 'a classic site, NTLM only'; Auth = { New-Auth -Anonymous $false -Windows $true -Basic $false -Providers @('NTLM') }; Anonymous = $false; Windows = $true; Basic = $false; Providers = @('NTLM') }
        @{ Name = 'basic'; Auth = { New-Auth -Anonymous $false -Windows $false -Basic $true -Providers @() }; Anonymous = $false; Windows = $false; Basic = $true; Providers = @() }
    ) {
        $env = New-GoodEnv
        $env.Auth['SharePoint'] = (& $Auth)
        $authentication = (Invoke-SiteFact -Env $env).Sites[0].Authentication
        $authentication.Anonymous | Should -Be $Anonymous
        $authentication.Windows | Should -Be $Windows
        $authentication.Basic | Should -Be $Basic
        @($authentication.Providers) | Should -Be $Providers
        @($authentication.PSObject.Properties.Name) | Should -Be @('Anonymous', 'Windows', 'Basic', 'Providers')
    }

    It 'gives an empty array of providers, not $null, when the read worked and the collection is empty, whatever Windows authentication says (<Name>)' -ForEach @(
        @{ Name = 'Windows on'; Windows = $true }
        @{ Name = 'Windows off'; Windows = $false }
    ) {
        $env = New-GoodEnv
        $env.Auth['SharePoint'] = (New-Auth -Windows $Windows -Providers @())
        $authentication = (Invoke-SiteFact -Env $env).Sites[0].Authentication
        $null -ne $authentication.Providers | Should -BeTrue
        $authentication.Providers -is [System.Array] | Should -BeTrue
        @($authentication.Providers).Count | Should -Be 0
        @((Invoke-SiteFact -Env $env).Sites[0].Unread).Count | Should -Be 0
    }

    It 'reads the providers even when Windows authentication is off, and an array for a single provider' {
        $env = New-GoodEnv
        $env.Auth['SharePoint'] = (New-Auth -Windows $false -Providers @('NTLM'))
        $off = (Invoke-SiteFact -Env $env).Sites[0].Authentication
        $off.Windows | Should -BeFalse
        @($off.Providers) | Should -Be @('NTLM')
        $env.Auth['SharePoint'] = (New-Auth -Providers @('NTLM'))
        $one = (Invoke-SiteFact -Env $env).Sites[0].Authentication.Providers
        $one -is [System.Array] | Should -BeTrue
        @($one).Count | Should -Be 1
    }

    It 'reads a value that the configuration gives as an attribute' {
        $env = New-GoodEnv
        $env.AuthAsAttribute = $true
        $env.Auth['SharePoint'] = (New-Auth -Anonymous $true -Windows $true -Basic $false)
        $authentication = (Invoke-SiteFact -Env $env).Sites[0].Authentication
        $authentication.Anonymous | Should -BeTrue
        $authentication.Windows | Should -BeTrue
        $authentication.Basic | Should -BeFalse
    }

    It 'gives $null, never a false, when one part of the authentication cannot be read (<Name>), and keeps the rest of the site' -ForEach @(
        @{ Name = 'anonymous'; Throw = 'anonymousAuthentication$' }
        @{ Name = 'Windows'; Throw = 'windowsAuthentication$' }
        @{ Name = 'basic'; Throw = 'basicAuthentication$' }
    ) {
        $env = New-GoodEnv
        $env.AuthThrow = $Throw
        $fact = Invoke-SiteFact -Env $env
        $fact.Error | Should -Be ''
        $null -eq $fact.Sites[0].Authentication | Should -BeTrue
        $fact.Sites[0].PoolIdentity.Type | Should -Be 'SpecificUser'
        @($fact.Sites[0].Bindings).Count | Should -Be 1
    }

    It 'gives $null providers, never an empty array, when only the providers cannot be read (<Name>), and keeps the three settings' -ForEach @(
        @{ Name = 'Windows on'; Windows = $true }
        @{ Name = 'Windows off'; Windows = $false }
    ) {
        $env = New-GoodEnv
        $env.Auth['SharePoint'] = (New-Auth -Anonymous $true -Windows $Windows -Basic $false)
        $env.AuthThrow = 'providers$'
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        $site.Authentication.Anonymous | Should -BeTrue
        $site.Authentication.Windows | Should -Be $Windows
        $site.Authentication.Basic | Should -BeFalse
        $null -eq $site.Authentication.Providers | Should -BeTrue
        @($site.Unread).Count | Should -Be 1
        $site.Unread[0].Component | Should -Be 'AuthenticationProviders'
        $site.Unread[0].Reason | Should -Match 'cannot be read'
    }
}

Describe 'Get-SPSIisSiteFact: the SID of the user of a pool' {
    It 'resolves the user of a specific user on that server (<Name>)' -ForEach @(
        @{ Name = 'DOMAIN\user'; User = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a UPN'; User = 'svcspsiisapp@contoso.com' }
    ) {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -User $User)
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        $site.PoolIdentity.User | Should -Be $User
        $site.PoolIdentity.Sid | Should -Be 'S-1-5-21-1-2-3-1001'
        $env.SidCalls | Should -Be @($User)
        @($site.Unread).Count | Should -Be 0
    }

    It 'gives an empty SID, and says so, when the user is not resolved, and keeps the type and the user' {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -User 'CONTOSO\nobody')
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        $site.PoolIdentity.Type | Should -Be 'SpecificUser'
        $site.PoolIdentity.User | Should -Be 'CONTOSO\nobody'
        $site.PoolIdentity.Sid | Should -Be ''
        @($site.Unread).Count | Should -Be 1
        $site.Unread[0].Component | Should -Be 'PoolIdentitySid'
        $site.Unread[0].Reason | Should -Match 'SID'
        $site.Unread[0].Reason | Should -Match 'could not be translated'
    }

    It 'resolves nothing, and says nothing, for a pool that is not a specific user (<Type>)' -ForEach @(
        @{ Type = 'ApplicationPoolIdentity' }
        @{ Type = 'NetworkService' }
    ) {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -Type $Type -User 'CONTOSO\svcspsiisapp')
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        $site.PoolIdentity.Sid | Should -Be ''
        $env.SidCalls.Count | Should -Be 0
        @($site.Unread).Count | Should -Be 0
    }

    It 'resolves the account by itself on a server where nothing replaces the function (the SID of an account that cannot exist is not found)' {
        Remove-Item -Path 'Function:\Get-SPSAccountSid'
        try {
            $env = New-GoodEnv
            $env.Pools['PoolIntranet'] = (New-Pool -User 'SPSWEATHERNODOMAIN\spsweather-nobody')
            $site = (Invoke-SiteFact -Env $env).Sites[0]
            $site.PoolIdentity.Sid | Should -Be ''
            $site.Unread[0].Component | Should -Be 'PoolIdentitySid'
        }
        finally {
            function global:Get-SPSAccountSid {
                param([System.String]$Account)
                [void]$global:IisSiteEnv.SidCalls.Add($Account)
                $sid = $global:IisSiteEnv.Sids[$Account]
                if ($null -eq $sid) { throw 'Some or all identity references could not be translated.' }
                $sid
            }
        }
    }
}

Describe 'Get-SPSIisSiteFact: what could not be read (Unread)' {
    It 'is an empty array on the sites and on the server when everything was read' {
        $fact = Invoke-SiteFact -Env (New-GoodEnv)
        $fact.Unread -is [System.Array] | Should -BeTrue
        @($fact.Unread).Count | Should -Be 0
        $fact.Sites[0].Unread -is [System.Array] | Should -BeTrue
        @($fact.Sites[0].Unread).Count | Should -Be 0
    }

    It 'says PoolIdentity, with the message, when the pool cannot be read, and only for that site' {
        $env = New-GoodEnv
        $env.Sites = @((New-IisSite -Name 'SharePoint' -Pool 'PoolIntranet'), (New-IisSite -Name 'Other' -Id 200 -Pool 'PoolGone'))
        $env.Auth['Other'] = (New-Auth)
        $fact = Invoke-SiteFact -Env $env
        @($fact.Sites[0].Unread).Count | Should -Be 0
        @($fact.Sites[1].Unread).Count | Should -Be 1
        $fact.Sites[1].Unread[0].Component | Should -Be 'PoolIdentity'
        $fact.Sites[1].Unread[0].Reason | Should -Match "'PoolGone' cannot be read"
        @($fact.Sites[1].Unread[0].PSObject.Properties.Name) | Should -Be @('Component', 'Reason')
    }

    It 'says PoolIdentity, and why, when IIS gives no type' {
        $env = New-GoodEnv
        $env.Pools['PoolIntranet'] = (New-Pool -Type '' -User 'CONTOSO\x')
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        $site.Unread[0].Component | Should -Be 'PoolIdentity'
        $site.Unread[0].Reason | Should -Not -BeNullOrEmpty
    }

    It 'says Authentication, with the message, when a setting cannot be read (<Name>), and not the providers' -ForEach @(
        @{ Name = 'anonymous'; Throw = 'anonymousAuthentication$' }
        @{ Name = 'Windows'; Throw = 'windowsAuthentication$' }
        @{ Name = 'basic'; Throw = 'basicAuthentication$' }
    ) {
        $env = New-GoodEnv
        $env.AuthThrow = $Throw
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        @($site.Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('Authentication')
        $site.Unread[0].Reason | Should -Match 'cannot be read'
    }

    It 'says each part that cannot be read, once' {
        $env = New-GoodEnv
        $env.Pools.Remove('PoolIntranet')
        $env.AuthThrow = 'Authentication'
        $site = (Invoke-SiteFact -Env $env).Sites[0]
        @($site.Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('PoolIdentity', 'Authentication')
    }

    It 'says Certificates, with the message, when a store cannot be read, and keeps the rest' {
        $env = New-GoodEnv
        $env.StoreErrors['My'] = 'Access to the store is denied.'
        $fact = Invoke-SiteFact -Env $env
        @($fact.Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('Certificates')
        $fact.Unread[0].Reason | Should -Match 'denied'
        @($fact.Sites[0].Unread).Count | Should -Be 0
    }

    It 'says Loopback when either registry key cannot be read (<Key>)' -ForEach @(
        @{ Key = 'Lsa'; Throw = 'Lsa$' }
        @{ Key = 'MSV1_0'; Throw = 'MSV1_0$' }
    ) {
        $env = New-GoodEnv
        $env.RegistryThrow = $Throw
        $fact = Invoke-SiteFact -Env $env
        @($fact.Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('Loopback')
        $fact.Unread[0].Reason | Should -Match 'registry'
    }

    It 'says both when the certificates and the loopback check cannot be read' {
        $env = New-GoodEnv
        $env.StoreErrors['My'] = 'denied'
        $env.RegistryThrow = 'Lsa'
        @((Invoke-SiteFact -Env $env).Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('Certificates', 'Loopback')
    }

    It 'does not say anything of a host name that cannot be resolved, which stays $null' {
        $env = New-GoodEnv
        $fact = Invoke-SiteFact -Env $env -HostName @('unknown.contoso.com')
        $null -eq $fact.Loopback.Hosts[0].ResolvesToServer | Should -BeTrue
        @($fact.Unread).Count | Should -Be 0
    }
}

Describe 'Get-SPSIisSiteFact: the store of the certificate of a binding' {
    It 'has the store of a secure binding and none for a plain binding' {
        $env = New-GoodEnv
        $env.Sites = @((New-IisSite -Bindings @((New-IisBinding -Store 'WebHosting'), (New-IisBinding -Protocol 'http' -Info '*:80:' -Hash '' -Store ''))))
        $bindings = (Invoke-SiteFact -Env $env).Sites[0].Bindings
        $bindings[0].Store | Should -Be 'WebHosting'
        $bindings[0].Thumbprint | Should -Be 'ab12'
        $bindings[1].Store | Should -Be ''
    }
}

Describe 'Get-SPSIisSiteFact: the certificates of the server' {
    It 'gives the subject and the DNS names of the subject alternative name (and not the other kinds of names)' {
        $env = New-GoodEnv
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Subject 'CN=ignored.contoso.com' -RawData (New-SanBytes -Dns @('intranet.contoso.com', 'www.contoso.com') -Mail @('a@contoso.com') -Ip @('192.0.2.1'))))
        $fact = Invoke-SiteFact -Env $env
        @($fact.Certificates).Count | Should -Be 1
        $certificate = $fact.Certificates[0]
        $certificate.Thumbprint | Should -Be 'AB12'
        $certificate.Store | Should -Be 'My'
        $certificate.Found | Should -BeTrue
        $certificate.Subject | Should -Be 'CN=ignored.contoso.com'
        @($certificate.Names) | Should -Be @('intranet.contoso.com', 'www.contoso.com')
        @($certificate.PSObject.Properties.Name) | Should -Be @('Thumbprint', 'Store', 'Found', 'Subject', 'Names')
    }

    It 'reads a wildcard name, a name of one letter and a list that is long (the length of the ASN.1 on two bytes)' {
        $env = New-GoodEnv
        $long = @(1..30 | ForEach-Object -Process { "host$_.department.contoso.com" })
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Dns (@('*.contoso.com', 'a') + $long)))
        $names = @((Invoke-SiteFact -Env $env).Certificates[0].Names)
        $names.Count | Should -Be 32
        $names[0] | Should -Be '*.contoso.com'
        $names[1] | Should -Be 'a'
        $names[31] | Should -Be 'host30.department.contoso.com'
    }

    It 'takes the CN of the subject when the certificate has no subject alternative name' {
        $env = New-GoodEnv
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Subject 'O=Contoso, CN=old.contoso.com, C=FR'))
        $certificate = (Invoke-SiteFact -Env $env).Certificates[0]
        $certificate.Found | Should -BeTrue
        @($certificate.Names) | Should -Be @('old.contoso.com')
    }

    It 'does not take the CN when the subject alternative name exists, even with no DNS name in it' {
        $env = New-GoodEnv
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Subject 'CN=old.contoso.com' -Dns @()))
        $names = (Invoke-SiteFact -Env $env).Certificates[0].Names
        $null -ne $names | Should -BeTrue
        @($names).Count | Should -Be 0
    }

    It 'has Found false, no subject and no name for a certificate that is not in its store (<Name>)' -ForEach @(
        @{ Name = 'the store has other certificates'; Prepare = { param($Env) $Env.Stores['My'] = @((New-Certificate -Thumbprint 'FFFF')) } }
        @{ Name = 'the store is empty'; Prepare = { param($Env) $Env.Stores['My'] = @() } }
        @{ Name = 'the store does not exist'; Prepare = { param($Env) $Env.Stores.Remove('My') } }
        @{ Name = 'the certificate is in another store'; Prepare = { param($Env) $Env.Stores['My'] = @(); $Env.Stores['WebHosting'] = @((New-Certificate -Thumbprint 'AB12' -Dns @('intranet.contoso.com'))) } }
    ) {
        $env = New-GoodEnv
        & $Prepare $env
        $fact = Invoke-SiteFact -Env $env
        $certificate = $fact.Certificates[0]
        $certificate.Found | Should -BeFalse
        $certificate.Subject | Should -Be ''
        $null -ne $certificate.Names | Should -BeTrue
        @($certificate.Names).Count | Should -Be 0
        $certificate.Thumbprint | Should -Be 'AB12'
        $certificate.Store | Should -Be 'My'
    }

    It 'has one entry for bindings that share one certificate, in one site or in two, whatever the case of the thumbprint' {
        $env = New-GoodEnv
        $env.Sites = @(
            (New-IisSite -Name 'SharePoint' -Bindings @((New-IisBinding -Info '*:443:a.contoso.com' -Hash 'ab12'), (New-IisBinding -Info '*:8443:b.contoso.com' -Hash 'AB12')))
            (New-IisSite -Name 'Other' -Id 200 -Bindings @((New-IisBinding -Info '*:443:c.contoso.com' -Hash 'Ab12'), (New-IisBinding -Protocol 'http' -Info '*:80:' -Hash '' -Store '')))
        )
        $env.Auth['Other'] = (New-Auth)
        $env.Pools['PoolIntranet'] = (New-Pool)
        $fact = Invoke-SiteFact -Env $env
        @($fact.Certificates).Count | Should -Be 1
        $fact.Certificates[0].Thumbprint | Should -Be 'AB12'
    }

    It 'has one entry for each thumbprint and store that a binding uses' {
        $env = New-GoodEnv
        $env.Sites = @((New-IisSite -Bindings @((New-IisBinding -Info '*:443:a.contoso.com' -Hash 'AB12' -Store 'My'), (New-IisBinding -Info '*:444:b.contoso.com' -Hash 'AB12' -Store 'WebHosting'), (New-IisBinding -Info '*:445:c.contoso.com' -Hash 'CD34' -Store 'My'))))
        $env.Stores['WebHosting'] = @((New-Certificate -Thumbprint 'AB12' -Subject 'CN=web.contoso.com'))
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -Subject 'CN=my.contoso.com'), (New-Certificate -Thumbprint 'CD34' -Subject 'CN=cd.contoso.com'))
        $fact = Invoke-SiteFact -Env $env
        @($fact.Certificates | ForEach-Object -Process { "$($_.Thumbprint)/$($_.Store)/$($_.Subject)" }) | Should -Be @('AB12/My/CN=my.contoso.com', 'AB12/WebHosting/CN=web.contoso.com', 'CD34/My/CN=cd.contoso.com')
    }

    It 'gives an empty array, not $null, when no binding is secure or none has a certificate' {
        $env = New-GoodEnv
        $env.Sites = @((New-IisSite -Bindings @((New-IisBinding -Protocol 'http' -Info '*:80:' -Hash '' -Store ''), (New-IisBinding -Hash ''))))
        $certificates = (Invoke-SiteFact -Env $env).Certificates
        $null -ne $certificates | Should -BeTrue
        @($certificates).Count | Should -Be 0
    }

    It 'gives $null, never a certificate that is not found, when a store cannot be read, and keeps the sites and the loopback check' {
        $env = New-GoodEnv
        $env.StoreErrors['My'] = 'Access to the store is denied.'
        $fact = Invoke-SiteFact -Env $env
        $fact.Error | Should -Be ''
        $null -eq $fact.Certificates | Should -BeTrue
        @($fact.Sites).Count | Should -Be 1
        $fact.Sites[0].Authentication.Windows | Should -BeTrue
        $null -ne $fact.Loopback | Should -BeTrue
    }

    It 'reads the names from the formatted text when the ASN.1 cannot be read' {
        $env = New-GoodEnv
        $formatted = "RFC822 Name=a@contoso.com`r`nDNS Name=intranet.contoso.com`r`nDNS Name=*.fabrikam.com`nIP Address=192.0.2.1"
        $env.Stores['My'] = @((New-Certificate -Thumbprint 'AB12' -RawData ([byte[]]@(1, 2)) -Formatted $formatted))
        @((Invoke-SiteFact -Env $env).Certificates[0].Names) | Should -Be @('intranet.contoso.com', '*.fabrikam.com')
    }

    It 'reads the names of a real certificate' {
        if (-not ('System.Security.Cryptography.X509Certificates.CertificateRequest' -as [type])) { Set-ItResult -Skipped -Because 'this version of .NET cannot make a certificate'; return }
        $key = [System.Security.Cryptography.RSA]::Create(2048)
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=fallback.contoso.com', $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $san = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
        $san.AddDnsName('intranet.contoso.com')
        $san.AddDnsName('*.contoso.com')
        $san.AddEmailAddress('a@contoso.com')
        $request.CertificateExtensions.Add($san.Build())
        $real = $request.CreateSelfSigned([System.DateTimeOffset]::UtcNow.AddDays(-1), [System.DateTimeOffset]::UtcNow.AddDays(30))
        try {
            $env = New-GoodEnv
            $env.Stores['My'] = @($real)
            $env.Sites = @((New-IisSite -Bindings @((New-IisBinding -Hash $real.Thumbprint.ToLowerInvariant()))))
            $certificate = (Invoke-SiteFact -Env $env).Certificates[0]
            $certificate.Found | Should -BeTrue
            @($certificate.Names) | Should -Be @('intranet.contoso.com', '*.contoso.com')
            $certificate.Subject | Should -Be $real.Subject
        }
        finally { $real.Dispose(); $key.Dispose() }
    }
}

Describe 'Get-SPSIisSiteFact: the loopback check' {
    It 'reads DisableLoopbackCheck and BackConnectionHostNames' {
        $env = New-GoodEnv
        $env.Lsa = [PSCustomObject]@{ DisableLoopbackCheck = 1 }
        $env.Msv = [PSCustomObject]@{ BackConnectionHostNames = [string[]]@('intranet.contoso.com', ' portal.contoso.com ', '') }
        $loopback = (Invoke-SiteFact -Env $env).Loopback
        $loopback.DisableLoopbackCheck | Should -Be 1
        $loopback.DisableLoopbackCheck | Should -BeOfType [int]
        @($loopback.BackConnectionHostNames) | Should -Be @('intranet.contoso.com', 'portal.contoso.com')
        @($loopback.Hosts).Count | Should -Be 0
        @($loopback.PSObject.Properties.Name) | Should -Be @('DisableLoopbackCheck', 'BackConnectionHostNames', 'Hosts')
    }

    It 'gives $null for a value that is missing and an empty array for a list that is missing' {
        $loopback = (Invoke-SiteFact -Env (New-GoodEnv)).Loopback
        $null -ne $loopback | Should -BeTrue
        $null -eq $loopback.DisableLoopbackCheck | Should -BeTrue
        $null -ne $loopback.BackConnectionHostNames | Should -BeTrue
        @($loopback.BackConnectionHostNames).Count | Should -Be 0
    }

    It 'reads a single name as an array, and a value of 0' {
        $env = New-GoodEnv
        $env.Lsa = [PSCustomObject]@{ DisableLoopbackCheck = 0 }
        $env.Msv = [PSCustomObject]@{ BackConnectionHostNames = 'only.contoso.com' }
        $loopback = (Invoke-SiteFact -Env $env).Loopback
        $loopback.DisableLoopbackCheck | Should -Be 0
        $loopback.BackConnectionHostNames -is [System.Array] | Should -BeTrue
        @($loopback.BackConnectionHostNames) | Should -Be @('only.contoso.com')
    }

    It 'gives $null for the whole check, and keeps the sites and the certificates, when a key cannot be read (<Key>)' -ForEach @(
        @{ Key = 'Lsa'; Throw = 'Lsa$' }
        @{ Key = 'MSV1_0'; Throw = 'MSV1_0$' }
    ) {
        $env = New-GoodEnv
        $env.RegistryThrow = $Throw
        $fact = Invoke-SiteFact -Env $env -HostName @('intranet.contoso.com')
        $fact.Error | Should -Be ''
        $null -eq $fact.Loopback | Should -BeTrue
        @($fact.Sites).Count | Should -Be 1
        $fact.Certificates[0].Found | Should -BeTrue
    }

    It 'says for each host name whether it resolves to the server: yes, no, or $null when it cannot be resolved' {
        $env = New-GoodEnv
        $env.Dns['intranet.contoso.com'] = @('192.0.2.10')
        $env.Dns['other.contoso.com'] = @('198.51.100.7')
        $env.Dns['both.contoso.com'] = @('198.51.100.7', '192.0.2.10')
        $env.Dns['v6.contoso.com'] = @('FE80::1')
        $fact = Invoke-SiteFact -Env $env -HostName @('intranet.contoso.com', 'other.contoso.com', 'both.contoso.com', 'v6.contoso.com', 'unknown.contoso.com')
        $hostFact = @($fact.Loopback.Hosts)
        @($hostFact | ForEach-Object -Process { $_.Name }) | Should -Be @('intranet.contoso.com', 'other.contoso.com', 'both.contoso.com', 'v6.contoso.com', 'unknown.contoso.com')
        $hostFact[0].ResolvesToServer | Should -BeTrue
        $hostFact[1].ResolvesToServer | Should -BeFalse
        $hostFact[2].ResolvesToServer | Should -BeTrue
        $hostFact[3].ResolvesToServer | Should -BeTrue
        $null -eq $hostFact[4].ResolvesToServer | Should -BeTrue
        @($hostFact[0].PSObject.Properties.Name) | Should -Be @('Name', 'ResolvesToServer')
    }

    It 'counts a name that resolves to a loopback address as resolving to the server' {
        $env = New-GoodEnv
        $env.Dns['local.contoso.com'] = @('127.0.0.1')
        $env.Dns['local6.contoso.com'] = @('::1')
        $hostFact = @((Invoke-SiteFact -Env $env -HostName @('local.contoso.com', 'local6.contoso.com')).Loopback.Hosts)
        $hostFact[0].ResolvesToServer | Should -BeTrue
        $hostFact[1].ResolvesToServer | Should -BeTrue
    }

    It 'gives $null, not false, for a name that resolves to nothing' {
        $env = New-GoodEnv
        $env.Dns['empty.contoso.com'] = @()
        $env.Dns['null.contoso.com'] = $null
        $hostFact = @((Invoke-SiteFact -Env $env -HostName @('empty.contoso.com', 'null.contoso.com')).Loopback.Hosts)
        $hostFact[0].ResolvesToServer | Should -BeFalse
        $null -eq $hostFact[1].ResolvesToServer | Should -BeTrue
    }

    It 'asks about each name once, whatever its case, and reads the addresses of the server only when a name is asked' {
        $env = New-GoodEnv
        $env.Dns['intranet.contoso.com'] = @('192.0.2.10')
        $null = Invoke-SiteFact -Env $env
        $env.AddressCalls | Should -Be 0
        $env.DnsCalls.Count | Should -Be 0
        $fact = Invoke-SiteFact -Env $env -HostName @('intranet.contoso.com', 'INTRANET.contoso.com')
        @($fact.Loopback.Hosts).Count | Should -Be 1
        $env.DnsCalls.Count | Should -Be 1
        $env.AddressCalls | Should -Be 1
    }

    It 'does not resolve to the server when the addresses of the server cannot be read, except for a loopback address, which is true; the rest is not known' {
        $env = New-GoodEnv
        $env.ServerAddressThrows = $true
        $env.Dns['local.contoso.com'] = @('127.0.0.1')
        $env.Dns['somewhere.contoso.com'] = @('198.51.100.7')
        $hostFact = @((Invoke-SiteFact -Env $env -HostName @('local.contoso.com', 'somewhere.contoso.com')).Loopback.Hosts)
        $hostFact[0].ResolvesToServer | Should -BeTrue
        # The network of this machine answers instead of the fake one: its addresses are not 198.51.100.7
        $hostFact[1].ResolvesToServer | Should -Not -BeTrue
    }

    It 'resolves with .NET by itself on a server where nothing replaces the function (an address literal needs no DNS)' {
        Remove-Item -Path 'Function:\Get-SPSHostAddress'
        try {
            $env = New-GoodEnv
            $env.ServerAddress = @('192.0.2.10')
            $hostFact = @((Invoke-SiteFact -Env $env -HostName @('127.0.0.1', '192.0.2.10', '192.0.2.99')).Loopback.Hosts)
            $hostFact[0].ResolvesToServer | Should -BeTrue
            $hostFact[1].ResolvesToServer | Should -BeTrue
            $hostFact[2].ResolvesToServer | Should -BeFalse
        }
        finally {
            function global:Get-SPSHostAddress {
                param([System.String]$Name)
                [void]$global:IisSiteEnv.DnsCalls.Add($Name)
                $answer = $global:IisSiteEnv.Dns[$Name]
                if ($null -eq $answer) { throw "the host '$Name' is unknown" }
                @($answer)
            }
        }
    }

    It 'reads nothing that is a secret' {
        $env = New-GoodEnv
        $env.Msv = [PSCustomObject]@{ BackConnectionHostNames = [string[]]@('intranet.contoso.com'); Secret = 'S3cret!Lsa' }
        (Invoke-SiteFact -Env $env) | ConvertTo-Json -Depth 8 | Should -Not -Match 'S3cret'
    }
}

Describe 'Get-SPSIisSiteFact: what does not change' {
    It 'keeps Sites and Error, and adds Certificates and Loopback' {
        $fact = Invoke-SiteFact -Env (New-GoodEnv)
        @($fact.PSObject.Properties.Name) | Should -Be @('Sites', 'Error', 'Certificates', 'Loopback', 'Unread')
        $fact.Error | Should -Be ''
        $fact.Sites[0].Name | Should -Be 'SharePoint'
        $fact.Sites[0].Bindings[0].Host | Should -Be 'intranet.contoso.com'
    }

    It 'still throws when the sites cannot be read, whatever the rest' {
        $env = New-GoodEnv
        function global:Get-Website { [CmdletBinding()] param() throw 'IIS is not available' }
        try { { Invoke-SiteFact -Env $env } | Should -Throw '*could not be read*' }
        finally {
            function global:Get-Website { [CmdletBinding()] param() $global:IisSiteEnv.Sites }
        }
    }
}
