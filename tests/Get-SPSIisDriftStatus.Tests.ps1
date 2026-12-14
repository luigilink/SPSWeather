# Tests of the reads of the IIS drift check (#138): Get-SPSIisDriftFact (what SharePoint expects and which servers should host the sites,
# with fake SharePoint cmdlets), Get-SPSIisSiteFact (the IIS sites of a server, with a fake Get-Website) and Get-SPSIisDriftStatus (what it
# reads and when, MinRole, and that it never stops a run). The remote sessions are mocked: the script blocks run here.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # The reader tells a service instance by its .NET type name, as the existing collectors do
    if (-not ('SPWebServiceInstance' -as [type])) {
        Add-Type -TypeDefinition 'public class SPWebServiceInstance { public string TypeName; public string Status; public object Service; }'
    }
    if (-not ('SPSWeatherTestOtherInstance' -as [type])) {
        Add-Type -TypeDefinition 'public class SPSWeatherTestOtherInstance { public string TypeName; public string Status; public object Service; }'
    }

    function global:Get-SPServer { [CmdletBinding()] param() $global:IisTest.Servers }
    # Like the real cmdlets, a failure is a non-terminating error unless the caller says otherwise: it follows the ErrorActionPreference of the caller
    function global:Get-SPServiceInstance {
        [CmdletBinding()]
        param($Server)
        if ($global:IisTest.InstancesThrow) { throw 'denied' }
        if ($global:IisTest.InstancesWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('access denied reading the service instances'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $list = $global:IisTest.Instances[$Server.Name]
        if ($null -ne $list) { $list }
    }
    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        if ($global:IisTest.FarmThrows) { throw 'the farm is not reachable' }
        if ($global:IisTest.WebApplicationsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('access denied reading the web applications'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:IisTest.WebApplications
    }
    function global:Get-Website {
        [CmdletBinding()]
        param()
        if ($global:IisTest.SitesThrow) { throw 'IIS is not available' }
        if ($global:IisTest.SitesWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the IIS configuration cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:IisTest.Sites
    }

    function script:New-Instance {
        param([string]$TypeName = 'Microsoft SharePoint Foundation Web Application', [string]$Status = 'Online', [string]$Class = 'SPWebServiceInstance')
        $instance = New-Object -TypeName $Class
        $instance.TypeName = $TypeName
        $instance.Status = $Status
        $instance
    }
    function script:New-SpServer { param([string]$Name, [string]$Role = 'WebFrontEnd') [PSCustomObject]@{ Name = $Name; Role = $Role } }
    function script:New-ServerBinding { param([string]$HostHeader = '', [int]$Port = 80) [PSCustomObject]@{ HostHeader = $HostHeader; Port = $Port } }
    function script:New-WebApp {
        param([string]$Name = 'SharePoint', [string]$Pool = 'PoolIntranet', $Zones = $null, [switch]$Administration)
        if ($null -eq $Zones) {
            $Zones = [ordered]@{ Default = [PSCustomObject]@{ ServerComment = $Name; ServerBindings = @(); SecureBindings = @((New-SecureBinding)) } }
        }
        [PSCustomObject]@{ Name = $Name; IsAdministrationWebApplication = [bool]$Administration; ApplicationPool = [PSCustomObject]@{ Name = $Pool; Username = 'CONTOSO\svcapp' }; IisSettings = $Zones }
    }
    function script:New-SecureBinding { param([string]$HostHeader = 'intranet.contoso.com', [int]$Port = 443) [PSCustomObject]@{ HostHeader = $HostHeader; Port = $Port; UseServerNameIndication = $true } }
    function script:Set-Farm {
        param($Servers = @(), $Instances = @{}, $WebApplications = @(), [switch]$FarmThrows, [switch]$InstancesThrow, [switch]$InstancesWriteError, [switch]$WebApplicationsWriteError)
        $global:IisTest = @{ Servers = $Servers; Instances = $Instances; WebApplications = $WebApplications; FarmThrows = [bool]$FarmThrows; InstancesThrow = [bool]$InstancesThrow; InstancesWriteError = [bool]$InstancesWriteError; WebApplicationsWriteError = [bool]$WebApplicationsWriteError; Sites = @(); SitesThrow = $false; SitesWriteError = $false }
    }
    function script:Invoke-DriftFact {
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSIisDriftFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }

    function script:New-IisBinding { param([string]$Protocol = 'https', [string]$Info = ':443:intranet.contoso.com', [string]$Hash = 'AAAA', $SslFlags = 85) [PSCustomObject]@{ protocol = $Protocol; bindingInformation = $Info; certificateHash = $Hash; sslFlags = $SslFlags } }
    function script:New-IisSite {
        param([string]$Name = 'SharePoint', [int]$Id = 100, [string]$State = 'Started', [string]$Pool = 'PoolIntranet', $Bindings = $null)
        if ($null -eq $Bindings) { $Bindings = @((New-IisBinding)) }
        [PSCustomObject]@{ Name = $Name; Id = $Id; State = $State; applicationPool = $Pool; Bindings = [PSCustomObject]@{ Collection = @($Bindings) } }
    }
    function script:Invoke-SiteFact {
        param($Sites = @(), [switch]$Throw, [switch]$WriteError)
        $global:IisTest = @{ Sites = $Sites; SitesThrow = [bool]$Throw; SitesWriteError = [bool]$WriteError }
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSIisSiteFact -Server 'WFE1.contoso.com' -InstallAccount $Cred
        }
    }
}

AfterAll {
    foreach ($name in 'Get-SPServer', 'Get-SPServiceInstance', 'Get-SPWebApplication', 'Get-Website') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name IisTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisDriftFact: what SharePoint expects' {
    It 'has a site for each zone, named like its IIS site, with the pool of the web application and its bindings' {
        $zones = [ordered]@{
            Default  = [PSCustomObject]@{ ServerComment = 'SharePoint'; ServerBindings = @(); SecureBindings = @((New-SecureBinding -HostHeader 'intranet.contoso.com')) }
            Intranet = [PSCustomObject]@{ ServerComment = 'SharePoint - 8080'; ServerBindings = @((New-ServerBinding -HostHeader 'www.contoso.com' -Port 8080), (New-ServerBinding -Port 80)); SecureBindings = @() }
        }
        Set-Farm -WebApplications @((New-WebApp -Pool 'PoolIntranet' -Zones $zones))
        $fact = Invoke-DriftFact
        $fact.Farm | Should -Be 'CONTENT'
        $fact.Error | Should -Be ''
        @($fact.Expected).Count | Should -Be 2
        $secure = @($fact.Expected | Where-Object -FilterScript { $_.Name -eq 'SharePoint' })[0]
        $secure.Kind | Should -Be 'WebApplication'
        $secure.Pool | Should -Be 'PoolIntranet'
        @($secure.Bindings).Count | Should -Be 1
        $secure.Bindings[0].Protocol | Should -Be 'https'
        $secure.Bindings[0].Port | Should -Be 443
        $secure.Bindings[0].Host | Should -Be 'intranet.contoso.com'
        $secure.Bindings[0].Ip | Should -Be ''
        $secure.Bindings[0].Thumbprint | Should -Be ''
        $plain = @($fact.Expected | Where-Object -FilterScript { $_.Name -eq 'SharePoint - 8080' })[0]
        @($plain.Bindings | ForEach-Object -Process { "$($_.Protocol) $($_.Port) $($_.Host)" }) | Should -Be @('http 8080 www.contoso.com', 'http 80 ')
    }

    It 'tells Central Administration from a web application' {
        Set-Farm -WebApplications @((New-WebApp -Name 'SharePoint'), (New-WebApp -Name 'SharePoint Central Administration v4' -Pool 'PoolAdmin' -Administration))
        $fact = Invoke-DriftFact
        @($fact.Expected | ForEach-Object -Process { "$($_.Name):$($_.Kind)" }) | Should -Be @('SharePoint:WebApplication', 'SharePoint Central Administration v4:CentralAdministration')
    }

    It 'leaves out a zone that has no site name, and reads a web application that has no pool' {
        $zones = [ordered]@{
            Default = [PSCustomObject]@{ ServerComment = ''; ServerBindings = @(); SecureBindings = @() }
            Extranet = [PSCustomObject]@{ ServerComment = 'SharePoint - Extranet'; ServerBindings = @((New-ServerBinding)); SecureBindings = @() }
        }
        $webApp = New-WebApp -Zones $zones
        $webApp.ApplicationPool = $null
        Set-Farm -WebApplications @($webApp)
        $fact = Invoke-DriftFact
        @($fact.Expected).Count | Should -Be 1
        $fact.Expected[0].Name | Should -Be 'SharePoint - Extranet'
        $fact.Expected[0].Pool | Should -Be ''
    }

    It 'reads no password of a pool, only the name of its account' {
        $webApp = New-WebApp
        $webApp.ApplicationPool | Add-Member -MemberType NoteProperty -Name Password -Value 'S3cret!Pool'
        Set-Farm -WebApplications @($webApp)
        $json = (Invoke-DriftFact) | ConvertTo-Json -Depth 8
        $json | Should -Not -Match 'S3cret|Password'
        $json | Should -Match 'CONTOSO\\\\svcapp'
    }
}

Describe 'Get-SPSIisDriftFact: which servers should host the sites (MinRole)' {
    It 'follows the service instances that are online, not the role' {
        Set-Farm -Servers @((New-SpServer -Name 'WFE1' -Role 'WebFrontEnd'), (New-SpServer -Name 'APP1' -Role 'Application'), (New-SpServer -Name 'CUS1' -Role 'Custom'), (New-SpServer -Name 'SRC1' -Role 'Search')) -Instances @{
            WFE1 = @((New-Instance), (New-Instance -TypeName 'Central Administration' -Status 'Disabled'))
            APP1 = @((New-Instance -TypeName 'Central Administration'), (New-Instance -Status 'Disabled'))
            CUS1 = @((New-Instance), (New-Instance -TypeName 'Central Administration'))
            SRC1 = @((New-Instance -TypeName 'Distributed Cache' -Class 'SPSWeatherTestOtherInstance'))
        }
        $fact = Invoke-DriftFact
        @($fact.Server).Count | Should -Be 4
        $byName = @{}
        foreach ($server in $fact.Server) { $byName[$server.Name] = $server }
        $byName['WFE1'].WebApplicationOnline | Should -BeTrue
        $byName['WFE1'].CentralAdministrationOnline | Should -BeFalse
        $byName['APP1'].WebApplicationOnline | Should -BeFalse
        $byName['APP1'].CentralAdministrationOnline | Should -BeTrue
        $byName['CUS1'].WebApplicationOnline | Should -BeTrue
        $byName['CUS1'].CentralAdministrationOnline | Should -BeTrue
        $byName['SRC1'].WebApplicationOnline | Should -BeFalse
        $byName['SRC1'].CentralAdministrationOnline | Should -BeFalse
    }

    It 'leaves out a server that is not in the farm (role Invalid)' {
        Set-Farm -Servers @((New-SpServer -Name 'WFE1'), (New-SpServer -Name 'OLD1' -Role 'Invalid')) -Instances @{ WFE1 = @((New-Instance)) }
        @((Invoke-DriftFact).Server | ForEach-Object -Process { $_.Name }) | Should -Be @('WFE1')
    }
}

Describe 'Get-SPSIisDriftFact: a failure' {
    It 'is returned as an Error, never thrown (<Name>)' -ForEach @(
        @{ Name = 'the web applications'; FarmThrows = $true; InstancesThrow = $false; Message = 'not reachable' }
        @{ Name = 'the service instances'; FarmThrows = $false; InstancesThrow = $true; Message = 'denied' }
    ) {
        Set-Farm -Servers @((New-SpServer -Name 'WFE1')) -FarmThrows:$FarmThrows -InstancesThrow:$InstancesThrow
        $fact = Invoke-DriftFact
        $fact.Error | Should -Match $Message
        @($fact.Expected).Count | Should -Be 0
        @($fact.Server).Count | Should -Be 0
    }
}

Describe 'Get-SPSIisDriftFact: an error that does not stop the read' {
    # The cmdlets of SharePoint report many failures as non-terminating errors: the read must not take what is left for the whole farm
    It 'is returned as an Error when a read fails without stopping (<Name>)' -ForEach @(
        @{ Name = 'the service instances'; WriteInstances = $true; WriteWebApplications = $false; Message = 'service instances' }
        @{ Name = 'the web applications'; WriteInstances = $false; WriteWebApplications = $true; Message = 'web applications' }
    ) {
        Set-Farm -Servers @((New-SpServer -Name 'WFE1')) -Instances @{ WFE1 = @((New-Instance)) } -WebApplications @((New-WebApp)) -InstancesWriteError:$WriteInstances -WebApplicationsWriteError:$WriteWebApplications
        $fact = Invoke-DriftFact
        $fact.Error | Should -Match $Message
        @($fact.Expected).Count | Should -Be 0
        @($fact.Server).Count | Should -Be 0
    }

    It 'turns a transport that hands back an error record, or nothing, into an Error, never into facts' -ForEach @(
        @{ Name = 'an error record'; Answer = { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WS-Management service cannot process the request'), 'RemoteError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null) } }
        @{ Name = 'nothing'; Answer = { $null } }
        @{ Name = 'an object that is not the facts'; Answer = { [PSCustomObject]@{ Something = 1 } } }
    ) {
        $global:IisTestAnswer = $Answer
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $global:IisTestAnswer }
            Get-SPSIisDriftFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        Remove-Variable -Name IisTestAnswer -Scope Global -ErrorAction SilentlyContinue
        $fact.Error | Should -Not -BeNullOrEmpty
        @($fact.Expected).Count | Should -Be 0
        @($fact.Server).Count | Should -Be 0
    }
}

Describe 'Get-SPSIisSiteFact: an error that does not stop the read' {
    # Proved on Windows PowerShell 5.1: Invoke-Command returns an error record of the remote side as output and does not throw, even when
    # the remote block sets ErrorActionPreference to Stop. Without a check here, a server whose IIS could not be read had no site.
    It 'throws when Get-Website fails without stopping, so that the server is not read as one without a site' {
        { Invoke-SiteFact -WriteError } | Should -Throw '*cannot be read*'
    }

    It 'throws when the transport hands back an error record, nothing, or something that is not the sites (<Name>)' -ForEach @(
        @{ Name = 'an error record'; Answer = { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The term Get-Website is not recognized'), 'CommandNotFound', [System.Management.Automation.ErrorCategory]::ObjectNotFound, $null) }; Message = '*Get-Website*' }
        @{ Name = 'nothing'; Answer = { $null }; Message = '*no answer*' }
        @{ Name = 'an object that is not the sites'; Answer = { [PSCustomObject]@{ Something = 1 } }; Message = '*no answer*' }
        @{ Name = 'an Error text from the remote side'; Answer = { [PSCustomObject]@{ Sites = @(); Error = 'IIS is not installed' } }; Message = '*IIS is not installed*' }
    ) {
        $global:IisTestAnswer = $Answer
        try {
            {
                InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
                    param($Cred)
                    Mock Invoke-SPSCommand { & $global:IisTestAnswer }
                    Get-SPSIisSiteFact -Server 'WFE1.contoso.com' -InstallAccount $Cred
                }
            } | Should -Throw $Message
        }
        finally { Remove-Variable -Name IisTestAnswer -Scope Global -ErrorAction SilentlyContinue }
    }

    It 'keeps the sites of a read that worked, with an empty Error' {
        $fact = Invoke-SiteFact -Sites @((New-IisSite))
        @($fact.Sites).Count | Should -Be 1
        $fact.Error | Should -Be ''
    }
}

Describe 'Get-SPSIisSiteFact: the IIS sites of a server' {
    It 'has the name, the state, the pool and the bindings of each site, with the certificate of a secure binding' {
        $site = New-IisSite -Name 'SharePoint' -Id 100 -State 'Started' -Pool 'PoolIntranet' -Bindings @((New-IisBinding -Protocol 'https' -Info ':443:intranet.contoso.com' -Hash 'AB12' -SslFlags 85), (New-IisBinding -Protocol 'http' -Info '*:80:' -Hash '' -SslFlags 0))
        $fact = Invoke-SiteFact -Sites @($site)
        @($fact.Sites).Count | Should -Be 1
        $read = $fact.Sites[0]
        $read.Name | Should -Be 'SharePoint'
        $read.Id | Should -Be '100'
        $read.State | Should -Be 'Started'
        $read.Pool | Should -Be 'PoolIntranet'
        @($read.Bindings).Count | Should -Be 2
        $read.Bindings[0].Protocol | Should -Be 'https'
        $read.Bindings[0].Ip | Should -Be ''
        $read.Bindings[0].Port | Should -Be 443
        $read.Bindings[0].Host | Should -Be 'intranet.contoso.com'
        $read.Bindings[0].Thumbprint | Should -Be 'AB12'
        $read.Bindings[0].SslFlags | Should -Be 85
        $read.Bindings[1].Ip | Should -Be '*'
        $read.Bindings[1].Port | Should -Be 80
        $read.Bindings[1].Host | Should -Be ''
    }

    It 'leaves out the other protocols of a site and a binding it cannot read, and reads an IPv6 address' {
        $bindings = @(
            (New-IisBinding -Protocol 'http' -Info '[::1]:8080:ipv6.contoso.com' -Hash '' -SslFlags 0)
            (New-IisBinding -Protocol 'net.tcp' -Info '32845:*' -Hash '' -SslFlags 0)
            (New-IisBinding -Protocol 'net.pipe' -Info '*' -Hash '' -SslFlags 0)
            (New-IisBinding -Protocol 'ftp' -Info '*:21:' -Hash '' -SslFlags 0)
            (New-IisBinding -Protocol 'http' -Info 'nonsense' -Hash '' -SslFlags 0)
        )
        $fact = Invoke-SiteFact -Sites @((New-IisSite -Bindings $bindings))
        @($fact.Sites[0].Bindings).Count | Should -Be 1
        $fact.Sites[0].Bindings[0].Ip | Should -Be '[::1]'
        $fact.Sites[0].Bindings[0].Port | Should -Be 8080
        $fact.Sites[0].Bindings[0].Host | Should -Be 'ipv6.contoso.com'
    }

    It 'reads a site that has no binding, and a server that has no site, as a read that worked' {
        @((Invoke-SiteFact -Sites @((New-IisSite -Bindings @((New-IisBinding -Protocol 'net.tcp' -Info '32845:*'))))).Sites[0].Bindings).Count | Should -Be 0
        @((Invoke-SiteFact -Sites @()).Sites).Count | Should -Be 0
    }

    It 'throws when IIS cannot be read, so that a server without site and a server that could not be read are not confused' {
        { Invoke-SiteFact -Throw } | Should -Throw
    }
}

Describe 'Get-SPSIisDriftStatus' {
    BeforeAll {
        function script:Invoke-Status {
            param($Fact, $Sites = @{}, $Setting = $null, [string[]]$Servers = @('WFE1', 'WFE2'), [switch]$FactThrows, $Unreachable = @(), [switch]$JudgeThrows, $Extra = @{}, [switch]$CaptureJudge, $Judge = $null, $History = @{}, [string[]]$HistoryThrows = @())
            $global:IisStatusTest = @{ Fact = $Fact; Sites = $Sites; FactThrows = [bool]$FactThrows; Unreachable = @($Unreachable); JudgeThrows = [bool]$JudgeThrows; Extra = $Extra; CaptureJudge = [bool]$CaptureJudge; Judge = $Judge; History = $History; HistoryThrows = @($HistoryThrows); HistoryCalls = New-Object -TypeName System.Collections.ArrayList; JudgeCalls = New-Object -TypeName System.Collections.ArrayList; HostNames = @{}; Judged = $null; FactCalls = 0; SiteCalls = New-Object -TypeName System.Collections.ArrayList }
            $global:IisStatusSetting = $Setting
            $global:IisStatusServers = $Servers
            $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
                param($Cred)
                Mock Get-SPSServerFqdn { "$Server.contoso.com" }
                Mock Get-SPSIisDriftFact { $global:IisStatusTest.FactCalls++; if ($global:IisStatusTest.FactThrows) { throw 'no CredSSP' }; $global:IisStatusTest.Fact }
                Mock Get-SPSIisSiteFact {
                    [void]$global:IisStatusTest.SiteCalls.Add($Server)
                    $short = ($Server -split '\.')[0]
                    if ($global:IisStatusTest.Unreachable -contains $short) { throw 'unreachable' }
                    $global:IisStatusTest.HostNames[$short] = @($HostName)
                    $extra = $global:IisStatusTest.Extra[$short]
                    [PSCustomObject]@{ Sites = @($global:IisStatusTest.Sites[$short]); Certificates = $extra.Certificates; Loopback = $extra.Loopback; Unread = $extra.Unread }
                }
                if ($global:IisStatusTest.JudgeThrows) { Mock Get-SPSIisDriftRow { throw 'broken' } }
                if ($global:IisStatusTest.CaptureJudge) { Mock Get-SPSIisDriftRow { $global:IisStatusTest.Judged = @($Server); @() } }
                # The configuration history of a server: read only when a finding of the first judgement asks for it
                Mock Get-SPSIisConfigHistory {
                    [void]$global:IisStatusTest.HistoryCalls.Add($Server)
                    $short = ($Server -split '\.')[0]
                    if ($global:IisStatusTest.HistoryThrows -contains $short) { throw 'access denied to the history' }
                    if ($global:IisStatusTest.History.ContainsKey($short)) { return $global:IisStatusTest.History[$short] }
                    [PSCustomObject]@{ Enabled = $true; Versions = @(); Skipped = @(); Error = '' }
                }
                # Each call of the judge is kept with what the server facts held at that moment
                if ($null -ne $global:IisStatusTest.Judge) {
                    Mock Get-SPSIisDriftRow {
                        $call = $global:IisStatusTest.JudgeCalls.Count
                        [void]$global:IisStatusTest.JudgeCalls.Add(@($Server | ForEach-Object -Process { [PSCustomObject]@{ Name = $_.Name; History = $_.History; Unread = @($_.Unread) } }))
                        @(& $global:IisStatusTest.Judge $call)
                    }
                }
                Mock Write-Warning { $global:IisStatusTest.Warnings += @($Message) }
                $global:IisStatusTest.Warnings = @()
                $arguments = @{ Server = 'WFE1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT'; Servers = $global:IisStatusServers }
                if ($null -ne $global:IisStatusSetting) { $arguments.Setting = $global:IisStatusSetting }
                @(Get-SPSIisDriftStatus @arguments)
            }
            # One row is not an array on Windows PowerShell 5.1: hand back a real array, like Get-Rows of the judge
            $list = @()
            if ($null -ne $found) { $list = @($found) }
            , $list
        }
        function script:New-Fact {
            param($Server = @(@{ Name = 'WFE1'; Web = $true; Admin = $false }, @{ Name = 'WFE2'; Web = $true; Admin = $false }), $Expected = $null)
            if ($null -eq $Expected) {
                $Expected = @([PSCustomObject]@{ Name = 'SharePoint'; Kind = 'WebApplication'; Pool = 'PoolIntranet'; Bindings = @([PSCustomObject]@{ Protocol = 'https'; Ip = ''; Port = 443; Host = 'intranet.contoso.com'; Thumbprint = ''; SslFlags = 0 }) })
            }
            [PSCustomObject]@{
                Farm     = 'CONTENT'
                Expected = @($Expected)
                Server   = @($Server | ForEach-Object -Process { [PSCustomObject]@{ Name = $_.Name; WebApplicationOnline = $_.Web; CentralAdministrationOnline = $_.Admin } })
                Error    = ''
            }
        }
        function script:New-Wanted {
            param([string]$Name = 'SharePoint', [string]$Kind = 'WebApplication', $Windows = $true, $Urls = @(), $Hosts = @(), [switch]$NoAuthentication, [switch]$NoNewProperties)
            $entry = [PSCustomObject]@{ Name = $Name; Kind = $Kind; Pool = 'PoolIntranet'; Bindings = @($Hosts | ForEach-Object -Process { [PSCustomObject]@{ Protocol = 'https'; Ip = ''; Port = 443; Host = $_; Thumbprint = ''; SslFlags = 0 } }) }
            if (-not $NoNewProperties) {
                $authentication = $null
                if (-not $NoAuthentication) { $authentication = [PSCustomObject]@{ Windows = [bool]$Windows; Anonymous = $false; Basic = $false; Claims = $false; NtlmOnly = $false } }
                $entry | Add-Member -MemberType NoteProperty -Name Authentication -Value $authentication
                $entry | Add-Member -MemberType NoteProperty -Name Urls -Value ([string[]]@($Urls))
            }
            $entry
        }
        function script:New-FactSite {
            param([string]$Thumbprint = 'AAAA', [string]$Pool = 'PoolIntranet')
            [PSCustomObject]@{ Name = 'SharePoint'; Id = '100'; State = 'Started'; Pool = $Pool; Bindings = @([PSCustomObject]@{ Protocol = 'https'; Ip = ''; Port = 443; Host = 'intranet.contoso.com'; Thumbprint = $Thumbprint; SslFlags = 85 }) }
        }
    }

    AfterAll {
        Remove-Variable -Name IisStatusTest, IisStatusSetting, IisStatusServers, IisStatusCheck -Scope Global -ErrorAction SilentlyContinue
    }

    It 'gives no finding, only a Verified row for each server, when SharePoint and IIS agree' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) }
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified', 'WFE2/Verified')
        $global:IisStatusTest.FactCalls | Should -Be 1
        $global:IisStatusTest.SiteCalls.Count | Should -Be 2
    }

    It 'reads SharePoint once and the IIS of each server once, with a direct session to the server (the FQDN of the entry point domain)' {
        $null = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) }
        $global:IisStatusTest.FactCalls | Should -Be 1
        $global:IisStatusTest.SiteCalls | Should -Match '^WFE[12]\.contoso\.com$'
    }

    It 'reports what differs, with the farm and the columns of the section' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite -Pool 'Other')) }
        $rows.Count | Should -Be 2
        $rows[1].Check | Should -Be 'Verified'
        $rows[1].Server | Should -Be 'WFE1'
        $rows[0].Farm | Should -Be 'CONTENT'
        $rows[0].Server | Should -Be 'WFE2'
        $rows[0].Check | Should -Be 'PoolMismatch'
        @($rows[0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Check', 'Site', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'follows MinRole: a server that does not host the site and has none is not an anomaly' {
        $fact = New-Fact -Server @(@{ Name = 'WFE1'; Web = $true; Admin = $false }, @{ Name = 'APP1'; Web = $false; Admin = $false })
        $rows = Invoke-Status -Fact $fact -Sites @{ WFE1 = @((New-FactSite)); APP1 = @() } -Servers @('WFE1', 'APP1')
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified')
    }

    It 'gives an Unreachable failure for a server that should host a site and could not be read, and does not judge it' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)) } -Unreachable @('WFE2')
        $rows.Count | Should -Be 2
        @($rows | Where-Object -FilterScript { $_.Server -eq 'WFE2' }).Count | Should -Be 1
        $rows[1].Check | Should -Be 'Verified'
        $rows[1].Server | Should -Be 'WFE1'
        $rows[0].Server | Should -Be 'WFE2'
        $rows[0].Check | Should -Be 'Unreachable'
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Site | Should -Be ''
        $rows[0].Recommendation | Should -Not -BeNullOrEmpty
        InModuleScope SPSWeather.Common -Parameters @{ R = $rows[0] } { param($R) Get-SPSWeatherRowSeverity -Row $R } | Should -Be 'fail'
    }

    It 'says nothing of a server that does not host a site and could not be read' {
        $fact = New-Fact -Server @(@{ Name = 'WFE1'; Web = $true; Admin = $false }, @{ Name = 'APP1'; Web = $false; Admin = $false })
        $rows = Invoke-Status -Fact $fact -Sites @{ WFE1 = @((New-FactSite)) } -Servers @('WFE1', 'APP1') -Unreachable @('APP1')
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified')
    }

    It 'leaves out a server that SharePoint does not list' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)); X = @() } -Servers @('WFE1', 'WFE2', 'X')
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified', 'WFE2/Verified')
        $global:IisStatusTest.SiteCalls.Count | Should -Be 2
    }

    It 'reads nothing when every check is turned off' {
        $setting = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @((Get-SPSWeatherIisDriftSetting -Config $null).Checks) } }
        @($setting.Disabled).Count | Should -Be @($setting.Checks).Count
        $rows = Invoke-Status -Fact (New-Fact) -Setting $setting
        $rows.Count | Should -Be 0
        $global:IisStatusTest.FactCalls | Should -Be 0
        $global:IisStatusTest.SiteCalls.Count | Should -Be 0
    }

    It 'applies the configuration: a check that is off and an exception' {
        $sites = @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite -Pool 'Other')) }
        $off = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Disabled = @('PoolMismatch') } }
        $offRows = Invoke-Status -Fact (New-Fact) -Sites $sites -Setting $off
        @($offRows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 0
        @($offRows | ForEach-Object -Process { $_.Detail }) | Should -Not -Match 'pool'
        $except = Get-SPSWeatherIisDriftSetting -Config @{ IisDrift = @{ Exceptions = @(@{ Check = 'PoolMismatch'; Server = 'WFE2' }) } }
        $exceptRows = Invoke-Status -Fact (New-Fact) -Sites $sites -Setting $except
        @($exceptRows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified')
    }

    It 'leaves the check out, with a warning, when SharePoint cannot be read (<Name>)' -ForEach @(
        @{ Name = 'an error of the read'; Arguments = @{ Fact = ([PSCustomObject]@{ Farm = 'CONTENT'; Expected = @(); Server = @(); Error = 'the farm is not reachable' }) } }
        @{ Name = 'a session that fails'; Arguments = @{ Fact = $null; FactThrows = $true } }
        @{ Name = 'no answer'; Arguments = @{ Fact = $null } }
    ) {
        $rows = Invoke-Status @Arguments
        $rows.Count | Should -Be 0
        $global:IisStatusTest.SiteCalls.Count | Should -Be 0
        @($global:IisStatusTest.Warnings).Count | Should -Be 1
        $global:IisStatusTest.Warnings[0] | Should -Match "IIS drift of farm 'CONTENT'"
    }

    It 'never stops the run when the judgement fails, and keeps the Unreachable rows' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)) } -Unreachable @('WFE2') -JudgeThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Unreachable'
        @($global:IisStatusTest.Warnings) | Should -Match 'could not be judged'
    }

    It 'reads only the entry point when no server is given' {
        $fact = New-Fact -Server @(@{ Name = 'WFE1'; Web = $true; Admin = $false })
        $rows = Invoke-Status -Fact $fact -Sites @{ WFE1 = @((New-FactSite)) } -Servers @()
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE1/Verified')
        $global:IisStatusTest.SiteCalls.Count | Should -Be 1
    }
}

Describe 'Get-SPSIisDriftStatus: the host names of the loopback check, and what is copied from the server' {
    BeforeAll {
        function script:Get-AskedNames { param($Name) , @($global:IisStatusTest.HostNames[$Name]) }
        function script:Get-JudgedServer { param($Name) @($global:IisStatusTest.Judged | Where-Object -FilterScript { $_.Name -eq $Name })[0] }
    }

    It 'asks for the unique, lower case host names of the URLs and of the bindings of the Windows-authenticated sites that the server hosts, never for its own names' {
        $expected = @(
            (New-Wanted -Name 'SharePoint' -Windows $true -Urls @('https://Intranet.Contoso.com', 'http://portal.contoso.com:8080', 'https://wfe1.contoso.com', 'http://WFE1') -Hosts @('INTRANET.contoso.com', 'wfe1.CONTOSO.com', 'www.contoso.com', ''))
            (New-Wanted -Name 'SharePoint Central Administration v4' -Kind 'CentralAdministration' -Windows $true -Urls @('http://ca.contoso.com:2016'))
        )
        $fact = New-Fact -Server @(@{ Name = 'WFE1'; Web = $true; Admin = $false }, @{ Name = 'APP1'; Web = $false; Admin = $true }) -Expected $expected
        $null = Invoke-Status -Fact $fact -Sites @{ WFE1 = @((New-FactSite)); APP1 = @() } -Servers @('WFE1', 'APP1')
        (Get-AskedNames -Name 'WFE1') | Should -Be @('intranet.contoso.com', 'portal.contoso.com', 'www.contoso.com')
        (Get-AskedNames -Name 'APP1') | Should -Be @('ca.contoso.com')
    }

    It 'asks for nothing for a site that has no Windows authentication, one whose authentication was not read, one that the server does not host, and older data (<Name>)' -ForEach @(
        @{ Name = 'no Windows authentication'; Source = { New-Wanted -Windows $false -Urls @('https://claims.contoso.com') -Hosts @('claims.contoso.com') } }
        @{ Name = 'authentication not read'; Source = { New-Wanted -NoAuthentication -Urls @('https://claims.contoso.com') -Hosts @('claims.contoso.com') } }
        @{ Name = 'no new property'; Source = { New-Wanted -NoNewProperties -Hosts @('claims.contoso.com') } }
        @{ Name = 'Central Administration that is not online here'; Source = { New-Wanted -Kind 'CentralAdministration' -Windows $true -Urls @('http://ca.contoso.com:2016') } }
    ) {
        $null = Invoke-Status -Fact (New-Fact -Expected @(& $Source)) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) }
        $global:IisStatusTest.SiteCalls.Count | Should -Be 2
        (Get-AskedNames -Name 'WFE1').Count | Should -Be 0
        (Get-AskedNames -Name 'WFE2').Count | Should -Be 0
    }

    It 'copies the certificates and the loopback check read on a server into the fact of that server, like the sites' {
        $certificates = @([PSCustomObject]@{ Thumbprint = 'AAAA'; Store = 'My'; Found = $true; Subject = 'CN=intranet.contoso.com'; Names = @('intranet.contoso.com') })
        $loopback = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @(); Hosts = @() }
        $extra = @{ WFE1 = @{ Certificates = $certificates; Loopback = $loopback } }
        $null = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) } -Extra $extra -CaptureJudge
        $one = Get-JudgedServer -Name 'WFE1'
        $one.Certificates[0].Thumbprint | Should -Be 'AAAA'
        $one.Loopback.DisableLoopbackCheck | Should -Be 1
        @($one.Sites).Count | Should -Be 1
        $other = Get-JudgedServer -Name 'WFE2'
        $other.PSObject.Properties.Name | Should -Contain 'Certificates'
        $other.PSObject.Properties.Name | Should -Contain 'Loopback'
        $other.Certificates | Should -BeNullOrEmpty
        $other.Loopback | Should -BeNullOrEmpty
    }

    It 'copies what could not be read on a server into the fact of that server, as it is, without a warning of its own' {
        $unread = @([PSCustomObject]@{ Component = 'Certificates'; Reason = 'denied' }, [PSCustomObject]@{ Component = 'Loopback'; Reason = '' })
        $extra = @{ WFE1 = @{ Certificates = $null; Loopback = $null; Unread = $unread } }
        $null = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) } -Extra $extra -CaptureJudge
        $one = Get-JudgedServer -Name 'WFE1'
        @($one.Unread | ForEach-Object -Process { "$($_.Component):$($_.Reason)" }) | Should -Be @('Certificates:denied', 'Loopback:')
        @($global:IisStatusTest.Warnings).Count | Should -Be 0
    }

    It 'gives an empty array of Unread, never $null, for a server whose read gave none' {
        $null = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) } -CaptureJudge
        foreach ($name in 'WFE1', 'WFE2') {
            $served = Get-JudgedServer -Name $name
            $served.PSObject.Properties.Name | Should -Contain 'Unread'
            $served.Unread -is [System.Array] | Should -BeTrue
            @($served.Unread).Count | Should -Be 0
        }
    }

    It 'keeps a read that gave no certificates and no loopback as not read, never as a list that is empty' {
        $null = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) } -CaptureJudge
        $null -eq (Get-JudgedServer -Name 'WFE1').Certificates | Should -BeTrue
        $null -eq (Get-JudgedServer -Name 'WFE1').Loopback | Should -BeTrue
    }
}

Describe 'Get-SPSIisDriftStatus: the configuration history, read only for a finding about something that changed in IIS' {
    BeforeAll {
        function script:New-Row {
            param([string]$Server = 'WFE2', [string]$Check = 'PoolMismatch', [string]$Detail = 'first')
            [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Check = $Check; Site = 'SharePoint'; Detail = $Detail; Recommendation = 'r'; IsInfo = $false }
        }
        function script:New-History { param([string]$Mark = 'h') [PSCustomObject]@{ Enabled = $true; Versions = @([PSCustomObject]@{ Name = $Mark; Time = [datetime]'2026-01-01'; Sites = @(); Pools = @() }); Skipped = @(); Error = '' } }
        $script:twoSites = @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite)) }
    }

    It 'reads nothing when every check but ConfigurationHistory is off, whether or not ConfigurationHistory is off too (<Name>)' -ForEach @(
        @{ Name = 'ConfigurationHistory on'; Also = $false }
        @{ Name = 'ConfigurationHistory off'; Also = $true }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config $null
        $others = @($setting.Checks | Where-Object -FilterScript { $_ -ne 'ConfigurationHistory' })
        $others.Count | Should -Be 12
        $setting.Checks | Should -Contain 'ConfigurationHistory'
        $setting.Disabled = $(if ($Also) { @($others) + @('ConfigurationHistory') } else { $others })
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Setting $setting -Judge { param($Call) New-Row -Server 'WFE2' -Check 'PoolMismatch' }
        $rows.Count | Should -Be 0
        $global:IisStatusTest.FactCalls | Should -Be 0
        $global:IisStatusTest.SiteCalls.Count | Should -Be 0
        $global:IisStatusTest.HistoryCalls.Count | Should -Be 0
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 0
    }

    It 'runs when one check besides ConfigurationHistory is still on (<Name>)' -ForEach @(
        @{ Name = 'ConfigurationHistory on'; Also = $false }
        @{ Name = 'ConfigurationHistory off'; Also = $true }
    ) {
        $setting = Get-SPSWeatherIisDriftSetting -Config $null
        $others = @($setting.Checks | Where-Object -FilterScript { $_ -ne 'ConfigurationHistory' })
        $off = @($others | Select-Object -Skip 1)
        $off.Count | Should -Be 11
        $setting.Disabled = $(if ($Also) { @($off) + @('ConfigurationHistory') } else { $off })
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Setting $setting -Judge { param($Call) New-Row -Server 'WFE2' -Check 'Verified' }
        $global:IisStatusTest.FactCalls | Should -Be 1
        $global:IisStatusTest.SiteCalls.Count | Should -Be 2
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 1
    }

    It 'reads no history, judges once and gives the first judgement as it is when nothing differs' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge { param($Call) New-Row -Server 'WFE1' -Check 'Verified'; New-Row -Server 'WFE2' -Check 'Verified' }
        $global:IisStatusTest.HistoryCalls.Count | Should -Be 0
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 1
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)/$($_.Detail)" }) | Should -Be @('WFE1/Verified/first', 'WFE2/Verified/first')
        $global:IisStatusTest.JudgeCalls[0][0].PSObject.Properties.Name | Should -Contain 'History'
        $null -eq $global:IisStatusTest.JudgeCalls[0][0].History | Should -BeTrue
    }

    It 'reads the history of the server that has a finding about a change, only, judges again with it and returns the second judgement' {
        $judge = { param($Call) if ($Call -eq 0) { New-Row -Server 'WFE1' -Check 'Verified'; New-Row -Server 'WFE2' -Check 'PoolMismatch' } else { New-Row -Server 'WFE2' -Check 'PoolMismatch' -Detail 'second' } }
        $history = @{ WFE2 = (New-History -Mark 'wfe2') }
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge $judge -History $history
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE2.contoso.com')
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 2
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)/$($_.Detail)" }) | Should -Be @('WFE2/PoolMismatch/second')
        foreach ($server in @($global:IisStatusTest.JudgeCalls[0])) { $null -eq $server.History | Should -BeTrue }
        $second = @($global:IisStatusTest.JudgeCalls[1])
        @($second | ForEach-Object -Process { $_.Name }) | Should -Be @('WFE1', 'WFE2')
        $null -eq @($second | Where-Object -FilterScript { $_.Name -eq 'WFE1' })[0].History | Should -BeTrue
        @($second | Where-Object -FilterScript { $_.Name -eq 'WFE2' })[0].History.Versions[0].Name | Should -Be 'wfe2'
        @($second | ForEach-Object -Process { @($_.Unread).Count }) | Should -Be @(0, 0)
    }

    It 'reads the history of each server that has a finding about a change' {
        $judge = { param($Call) New-Row -Server 'WFE1' -Check 'UnknownBinding'; New-Row -Server 'WFE2' -Check 'MissingSite' }
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge $judge
        @($global:IisStatusTest.HistoryCalls | Sort-Object) | Should -Be @('WFE1.contoso.com', 'WFE2.contoso.com')
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 2
    }

    It 'does not ask for the history for a finding that is not about a change in IIS (<Check>)' -ForEach @(
        @{ Check = 'ServerDifference' }, @{ Check = 'AmbiguousBinding' }, @{ Check = 'AuthenticationMismatch' }, @{ Check = 'CertificateCoverage' }, @{ Check = 'UrlNotBound' }, @{ Check = 'LoopbackCheck' }, @{ Check = 'NotChecked' }, @{ Check = 'Unreachable' }, @{ Check = 'Verified' }
    ) {
        $global:IisStatusCheck = $Check
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge { param($Call) New-Row -Server 'WFE1' -Check $global:IisStatusCheck }
        $global:IisStatusTest.HistoryCalls.Count | Should -Be 0
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 1
    }

    It 'asks for the history for a finding about a change (<Check>)' -ForEach @(
        @{ Check = 'UnknownBinding' }, @{ Check = 'MissingBinding' }, @{ Check = 'PoolMismatch' }, @{ Check = 'MissingSite' }, @{ Check = 'UnexpectedSite' }, @{ Check = 'PoolIdentity' }
    ) {
        $global:IisStatusCheck = $Check
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge { param($Call) New-Row -Server 'WFE1' -Check $global:IisStatusCheck }
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE1.contoso.com')
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 2
    }

    It 'compares the server of a row to the name of the server by its short name, whatever the case' {
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge { param($Call) New-Row -Server 'wfe2.contoso.com' -Check 'PoolMismatch' }
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE2.contoso.com')
    }

    It 'reads no history when the check ConfigurationHistory is turned off, and gives the first judgement' {
        $setting = Get-SPSWeatherIisDriftSetting -Config $null
        $setting.Disabled = @('ConfigurationHistory')
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Setting $setting -Judge { param($Call) New-Row -Server 'WFE2' -Check 'PoolMismatch' }
        $global:IisStatusTest.HistoryCalls.Count | Should -Be 0
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 1
        @($rows).Count | Should -Be 1
    }

    It 'reads the history when the setting is an older object that does not know the check' {
        $setting = [PSCustomObject]@{ Checks = @('PoolMismatch'); Disabled = @(); Exceptions = @() }
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Setting $setting -Judge { param($Call) New-Row -Server 'WFE2' -Check 'PoolMismatch' }
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE2.contoso.com')
    }

    It 'goes on without the history of a server that could not be read: no history, the reason in Unread, and no warning' {
        $judge = { param($Call) New-Row -Server 'WFE1' -Check 'Verified'; New-Row -Server 'WFE2' -Check 'PoolMismatch' -Detail "call$Call" }
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge $judge -HistoryThrows @('WFE2')
        $global:IisStatusTest.JudgeCalls.Count | Should -Be 2
        $second = @($global:IisStatusTest.JudgeCalls[1] | Where-Object -FilterScript { $_.Name -eq 'WFE2' })[0]
        $null -eq $second.History | Should -BeTrue
        @($second.Unread).Count | Should -Be 1
        $second.Unread[0].Component | Should -Be 'ConfigurationHistory'
        $second.Unread[0].Reason | Should -Be 'access denied to the history'
        @($second.Unread[0].PSObject.Properties.Name) | Should -Be @('Component', 'Reason')
        @($global:IisStatusTest.JudgeCalls[1] | Where-Object -FilterScript { $_.Name -eq 'WFE1' })[0].Unread.Count | Should -Be 0
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Detail)" }) | Should -Be @('WFE1/first', 'WFE2/call1')
        @($global:IisStatusTest.Warnings).Count | Should -Be 0
    }

    It 'keeps the other things that were not read, in Unread, next to the history that was not' {
        $extra = @{ WFE2 = @{ Unread = @([PSCustomObject]@{ Component = 'Loopback'; Reason = 'denied' }) } }
        $null = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Extra $extra -HistoryThrows @('WFE2') -Judge { param($Call) New-Row -Server 'WFE2' -Check 'PoolMismatch' }
        $second = @($global:IisStatusTest.JudgeCalls[1] | Where-Object -FilterScript { $_.Name -eq 'WFE2' })[0]
        @($second.Unread | ForEach-Object -Process { $_.Component }) | Should -Be @('Loopback', 'ConfigurationHistory')
    }

    It 'does not read the history of a server that could not be read, and keeps its Unreachable row' {
        $judge = { param($Call) New-Row -Server 'WFE2' -Check 'Unreachable'; New-Row -Server 'WFE1' -Check 'PoolMismatch' -Detail "call$Call" }
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)) } -Unreachable @('WFE2') -Judge $judge
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE1.contoso.com')
        # The Unreachable row of the status comes first, then the second judgement (its own Unreachable row is a mock)
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)/$($_.Detail)" }) | Should -Be @('WFE2/Unreachable/The IIS sites of this server could not be read.', 'WFE2/Unreachable/first', 'WFE1/PoolMismatch/call1')
    }

    It 'reads no history when the first judgement fails' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -JudgeThrows
        $rows.Count | Should -Be 0
        $global:IisStatusTest.HistoryCalls.Count | Should -Be 0
    }

    It 'keeps the first judgement, with a warning, when the second one fails' {
        $judge = { param($Call) if ($Call -eq 0) { New-Row -Server 'WFE2' -Check 'PoolMismatch' } else { throw 'broken' } }
        $rows = Invoke-Status -Fact (New-Fact) -Sites $script:twoSites -Judge $judge
        @($rows | ForEach-Object -Process { "$($_.Check)/$($_.Detail)" }) | Should -Be @('PoolMismatch/first')
        @($global:IisStatusTest.Warnings) | Should -Match 'could not be added'
    }

    It 'judges a real farm that differs without any history that tells something, as it does without the history' {
        $rows = Invoke-Status -Fact (New-Fact) -Sites @{ WFE1 = @((New-FactSite)); WFE2 = @((New-FactSite -Pool 'Other')) }
        @($rows | ForEach-Object -Process { "$($_.Server)/$($_.Check)" }) | Should -Be @('WFE2/PoolMismatch', 'WFE1/Verified')
        @($global:IisStatusTest.HistoryCalls) | Should -Be @('WFE2.contoso.com')
    }
}

Describe 'Get-SPSServerFqdn' {
    It 'rebuilds the FQDN from the name and the domain of the entry point when DNS gives no domain, and keeps the casing' {
        InModuleScope SPSWeather.Common {
            Get-SPSServerFqdn -Server 'Spsweather-Host.invalid' -EntryPoint 'app1.contoso.com' | Should -Match '^Spsweather-Host\.invalid(\.contoso\.com)?$'
            Get-SPSServerFqdn -Server 'spsweather-nodomain' -EntryPoint 'app1.contoso.com' | Should -Be 'spsweather-nodomain.contoso.com'
        }
    }

    It 'returns the name as it is when there is no domain to add (<Name>)' -ForEach @(
        @{ Name = 'a short entry point'; EntryPoint = 'app1' }
        @{ Name = 'an empty entry point'; EntryPoint = '' }
        @{ Name = 'no entry point'; EntryPoint = $null }
    ) {
        InModuleScope SPSWeather.Common -Parameters @{ EntryPoint = $EntryPoint } {
            param($EntryPoint)
            Get-SPSServerFqdn -Server 'spsweather-nodomain' -EntryPoint $EntryPoint | Should -Be 'spsweather-nodomain'
        }
    }
}
