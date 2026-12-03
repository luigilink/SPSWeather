# Tests of the SharePoint read of the Kerberos SPN check (#156): Get-SPSKerberosSpnFact, with fake SharePoint cmdlets. The remote session is
# mocked: the script block runs here. Invoke-Command does not throw for an error of the remote side (#154): the reader says so in an Error
# and never hands back an empty read. The shapes follow what a Subscription Edition lab farm shows: a claims web application has
# DisableKerberos, UseWindowsClaimsAuthenticationProvider and UseWindowsIntegratedAuthentication; the classic Central Administration only
# has UseWindowsIntegratedAuthentication.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        $global:KerbTest.IncludedCentralAdministration = [bool]$IncludeCentralAdministration
        if ($global:KerbTest.AppsThrow) { throw 'access denied to the web applications' }
        if ($global:KerbTest.AppsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the web applications cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:KerbTest.Apps
    }
    function global:Get-SPFarm {
        [CmdletBinding()]
        param()
        if ($global:KerbTest.FarmThrow) { throw 'the farm cannot be read' }
        [PSCustomObject]@{ DefaultServiceAccount = [PSCustomObject]@{ Name = $global:KerbTest.FarmAccount } }
    }

    function script:New-Iis {
        param([bool]$DisableKerberos = $false, [bool]$Claims = $true, [bool]$Integrated = $true, $Bindings = @(), $SecureBindings = @())
        [PSCustomObject]@{
            DisableKerberos                       = $DisableKerberos
            UseWindowsClaimsAuthenticationProvider = $Claims
            UseWindowsIntegratedAuthentication    = $Integrated
            ServerBindings                        = @($Bindings | ForEach-Object -Process { [PSCustomObject]@{ HostHeader = $_; Port = 80 } })
            SecureBindings                        = @($SecureBindings | ForEach-Object -Process { [PSCustomObject]@{ HostHeader = $_; Port = 443 } })
        }
    }
    function script:New-App {
        param([string]$Name = 'Intranet', [string]$Account = 'CONTOSO\svcpool', $Zones = $null, $Aam = $null)
        if ($null -eq $Zones) { $Zones = [ordered]@{ Default = (New-Iis) } }
        if ($null -eq $Aam) { $Aam = @([PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'https://portal.contoso.com' }) }
        [PSCustomObject]@{ DisplayName = $Name; ApplicationPool = [PSCustomObject]@{ ProcessAccount = [PSCustomObject]@{ Name = $Account } }; IisSettings = $Zones; AlternateUrls = @($Aam) }
    }
    function script:Set-Farm {
        param($Apps = $null, [string]$FarmAccount = 'CONTOSO\svcfarm', [switch]$AppsThrow, [switch]$AppsWriteError, [switch]$FarmThrow)
        if ($null -eq $Apps) { $Apps = @((New-App)) }
        $global:KerbTest = @{ Apps = $Apps; FarmAccount = $FarmAccount; AppsThrow = [bool]$AppsThrow; AppsWriteError = [bool]$AppsWriteError; FarmThrow = [bool]$FarmThrow; IncludedCentralAdministration = $false }
    }
    function script:Invoke-Fact {
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock $Arguments }
            Get-SPSKerberosSpnFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }
}

AfterAll {
    foreach ($name in 'Get-SPWebApplication', 'Get-SPFarm') { Remove-Item -Path "Function:\global:$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name KerbTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSKerberosSpnFact: what SharePoint holds' {
    It 'has the web applications with the account of their pool, the zones, and the accounts of the farm, once each' {
        Set-Farm -Apps @((New-App -Name 'Intranet' -Account 'CONTOSO\svcpool'), (New-App -Name 'Portal' -Account 'contoso\SVCPOOL'), (New-App -Name 'Other' -Account 'CONTOSO\svcother'))
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        $fact.Farm | Should -Be 'CONTENT'
        @($fact.WebApplications).Count | Should -Be 3
        $fact.WebApplications[0].Name | Should -Be 'Intranet'
        $fact.WebApplications[0].Account | Should -Be 'CONTOSO\svcpool'
        @($fact.FarmAccounts) | Should -Be @('CONTOSO\svcpool', 'CONTOSO\svcother', 'CONTOSO\svcfarm')
    }

    It 'reads the web applications with Central Administration' {
        Set-Farm
        $null = Invoke-Fact
        $global:KerbTest.IncludedCentralAdministration | Should -BeTrue
    }

    It 'says that Kerberos applies to a zone that allows it and uses Windows authentication (<Name>)' -ForEach @(
        @{ Name = 'claims'; Iis = @{ DisableKerberos = $false; Claims = $true; Integrated = $true }; Expected = $true }
        @{ Name = 'claims only'; Iis = @{ DisableKerberos = $false; Claims = $true; Integrated = $false }; Expected = $true }
        @{ Name = 'classic'; Iis = @{ DisableKerberos = $false; Claims = $false; Integrated = $true }; Expected = $true }
        @{ Name = 'NTLM'; Iis = @{ DisableKerberos = $true; Claims = $true; Integrated = $true }; Expected = $false }
        @{ Name = 'classic NTLM'; Iis = @{ DisableKerberos = $true; Claims = $false; Integrated = $true }; Expected = $false }
        @{ Name = 'no Windows authentication'; Iis = @{ DisableKerberos = $false; Claims = $false; Integrated = $false }; Expected = $false }
    ) {
        $zones = [ordered]@{ Default = (New-Iis -DisableKerberos $Iis.DisableKerberos -Claims $Iis.Claims -Integrated $Iis.Integrated) }
        Set-Farm -Apps @((New-App -Zones $zones))
        $zone = (Invoke-Fact).WebApplications[0].Zones[0]
        $zone.Zone | Should -Be 'Default'
        $zone.Kerberos | Should -Be $Expected
    }

    It 'has the host names of the zone: the alternate access mappings and the host headers, in lower case, once each, without the other zones' {
        $zones = [ordered]@{ Default = (New-Iis -Bindings @('Portal.Contoso.com', '') -SecureBindings @('portal.contoso.com', 'alias.contoso.com')); Intranet = (New-Iis) }
        $aam = @(
            [PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'https://Portal.contoso.com' }
            [PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'http://portal.contoso.com:8080/' }
            [PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'https://other.contoso.com' }
            [PSCustomObject]@{ UrlZone = 'Intranet'; IncomingUrl = 'https://intra.contoso.com' })
        Set-Farm -Apps @((New-App -Zones $zones -Aam $aam))
        $fact = Invoke-Fact
        $default = $fact.WebApplications[0].Zones | Where-Object -FilterScript { $_.Zone -eq 'Default' }
        @($default.Names | Sort-Object) | Should -BeExactly @('alias.contoso.com', 'other.contoso.com', 'portal.contoso.com')
        $intranet = $fact.WebApplications[0].Zones | Where-Object -FilterScript { $_.Zone -eq 'Intranet' }
        @($intranet.Names) | Should -Be @('intra.contoso.com')
    }

    It 'leaves out what is not a host name to register: an address, a wildcard, an address that is not a URL' {
        $zones = [ordered]@{ Default = (New-Iis -Bindings @('10.1.2.3', '*', '*.contoso.com', 'good.contoso.com')) }
        $aam = @([PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'https://192.168.0.5' }, [PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'not a url' }, [PSCustomObject]@{ UrlZone = 'Default'; IncomingUrl = 'https://[fe80::1]/' })
        Set-Farm -Apps @((New-App -Zones $zones -Aam $aam))
        @((Invoke-Fact).WebApplications[0].Zones[0].Names) | Should -Be @('good.contoso.com')
    }

    It 'gives a web application with no zone and no mapping, with no zone' {
        Set-Farm -Apps @((New-App -Zones ([ordered]@{}) -Aam @()))
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        @($fact.WebApplications[0].Zones).Count | Should -Be 0
    }

    It 'gives no web application for a farm with none, and the account of the farm only' {
        Set-Farm -Apps @()
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        @($fact.WebApplications).Count | Should -Be 0
        @($fact.FarmAccounts) | Should -Be @('CONTOSO\svcfarm')
    }
}

Describe 'Get-SPSKerberosSpnFact: when it cannot read, it says so and never gives an empty read' {
    It 'gives an Error, no web application and no account, when a read fails (<Name>)' -ForEach @(
        @{ Name = 'an exception'; Switch = 'AppsThrow'; Message = 'access denied' }
        @{ Name = 'an error that is not terminating'; Switch = 'AppsWriteError'; Message = 'cannot be read' }
        @{ Name = 'the farm'; Switch = 'FarmThrow'; Message = 'the farm cannot be read' }
    ) {
        Set-Farm -Apps @((New-App))
        $global:KerbTest[$Switch] = $true
        $fact = Invoke-Fact
        $fact.Error | Should -Match $Message
        @($fact.WebApplications).Count | Should -Be 0
        @($fact.FarmAccounts).Count | Should -Be 0
    }

    It 'gives an Error when the remote side hands back an error record, as Invoke-Command does' {
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The term Get-SPWebApplication is not recognized'), 'CommandNotFound', [System.Management.Automation.ErrorCategory]::ObjectNotFound, $null) }
            Get-SPSKerberosSpnFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        $fact.Error | Should -Match 'not recognized'
        @($fact.WebApplications).Count | Should -Be 0
    }

    It 'gives an Error when nothing comes back' {
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { }
            Get-SPSKerberosSpnFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        $fact.Error | Should -Be 'no answer'
    }
}
