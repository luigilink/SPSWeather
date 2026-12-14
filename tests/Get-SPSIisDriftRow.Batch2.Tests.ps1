# Behavioural tests of the five checks of the second batch of the IIS drift section (#158): PoolIdentity, AuthenticationMismatch,
# CertificateCoverage, UrlNotBound and LoopbackCheck, in Get-SPSIisDriftRow (private, pure). Every new input is optional: a property that
# is missing or $null was not read, and then nothing is judged and nothing is said to be fine. The names are neutral; the shapes follow what
# a Subscription Edition lab farm shows (Central Administration is classic and NTLM only, a claims web application has anonymous on in IIS).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Bind {
        param([string]$Protocol = 'http', [string]$Ip = '', [int]$Port = 0, [string]$HostName = 'portal.contoso.com', [string]$Thumbprint = 'AAAA', [string]$Store = 'My')
        if ($Port -eq 0) { $Port = $(if ($Protocol -eq 'https') { 443 } else { 80 }) }
        $bind = [ordered]@{ Protocol = $Protocol; Ip = $Ip; Port = $Port; Host = $HostName; Thumbprint = ''; SslFlags = 0 }
        if ($Protocol -eq 'https') {
            $bind['Thumbprint'] = $Thumbprint
            $bind['Store'] = $Store
        }
        [PSCustomObject]$bind
    }
    # An object with the properties that the test gives on top of the base ones: a property that is not given is missing
    function script:Merge-Extra {
        param($Base, $Extra)
        foreach ($key in @($Extra.Keys)) { $Base[$key] = $Extra[$key] }
        [PSCustomObject]$Base
    }
    function script:New-Want {
        param([string]$Name = 'SharePoint - 80', [string]$Kind = 'WebApplication', [string]$Pool = 'Pool80', $Bindings = $null, $Extra = @{})
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; Kind = $Kind; Pool = $Pool; Bindings = @($Bindings) }) -Extra $Extra
    }
    function script:New-Site {
        param([string]$Name = 'SharePoint - 80', [string]$State = 'Started', [string]$Pool = 'Pool80', $Bindings = $null, [int]$Id = 100, $Extra = @{})
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; Id = $Id; State = $State; Pool = $Pool; Bindings = @($Bindings) }) -Extra $Extra
    }
    function script:New-Srv {
        param([string]$Name = 'SRVWFE1', [bool]$Web = $true, [bool]$Admin = $false, $Sites = $null, [bool]$Read = $true, $Extra = @{})
        if ($null -eq $Sites) { $Sites = @((New-Site)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; WebApplicationOnline = $Web; CentralAdministrationOnline = $Admin; Read = $Read; Sites = @($Sites) }) -Extra $Extra
    }
    function script:New-WantAuth {
        param([bool]$Windows = $true, [bool]$Anonymous = $false, [bool]$Basic = $false, [bool]$Claims = $true, [bool]$NtlmOnly = $false)
        [PSCustomObject]@{ Windows = $Windows; Anonymous = $Anonymous; Basic = $Basic; Claims = $Claims; NtlmOnly = $NtlmOnly }
    }
    function script:New-HaveAuth {
        param([bool]$Anonymous = $true, [bool]$Windows = $true, [bool]$Basic = $false, [string[]]$Providers = @('Negotiate', 'NTLM'))
        [PSCustomObject]@{ Anonymous = $Anonymous; Windows = $Windows; Basic = $Basic; Providers = @($Providers) }
    }
    function script:New-Identity {
        param([string]$Type = 'SpecificUser', [string]$User = 'CONTOSO\svcspsiisapp', [string]$Sid = '')
        [PSCustomObject]@{ Type = $Type; User = $User; Sid = $Sid }
    }
    function script:New-Cert {
        param([string]$Thumbprint = 'AAAA', [string]$Store = 'My', [bool]$Found = $true, [string]$Subject = 'CN=portal.contoso.com', [string[]]$Names = @('portal.contoso.com'))
        [PSCustomObject]@{ Thumbprint = $Thumbprint; Store = $Store; Found = $Found; Subject = $Subject; Names = @($Names) }
    }
    function script:New-LoopHost {
        param([string]$Name, $Resolves = $true)
        [PSCustomObject]@{ Name = $Name; ResolvesToServer = $Resolves }
    }
    function script:New-Loop {
        param($Disable = $null, [string[]]$Back = @(), $Hosts = @())
        [PSCustomObject]@{ DisableLoopbackCheck = $Disable; BackConnectionHostNames = @($Back); Hosts = @($Hosts) }
    }
    function script:Get-Setting { param($Config = @{}) Get-SPSWeatherIisDriftSetting -Config $Config }
    function script:Get-Disabled { param([string[]]$Check) Get-Setting -Config @{ IisDrift = @{ Disabled = @($Check) } } }
    function script:Get-Excepting { param($Exception) Get-Setting -Config @{ IisDrift = @{ Exceptions = @($Exception) } } }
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
    # The rows of one site on one server, the extra properties of the facts given apart (the bindings are the same on both sides)
    function script:Get-CaseRows {
        param($WantExtra = @{}, $SiteExtra = @{}, $ServerExtra = @{}, $Bindings = $null, $Setting = $null)
        Get-Rows -Want @((New-Want -Bindings $Bindings -Extra $WantExtra)) -Servers @((New-Srv -Sites @((New-Site -Bindings $Bindings -Extra $SiteExtra)) -Extra $ServerExtra)) -Setting $Setting
    }
    function script:Get-Findings { param($Rows) @($Rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }) }
    function script:Get-Said {
        param($Rows)
        $fine = @($Rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site.Length -gt 0 })
        if ($fine.Count -eq 0) { return '' }
        return $fine[0].Detail
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    $script:columns = @('Farm', 'Server', 'Check', 'Site', 'Detail', 'Recommendation', 'IsInfo')
    $script:https = @((New-Bind -Protocol 'https' -Port 443 -HostName 'portal.contoso.com' -Thumbprint 'AAAA'))
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'PoolIdentity: the account of the pool' {
    It 'finds nothing and says it is fine when the SIDs are the same, whatever the names look like (<Name>)' -ForEach @(
        @{ Name = 'the same names'; Iis = 'CONTOSO\svcspsiisapp'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'the case differs'; Iis = 'contoso\SVCSPSIISAPP'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a UPN of an alternate suffix'; Iis = 'svcspsiisapp@fabrikam.net'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a renamed account'; Iis = 'CONTOSO\svcrenamed'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'no domain on one side'; Iis = 'svcspsiisapp'; Want = 'CONTOSO\svcspsiisapp' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = $Want; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -User $Iis -Sid 'S-1-5-21-111-222-333-1104') }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match "its pool runs as $([regex]::Escape($Iis)), the one SharePoint holds"
    }

    It 'compares the SIDs without regard to case' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 's-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\svc' -Sid 'S-1-5-21-111-222-333-1104') }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
    }

    It 'finds a pool that runs as another account when the SIDs differ (<Name>) and says both accounts' -ForEach @(
        @{ Name = 'another user'; Iis = 'CONTOSO\svcother'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'another domain'; Iis = 'FABRIKAM\svcspsiisapp'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a UPN of another domain'; Iis = 'svcspsiisapp@fabrikam.com'; Want = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a user that only starts the same'; Iis = 'CONTOSO\svcspsiisapp2'; Want = 'CONTOSO\svcspsiisapp' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = $Want; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -User $Iis -Sid 'S-1-5-21-111-222-333-1105') }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
        $rows[0].Detail | Should -BeExactly "The pool runs as $Iis, not as $Want, the account SharePoint holds for the web application"
        $rows[0].Server | Should -Be 'SRVWFE1'
        $rows[0].Site | Should -Be 'SharePoint - 80'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'finds two accounts that have the same name and not the same SID (a local account is not the domain account)' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svcapp'; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\svcapp' -Sid 'S-1-5-21-999-888-777-1001') }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
        $rows[0].Detail | Should -BeExactly 'The pool runs as CONTOSO\svcapp, not as CONTOSO\svcapp, the account SharePoint holds for the web application (two different accounts: their SIDs differ)'
    }

    It 'shows the SID when the pool has no user name, and the SID of SharePoint when it holds no name' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = ''; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -User '' -Sid 'S-1-5-21-111-222-333-1105') }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'The pool runs as S-1-5-21-111-222-333-1105, not as S-1-5-21-111-222-333-1104, the account SharePoint holds for the web application'
    }

    It 'judges by the SID when the type was not read' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = [PSCustomObject]@{ Type = ''; User = 'CONTOSO\svc'; Sid = 'S-1-5-21-111-222-333-1105' } }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
    }

    It 'finds a pool that runs as <Type> while a domain account is expected, with no SID needed' -ForEach @(
        @{ Type = 'NetworkService' }
        @{ Type = 'ApplicationPoolIdentity' }
        @{ Type = 'LocalService' }
        @{ Type = 'LocalSystem' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svcspsiisapp' } -SiteExtra @{ PoolIdentity = (New-Identity -Type $Type -User '') }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
        $rows[0].Detail | Should -BeExactly "The pool runs as $Type, not as CONTOSO\svcspsiisapp, the account SharePoint holds for the web application"
    }

    It 'finds a pool that runs as <Type> with the SIDs of both accounts given' -ForEach @(
        @{ Type = 'NetworkService' }
        @{ Type = 'ApplicationPoolIdentity' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svcspsiisapp'; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -Type $Type -User '' -Sid 'S-1-5-21-111-222-333-1104') }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
    }

    It 'does not find Network Service when SharePoint holds Network Service (by name or by SID)' -ForEach @(
        @{ Name = 'by name'; WantExtra = @{ PoolAccount = 'NT AUTHORITY\NETWORK SERVICE' } }
        @{ Name = 'by SID'; WantExtra = @{ PoolAccount = 'Network Service'; PoolAccountSid = 'S-1-5-20' } }
    ) {
        $rows = Get-CaseRows -WantExtra $WantExtra -SiteExtra @{ PoolIdentity = (New-Identity -Type 'NetworkService' -User '') }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its pool runs as NetworkService, the one SharePoint holds'
    }

    It 'finds Network Service when SharePoint holds a domain account that has a SID' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-111-222-333-1104' } -SiteExtra @{ PoolIdentity = (New-Identity -Type 'NetworkService' -User '') }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
    }

    It 'judges nothing and says nothing by account when a SID is empty or not read, even when the names are the same (<Name>)' -ForEach @(
        @{ Name = 'SharePoint SID empty'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = '' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc'; Sid = 'S-1-5-21-1-2-3-4' } } }
        @{ Name = 'SharePoint SID blank'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = '  ' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\other'; Sid = 'S-1-5-21-1-2-3-4' } } }
        @{ Name = 'SharePoint SID $null'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = $null }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc'; Sid = 'S-1-5-21-1-2-3-4' } } }
        @{ Name = 'SharePoint SID missing'; WantExtra = @{ PoolAccount = 'CONTOSO\svc' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc'; Sid = 'S-1-5-21-1-2-3-4' } } }
        @{ Name = 'IIS SID empty'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\other'; Sid = '' } } }
        @{ Name = 'IIS SID $null'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc'; Sid = $null } } }
        @{ Name = 'IIS SID missing'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc' } } }
        @{ Name = 'no SID at all'; WantExtra = @{ PoolAccount = 'CONTOSO\svc' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svc' } } }
    ) {
        $rows = Get-CaseRows -WantExtra $WantExtra -SiteExtra $SiteExtra
        @($rows | Where-Object -FilterScript { $_.Check -eq 'PoolIdentity' }).Count | Should -Be 0
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'pool runs as'
    }

    It 'skips and says nothing when the identity or the account is not read (<Name>)' -ForEach @(
        @{ Name = 'IIS identity $null'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }; SiteExtra = @{ PoolIdentity = $null } }
        @{ Name = 'IIS identity missing'; WantExtra = @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }; SiteExtra = @{} }
        @{ Name = 'a built-in type and no account in SharePoint'; WantExtra = @{ PoolAccount = '' }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'NetworkService'; User = ''; Sid = '' } } }
        @{ Name = 'a built-in type and an account that is $null'; WantExtra = @{ PoolAccount = $null }; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'NetworkService'; User = ''; Sid = '' } } }
        @{ Name = 'a built-in type and an account that is missing'; WantExtra = @{}; SiteExtra = @{ PoolIdentity = [PSCustomObject]@{ Type = 'NetworkService'; User = ''; Sid = '' } } }
    ) {
        $rows = Get-CaseRows -WantExtra $WantExtra -SiteExtra $SiteExtra
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'pool runs as'
    }

    It 'says nothing about the pool identity when the check is off, even when the account differs' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\other' -Sid 'S-1-5-21-1-2-3-5') } -Setting (Get-Disabled -Check 'PoolIdentity')
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'pool runs as'
    }

    It 'says nothing when an exception drops the finding, and gives no Verified row for the site (<Name>)' -ForEach @(
        @{ Name = 'by site'; Exception = @{ Check = 'PoolIdentity'; Site = 'SharePoint - 80' } }
        @{ Name = 'by server'; Exception = @{ Check = 'PoolIdentity'; Server = 'SRVWFE1' } }
        @{ Name = 'by both'; Exception = @{ Check = 'PoolIdentity'; Site = 'sharepoint - 80'; Server = 'srvwfe1.contoso.com' } }
    ) {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\other' -Sid 'S-1-5-21-1-2-3-5') } -Setting (Get-Excepting -Exception $Exception)
        @($rows).Count | Should -Be 0
    }

    It 'keeps the finding when the exception is for another site or server' {
        $setting = Get-Excepting -Exception @{ Check = 'PoolIdentity'; Server = 'SRVOTHER' }
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\other' -Sid 'S-1-5-21-1-2-3-5') } -Setting $setting
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'PoolIdentity'
    }

    It 'has the columns of the other rows, a recommendation that says what to do and that nothing is changed or printed' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' } -SiteExtra @{ PoolIdentity = (New-Identity -User 'CONTOSO\other' -Sid 'S-1-5-21-1-2-3-5') }
        @($rows[0].PSObject.Properties.Name) | Should -Be $columns
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Recommendation | Should -Match 'provision the site again'
        $rows[0].Recommendation | Should -Match 'never changes IIS'
        $rows[0].Recommendation | Should -Match 'never reads or prints a password'
    }

    It 'only judges a server that should host the site and has it' {
        $want = @((New-Want -Extra @{ PoolAccount = 'CONTOSO\svc'; PoolAccountSid = 'S-1-5-21-1-2-3-4' }))
        $other = @{ PoolIdentity = (New-Identity -User 'CONTOSO\other' -Sid 'S-1-5-21-1-2-3-5') }
        $off = Get-Rows -Want $want -Servers @((New-Srv -Web $false -Sites @((New-Site -Extra $other))))
        @($off | Where-Object -FilterScript { $_.Check -eq 'PoolIdentity' }).Count | Should -Be 0
        $none = Get-Rows -Want $want -Servers @((New-Srv -Sites @((New-Site -Name 'Another site' -Extra $other))))
        @($none | Where-Object -FilterScript { $_.Check -eq 'PoolIdentity' }).Count | Should -Be 0
        $unread = Get-Rows -Want $want -Servers @((New-Srv -Read $false -Sites @((New-Site -Extra $other))))
        @($unread).Count | Should -Be 0
    }
}

Describe 'AuthenticationMismatch: the authentication of the zone and of the IIS site' {
    It 'finds nothing for Central Administration, which is classic and NTLM only, and says its authentication' {
        $want = New-Want -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Extra @{ Authentication = (New-WantAuth -Windows $true -Anonymous $false -Basic $false -Claims $false -NtlmOnly $true) }
        $site = New-Site -Name 'SharePoint Central Administration v4' -Extra @{ Authentication = (New-HaveAuth -Anonymous $false -Windows $true -Basic $false -Providers @('NTLM')) }
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Web $false -Admin $true -Sites @($site)))
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its authentication \(Windows with NTLM\) is the one of the zone'
    }

    It 'finds nothing for a claims site that has anonymous on in IIS while SharePoint does not allow anonymous, and says its authentication' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Anonymous $false -Claims $true -NtlmOnly $false) } -SiteExtra @{ Authentication = (New-HaveAuth -Anonymous $true -Providers @('Negotiate', 'NTLM')) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its authentication \(Windows with Negotiate/NTLM, anonymous\) is the one of the zone'
    }

    It 'finds nothing for a claims zone that allows anonymous, with anonymous on in IIS' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Anonymous $true -Claims $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Anonymous $true) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
    }

    It 'warns when a claims site has anonymous OFF in IIS' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Claims $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Anonymous $false) }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AuthenticationMismatch'
        $rows[0].Detail | Should -Match '^Anonymous authentication is off in IIS, and a claims zone of SharePoint has it on'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'fails when SharePoint needs Windows authentication and IIS has it off' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Windows $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $false -Providers @()) }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AuthenticationMismatch'
        $rows[0].Detail | Should -BeExactly 'Windows authentication is off in IIS, and SharePoint needs it for this zone'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
        $rows[0].Recommendation | Should -Match 'users cannot sign in'
        $rows[0].Recommendation | Should -Match 'never changes IIS'
    }

    It 'warns when IIS has Windows authentication and SharePoint has none for the zone' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Windows $false -Claims $true -Anonymous $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $true -Anonymous $true) }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'Windows authentication is on in IIS, and SharePoint has none for this zone'
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'warns about Basic authentication on in IIS while SharePoint has none, and about the other way round' {
        $on = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Basic $false) } -SiteExtra @{ Authentication = (New-HaveAuth -Basic $true) }
        @($on).Count | Should -Be 1
        $on[0].Detail | Should -Match '^Basic authentication is on in IIS, and SharePoint has none for this zone'
        $on[0].Detail | Should -Match 'clear text'
        Get-Severity -Row $on[0] | Should -Be 'warn'
        $off = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Basic $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Basic $false) }
        @($off).Count | Should -Be 1
        $off[0].Detail | Should -BeExactly 'Basic authentication is off in IIS, and SharePoint expects it for this zone'
        Get-Severity -Row $off[0] | Should -Be 'warn'
    }

    It 'compares anonymous exactly on a zone that is not claims (<Name>)' -ForEach @(
        @{ Name = 'on in IIS, off in SharePoint'; Want = $false; Have = $true; Detail = 'Anonymous authentication is on in IIS, and SharePoint does not allow anonymous access' }
        @{ Name = 'off in IIS, on in SharePoint'; Want = $true; Have = $false; Detail = 'Anonymous authentication is off in IIS, and SharePoint allows anonymous access' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Claims $false -Anonymous $Want -NtlmOnly $false) } -SiteExtra @{ Authentication = (New-HaveAuth -Anonymous $Have) }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match "^$Detail"
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'finds nothing on a zone that is not claims when anonymous is the same on both sides (<Anonymous>)' -ForEach @(
        @{ Anonymous = $true }
        @{ Anonymous = $false }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Claims $false -Anonymous $Anonymous) } -SiteExtra @{ Authentication = (New-HaveAuth -Anonymous $Anonymous) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
    }

    It 'warns when the Windows providers are not the expected ones (<Name>)' -ForEach @(
        @{ Name = 'NTLM only expected, Negotiate and NTLM in IIS'; NtlmOnly = $true; Providers = @('Negotiate', 'NTLM'); Have = 'Negotiate, NTLM'; Expects = 'NTLM \(NTLM only\)' }
        @{ Name = 'Kerberos allowed, NTLM only in IIS'; NtlmOnly = $false; Providers = @('NTLM'); Have = 'NTLM'; Expects = 'Negotiate, NTLM \(Kerberos allowed\)' }
        @{ Name = 'Kerberos allowed, Negotiate only in IIS'; NtlmOnly = $false; Providers = @('Negotiate'); Have = 'Negotiate'; Expects = 'Negotiate, NTLM' }
        @{ Name = 'NTLM only expected, another provider'; NtlmOnly = $true; Providers = @('NTLM', 'Negotiate:Kerberos'); Have = 'NTLM, Negotiate:Kerberos'; Expects = 'NTLM \(NTLM only\)' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $NtlmOnly) } -SiteExtra @{ Authentication = (New-HaveAuth -Providers $Providers) }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match "^The Windows providers are $Have in IIS, and SharePoint expects $Expects"
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'compares the providers whatever the case and the order (<Providers>)' -ForEach @(
        @{ NtlmOnly = $false; Providers = @('ntlm', 'NEGOTIATE') }
        @{ NtlmOnly = $false; Providers = @('NTLM', 'Negotiate') }
        @{ NtlmOnly = $false; Providers = @('Negotiate', 'NTLM', 'ntlm') }
        @{ NtlmOnly = $true; Providers = @('ntlm') }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $NtlmOnly) } -SiteExtra @{ Authentication = (New-HaveAuth -Providers $Providers) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
    }

    It 'finds that IIS has no Windows provider when it was read and is empty, with Windows authentication on' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Providers @()) }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AuthenticationMismatch'
        $rows[0].Detail | Should -BeExactly 'IIS has no Windows providers, and SharePoint expects NTLM (NTLM only)'
        $rows[0].IsInfo | Should -BeTrue
        $kerberos = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $false) } -SiteExtra @{ Authentication = (New-HaveAuth -Providers @()) }
        @($kerberos).Count | Should -Be 1
        $kerberos[0].Detail | Should -BeExactly 'IIS has no Windows providers, and SharePoint expects Negotiate, NTLM (Kerberos allowed)'
    }

    It 'does not judge the providers when they were not read, or when one side has no Windows authentication' {
        $unread = [PSCustomObject]@{ Anonymous = $true; Windows = $true; Basic = $false; Providers = $null }
        $none = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $true) } -SiteExtra @{ Authentication = $unread }
        @(Get-Findings -Rows $none).Count | Should -Be 0
        $missing = [PSCustomObject]@{ Anonymous = $true; Windows = $true; Basic = $false }
        $absent = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -NtlmOnly $true) } -SiteExtra @{ Authentication = $missing }
        @(Get-Findings -Rows $absent).Count | Should -Be 0
        $noWindows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Windows $false -Claims $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $false -Providers @()) }
        @(Get-Findings -Rows $noWindows).Count | Should -Be 0
        $unknown = [PSCustomObject]@{ Windows = $true; Claims = $true; Anonymous = $false; Basic = $false }
        $noNtlm = Get-CaseRows -WantExtra @{ Authentication = $unknown } -SiteExtra @{ Authentication = (New-HaveAuth -Providers @()) }
        @(Get-Findings -Rows $noNtlm).Count | Should -Be 0
    }

    It 'puts every difference in one row for the server and the site, the failure first' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Windows $true -Basic $false -Claims $true) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $false -Basic $true -Anonymous $false -Providers @()) }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'AuthenticationMismatch'
        $parts = @($rows[0].Detail -split ' \| ')
        $parts.Count | Should -Be 3
        $parts[0] | Should -Match '^Windows authentication is off in IIS'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'skips and says nothing when the authentication was not read (<Name>)' -ForEach @(
        @{ Name = 'SharePoint $null'; WantExtra = @{ Authentication = $null }; SiteExtra = @{ Authentication = [PSCustomObject]@{ Anonymous = $false; Windows = $true; Basic = $false; Providers = @('NTLM') } } }
        @{ Name = 'SharePoint missing'; WantExtra = @{}; SiteExtra = @{ Authentication = [PSCustomObject]@{ Anonymous = $false; Windows = $true; Basic = $false; Providers = @('NTLM') } } }
        @{ Name = 'IIS $null'; WantExtra = @{ Authentication = [PSCustomObject]@{ Windows = $true; Anonymous = $false; Basic = $false; Claims = $false; NtlmOnly = $true } }; SiteExtra = @{ Authentication = $null } }
        @{ Name = 'IIS missing'; WantExtra = @{ Authentication = [PSCustomObject]@{ Windows = $true; Anonymous = $false; Basic = $false; Claims = $false; NtlmOnly = $true } }; SiteExtra = @{} }
        @{ Name = 'two objects with nothing in them'; WantExtra = @{ Authentication = [PSCustomObject]@{} }; SiteExtra = @{ Authentication = [PSCustomObject]@{} } }
    ) {
        $rows = Get-CaseRows -WantExtra $WantExtra -SiteExtra $SiteExtra
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'its authentication'
    }

    It 'judges what is read and leaves out a flag that is not (<Name>)' -ForEach @(
        @{ Name = 'Basic not read in IIS'; Have = [PSCustomObject]@{ Anonymous = $true; Windows = $true; Providers = @('Negotiate', 'NTLM') }; Basic = $true }
        @{ Name = 'Anonymous not read in IIS'; Have = [PSCustomObject]@{ Windows = $true; Basic = $false; Providers = @('Negotiate', 'NTLM') }; Basic = $false }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Basic $Basic -Claims $true) } -SiteExtra @{ Authentication = $Have }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its authentication \(Windows with Negotiate/NTLM'
    }

    It 'still finds what differs among what is read (Basic not read in IIS, Windows off)' {
        $have = [PSCustomObject]@{ Anonymous = $true; Windows = $false }
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Basic $true -Claims $true) } -SiteExtra @{ Authentication = $have }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'Windows authentication is off in IIS, and SharePoint needs it for this zone'
    }

    It 'says nothing when the check is off, even when Windows authentication is missing in IIS' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $false -Providers @()) } -Setting (Get-Disabled -Check 'AuthenticationMismatch')
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Not -Match 'its authentication'
    }

    It 'gives no row at all when an exception drops the finding (<Name>)' -ForEach @(
        @{ Name = 'by site'; Exception = @{ Check = 'AuthenticationMismatch'; Site = 'SharePoint - 80' } }
        @{ Name = 'by server'; Exception = @{ Check = 'AuthenticationMismatch'; Server = 'SRVWFE1' } }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth) } -SiteExtra @{ Authentication = (New-HaveAuth -Windows $false -Providers @()) } -Setting (Get-Excepting -Exception $Exception)
        @($rows).Count | Should -Be 0
    }

    It 'has the columns of the other rows' {
        $rows = Get-CaseRows -WantExtra @{ Authentication = (New-WantAuth -Basic $false) } -SiteExtra @{ Authentication = (New-HaveAuth -Basic $true) }
        @($rows[0].PSObject.Properties.Name) | Should -Be $columns
        $rows[0].Recommendation | Should -Match 'Basic on in IIS'
        $rows[0].Recommendation | Should -Match 'never changes IIS and never prints a secret'
    }
}

Describe 'CertificateCoverage: the certificate of a secure binding covers the name that it serves' {
    It 'covers the host name <HostName> with the names <Names>: <Covered>' -ForEach @(
        @{ HostName = 'portal.contoso.com'; Names = @('portal.contoso.com'); Covered = $true }
        @{ HostName = 'Portal.Contoso.com'; Names = @('PORTAL.contoso.COM'); Covered = $true }
        @{ HostName = 'portal.contoso.com'; Names = @('*.contoso.com'); Covered = $true }
        @{ HostName = 'portal.contoso.com'; Names = @('*.CONTOSO.com'); Covered = $true }
        @{ HostName = 'portal.b.contoso.com'; Names = @('*.contoso.com'); Covered = $false }
        @{ HostName = 'contoso.com'; Names = @('*.contoso.com'); Covered = $false }
        @{ HostName = 'portal.contoso.com'; Names = @('*.fabrikam.com'); Covered = $false }
        @{ HostName = 'portal.contoso.com'; Names = @('other.contoso.com'); Covered = $false }
        @{ HostName = 'portal.contoso.com'; Names = @('mysites.contoso.com', 'portal.contoso.com', 'search.contoso.com'); Covered = $true }
        @{ HostName = 'portal.contoso.com'; Names = @('mysites.contoso.com', 'search.contoso.com'); Covered = $false }
        @{ HostName = 'portal.contoso.com'; Names = @('mysites.contoso.com', '*.contoso.com'); Covered = $true }
        @{ HostName = 'xcontoso.com'; Names = @('*.contoso.com'); Covered = $false }
        @{ HostName = 'portal.contoso.com'; Names = @(); Covered = $false }
    ) {
        $bindings = @((New-Bind -Protocol 'https' -Port 443 -HostName $HostName -Thumbprint 'AAAA'))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Names $Names)) }
        if ($Covered) {
            @(Get-Findings -Rows $rows).Count | Should -Be 0
            Get-Said -Rows $rows | Should -Match "its certificate covers the host name $([regex]::Escape($HostName.ToLowerInvariant()))|its certificate covers the host name $([regex]::Escape($HostName))"
        }
        else {
            @($rows).Count | Should -Be 1
            $rows[0].Check | Should -Be 'CertificateCoverage'
            $rows[0].Detail | Should -Match "^The certificate \(CN=portal\.contoso\.com\) does not cover $([regex]::Escape($HostName)), served by the binding: https \*:443:$([regex]::Escape($HostName.ToLowerInvariant()))"
        }
    }

    It 'warns, and the row has the columns, the binding, a recommendation that says what to do and that nothing is changed or printed' {
        $rows = Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = @((New-Cert -Names @('other.contoso.com'))) }
        @($rows).Count | Should -Be 1
        @($rows[0].PSObject.Properties.Name) | Should -Be $columns
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Server | Should -Be 'SRVWFE1'
        $rows[0].Site | Should -Be 'SharePoint - 80'
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
        $rows[0].Recommendation | Should -Match 'subject alternative names'
        $rows[0].Recommendation | Should -Match 'Check CertificateCoverage, with Binding'
        $rows[0].Recommendation | Should -Match 'never changes IIS and never prints a key'
    }

    It 'fails when the certificate of the binding is not in the store of the server' {
        $rows = Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = @((New-Cert -Found $false -Subject '' -Names @())) }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'CertificateCoverage'
        $rows[0].Detail | Should -BeExactly 'The certificate AAAA of the binding is not in the store My of the server: https *:443:portal.contoso.com'
        $rows[0].IsInfo | Should -BeFalse
        Get-Severity -Row $rows[0] | Should -Be 'fail'
        $rows[0].Recommendation | Should -Match 'Import the certificate'
    }

    It 'looks the certificate up in the store of the binding' {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA' -Store 'WebHosting'))
        $certs = @((New-Cert -Store 'My'), (New-Cert -Store 'WebHosting' -Found $false -Subject '' -Names @()))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = $certs }
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match 'is not in the store WebHosting of the server'
        $good = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Store 'My' -Found $false -Subject '' -Names @()), (New-Cert -Store 'WebHosting')) }
        @(Get-Findings -Rows $good).Count | Should -Be 0
    }

    It 'compares the thumbprint whatever the case, on either side' {
        $lower = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'aabbcc'))
        $rows = Get-CaseRows -Bindings $lower -ServerExtra @{ Certificates = @((New-Cert -Thumbprint 'AABBCC')) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its certificate covers the host name portal.contoso.com'
        $upper = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AABBCC'))
        $rows = Get-CaseRows -Bindings $upper -ServerExtra @{ Certificates = @((New-Cert -Thumbprint 'aabbcc')) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its certificate covers the host name portal.contoso.com'
    }

    It 'treats an empty store as My on both sides of the binding and of the certificate' {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA' -Store ''))
        $missing = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Store '' -Found $false -Subject '' -Names @())) }
        @($missing).Count | Should -Be 1
        $missing[0].Detail | Should -BeExactly 'The certificate AAAA of the binding is not in the store My of the server: https *:443:portal.contoso.com'
        $fine = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Store 'My')) }
        @(Get-Findings -Rows $fine).Count | Should -Be 0
        $other = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Store '')) }
        @(Get-Findings -Rows $other).Count | Should -Be 0
        Get-Said -Rows $other | Should -Match 'its certificate covers the host name portal.contoso.com'
    }

    It 'never matches a binding in WebHosting with a record of My for the same thumbprint, and the reverse (<Name>)' -ForEach @(
        @{ Name = 'binding WebHosting, record My'; BindingStore = 'WebHosting'; RecordStore = 'My' }
        @{ Name = 'binding default, record WebHosting'; BindingStore = ''; RecordStore = 'WebHosting' }
    ) {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA' -Store $BindingStore))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Store $RecordStore -Found $false -Subject '' -Names @())) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'certificate'
    }

    It 'reports the failure of the binding of the default store when two bindings have the same thumbprint in two stores' {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Thumbprint 'AAAA' -Store 'WebHosting'), (New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA' -Store ''))
        $certs = @((New-Cert -Store 'WebHosting' -Names @('*.contoso.com')), (New-Cert -Store 'My' -Found $false -Subject '' -Names @()))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = $certs }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'CertificateCoverage'
        $rows[0].Detail | Should -BeExactly 'The certificate AAAA of the binding is not in the store My of the server: https *:443:portal.contoso.com'
        Get-Severity -Row $rows[0] | Should -Be 'fail'
    }

    It 'serves the https URLs of the zone on the port of the binding when it has no host header' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'))
        $urls = @('https://portal.contoso.com', 'https://portal.contoso.com/', 'https://other.contoso.com:8443')
        $covered = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -SiteExtra @{} -ServerExtra @{ Certificates = @((New-Cert -Names @('*.contoso.com'))) } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-Findings -Rows $covered).Count | Should -Be 0
        Get-Said -Rows $covered | Should -Match 'its certificate covers the host name portal.contoso.com( |,|\.)'
        Get-Said -Rows $covered | Should -Not -Match 'other.contoso.com'
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -ServerExtra @{ Certificates = @((New-Cert -Subject 'CN=intranet.contoso.com' -Names @('intranet.contoso.com'))) } -Setting (Get-Disabled -Check 'UrlNotBound')
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match '^The certificate \(CN=intranet\.contoso\.com\) does not cover portal\.contoso\.com, served by the binding: https \*:443:$'
    }

    It 'does not give the default certificate the host that a named binding of the site serves (SNI)' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Port 443 -Thumbprint 'BBBB'))
        $certs = @((New-Cert -Thumbprint 'AAAA' -Subject 'CN=portal.contoso.com' -Names @('portal.contoso.com')), (New-Cert -Thumbprint 'BBBB' -Subject 'CN=search.contoso.com' -Names @('search.contoso.com')))
        $urls = @('https://portal.contoso.com', 'https://search.contoso.com')
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -ServerExtra @{ Certificates = $certs } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its certificates cover the host names portal.contoso.com, search.contoso.com'
    }

    It 'still makes the default binding cover the hosts that no named binding serves' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Port 443 -Thumbprint 'BBBB'))
        $certs = @((New-Cert -Thumbprint 'AAAA' -Subject 'CN=search.contoso.com' -Names @('search.contoso.com')), (New-Cert -Thumbprint 'BBBB' -Subject 'CN=search.contoso.com' -Names @('search.contoso.com')))
        $urls = @('https://portal.contoso.com', 'https://search.contoso.com')
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -ServerExtra @{ Certificates = $certs } -Setting (Get-Disabled -Check 'UrlNotBound')
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -BeExactly 'The certificate (CN=search.contoso.com) does not cover portal.contoso.com, served by the binding: https *:443:'
    }

    It 'judges nothing for a default binding when every URL of its port is served by name, whatever the case of the host' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'SEARCH.contoso.com' -Port 443 -Thumbprint 'BBBB'))
        $certs = @((New-Cert -Thumbprint 'AAAA' -Subject 'CN=unrelated' -Names @('unrelated.fabrikam.com')), (New-Cert -Thumbprint 'BBBB' -Subject 'CN=search.contoso.com' -Names @('search.contoso.com')))
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = @('https://search.contoso.com') } -ServerExtra @{ Certificates = $certs } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'its certificate covers the host name SEARCH.contoso.com'
        Get-Said -Rows $rows | Should -Not -Match 'unrelated'
    }

    It 'does not take a host away from a default binding when the named binding is on another port or in http' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Port 8443 -Thumbprint 'BBBB'), (New-Bind -Protocol 'http' -HostName 'portal.contoso.com' -Port 443))
        $certs = @((New-Cert -Thumbprint 'AAAA' -Subject 'CN=other' -Names @('other.contoso.com')), (New-Cert -Thumbprint 'BBBB' -Names @('portal.contoso.com')))
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = @('https://portal.contoso.com') } -ServerExtra @{ Certificates = $certs } -Setting (Get-Disabled -Check 'UrlNotBound')
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match 'does not cover portal\.contoso\.com, served by the binding: https \*:443:$'
    }

    It 'uses the https URLs of the port of the binding, whichever port it is' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 8443 -Thumbprint 'AAAA'))
        $urls = @('https://portal.contoso.com', 'https://other.contoso.com:8443')
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -ServerExtra @{ Certificates = @((New-Cert -Names @('portal.contoso.com'))) } -Setting (Get-Disabled -Check 'UrlNotBound')
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match 'does not cover other\.contoso\.com'
        $rows[0].Detail | Should -Not -Match 'portal\.contoso\.com, served'
    }

    It 'says nothing when a binding without host header has no https URL on its port, or no URL is read' {
        $bindings = @((New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'))
        foreach ($urls in @(@('http://portal.contoso.com'), @('https://portal.contoso.com:8443'), @(), $null)) {
            $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $urls } -ServerExtra @{ Certificates = @((New-Cert -Names @('nothing.contoso.com'))) } -Setting (Get-Disabled -Check 'UrlNotBound')
            @(Get-Findings -Rows $rows).Count | Should -Be 0
            Get-Said -Rows $rows | Should -Not -Match 'its certificate'
        }
    }

    It 'does not judge a name that is an IP address (<Name>)' -ForEach @(
        @{ Name = 'IPv4 host header'; HostName = '10.0.0.5'; Urls = $null }
        @{ Name = 'IPv4 URL'; HostName = ''; Urls = @('https://10.0.0.5') }
        @{ Name = 'IPv6 URL'; HostName = ''; Urls = @('https://[fe80::1]') }
    ) {
        $bindings = @((New-Bind -Protocol 'https' -HostName $HostName -Port 443 -Thumbprint 'AAAA'))
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $Urls } -ServerExtra @{ Certificates = @((New-Cert -Names @('portal.contoso.com'))) } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'its certificate'
    }

    It 'says nothing when the certificates were not read, or the binding has no thumbprint, or the certificate is not listed (<Name>)' -ForEach @(
        @{ Name = 'Certificates $null'; ServerExtra = @{ Certificates = $null }; Thumbprint = 'AAAA' }
        @{ Name = 'Certificates missing'; ServerExtra = @{}; Thumbprint = 'AAAA' }
        @{ Name = 'Certificates empty'; ServerExtra = @{ Certificates = @() }; Thumbprint = 'AAAA' }
        @{ Name = 'binding without thumbprint'; ServerExtra = @{ Certificates = @([PSCustomObject]@{ Thumbprint = 'AAAA'; Store = 'My'; Found = $true; Subject = 'CN=x'; Names = @('x.contoso.com') }) }; Thumbprint = '' }
        @{ Name = 'another certificate listed'; ServerExtra = @{ Certificates = @([PSCustomObject]@{ Thumbprint = 'BBBB'; Store = 'My'; Found = $true; Subject = 'CN=x'; Names = @('x.contoso.com') }) }; Thumbprint = 'AAAA' }
        @{ Name = 'Found not read'; ServerExtra = @{ Certificates = @([PSCustomObject]@{ Thumbprint = 'AAAA'; Store = 'My'; Subject = 'CN=x'; Names = @('x.contoso.com') }) }; Thumbprint = 'AAAA' }
    ) {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint $Thumbprint))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra $ServerExtra
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'its certificate'
    }

    It 'does not judge an http binding' {
        $rows = Get-CaseRows -ServerExtra @{ Certificates = @((New-Cert -Found $false -Names @())) }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'its certificate'
    }

    It 'says nothing when the check is off, even for a certificate that is not in the store' {
        $rows = Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = @((New-Cert -Found $false -Names @())) } -Setting (Get-Disabled -Check 'CertificateCoverage')
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'its certificate'
    }

    It 'takes the binding out of the row with a Binding exception, and gives no row at all when none is left' {
        $setting = Get-Excepting -Exception @{ Check = 'CertificateCoverage'; Binding = '*:443:portal.contoso.com' }
        $rows = Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = @((New-Cert -Names @('other.contoso.com'))) } -Setting $setting
        @($rows).Count | Should -Be 0
        $failing = Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = @((New-Cert -Found $false -Names @())) } -Setting $setting
        @($failing).Count | Should -Be 0
    }

    It 'keeps the other bindings of the row, and the row of a server that the exception does not name' {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Thumbprint 'AAAA'))
        $certs = @((New-Cert -Names @('other.contoso.com')))
        $setting = Get-Excepting -Exception @{ Check = 'CertificateCoverage'; Binding = '*:443:portal.contoso.com' }
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = $certs } -Setting $setting
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match 'search\.contoso\.com'
        $rows[0].Detail | Should -Not -Match ':443:portal\.contoso\.com'
        $other = Get-Excepting -Exception @{ Check = 'CertificateCoverage'; Binding = '*:443:portal.contoso.com'; Server = 'SRVOTHER' }
        @((Get-CaseRows -Bindings $https -ServerExtra @{ Certificates = $certs } -Setting $other)).Count | Should -Be 1
    }

    It 'gives one row for the server and the site, with one sentence for each binding that is not covered' {
        $bindings = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'ok.contoso.com' -Thumbprint 'AAAA'))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Certificates = @((New-Cert -Names @('ok.contoso.com'))) }
        @($rows).Count | Should -Be 1
        @($rows[0].Detail -split ' \| ').Count | Should -Be 2
    }

    It 'says what is fine for one certificate and several names, and for several certificates' {
        $names = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -HostName 'search.contoso.com' -Thumbprint 'AAAA'))
        $rows = Get-CaseRows -Bindings $names -ServerExtra @{ Certificates = @((New-Cert -Names @('*.contoso.com'))) }
        Get-Said -Rows $rows | Should -Match 'its certificate covers the host names portal\.contoso\.com, search\.contoso\.com'
        $two = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA'), (New-Bind -Protocol 'https' -Port 8443 -HostName 'search.contoso.com' -Thumbprint 'BBBB'))
        $rows = Get-CaseRows -Bindings $two -ServerExtra @{ Certificates = @((New-Cert -Thumbprint 'AAAA' -Names @('portal.contoso.com')), (New-Cert -Thumbprint 'BBBB' -Names @('search.contoso.com'))) }
        Get-Said -Rows $rows | Should -Match 'its certificates cover the host names portal\.contoso\.com, search\.contoso\.com'
    }
}

Describe 'UrlNotBound: a URL of the zone that no binding serves' {
    It 'is served by a binding (<Name>)' -ForEach @(
        @{ Name = 'the same host, port and protocol'; Urls = @('http://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }) }
        @{ Name = 'the host in another case'; Urls = @('HTTP://Portal.Contoso.com/'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'PORTAL.contoso.com' }) }
        @{ Name = 'a binding with no host header'; Urls = @('http://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = '' }) }
        @{ Name = 'the default port of https'; Urls = @('https://portal.contoso.com'); Bindings = @(@{ Protocol = 'https'; Port = 443; HostName = 'portal.contoso.com' }) }
        @{ Name = 'a port that is written'; Urls = @('http://portal.contoso.com:8080'); Bindings = @(@{ Protocol = 'http'; Port = 8080; HostName = 'portal.contoso.com' }) }
        @{ Name = 'a path in the URL'; Urls = @('https://portal.contoso.com/sites/team'); Bindings = @(@{ Protocol = 'https'; Port = 443; HostName = '' }) }
        @{ Name = 'several URLs, each served'; Urls = @('http://portal.contoso.com', 'https://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }, @{ Protocol = 'https'; Port = 443; HostName = 'portal.contoso.com' }) }
    ) {
        $bindings = @($Bindings | ForEach-Object -Process { New-Bind -Protocol $_.Protocol -Port $_.Port -HostName $_.HostName })
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $Urls }
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Match 'every URL of the zone is served by a binding'
    }

    It 'is not served (<Name>) and says the binding that is missing' -ForEach @(
        @{ Name = 'the wrong port'; Urls = @('http://portal.contoso.com:8080'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }); Missing = 'http \*:8080:portal\.contoso\.com' }
        @{ Name = 'the wrong protocol'; Urls = @('https://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }); Missing = 'https \*:443:portal\.contoso\.com' }
        @{ Name = 'the wrong host'; Urls = @('http://www.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }); Missing = 'http \*:80:www\.contoso\.com' }
        @{ Name = 'the wrong default port'; Urls = @('http://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 8080; HostName = 'portal.contoso.com' }); Missing = 'http \*:80:portal\.contoso\.com' }
        @{ Name = 'a host in upper case'; Urls = @('HTTPS://Portal.Contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 80; HostName = 'portal.contoso.com' }); Missing = 'https \*:443:portal\.contoso\.com' }
        @{ Name = 'a binding with another protocol on the same port'; Urls = @('https://portal.contoso.com'); Bindings = @(@{ Protocol = 'http'; Port = 443; HostName = '' }); Missing = 'https \*:443:portal\.contoso\.com' }
    ) {
        $bindings = @($Bindings | ForEach-Object -Process { New-Bind -Protocol $_.Protocol -Port $_.Port -HostName $_.HostName })
        $rows = Get-CaseRows -Bindings $bindings -WantExtra @{ Urls = $Urls }
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'UrlNotBound'
        $rows[0].Detail | Should -Match "^A URL of the alternate access mappings of the zone is not served by any binding of the site: $Missing \(for the URL "
        $rows[0].IsInfo | Should -BeTrue
        Get-Severity -Row $rows[0] | Should -Be 'warn'
    }

    It 'has the columns, and a recommendation about a load balancer and the exceptions' {
        $rows = Get-CaseRows -WantExtra @{ Urls = @('https://portal.contoso.com') }
        @($rows[0].PSObject.Properties.Name) | Should -Be $columns
        $rows[0].Site | Should -Be 'SharePoint - 80'
        $rows[0].Server | Should -Be 'SRVWFE1'
        $rows[0].Recommendation | Should -Match 'load balancer that offloads SSL or maps ports'
        $rows[0].Recommendation | Should -Match 'Check UrlNotBound, with Binding'
        $rows[0].Recommendation | Should -Match 'never changes IIS'
    }

    It 'lists every URL of the zone that is not served, once, and not the ones that are' {
        $urls = @('http://portal.contoso.com', 'https://portal.contoso.com', 'https://portal.contoso.com/path', 'http://www.contoso.com:8080')
        $rows = Get-CaseRows -WantExtra @{ Urls = $urls }
        @($rows).Count | Should -Be 1
        $detail = $rows[0].Detail
        $detail | Should -Match 'https \*:443:portal\.contoso\.com'
        $detail | Should -Match 'http \*:8080:www\.contoso\.com'
        $detail | Should -Not -Match 'http \*:80:portal'
        ([regex]::Matches($detail, 'https \*:443:portal')).Count | Should -Be 1
    }

    It 'does not report a URL whose binding is already a MissingBinding' {
        $bindings = @((New-Bind -Protocol 'http'), (New-Bind -Protocol 'https' -Port 443 -HostName 'portal.contoso.com' -Thumbprint 'AAAA'))
        $want = New-Want -Bindings $bindings -Extra @{ Urls = @('http://portal.contoso.com', 'https://portal.contoso.com') }
        $site = New-Site -Bindings @((New-Bind -Protocol 'http'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site)))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'MissingBinding'
    }

    It 'does not report a URL that a missing hostless binding of the same protocol and port stands for' {
        $bindings = @((New-Bind -Protocol 'http'), (New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'))
        $want = New-Want -Bindings $bindings -Extra @{ Urls = @('https://portal.contoso.com', 'https://search.contoso.com:443') }
        $site = New-Site -Bindings @((New-Bind -Protocol 'http'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site)))
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'MissingBinding'
    }

    It 'reports a URL that the missing hostless binding does not stand for (<Name>)' -ForEach @(
        @{ Name = 'another port'; Url = 'https://portal.contoso.com:8443' }
        @{ Name = 'another protocol'; Url = 'http://portal.contoso.com:443' }
    ) {
        $bindings = @((New-Bind -Protocol 'http'), (New-Bind -Protocol 'https' -HostName '' -Port 443 -Thumbprint 'AAAA'))
        $want = New-Want -Bindings $bindings -Extra @{ Urls = @($Url) }
        $site = New-Site -Bindings @((New-Bind -Protocol 'http'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site)))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'UrlNotBound' }).Count | Should -Be 1
    }

    It 'reports it when MissingBinding is off, since nothing else would' {
        $bindings = @((New-Bind -Protocol 'http'), (New-Bind -Protocol 'https' -Port 443 -HostName 'portal.contoso.com' -Thumbprint 'AAAA'))
        $want = New-Want -Bindings $bindings -Extra @{ Urls = @('http://portal.contoso.com', 'https://portal.contoso.com') }
        $site = New-Site -Bindings @((New-Bind -Protocol 'http'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site))) -Setting (Get-Disabled -Check 'MissingBinding')
        @($rows | Where-Object -FilterScript { $_.Check -eq 'UrlNotBound' }).Count | Should -Be 1
    }

    It 'takes the binding out of the row with a Binding exception, and gives no row at all when none is left' {
        $setting = Get-Excepting -Exception @{ Check = 'UrlNotBound'; Binding = '*:443:portal.contoso.com' }
        $rows = Get-CaseRows -WantExtra @{ Urls = @('https://portal.contoso.com') } -Setting $setting
        @($rows).Count | Should -Be 0
        $two = Get-CaseRows -WantExtra @{ Urls = @('https://portal.contoso.com', 'http://www.contoso.com:8080') } -Setting $setting
        @($two).Count | Should -Be 1
        $two[0].Detail | Should -Match 'www\.contoso\.com'
        $two[0].Detail | Should -Not -Match 'portal\.contoso\.com'
    }

    It 'skips and says nothing when the URLs were not read, or hold nothing that can be judged (<Name>)' -ForEach @(
        @{ Name = 'null'; WantExtra = @{ Urls = $null } }
        @{ Name = 'missing'; WantExtra = @{} }
        @{ Name = 'empty'; WantExtra = @{ Urls = @() } }
        @{ Name = 'not URLs'; WantExtra = @{ Urls = @('portal', 'ftp://files.contoso.com', '') } }
    ) {
        $rows = Get-CaseRows -WantExtra $WantExtra
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'every URL'
    }

    It 'says nothing when the check is off' {
        $rows = Get-CaseRows -WantExtra @{ Urls = @('https://portal.contoso.com') } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        Get-Said -Rows $rows | Should -Not -Match 'every URL'
    }

    It 'is judged only on a server that should host the site' {
        $want = New-Want -Extra @{ Urls = @('https://portal.contoso.com') }
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Web $false -Sites @((New-Site))))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'UrlNotBound' }).Count | Should -Be 0
    }
}

Describe 'LoopbackCheck: the host names of the farm that resolve to the server' {
    It 'is fine when DisableLoopbackCheck is 1, with a row for the server and no site' {
        $loop = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        $own = @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' })
        $own.Count | Should -Be 1
        $own[0].Server | Should -Be 'SRVWFE1'
        $own[0].Detail | Should -BeExactly 'No host name of the farm that resolves to this server needs BackConnectionHostNames (DisableLoopbackCheck is 1).'
        @($own[0].PSObject.Properties.Name) | Should -Be $columns
        $own[0].IsInfo | Should -BeTrue
        $own[0].Recommendation | Should -BeExactly ''
        Get-Severity -Row $own[0] | Should -Be 'ok'
    }

    It 'is fine when the host names are in BackConnectionHostNames, whatever the case, and says them' {
        $loop = New-Loop -Back @('PORTAL.contoso.com', 'search.contoso.com', 'other.contoso.com') -Hosts @((New-LoopHost -Name 'portal.contoso.com'), (New-LoopHost -Name 'Search.Contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))
        @(Get-Findings -Rows $rows).Count | Should -Be 0
        $own = @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' })
        $own.Count | Should -Be 1
        $own[0].Detail | Should -BeExactly 'No host name of the farm that resolves to this server needs BackConnectionHostNames (the host names portal.contoso.com, Search.Contoso.com are in BackConnectionHostNames).'
    }

    It 'says the host name in the singular' {
        $loop = New-Loop -Back @('portal.contoso.com') -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $own = @((Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))) | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' })
        $own[0].Detail | Should -Match '\(the host name portal\.contoso\.com is in BackConnectionHostNames\)'
    }

    It 'warns for a host that resolves to the server and is missing, and lists only that host' {
        $loop = New-Loop -Back @('portal.contoso.com') -Hosts @((New-LoopHost -Name 'portal.contoso.com'), (New-LoopHost -Name 'search.contoso.com'), (New-LoopHost -Name 'elsewhere.contoso.com' -Resolves $false))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))
        $found = @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' })
        $found.Count | Should -Be 1
        $found[0].Site | Should -Be ''
        $found[0].Server | Should -Be 'SRVWFE1'
        $found[0].Detail | Should -Match '^The host name search\.contoso\.com resolves to this server and is not in BackConnectionHostNames, and DisableLoopbackCheck is not 1'
        $found[0].Detail | Should -Not -Match 'portal|elsewhere'
        $found[0].IsInfo | Should -BeTrue
        Get-Severity -Row $found[0] | Should -Be 'warn'
        @($found[0].PSObject.Properties.Name) | Should -Be $columns
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'lists several hosts in the plural, with a recommendation that says what to do and that nothing is changed or printed' {
        $loop = New-Loop -Disable 0 -Hosts @((New-LoopHost -Name 'portal.contoso.com'), (New-LoopHost -Name 'search.contoso.com'))
        $found = @((Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))) | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' })
        $found.Count | Should -Be 1
        $found[0].Detail | Should -Match '^The host names portal\.contoso\.com, search\.contoso\.com resolve to this server and are not in BackConnectionHostNames'
        $found[0].Recommendation | Should -Match 'BackConnectionHostNames'
        $found[0].Recommendation | Should -Match 'DisableLoopbackCheck'
        $found[0].Recommendation | Should -Match 'never changes the registry and never prints a secret'
    }

    It 'treats the names of BackConnectionHostNames as exact names, with no wildcard' {
        $loop = New-Loop -Back @('*.contoso.com') -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        @((Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))) | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' }).Count | Should -Be 1
    }

    It 'never judges nor verifies a host that could not be resolved (ResolvesToServer $null)' {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'unknown.contoso.com' -Resolves $null))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop }))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -or $_.Site -eq '' }).Count | Should -Be 0
        $mixed = New-Loop -Back @('portal.contoso.com') -Hosts @((New-LoopHost -Name 'unknown.contoso.com' -Resolves $null), (New-LoopHost -Name 'portal.contoso.com'))
        $own = @((Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $mixed }))) | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' })
        $own.Count | Should -Be 1
        $own[0].Detail | Should -Not -Match 'unknown'
    }

    It 'says nothing when no host that resolves to the server was asked about (<Name>)' -ForEach @(
        @{ Name = 'no host'; Loop = [PSCustomObject]@{ DisableLoopbackCheck = $null; BackConnectionHostNames = @(); Hosts = @() } }
        @{ Name = 'hosts missing'; Loop = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @() } }
        @{ Name = 'hosts $null'; Loop = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @(); Hosts = $null } }
        @{ Name = 'only hosts that resolve elsewhere'; Loop = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @(); Hosts = @([PSCustomObject]@{ Name = 'a.contoso.com'; ResolvesToServer = $false }) } }
        @{ Name = 'a host with no name'; Loop = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @(); Hosts = @([PSCustomObject]@{ Name = ''; ResolvesToServer = $true }) } }
    ) {
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $Loop }))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -or $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'skips a server whose loopback was not read (<Name>)' -ForEach @(
        @{ Name = 'null'; Extra = @{ Loopback = $null } }
        @{ Name = 'missing'; Extra = @{} }
    ) {
        $rows = Get-Rows -Servers @((New-Srv -Extra $Extra))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -or $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'does not judge a server that could not be read' {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Read $false -Extra @{ Loopback = $loop }))
        @($rows).Count | Should -Be 0
    }

    It 'judges a server that hosts no site' {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Web $false -Sites @((New-Site -Name 'Default Web Site' -Bindings @())) -Extra @{ Loopback = $loop }))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' }).Count | Should -Be 1
    }

    It 'says nothing when the check is off' {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop })) -Setting (Get-Disabled -Check 'LoopbackCheck')
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -or $_.Site -eq '' }).Count | Should -Be 0
        $fine = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $fine })) -Setting (Get-Disabled -Check 'LoopbackCheck')
        @($rows | Where-Object -FilterScript { $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'gives no row at all for the loopback of a server that an exception names, and no Verified row for it (<Name>)' -ForEach @(
        @{ Name = 'by server'; Exception = @{ Check = 'LoopbackCheck'; Server = 'SRVWFE1' } }
        @{ Name = 'by server with its domain'; Exception = @{ Check = 'LoopbackCheck'; Server = 'srvwfe1.contoso.com' } }
    ) {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Extra @{ Loopback = $loop })) -Setting (Get-Excepting -Exception $Exception)
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -or $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'keeps the finding of another server than the one an exception names, and does not narrow it by a site' {
        $loop = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $servers = @((New-Srv -Name 'SRVWFE1' -Extra @{ Loopback = $loop }), (New-Srv -Name 'SRVWFE2' -Extra @{ Loopback = $loop }))
        $rows = Get-Rows -Servers $servers -Setting (Get-Excepting -Exception @{ Check = 'LoopbackCheck'; Server = 'SRVWFE1' })
        $found = @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' })
        $found.Count | Should -Be 1
        $found[0].Server | Should -Be 'SRVWFE2'
        $bySite = Get-Rows -Servers $servers -Setting (Get-Excepting -Exception @{ Check = 'LoopbackCheck'; Site = 'SharePoint - 80' })
        @($bySite | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' }).Count | Should -Be 2
    }

    It 'is a row of its own: the site of the server is still said to be fine, and the identities (Check, Server, Site) are unique' {
        $bad = New-Loop -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $good = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Name 'SRVWFE1' -Extra @{ Loopback = $bad }), (New-Srv -Name 'SRVWFE2' -Extra @{ Loopback = $good }))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq 'SharePoint - 80' }).Count | Should -Be 2
        @($rows | Where-Object -FilterScript { $_.Check -eq 'LoopbackCheck' -and $_.Server -eq 'SRVWFE1' }).Count | Should -Be 1
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' -and $_.Server -eq 'SRVWFE2' }).Count | Should -Be 1
        @($rows).Count | Should -Be 4
        $identities = @($rows | ForEach-Object -Process { "$($_.Check)|$($_.Server)|$($_.Site)" })
        @($identities | Select-Object -Unique).Count | Should -Be 4
    }

    It 'does not let a finding of a site take the Verified row of the server away' {
        $good = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Servers @((New-Srv -Sites @((New-Site -Pool 'Another pool')) -Extra @{ Loopback = $good }))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'PoolMismatch' }).Count | Should -Be 1
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' }).Count | Should -Be 1
    }
}

Describe 'NotChecked: what could not be read is never silent' {
    BeforeAll {
        function script:New-Unread {
            param([string]$Component, [string]$Reason = '')
            [PSCustomObject]@{ Component = $Component; Reason = $Reason }
        }
        function script:Get-NotChecked { param($Rows) @($Rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }) }
    }

    It 'says which check was not done when <Component> could not be read (<Where>)' -ForEach @(
        @{ Where = 'Want'; Component = 'PoolAccount'; Check = 'PoolIdentity'; Text = 'the account of the pool in SharePoint' }
        @{ Where = 'Want'; Component = 'PoolAccountSid'; Check = 'PoolIdentity'; Text = 'the SID of the account of the pool in SharePoint' }
        @{ Where = 'Site'; Component = 'PoolIdentity'; Check = 'PoolIdentity'; Text = 'the identity of the pool in IIS' }
        @{ Where = 'Site'; Component = 'PoolIdentitySid'; Check = 'PoolIdentity'; Text = 'the SID of the identity of the pool in IIS' }
        @{ Where = 'Want'; Component = 'Authentication'; Check = 'AuthenticationMismatch'; Text = 'the authentication' }
        @{ Where = 'Site'; Component = 'Authentication'; Check = 'AuthenticationMismatch'; Text = 'the authentication' }
        @{ Where = 'Site'; Component = 'AuthenticationProviders'; Check = 'AuthenticationMismatch'; Text = 'the Windows providers of the authentication' }
        @{ Where = 'Want'; Component = 'Urls'; Check = 'UrlNotBound'; Text = 'the URLs of the alternate access mappings' }
        @{ Where = 'Server'; Component = 'Certificates'; Check = 'CertificateCoverage'; Text = 'the certificates of the bindings' }
    ) {
        $unread = @{ Unread = @((New-Unread -Component $Component)) }
        $rows = Get-CaseRows -Bindings $https -WantExtra $(if ($Where -eq 'Want') { $unread } else { @{} }) -SiteExtra $(if ($Where -eq 'Site') { $unread } else { @{} }) -ServerExtra $(if ($Where -eq 'Server') { $unread } else { @{} })
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly "Could not be read: $Text`: the check $Check was not done for this site."
        $found[0].Server | Should -Be 'SRVWFE1'
        $found[0].Site | Should -Be 'SharePoint - 80'
        $found[0].IsInfo | Should -BeTrue
        Get-Severity -Row $found[0] | Should -Be 'warn'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 0
    }

    It 'has the columns of the other rows and a recommendation that says what to check and that nothing is changed or printed' {
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'Urls' -Reason 'access denied')) }
        $found = Get-NotChecked -Rows $rows
        @($found[0].PSObject.Properties.Name) | Should -Be $columns
        $found[0].Farm | Should -Be 'CONTENT'
        $found[0].Recommendation | Should -Match 'not a finding about IIS'
        $found[0].Recommendation | Should -Match 'farm administrator and a local administrator of the server'
        $found[0].Recommendation | Should -Match 'CredSSP'
        $found[0].Recommendation | Should -Match 'again at the next run'
        $found[0].Recommendation | Should -Match 'never changes IIS and never prints a secret'
    }

    It 'gives the reason only when there is one' {
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'PoolAccount' -Reason '   '), (New-Unread -Component 'Urls' -Reason 'access denied')) }
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly 'Could not be read: the account of the pool in SharePoint, the URLs of the alternate access mappings (access denied): the checks PoolIdentity and UrlNotBound were not done for this site.'
    }

    It 'merges the components of one site in one row, said once each, and names the checks (<Name>)' -ForEach @(
        @{ Name = 'two checks'; Detail = 'Could not be read: the account of the pool in SharePoint, the authentication, the SID of the identity of the pool in IIS: the checks PoolIdentity and AuthenticationMismatch were not done for this site.' }
    ) {
        $want = @{ Unread = @((New-Unread -Component 'PoolAccount'), (New-Unread -Component 'Authentication')) }
        $site = @{ Unread = @((New-Unread -Component 'PoolIdentitySid'), (New-Unread -Component 'Authentication')) }
        $rows = Get-CaseRows -WantExtra $want -SiteExtra $site
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -BeExactly $Detail
    }

    It 'names three checks with commas and and' {
        $want = @{ Unread = @((New-Unread -Component 'PoolAccount'), (New-Unread -Component 'Authentication'), (New-Unread -Component 'Urls')) }
        $rows = Get-CaseRows -WantExtra $want
        @($rows).Count | Should -Be 1
        $rows[0].Detail | Should -Match 'the checks PoolIdentity, AuthenticationMismatch and UrlNotBound were not done for this site\.$'
    }

    It 'is never dropped by an exception, whatever it names (<Name>)' -ForEach @(
        @{ Name = 'the check of the component'; Exception = @{ Check = 'PoolIdentity' } }
        @{ Name = 'the site'; Exception = @{ Check = 'PoolIdentity'; Site = 'SharePoint - 80' } }
        @{ Name = 'the server'; Exception = @{ Check = 'PoolIdentity'; Server = 'SRVWFE1' } }
        @{ Name = 'NotChecked itself'; Exception = @{ Check = 'NotChecked' } }
        @{ Name = 'NotChecked on the server and the site'; Exception = @{ Check = 'NotChecked'; Server = 'SRVWFE1'; Site = 'SharePoint - 80' } }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'PoolAccountSid')) } -Setting (Get-Excepting -Exception $Exception)
        @($rows).Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
    }

    It 'is not dropped by a setting that was built by hand and names NotChecked (turned off, or excepted)' {
        $exception = [PSCustomObject]@{ Check = 'NotChecked'; Site = ''; Server = ''; Binding = '' }
        $setting = [PSCustomObject]@{ Disabled = @('NotChecked'); Exceptions = @($exception) }
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'PoolAccountSid')) } -Setting $setting
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
    }

    It 'is not dropped by the turning off of another check, and not by the turning off of itself' -ForEach @(
        @{ Disable = 'UrlNotBound' }
        @{ Disable = 'PoolMismatch' }
        @{ Disable = 'NotChecked' }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'PoolAccountSid')) } -Setting (Get-Disabled -Check $Disable)
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
    }

    It 'leaves out the components of a check that is turned off, and writes no row when none is left' {
        $both = @{ Unread = @((New-Unread -Component 'PoolAccount'), (New-Unread -Component 'Urls')) }
        $some = Get-CaseRows -WantExtra $both -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-NotChecked -Rows $some).Count | Should -Be 1
        (Get-NotChecked -Rows $some)[0].Detail | Should -BeExactly 'Could not be read: the account of the pool in SharePoint: the check PoolIdentity was not done for this site.'
        $none = Get-CaseRows -WantExtra $both -Setting (Get-Disabled -Check 'UrlNotBound', 'PoolIdentity')
        @(Get-NotChecked -Rows $none).Count | Should -Be 0
        $sole = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'Urls')) } -Setting (Get-Disabled -Check 'UrlNotBound')
        @(Get-NotChecked -Rows $sole).Count | Should -Be 0
    }

    It 'takes the Verified row of the site away, as any finding does' {
        $rows = Get-CaseRows -WantExtra @{ Unread = @((New-Unread -Component 'Urls')) }
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 0
        $clean = Get-CaseRows
        @($clean | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 1
    }

    It 'stays silent for a property that is $null or missing without an Unread entry' {
        $rows = Get-CaseRows -WantExtra @{ PoolAccount = $null; PoolAccountSid = $null; Authentication = $null; Urls = $null } -SiteExtra @{ PoolIdentity = $null; Authentication = $null } -ServerExtra @{ Certificates = $null; Loopback = $null; Unread = @() }
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @(Get-NotChecked -Rows (Get-CaseRows)).Count | Should -Be 0
    }

    It 'says nothing about the certificates for a site that has no secure binding with a certificate (<Name>)' -ForEach @(
        @{ Name = 'http only'; Port = 80; Protocol = 'http'; Thumbprint = '' }
        @{ Name = 'https with no thumbprint'; Port = 443; Protocol = 'https'; Thumbprint = '' }
    ) {
        $bindings = @((New-Bind -Protocol $Protocol -Port $Port -Thumbprint $Thumbprint))
        $rows = Get-CaseRows -Bindings $bindings -ServerExtra @{ Unread = @((New-Unread -Component 'Certificates')) }
        @(Get-NotChecked -Rows $rows).Count | Should -Be 0
    }

    It 'gives one row for the server, with no site, when the loopback could not be read, whatever the number of sites' {
        $sites = @((New-Site -Name 'SharePoint - 80'), (New-Site -Name 'SharePoint - 8080' -Id 200 -Bindings @((New-Bind -Port 8080))))
        $wants = @((New-Want -Name 'SharePoint - 80'), (New-Want -Name 'SharePoint - 8080' -Bindings @((New-Bind -Port 8080))))
        $rows = Get-Rows -Want $wants -Servers @((New-Srv -Sites $sites -Extra @{ Unread = @((New-Unread -Component 'Loopback' -Reason 'registry not reachable')) }))
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 1
        $found[0].Site | Should -BeExactly ''
        $found[0].Server | Should -Be 'SRVWFE1'
        $found[0].Detail | Should -BeExactly 'Could not be read: the loopback settings (registry not reachable): the check LoopbackCheck was not done for this server.'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site.Length -gt 0 }).Count | Should -Be 2
    }

    It 'gives no row for the loopback when its check is off, and takes the Verified row of the server away when it was not read' {
        $unread = @{ Unread = @((New-Unread -Component 'Loopback')) }
        $off = Get-CaseRows -ServerExtra $unread -Setting (Get-Disabled -Check 'LoopbackCheck')
        @(Get-NotChecked -Rows $off).Count | Should -Be 0
        $loop = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-CaseRows -ServerExtra @{ Loopback = $loop; Unread = @((New-Unread -Component 'Loopback')) }
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' }).Count | Should -Be 0
    }

    It 'gives one row for each server and each site' {
        $servers = @((New-Srv -Name 'SRVWFE1'), (New-Srv -Name 'SRVWFE2'))
        $rows = Get-Rows -Want @((New-Want -Extra @{ Unread = @((New-Unread -Component 'Urls')) })) -Servers $servers
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 2
        @($found | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('SRVWFE1', 'SRVWFE2')
    }

    It 'says nothing for a site that the server should not host, that is not in IIS, or a server that could not be read' {
        $unread = @{ Unread = @((New-Unread -Component 'Urls')) }
        $off = Get-Rows -Want @((New-Want -Extra $unread)) -Servers @((New-Srv -Web $false))
        @(Get-NotChecked -Rows $off).Count | Should -Be 0
        $none = Get-Rows -Want @((New-Want -Extra $unread)) -Servers @((New-Srv -Sites @((New-Site -Name 'Another site'))))
        @(Get-NotChecked -Rows $none).Count | Should -Be 0
        $unreadServer = Get-Rows -Want @((New-Want -Extra $unread)) -Servers @((New-Srv -Read $false -Extra @{ Unread = @((New-Unread -Component 'Loopback')) }))
        @($unreadServer).Count | Should -Be 0
    }

    It 'ignores an entry that is not usable and accepts a plain name (<Name>)' -ForEach @(
        @{ Name = 'unknown component'; Entries = @([PSCustomObject]@{ Component = 'Nothing'; Reason = '' }); Expected = 0 }
        @{ Name = 'empty component'; Entries = @([PSCustomObject]@{ Component = ''; Reason = 'x' }); Expected = 0 }
        @{ Name = 'null entry'; Entries = @($null); Expected = 0 }
        @{ Name = 'entry with no Component'; Entries = @([PSCustomObject]@{ Reason = 'x' }); Expected = 0 }
        @{ Name = 'a plain name'; Entries = @('Urls'); Expected = 1 }
        @{ Name = 'the case of the component'; Entries = @([PSCustomObject]@{ Component = 'URLS'; Reason = '' }); Expected = 1 }
    ) {
        $rows = Get-CaseRows -WantExtra @{ Unread = $Entries }
        @(Get-NotChecked -Rows $rows).Count | Should -Be $Expected
    }

    It 'comes after the failures and before the Verified rows' {
        $bindings = @((New-Bind -Protocol 'http'))
        $want = New-Want -Bindings @((New-Bind -Protocol 'http'), (New-Bind -Protocol 'http' -Port 8080)) -Extra @{ Unread = @((New-Unread -Component 'Urls')) }
        $site = New-Site -Bindings $bindings
        $loop = New-Loop -Disable 1 -Hosts @((New-LoopHost -Name 'portal.contoso.com'))
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site) -Extra @{ Loopback = $loop }))
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('MissingBinding', 'NotChecked', 'Verified')
    }
}
