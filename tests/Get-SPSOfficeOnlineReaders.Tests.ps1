# Tests of the reads of the Office Online Server check (#155): Get-SPSOfficeOnlineFact (what SharePoint holds, with fake SharePoint cmdlets and
# a fake of the internal type that keeps the proof keys) and Get-SPSOfficeOnlineProbe (what a server gets from the discovery, with a fake
# Invoke-WebRequest). The remote sessions are mocked: the script blocks run here. Invoke-Command does not throw for an error of the remote side
# (#154): the readers say so in an Error and never hand back an empty read.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:typeName = 'Microsoft.SharePoint.Administration.SPFileUrlRedirectManager'

    # The reader tells a service instance by its .NET type name, as the other collectors do
    if (-not ('SPWebServiceInstance' -as [type])) {
        Add-Type -TypeDefinition 'public class SPWebServiceInstance { public string TypeName; public string Status; public object Service; }'
    }
    if (-not ('FakeWebException' -as [type])) {
        Add-Type -TypeDefinition 'public class FakeWebException : System.Exception { public object Response; public FakeWebException(string message, object response) : base(message) { Response = response; } }'
    }

    function global:Get-SPWOPIBinding {
        [CmdletBinding()]
        param()
        if ($global:OosTest.BindingsThrow) { throw 'access denied to the WOPI bindings' }
        if ($global:OosTest.BindingsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the WOPI bindings cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:OosTest.Bindings
    }
    function global:Get-SPWOPIZone { [CmdletBinding()] param() $global:OosTest.Zone }
    function global:Get-SPSecurityTokenServiceConfig { [CmdletBinding()] param() [PSCustomObject]@{ AllowOAuthOverHttp = $global:OosTest.OAuth } }
    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        $global:OosTest.Calls.WebApplications++
        if ($global:OosTest.WebApplicationsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the web applications cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:OosTest.WebApplications
    }
    function global:Get-SPServer { [CmdletBinding()] param() $global:OosTest.Servers }
    function global:Get-SPServiceInstance {
        [CmdletBinding()]
        param($Server)
        $list = $global:OosTest.Instances[$Server.Name]
        if ($null -ne $list) { $list }
    }
    function global:Invoke-WebRequest {
        [CmdletBinding()]
        param($Uri, [switch]$UseBasicParsing, $TimeoutSec)
        [void]$global:OosTest.Requests.Add(@{ Uri = "$Uri"; TimeoutSec = $TimeoutSec })
        $answer = $global:OosTest.Answers["$Uri"]
        if ($null -eq $answer) { throw [FakeWebException]::new('The remote name could not be resolved', $null) }
        if ($answer -is [scriptblock]) { return (& $answer) }
        $answer
    }

    function script:Get-Print { param([string]$Text) $hash = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)); ([BitConverter]::ToString($hash) -replace '-', '') }
    function script:New-Instance {
        param([string]$TypeName = 'Microsoft SharePoint Foundation Web Application', [string]$Status = 'Online')
        $instance = New-Object -TypeName SPWebServiceInstance
        $instance.TypeName = $TypeName
        $instance.Status = $Status
        $instance
    }
    function script:Set-Farm {
        param($Bindings = $null, [string]$Zone = 'external-https', $OAuth = $false, $WebApplications = $null, $Servers = $null, $Instances = $null, [hashtable]$Answers = @{}, [switch]$BindingsThrow, [switch]$BindingsWriteError, [switch]$WebApplicationsWriteError)
        if ($null -eq $Bindings) { $Bindings = @([PSCustomObject]@{ ServerName = 'oos.contoso.com'; WopiZone = 'external-https' }, [PSCustomObject]@{ ServerName = 'oos.contoso.com'; WopiZone = 'external-https' }) }
        if ($null -eq $WebApplications) { $WebApplications = @([PSCustomObject]@{ DisplayName = 'SharePoint'; UseClaimsAuthentication = $true }) }
        if ($null -eq $Servers) { $Servers = @([PSCustomObject]@{ Name = 'WFE1'; Role = 'WebFrontEnd' }, [PSCustomObject]@{ Name = 'APP1'; Role = 'Application' }) }
        if ($null -eq $Instances) { $Instances = @{ WFE1 = @((New-Instance)); APP1 = @((New-Instance -Status 'Disabled')) } }
        $global:OosTest = @{
            Bindings = $Bindings; Zone = $Zone; OAuth = $OAuth; WebApplications = $WebApplications; Servers = $Servers; Instances = $Instances
            Answers = $Answers; Requests = (New-Object -TypeName System.Collections.ArrayList); Calls = @{ WebApplications = 0 }
            BindingsThrow = [bool]$BindingsThrow; BindingsWriteError = [bool]$BindingsWriteError; WebApplicationsWriteError = [bool]$WebApplicationsWriteError
        }
    }
    function script:Invoke-Fact {
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSOfficeOnlineFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }
    function script:New-Discovery {
        param([int]$Apps = 3, $Zones = @('internal-http', 'external-https'), [string]$Current = 'CURRENT-KEY-VALUE', [string]$Old = 'OLD-KEY-VALUE', [switch]$NoKey, [string]$Root = 'wopi-discovery', [string]$Prefix = '')
        $zoneXml = ($Zones | ForEach-Object -Process { $zone = $_; '<net-zone name="' + $zone + '">' + ((@(if ($Apps -gt 0) { 1..$Apps }) | ForEach-Object -Process { '<app name="App' + $_ + '"><action name="view" ext="doc" urlsrc="https://oos.contoso.com/w/view.aspx?"/></app>' }) -join '') + '</net-zone>' }) -join ''
        $key = if ($NoKey) { '' } else { '<proof-key value="' + $Current + '" oldvalue="' + $Old + '" modulus="MOD" exponent="AQAB"/>' }
        '<?xml version="1.0" encoding="utf-8"?>' + $Prefix + "<$Root>$zoneXml$key</$Root>"
    }
    function script:Invoke-Probe {
        param([string[]]$Endpoint = @('https://oos.contoso.com/hosting/discovery'))
        $global:OosEndpoint = $Endpoint
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSOfficeOnlineProbe -Server 'WFE1.contoso.com' -InstallAccount $Cred -Endpoint $global:OosEndpoint
        }
    }
    function script:New-Response { param([int]$Status = 200, [string]$Content = '') [PSCustomObject]@{ StatusCode = $Status; Content = $Content } }
}

AfterAll {
    foreach ($name in 'Get-SPWOPIBinding', 'Get-SPWOPIZone', 'Get-SPSecurityTokenServiceConfig', 'Get-SPWebApplication', 'Get-SPServer', 'Get-SPServiceInstance', 'Invoke-WebRequest') { Remove-Item -Path "Function:\global:$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name OosTest, OosEndpoint -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

# The type that keeps the proof keys is internal to SharePoint and the fake is loaded for the rest of the process, so this test comes first
Describe 'Get-SPSOfficeOnlineFact: the proof keys when SharePoint does not have the internal type' {
    It 'says so, and gives the rest of the facts' -Skip:([bool]($script:typeName -as [type])) {
        Set-Farm
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        $fact.ProofKeyError | Should -Match 'SPFileUrlRedirectManager'
        @($fact.ProofKey).Count | Should -Be 0
        @($fact.Bindings).Count | Should -Be 1
    }
}

Describe 'Get-SPSOfficeOnlineFact: what SharePoint holds' {
    BeforeAll {
        # The fake of the internal type: a static Local with a non-public DiscoveryProofKeys, like SharePoint, and sets with non-public properties
        if (-not ($script:typeName -as [type])) {
            Add-Type -TypeDefinition @'
namespace Microsoft.SharePoint.Administration {
    public class SPPersistedProofKeySet {
        private string Current { get { return _current; } }
        private string Old { get { return _old; } }
        private string ServerName { get { return _server; } }
        private string DiscoveryEndpoint { get { return _endpoint; } }
        private string _current; private string _old; private string _server; private string _endpoint;
        public SPPersistedProofKeySet(string server, string endpoint, string current, string old) { _server = server; _endpoint = endpoint; _current = current; _old = old; }
    }
    public class SPFileUrlRedirectManager {
        public static string Behavior = "Normal";
        public static System.Collections.Generic.List<SPPersistedProofKeySet> Sets = new System.Collections.Generic.List<SPPersistedProofKeySet>();
        public static SPFileUrlRedirectManager Local { get { if (Behavior == "Throw") { throw new System.InvalidOperationException("the proof keys cannot be read"); } return new SPFileUrlRedirectManager(); } }
        internal System.Collections.Generic.List<SPPersistedProofKeySet> DiscoveryProofKeys { get { return Sets; } }
    }
}
'@
        }
        $script:manager = $script:typeName -as [type]
        function script:Set-ProofKeys {
            param($Sets = @(), [string]$Behavior = 'Normal')
            $script:manager::Behavior = $Behavior
            $script:manager::Sets.Clear()
            foreach ($set in $Sets) { $script:manager::Sets.Add((New-Object -TypeName 'Microsoft.SharePoint.Administration.SPPersistedProofKeySet' -ArgumentList $set.Server, $set.Endpoint, $set.Current, $set.Old)) }
        }
    }
    AfterAll { if ($script:manager) { $script:manager::Behavior = 'Normal'; $script:manager::Sets.Clear() } }

    It 'has the bindings grouped by Office Online Server and zone, the zone, the setting of OAuth, the web applications and the servers that host them' {
        Set-ProofKeys
        $bindings = @([PSCustomObject]@{ ServerName = 'OOS.contoso.com'; WopiZone = 'external-https' }, [PSCustomObject]@{ ServerName = 'OOS.contoso.com'; WopiZone = 'external-https' }, [PSCustomObject]@{ ServerName = 'oos.contoso.com'; WopiZone = 'external-https' }, [PSCustomObject]@{ ServerName = 'oos2.contoso.com'; WopiZone = 'internal-http' })
        $apps = @([PSCustomObject]@{ DisplayName = 'SharePoint'; UseClaimsAuthentication = $true }, [PSCustomObject]@{ DisplayName = 'Legacy'; UseClaimsAuthentication = $false })
        Set-Farm -Bindings $bindings -Zone 'internal-http' -OAuth $true -WebApplications $apps
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        $fact.Zone | Should -Be 'internal-http'
        $fact.AllowOAuthOverHttp | Should -BeTrue
        @($fact.Bindings).Count | Should -Be 2
        $first = @($fact.Bindings | Where-Object -FilterScript { $_.Server -ieq 'oos.contoso.com' })[0]
        $first.Count | Should -Be 3
        $first.Zone | Should -Be 'external-https'
        @($fact.WebApplications | ForEach-Object -Process { "$($_.Name):$($_.Claims)" }) | Should -Be @('SharePoint:True', 'Legacy:False')
        @($fact.Server | ForEach-Object -Process { "$($_.Name):$($_.WebApplicationOnline)" }) | Should -Be @('WFE1:True', 'APP1:False')
    }

    It 'gives the proof keys as fingerprints, with their server and their endpoint, and never the keys' {
        Set-ProofKeys -Sets @(@{ Server = 'oos.contoso.com'; Endpoint = 'https://oos.contoso.com/hosting/discovery'; Current = 'CURRENT-KEY-VALUE'; Old = 'OLD-KEY-VALUE' })
        Set-Farm
        $fact = Invoke-Fact
        $fact.ProofKeyError | Should -Be ''
        @($fact.ProofKey).Count | Should -Be 1
        $fact.ProofKey[0].Server | Should -Be 'oos.contoso.com'
        $fact.ProofKey[0].Endpoint | Should -Be 'https://oos.contoso.com/hosting/discovery'
        $fact.ProofKey[0].Current | Should -Be (Get-Print -Text 'CURRENT-KEY-VALUE')
        $fact.ProofKey[0].Old | Should -Be (Get-Print -Text 'OLD-KEY-VALUE')
        ($fact | ConvertTo-Json -Depth 6) | Should -Not -Match 'CURRENT-KEY-VALUE|OLD-KEY-VALUE'
    }

    It 'says that it could not read the proof keys, and still gives the rest, when SharePoint refuses (<Name>)' -ForEach @(
        @{ Name = 'the type raises an error'; Behavior = 'Throw'; Message = 'cannot be read' }
    ) {
        Set-ProofKeys -Sets @(@{ Server = 'oos.contoso.com'; Endpoint = 'https://oos.contoso.com/hosting/discovery'; Current = 'X'; Old = 'Y' }) -Behavior $Behavior
        Set-Farm
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        $fact.ProofKeyError | Should -Match $Message
        @($fact.ProofKey).Count | Should -Be 0
        @($fact.Bindings).Count | Should -Be 1
        @($fact.WebApplications).Count | Should -Be 1
    }

    It 'has no proof key and no error when SharePoint keeps none' {
        Set-ProofKeys
        Set-Farm
        $fact = Invoke-Fact
        $fact.ProofKeyError | Should -Be ''
        @($fact.ProofKey).Count | Should -Be 0
    }

    It 'reads nothing more than the bindings when there is none: a farm without Office Online adds nothing' {
        Set-ProofKeys
        Set-Farm -Bindings @()
        $fact = Invoke-Fact
        $fact.Error | Should -Be ''
        @($fact.Bindings).Count | Should -Be 0
        $global:OosTest.Calls.WebApplications | Should -Be 0
    }

    It 'leaves OAuth over HTTP unknown when SharePoint does not say' {
        Set-ProofKeys
        Set-Farm -OAuth $null
        (Invoke-Fact).AllowOAuthOverHttp | Should -BeNullOrEmpty
    }

    It 'is returned as an Error when a read fails, whether it stops or not (<Name>)' -ForEach @(
        @{ Name = 'the bindings raise an error'; Arguments = @{ BindingsThrow = $true }; Message = 'WOPI bindings' }
        @{ Name = 'the bindings fail without stopping'; Arguments = @{ BindingsWriteError = $true }; Message = 'WOPI bindings' }
        @{ Name = 'the web applications fail without stopping'; Arguments = @{ WebApplicationsWriteError = $true }; Message = 'web applications' }
    ) {
        Set-ProofKeys
        Set-Farm @Arguments
        $fact = Invoke-Fact
        $fact.Error | Should -Match $Message
        @($fact.Bindings).Count | Should -Be 0
    }

    It 'turns a transport that hands back an error record, nothing or another object into an Error (<Name>)' -ForEach @(
        @{ Name = 'an error record'; Answer = { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WS-Management service cannot process the request'), 'RemoteError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null) } }
        @{ Name = 'nothing'; Answer = { $null } }
        @{ Name = 'another object'; Answer = { [PSCustomObject]@{ Something = 1 } } }
    ) {
        $global:OosTestAnswer = $Answer
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $global:OosTestAnswer }
            Get-SPSOfficeOnlineFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        Remove-Variable -Name OosTestAnswer -Scope Global -ErrorAction SilentlyContinue
        $fact.Error | Should -Not -BeNullOrEmpty
        @($fact.Bindings).Count | Should -Be 0
    }
}

Describe 'Get-SPSOfficeOnlineProbe: what a server gets from the discovery' {
    It 'reads the status, the zones, the applications and the fingerprints of the keys, and asks with a short timeout' {
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = (New-Response -Content (New-Discovery -Apps 3)) }
        $probe = Invoke-Probe
        @($probe.Endpoints).Count | Should -Be 1
        $ep = $probe.Endpoints[0]
        $ep.Endpoint | Should -Be 'https://oos.contoso.com/hosting/discovery'
        $ep.Reached | Should -BeTrue
        $ep.Status | Should -Be 200
        $ep.Valid | Should -BeTrue
        $ep.Apps | Should -Be 6
        @($ep.Zones) | Should -Be @('internal-http', 'external-https')
        $ep.ProofCurrent | Should -Be (Get-Print -Text 'CURRENT-KEY-VALUE')
        $ep.ProofOld | Should -Be (Get-Print -Text 'OLD-KEY-VALUE')
        $ep.Error | Should -Be ''
        $ep.Ms | Should -BeGreaterOrEqual 0
        $global:OosTest.Requests.Count | Should -Be 1
        $global:OosTest.Requests[0].TimeoutSec | Should -BeLessOrEqual 30
        ($probe | ConvertTo-Json -Depth 6) | Should -Not -Match 'CURRENT-KEY-VALUE|OLD-KEY-VALUE'
    }

    It 'gives the same fingerprint as the reader of SharePoint for the same key' {
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = (New-Response -Content (New-Discovery -Current 'SHARED-KEY')) }
        (Invoke-Probe).Endpoints[0].ProofCurrent | Should -Be (Get-Print -Text 'SHARED-KEY')
    }

    It 'has one entry for each endpoint, in the order given, and goes on after an endpoint that fails' {
        Set-Farm -Answers @{ 'https://two.contoso.com/hosting/discovery' = (New-Response -Content (New-Discovery)) }
        $probe = Invoke-Probe -Endpoint @('https://one.contoso.com/hosting/discovery', 'https://two.contoso.com/hosting/discovery')
        @($probe.Endpoints | ForEach-Object -Process { "$($_.Endpoint)=$($_.Reached)" }) | Should -Be @('https://one.contoso.com/hosting/discovery=False', 'https://two.contoso.com/hosting/discovery=True')
    }

    It 'says that it got no answer, with the reason, when the request fails with no response' {
        Set-Farm
        $ep = (Invoke-Probe).Endpoints[0]
        $ep.Reached | Should -BeFalse
        $ep.Status | Should -Be 0
        $ep.Valid | Should -BeFalse
        $ep.Error | Should -Match 'could not be resolved'
    }

    It 'gives the status of an HTTP error, which is an answer, whichever way the request reports it' {
        $response = [PSCustomObject]@{ StatusCode = 503 }
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = { throw [FakeWebException]::new('The remote server returned an error: (503) Server Unavailable.', $response) } }
        $ep = (Invoke-Probe).Endpoints[0]
        $ep.Reached | Should -BeTrue
        $ep.Status | Should -Be 503
        $ep.Valid | Should -BeFalse
    }

    It 'does not call a document a discovery when it is not (<Name>)' -ForEach @(
        @{ Name = 'text'; Content = 'Service Unavailable' }
        @{ Name = 'another root'; Content = '<html><body>hello</body></html>' }
        @{ Name = 'an empty answer'; Content = '' }
    ) {
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = (New-Response -Content $Content) }
        $ep = (Invoke-Probe).Endpoints[0]
        $ep.Reached | Should -BeTrue
        $ep.Status | Should -Be 200
        $ep.Valid | Should -BeFalse
        $ep.Apps | Should -Be 0
    }

    It 'counts no application for a discovery that has none, and no key for one that has none' {
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = (New-Response -Content (New-Discovery -Apps 0 -NoKey)) }
        $ep = (Invoke-Probe).Endpoints[0]
        $ep.Valid | Should -BeTrue
        $ep.Apps | Should -Be 0
        $ep.ProofCurrent | Should -Be ''
        $ep.ProofOld | Should -Be ''
    }

    It 'refuses a document that has a DTD, which is not a discovery and could expand into something huge' {
        $bomb = '<!DOCTYPE wopi-discovery [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">]>'
        Set-Farm -Answers @{ 'https://oos.contoso.com/hosting/discovery' = (New-Response -Content (New-Discovery -Prefix $bomb)) }
        $ep = (Invoke-Probe).Endpoints[0]
        $ep.Valid | Should -BeFalse
        $ep.Apps | Should -Be 0
    }

    It 'throws when the transport hands back an error record, nothing or another object, so that the server is not read as one that tested fine (<Name>)' -ForEach @(
        @{ Name = 'an error record'; Answer = { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WS-Management service cannot process the request'), 'RemoteError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null) } }
        @{ Name = 'nothing'; Answer = { $null } }
        @{ Name = 'another object'; Answer = { [PSCustomObject]@{ Something = 1 } } }
    ) {
        $global:OosTestAnswer = $Answer
        try {
            {
                InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
                    param($Cred)
                    Mock Invoke-SPSCommand { & $global:OosTestAnswer }
                    Get-SPSOfficeOnlineProbe -Server 'WFE1.contoso.com' -InstallAccount $Cred -Endpoint @('https://oos.contoso.com/hosting/discovery')
                }
            } | Should -Throw '*could not be tested*'
        }
        finally { Remove-Variable -Name OosTestAnswer -Scope Global -ErrorAction SilentlyContinue }
    }

    It 'asks for nothing when there is no endpoint' {
        Set-Farm
        @((Invoke-Probe -Endpoint @()).Endpoints).Count | Should -Be 0
        $global:OosTest.Requests.Count | Should -Be 0
    }
}
