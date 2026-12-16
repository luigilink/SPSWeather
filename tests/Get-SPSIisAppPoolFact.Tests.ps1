# Tests of what Get-SPSIisAppPoolFact reads for the IIS application pools (#193): the web applications and their pool, the service
# application pools and the servers that host the web applications and Central Administration. The SharePoint cmdlets are fake and the
# remote session is mocked.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    if (-not ('SPWebServiceInstance' -as [type])) {
        Add-Type -TypeDefinition 'public class SPWebServiceInstance { public string TypeName; public string Status; public object Service; }'
    }
    # A getter that throws, as the ones of SharePoint do
    if (-not ('SPSWeatherTestPoolBroken' -as [type])) {
        Add-Type -TypeDefinition @'
public class SPSWeatherTestPoolBroken {
    public string Name { get { throw new System.InvalidOperationException("access denied"); } }
}
'@
    }

    # A cmdlet of SharePoint that fails writes its error: -ErrorAction Stop makes it stop, as in the real ones
    function global:Get-SPServer { [CmdletBinding()] param() if ($global:PoolFactTest.FailServer) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the configuration database does not answer'), 'Read', [System.Management.Automation.ErrorCategory]::ReadError, $null)); return }; $global:PoolFactTest.Servers }
    function global:Get-SPServiceInstance { [CmdletBinding()] param($Server) $global:PoolFactTest.Instances[$Server.Name] }
    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        if ($global:PoolFactTest.Throw) { throw 'access denied to the web applications' }
        $global:PoolFactTest.WebApplications
    }
    function global:Get-SPServiceApplicationPool { [CmdletBinding()] param() $global:PoolFactTest.ServicePools }

    function script:New-WebApp {
        param([string]$Display = 'SharePoint', $Pool = 'PAMYSITE', [switch]$Administration, [string]$Name = '')
        [PSCustomObject]@{ DisplayName = $Display; Name = $Name; IsAdministrationWebApplication = [bool]$Administration; ApplicationPool = $(if ($Pool -is [string]) { [PSCustomObject]@{ Name = $Pool } } else { $Pool }) }
    }
    function script:New-Instance {
        param([string]$TypeName = 'Microsoft SharePoint Foundation Web Application', [string]$Status = 'Online')
        $instance = [SPWebServiceInstance]::new()
        $instance.TypeName = $TypeName; $instance.Status = $Status
        $instance
    }
    function script:Invoke-PoolFact {
        param($WebApplications = $null, $ServicePools = $null, $Servers = $null, $Instances = $null, [switch]$Throw, [switch]$FailServer)
        if ($null -eq $WebApplications) { $WebApplications = @((New-WebApp), (New-WebApp -Display 'Central Administration' -Pool 'SharePoint Central Administration v4' -Administration)) }
        if ($null -eq $ServicePools) { $ServicePools = @([PSCustomObject]@{ Id = [guid]'32eda849-67ae-4f6e-8f59-5a03629ad2f2'; Name = 'SecurityTokenServiceApplicationPool' }) }
        if ($null -eq $Servers) { $Servers = @([PSCustomObject]@{ Name = 'APP1'; Role = 'Application' }, [PSCustomObject]@{ Name = 'WFE1'; Role = 'WebFrontEnd' }) }
        if ($null -eq $Instances) {
            $Instances = @{
                'APP1' = @((New-Instance), (New-Instance -TypeName 'Central Administration'), (New-Instance -TypeName 'Microsoft SharePoint Foundation Web Application' -Status 'Disabled'))
                'WFE1' = @((New-Instance))
            }
        }
        $global:PoolFactTest = @{ WebApplications = @($WebApplications); ServicePools = @($ServicePools); Servers = @($Servers); Instances = $Instances; Throw = [bool]$Throw; FailServer = [bool]$FailServer }
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSIisAppPoolFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }
}

AfterAll {
    foreach ($name in 'Get-SPServer', 'Get-SPServiceInstance', 'Get-SPWebApplication', 'Get-SPServiceApplicationPool') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name PoolFactTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisAppPoolFact: what SharePoint says' {
    It 'gives each web application, Central Administration included, with its pool' {
        $fact = Invoke-PoolFact
        $fact.Error | Should -Be ''
        @($fact.WebApplications | ForEach-Object { "$($_.Name)|$($_.Pool)|$($_.Administration)" }) | Should -Be @('SharePoint|PAMYSITE|False', 'Central Administration|SharePoint Central Administration v4|True')
    }

    It 'gives each service application pool with its Id and its name, as text' {
        $fact = Invoke-PoolFact
        $fact.ServicePools.Count | Should -Be 1
        $fact.ServicePools[0].Id | Should -Be '32eda849-67ae-4f6e-8f59-5a03629ad2f2'
        $fact.ServicePools[0].Id | Should -BeOfType [string]
        $fact.ServicePools[0].Name | Should -Be 'SecurityTokenServiceApplicationPool'
    }

    It 'says which servers have the web application online and which have Central Administration online, and ignores an instance that is not online' {
        $fact = Invoke-PoolFact
        $app1 = @($fact.Server | Where-Object { $_.Name -eq 'APP1' })[0]
        $wfe1 = @($fact.Server | Where-Object { $_.Name -eq 'WFE1' })[0]
        $app1.WebApplicationOnline | Should -BeTrue
        $app1.CentralAdministrationOnline | Should -BeTrue
        $wfe1.WebApplicationOnline | Should -BeTrue
        $wfe1.CentralAdministrationOnline | Should -BeFalse
        $instances = @{ 'APP1' = @((New-Instance -Status 'Disabled')); 'WFE1' = @() }
        $none = Invoke-PoolFact -Instances $instances
        @($none.Server | Where-Object { $_.WebApplicationOnline -or $_.CentralAdministrationOnline }).Count | Should -Be 0
    }

    It 'leaves out a server that has the role Invalid' {
        $servers = @([PSCustomObject]@{ Name = 'APP1'; Role = 'Application' }, [PSCustomObject]@{ Name = 'OLD1'; Role = 'Invalid' })
        $fact = Invoke-PoolFact -Servers $servers -Instances @{ 'APP1' = @((New-Instance)); 'OLD1' = @() }
        @($fact.Server | ForEach-Object { $_.Name }) | Should -Be @('APP1')
    }

    It 'uses the name of the web application when it has no display name' {
        $fact = Invoke-PoolFact -WebApplications @((New-WebApp -Display '' -Name 'SharePoint - 80'))
        $fact.WebApplications[0].Name | Should -Be 'SharePoint - 80'
    }

    It 'gives an empty pool, and goes on, when the pool of a web application cannot be read' {
        $broken = New-WebApp -Pool ([SPSWeatherTestPoolBroken]::new())
        $fact = Invoke-PoolFact -WebApplications @($broken, (New-WebApp -Display 'Other' -Pool 'PoolOther'))
        $fact.Error | Should -Be ''
        @($fact.WebApplications | ForEach-Object { "$($_.Name)|$($_.Pool)" }) | Should -Be @('SharePoint|', 'Other|PoolOther')
    }

    It 'never reads a password: the facts hold names and flags only' {
        $webApp = New-WebApp
        $webApp.ApplicationPool | Add-Member -MemberType NoteProperty -Name Password -Value 'S3cret!Pool'
        $fact = Invoke-PoolFact -WebApplications @($webApp)
        ($fact | ConvertTo-Json -Depth 6) | Should -Not -Match 'S3cret'
    }
}

Describe 'Get-SPSIisAppPoolFact: a read that fails is an Error, never an empty farm' {
    It 'gives an Error, and nothing else, when a cmdlet throws' {
        $fact = Invoke-PoolFact -Throw
        $fact.Error | Should -Match 'access denied to the web applications'
        @($fact.WebApplications).Count | Should -Be 0
        @($fact.Server).Count | Should -Be 0
    }

    It 'gives an Error when a cmdlet only writes an error' {
        $fact = Invoke-PoolFact -FailServer
        $fact.Error | Should -Match 'configuration database does not answer'
    }

    It 'gives the error of the remote side when it comes back as an error record, or nothing' {
        $answers = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WinRM client cannot process the request'), 'Remote', [System.Management.Automation.ErrorCategory]::ConnectionError, $null) }
            $first = Get-SPSIisAppPoolFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
            Mock Invoke-SPSCommand { }
            $second = Get-SPSIisAppPoolFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
            @($first.Error, $second.Error)
        }
        $answers[0] | Should -Match 'WinRM client'
        $answers[1] | Should -Be 'no answer'
    }
}
