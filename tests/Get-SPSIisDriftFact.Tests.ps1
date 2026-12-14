# Tests of what Get-SPSIisDriftFact reads for the checks of batch 2 of the IIS drift (#158): the zone, the account of the pool, the
# authentication and the URLs of each zone of each web application. The SharePoint cmdlets are fake and the remote session is mocked.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # The zones of SharePoint are an enumeration: the zone is compared as text
    if (-not ('SPSWeatherTestUrlZone' -as [type])) {
        Add-Type -TypeDefinition 'public enum SPSWeatherTestUrlZone { Default, Intranet, Internet, Custom, Extranet }'
    }
    # A getter of a property that throws, as the ones of SharePoint do (a ScriptProperty that throws gives $null instead)
    if (-not ('SPSWeatherTestBrokenSettings' -as [type])) {
        Add-Type -TypeDefinition @'
public class SPSWeatherTestBrokenPool {
    public string Name = "PoolIntranet";
    public string Username { get { throw new System.InvalidOperationException("access denied"); } }
}
public class SPSWeatherTestBrokenMapping {
    public string UrlZone = "Default";
    public string PublicUrl = "https://intranet.contoso.com";
    public string IncomingUrl { get { throw new System.InvalidOperationException("access denied"); } }
}
public class SPSWeatherTestBrokenWebApplication {
    public string Name = "SharePoint";
    public bool IsAdministrationWebApplication = false;
    public object ApplicationPool;
    public object IisSettings;
    public object AlternateUrls { get { throw new System.InvalidOperationException("access denied"); } }
}
public class SPSWeatherTestBinding {
    public string HostHeader = "intranet.contoso.com";
    public int Port = 443;
}
public class SPSWeatherTestBrokenSettings {
    public string Break = "";
    public string ServerComment = "Broken";
    public object[] ServerBindings = new object[0];
    public object[] SecureBindings = new object[] { new SPSWeatherTestBinding() };
    private bool Read(string name) { if (Break == name) { throw new System.InvalidOperationException("access denied"); } return false; }
    public bool UseWindowsIntegratedAuthentication { get { if (Break == "UseWindowsIntegratedAuthentication") { Read(Break); } return true; } }
    public bool UseWindowsClaimsAuthenticationProvider { get { return Read("UseWindowsClaimsAuthenticationProvider"); } }
    public bool AllowAnonymous { get { return Read("AllowAnonymous"); } }
    public bool UseBasicAuthentication { get { return Read("UseBasicAuthentication"); } }
    public bool UseClaimsAuthentication { get { return Read("UseClaimsAuthentication"); } }
    public bool DisableKerberos { get { return Read("DisableKerberos"); } }
}
'@
    }

    function global:Get-SPServer { [CmdletBinding()] param() @() }
    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        $global:IisFactTest.WebApplications
    }

    # The farm entry point defines a function with this name when none exists: it is the replaceable part of the resolution of an account
    function global:Get-SPSAccountSid {
        param([System.String]$Account)
        $sid = $global:IisFactTest.Sids[$Account]
        if ($null -eq $sid) { throw 'Some or all identity references could not be translated.' }
        $sid
    }

    function script:New-Settings {
        param([string]$Comment = 'SharePoint', [bool]$Windows = $true, [bool]$ClaimsWindows = $false, [bool]$Anonymous = $false, [bool]$Basic = $false, [bool]$Claims = $false, [bool]$DisableKerberos = $false)
        [PSCustomObject]@{
            ServerComment                          = $Comment
            ServerBindings                         = @()
            SecureBindings                         = @([PSCustomObject]@{ HostHeader = 'intranet.contoso.com'; Port = 443 })
            UseWindowsIntegratedAuthentication     = $Windows
            UseWindowsClaimsAuthenticationProvider = $ClaimsWindows
            AllowAnonymous                         = $Anonymous
            UseBasicAuthentication                 = $Basic
            UseClaimsAuthentication                = $Claims
            DisableKerberos                        = $DisableKerberos
        }
    }
    function script:New-Mapping { param($Zone, [string]$Incoming, [string]$Public = '') [PSCustomObject]@{ UrlZone = $Zone; IncomingUrl = $Incoming; PublicUrl = $(if ($Public) { $Public } else { $Incoming }) } }
    function script:New-WebApp {
        param($Zones = $null, $Mappings = @(), [string]$Account = 'CONTOSO\svcspsiisapp', [switch]$Administration)
        if ($null -eq $Zones) { $Zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings) } }
        [PSCustomObject]@{
            Name                           = 'SharePoint'
            IsAdministrationWebApplication = [bool]$Administration
            ApplicationPool                = [PSCustomObject]@{ Name = 'PoolIntranet'; Username = $Account }
            IisSettings                    = $Zones
            AlternateUrls                  = @($Mappings)
        }
    }
    function script:Invoke-DriftFact {
        param($WebApplications)
        $global:IisFactTest = @{ WebApplications = @($WebApplications); Sids = @{ 'CONTOSO\svcspsiisapp' = 'S-1-5-21-1-2-3-1001'; 'svcspsiisapp@contoso.com' = 'S-1-5-21-1-2-3-1001' } }
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSIisDriftFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }
}

AfterAll {
    foreach ($name in 'Get-SPServer', 'Get-SPWebApplication', 'Get-SPSAccountSid') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name IisFactTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisDriftFact: the zone and the account of the pool' {
    It 'gives the zone of each site as text' {
        $zones = [ordered]@{
            ([SPSWeatherTestUrlZone]::Default)  = (New-Settings -Comment 'SharePoint')
            ([SPSWeatherTestUrlZone]::Intranet) = (New-Settings -Comment 'SharePoint - 8080')
        }
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones))
        $fact.Error | Should -Be ''
        @($fact.Expected | ForEach-Object -Process { "$($_.Name):$($_.Zone)" }) | Should -Be @('SharePoint:Default', 'SharePoint - 8080:Intranet')
        $fact.Expected[0].Zone | Should -BeOfType [string]
    }

    It 'gives the account of the pool as SharePoint holds it, for each site of the web application, and never a password' {
        $webApp = New-WebApp -Account 'CONTOSO\svcspsiisapp'
        $webApp.ApplicationPool | Add-Member -MemberType NoteProperty -Name Password -Value 'S3cret!Pool'
        $webApp.ApplicationPool | Add-Member -MemberType NoteProperty -Name SecurePassword -Value (ConvertTo-SecureString 'S3cret!Pool' -AsPlainText -Force)
        $fact = Invoke-DriftFact -WebApplications @($webApp)
        $fact.Expected[0].PoolAccount | Should -Be 'CONTOSO\svcspsiisapp'
        ($fact | ConvertTo-Json -Depth 8) | Should -Not -Match 'S3cret|Password'
    }

    It 'gives an empty account, and keeps reading the rest, when the account cannot be read (<Name>)' -ForEach @(
        @{ Name = 'the read fails'; Break = { param($WebApp) $WebApp.ApplicationPool = [SPSWeatherTestBrokenPool]::new() } }
        @{ Name = 'there is no pool'; Break = { param($WebApp) $WebApp.ApplicationPool = $null } }
    ) {
        $webApp = New-WebApp -Mappings @((New-Mapping -Zone 'Default' -Incoming 'https://intranet.contoso.com'))
        & $Break $webApp
        $fact = Invoke-DriftFact -WebApplications @($webApp)
        $fact.Error | Should -Be ''
        $fact.Expected[0].PoolAccount | Should -Be ''
        $fact.Expected[0].Authentication.Windows | Should -BeTrue
        @($fact.Expected[0].Urls) | Should -Be @('https://intranet.contoso.com')
    }
}

Describe 'Get-SPSIisDriftFact: the SID of the account of the pool' {
    It 'resolves the account (<Name>)' -ForEach @(
        @{ Name = 'DOMAIN\user'; Account = 'CONTOSO\svcspsiisapp' }
        @{ Name = 'a UPN'; Account = 'svcspsiisapp@contoso.com' }
    ) {
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Account $Account))
        $fact.Expected[0].PoolAccount | Should -Be $Account
        $fact.Expected[0].PoolAccountSid | Should -Be 'S-1-5-21-1-2-3-1001'
        @($fact.Expected[0].Unread).Count | Should -Be 0
    }

    It 'gives an empty SID, and says so, when the account is read but cannot be resolved, and keeps the account' {
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Account 'CONTOSO\nobody'))
        $fact.Expected[0].PoolAccount | Should -Be 'CONTOSO\nobody'
        $fact.Expected[0].PoolAccountSid | Should -Be ''
        @($fact.Expected[0].Unread).Count | Should -Be 1
        $fact.Expected[0].Unread[0].Component | Should -Be 'PoolAccountSid'
        $fact.Expected[0].Unread[0].Reason | Should -Match 'SID'
        $fact.Expected[0].Unread[0].Reason | Should -Match 'could not be translated'
    }

    It 'resolves nothing when there is no account, and says only that the account was not read' {
        $webApp = New-WebApp
        $webApp.ApplicationPool = $null
        $fact = Invoke-DriftFact -WebApplications @($webApp)
        $fact.Expected[0].PoolAccountSid | Should -Be ''
        @($fact.Expected[0].Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('PoolAccount')
    }

    It 'gives the SID of the web application to each of its sites' {
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings -Comment 'A'); ([SPSWeatherTestUrlZone]::Intranet) = (New-Settings -Comment 'B') }
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones))
        @($fact.Expected | ForEach-Object -Process { $_.PoolAccountSid }) | Should -Be @('S-1-5-21-1-2-3-1001', 'S-1-5-21-1-2-3-1001')
    }

    It 'resolves the account by itself on a farm where nothing replaces the function (an account that cannot exist is not found)' {
        Remove-Item -Path 'Function:\Get-SPSAccountSid'
        try {
            $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Account 'SPSWEATHERNODOMAIN\spsweather-nobody'))
            $fact.Expected[0].PoolAccountSid | Should -Be ''
            $fact.Expected[0].Unread[0].Component | Should -Be 'PoolAccountSid'
        }
        finally {
            function global:Get-SPSAccountSid {
                param([System.String]$Account)
                $sid = $global:IisFactTest.Sids[$Account]
                if ($null -eq $sid) { throw 'Some or all identity references could not be translated.' }
                $sid
            }
        }
    }
}

Describe 'Get-SPSIisDriftFact: what could not be read (Unread)' {
    It 'is an empty array, never $null, when everything was read' {
        $mappings = @((New-Mapping -Zone 'Default' -Incoming 'https://intranet.contoso.com'))
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Mappings $mappings))
        $null -ne $fact.Expected[0].Unread | Should -BeTrue
        $fact.Expected[0].Unread -is [System.Array] | Should -BeTrue
        @($fact.Expected[0].Unread).Count | Should -Be 0
    }

    It 'says PoolAccount with an empty reason when PowerShell swallowed the failure' {
        $webApp = New-WebApp
        $webApp.ApplicationPool = [SPSWeatherTestBrokenPool]::new()
        $unread = (Invoke-DriftFact -WebApplications @($webApp)).Expected[0].Unread
        @($unread).Count | Should -Be 1
        $unread[0].Component | Should -Be 'PoolAccount'
        $unread[0].Reason | Should -Be ''
        @($unread[0].PSObject.Properties.Name) | Should -Be @('Component', 'Reason')
    }

    It 'says Authentication, with an empty reason when the setting came back $null (<Name>)' -ForEach @(
        @{ Name = 'the getter fails'; Source = { $settings = [SPSWeatherTestBrokenSettings]::new(); $settings.Break = 'AllowAnonymous'; $settings } }
        @{ Name = 'the setting does not exist'; Source = { $settings = New-Settings -Comment 'Broken'; $settings.PSObject.Properties.Remove('DisableKerberos'); $settings } }
    ) {
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (& $Source) }
        $mappings = @((New-Mapping -Zone 'Default' -Incoming 'https://intranet.contoso.com'))
        $unread = @((Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones -Mappings $mappings))).Expected[0].Unread)
        $unread.Count | Should -Be 1
        $unread[0].Component | Should -Be 'Authentication'
        $unread[0].Reason | Should -Be ''
    }

    It 'says Urls, with an empty reason when the mappings came back $null, and with nothing for a zone that has no mapping' -ForEach @(
        @{ Name = 'the getter fails'; Source = { $webApp = [SPSWeatherTestBrokenWebApplication]::new(); $webApp.ApplicationPool = [PSCustomObject]@{ Name = 'PoolIntranet'; Username = 'CONTOSO\svcspsiisapp' }; $webApp.IisSettings = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings) }; $webApp }; Expected = 1 }
        @{ Name = 'a mapping fails'; Source = { $webApp = New-WebApp; $webApp.AlternateUrls = @([SPSWeatherTestBrokenMapping]::new()); $webApp }; Expected = 1 }
        @{ Name = 'no mapping for the zone'; Source = { New-WebApp -Mappings @((New-Mapping -Zone 'Extranet' -Incoming 'https://x.contoso.com')) }; Expected = 0 }
    ) {
        $unread = @((Invoke-DriftFact -WebApplications @((& $Source))).Expected[0].Unread)
        $unread.Count | Should -Be $Expected
        if ($Expected -gt 0) {
            $unread[0].Component | Should -Be 'Urls'
            $unread[0].Reason | Should -Be ''
        }
    }

    It 'lists each component that could not be read, once, for the site concerned only' {
        $broken = [SPSWeatherTestBrokenSettings]::new()
        $broken.Break = 'DisableKerberos'
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = $broken; ([SPSWeatherTestUrlZone]::Intranet) = (New-Settings -Comment 'Fine') }
        $webApp = New-WebApp -Zones $zones -Account 'CONTOSO\nobody'
        $webApp.PSObject.Properties.Remove('AlternateUrls')
        $fact = Invoke-DriftFact -WebApplications @($webApp)
        @($fact.Expected[0].Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('PoolAccountSid', 'Authentication', 'Urls')
        @($fact.Expected[1].Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('PoolAccountSid', 'Urls')
    }

    It 'never holds a secret' {
        $webApp = New-WebApp
        $webApp.ApplicationPool | Add-Member -MemberType NoteProperty -Name Password -Value 'S3cret!Pool'
        ((Invoke-DriftFact -WebApplications @($webApp)) | ConvertTo-Json -Depth 8) | Should -Not -Match 'S3cret|Password'
    }
}

Describe 'Get-SPSIisDriftFact: the authentication of the zone' {
    It 'reads the classic Central Administration: Windows, no anonymous, no claims, NTLM only' {
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings -Comment 'SharePoint Central Administration v4' -Windows $true -DisableKerberos $true) }
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones -Administration))
        $authentication = $fact.Expected[0].Authentication
        $authentication.Windows | Should -BeTrue
        $authentication.Anonymous | Should -BeFalse
        $authentication.Basic | Should -BeFalse
        $authentication.Claims | Should -BeFalse
        $authentication.NtlmOnly | Should -BeTrue
        @($authentication.PSObject.Properties.Name) | Should -Be @('Windows', 'Anonymous', 'Basic', 'Claims', 'NtlmOnly')
    }

    It 'reads a claims web application: the Windows claims provider counts as Windows' {
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings -Windows $false -ClaimsWindows $true -Claims $true -DisableKerberos $false) }
        $authentication = (Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones))).Expected[0].Authentication
        $authentication.Windows | Should -BeTrue
        $authentication.Claims | Should -BeTrue
        $authentication.NtlmOnly | Should -BeFalse
        $authentication.Anonymous | Should -BeFalse
    }

    It 'reads anonymous and basic, and Windows off when neither Windows setting is on' {
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings -Windows $false -ClaimsWindows $false -Anonymous $true -Basic $true) }
        $authentication = (Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones))).Expected[0].Authentication
        $authentication.Windows | Should -BeFalse
        $authentication.Anonymous | Should -BeTrue
        $authentication.Basic | Should -BeTrue
    }

    It 'reads each zone on its own' {
        $zones = [ordered]@{
            ([SPSWeatherTestUrlZone]::Default)  = (New-Settings -Comment 'Default' -Windows $true)
            ([SPSWeatherTestUrlZone]::Extranet) = (New-Settings -Comment 'Extranet' -Windows $false -Anonymous $true)
        }
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones))
        $fact.Expected[0].Authentication.Windows | Should -BeTrue
        $fact.Expected[1].Authentication.Windows | Should -BeFalse
        $fact.Expected[1].Authentication.Anonymous | Should -BeTrue
    }

    It 'gives $null, never a false, when a setting cannot be read, and keeps the account, the URLs and the other sites (<Name>)' -ForEach @(
        @{ Name = 'the read of a setting fails'; Break = { $settings = [SPSWeatherTestBrokenSettings]::new(); $settings.Break = 'AllowAnonymous'; $settings } }
        @{ Name = 'the read of the Windows setting fails'; Break = { $settings = [SPSWeatherTestBrokenSettings]::new(); $settings.Break = 'UseWindowsIntegratedAuthentication'; $settings } }
        @{ Name = 'the setting does not exist'; Break = { $settings = New-Settings -Comment 'Broken'; $settings.PSObject.Properties.Remove('DisableKerberos'); $settings } }
        @{ Name = 'the Windows claims provider fails'; Break = { $settings = [SPSWeatherTestBrokenSettings]::new(); $settings.Break = 'UseWindowsClaimsAuthenticationProvider'; $settings } }
    ) {
        $broken = & $Break
        $zones = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = $broken; ([SPSWeatherTestUrlZone]::Intranet) = (New-Settings -Comment 'Fine') }
        $mappings = @((New-Mapping -Zone 'Default' -Incoming 'https://intranet.contoso.com'))
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones -Mappings $mappings))
        $fact.Error | Should -Be ''
        $null -eq $fact.Expected[0].Authentication | Should -BeTrue
        $fact.Expected[0].PoolAccount | Should -Be 'CONTOSO\svcspsiisapp'
        @($fact.Expected[0].Urls) | Should -Be @('https://intranet.contoso.com')
        @($fact.Expected[0].Bindings).Count | Should -Be 1
        $fact.Expected[1].Authentication.Windows | Should -BeTrue
    }
}

Describe 'Get-SPSIisDriftFact: the URLs of the zone' {
    It 'has the incoming and the public URL of the alternate access mappings of that zone only' {
        $mappings = @(
            (New-Mapping -Zone ([SPSWeatherTestUrlZone]::Default) -Incoming 'http://intranet' -Public 'https://intranet.contoso.com')
            (New-Mapping -Zone ([SPSWeatherTestUrlZone]::Intranet) -Incoming 'http://portal.contoso.com:8080')
            (New-Mapping -Zone ([SPSWeatherTestUrlZone]::Extranet) -Incoming 'https://extranet.fabrikam.com')
        )
        $zones = [ordered]@{
            ([SPSWeatherTestUrlZone]::Default)  = (New-Settings -Comment 'Default')
            ([SPSWeatherTestUrlZone]::Intranet) = (New-Settings -Comment 'Intranet')
        }
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Zones $zones -Mappings $mappings))
        @($fact.Expected[0].Urls) | Should -Be @('http://intranet', 'https://intranet.contoso.com')
        @($fact.Expected[1].Urls) | Should -Be @('http://portal.contoso.com:8080')
        ($fact.Expected | ForEach-Object -Process { $_.Urls }) | Should -Not -Match 'fabrikam'
    }

    It 'compares the zone as text, whatever its type' {
        $mappings = @((New-Mapping -Zone 'Default' -Incoming 'https://as-text.contoso.com'), (New-Mapping -Zone ([SPSWeatherTestUrlZone]::Default) -Incoming 'https://as-enum.contoso.com'))
        $fact = Invoke-DriftFact -WebApplications @((New-WebApp -Mappings $mappings))
        @($fact.Expected[0].Urls) | Should -Be @('https://as-text.contoso.com', 'https://as-enum.contoso.com')
    }

    It 'has each URL once, trimmed and without its trailing slash' {
        $mappings = @(
            (New-Mapping -Zone 'Default' -Incoming ' https://intranet.contoso.com/ ' -Public 'https://intranet.contoso.com')
            (New-Mapping -Zone 'Default' -Incoming 'HTTPS://Intranet.Contoso.com' -Public 'https://intranet.contoso.com//')
            (New-Mapping -Zone 'Default' -Incoming 'http://intranet.contoso.com/path/' -Public '')
        )
        $urls = @((Invoke-DriftFact -WebApplications @((New-WebApp -Mappings $mappings))).Expected[0].Urls)
        $urls | Should -Be @('https://intranet.contoso.com', 'http://intranet.contoso.com/path')
    }

    It 'gives an empty array when the zone has no mapping, and still an array for a single URL' {
        $none = (Invoke-DriftFact -WebApplications @((New-WebApp -Mappings @((New-Mapping -Zone 'Extranet' -Incoming 'https://x.contoso.com'))))).Expected[0].Urls
        $null -ne $none | Should -BeTrue
        @($none).Count | Should -Be 0
        $one = (Invoke-DriftFact -WebApplications @((New-WebApp -Mappings @((New-Mapping -Zone 'Default' -Incoming 'https://one.contoso.com'))))).Expected[0].Urls
        @($one).Count | Should -Be 1
        $one -is [System.Array] | Should -BeTrue
    }

    It 'gives $null, never an empty array, when the mappings cannot be read (<Name>), and keeps the rest' -ForEach @(
        @{ Name = 'the read fails'; Break = { $webApp = [SPSWeatherTestBrokenWebApplication]::new(); $webApp.ApplicationPool = [PSCustomObject]@{ Name = 'PoolIntranet'; Username = 'CONTOSO\svcspsiisapp' }; $webApp.IisSettings = [ordered]@{ ([SPSWeatherTestUrlZone]::Default) = (New-Settings) }; $webApp } }
        @{ Name = 'a mapping fails'; Break = { $webApp = New-WebApp; $webApp.AlternateUrls = @([SPSWeatherTestBrokenMapping]::new()); $webApp } }
        @{ Name = 'there is no such property'; Break = { $webApp = New-WebApp; $webApp.PSObject.Properties.Remove('AlternateUrls'); $webApp } }
    ) {
        $webApp = & $Break
        $fact = Invoke-DriftFact -WebApplications @($webApp)
        $fact.Error | Should -Be ''
        $null -eq $fact.Expected[0].Urls | Should -BeTrue
        $fact.Expected[0].PoolAccount | Should -Be 'CONTOSO\svcspsiisapp'
        $fact.Expected[0].Authentication.Windows | Should -BeTrue
        @($fact.Expected[0].Bindings).Count | Should -Be 1
    }
}

Describe 'Get-SPSIisDriftFact: the failure of the whole read' {
    It 'is still an Error text, never thrown' {
        $global:IisFactTest = @{ WebApplications = @() }
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            function global:Get-SPWebApplication { [CmdletBinding()] param([switch]$IncludeCentralAdministration) throw 'the farm is not reachable' }
            try { Get-SPSIisDriftFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT' }
            finally { Remove-Item -Path 'Function:\Get-SPWebApplication' -ErrorAction SilentlyContinue }
        }
        $fact.Error | Should -Match 'not reachable'
        @($fact.Expected).Count | Should -Be 0
    }
}
