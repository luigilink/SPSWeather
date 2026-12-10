# Tests of the SharePoint read of the web applications check (#166): Get-SPSWebApplicationFact, with fake SharePoint cmdlets. The remote session is mocked:
# the script block runs here. Invoke-Command does not throw for an error of the remote side (#154): the reader says so in an Error and never hands back an
# empty read. The shapes follow what a Subscription Edition lab farm shows: the properties of the object cache accounts are in Properties (claims form on a
# claims web application), a user policy names its role by a type (FullControl, FullRead), and Get-SPDesignerSettings gives the Designer settings.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # The user policies of a web application that cannot be listed: enumerating them throws, as the collection of SharePoint can. (A property that throws is not used: PowerShell
    # gives nothing for it instead of failing, so what it says of a value that cannot be read is the judge's NotChecked for a value that is empty.)
    if (-not ('SpsTestFailingPolicies' -as [type])) {
        Add-Type -TypeDefinition @'
public class SpsTestFailingPolicies : System.Collections.IEnumerable
{
    public System.Collections.IEnumerator GetEnumerator() { throw new System.InvalidOperationException("the policies are not readable"); }
}
'@
    }

    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param([switch]$IncludeCentralAdministration)
        $global:WebAppTest.IncludedCentralAdministration = [bool]$IncludeCentralAdministration
        if ($global:WebAppTest.AppsThrow) { throw 'access denied to the web applications' }
        if ($global:WebAppTest.AppsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the web applications cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::ReadError, $null)) }
        $global:WebAppTest.Apps
    }
    function global:Get-SPDesignerSettings {
        [CmdletBinding()]
        param($WebApplication)
        $global:WebAppTest.DesignerCalls++
        if ($global:WebAppTest.DesignerWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the Designer settings cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::ReadError, $null)) }
        if ($global:WebAppTest.DesignerThrowFor -contains "$($WebApplication.DisplayName)") { throw 'no Designer settings for this web application' }
        $global:WebAppTest.Designer
    }

    function script:New-Policy {
        param([string]$User, $Types = @('FullRead'))
        [PSCustomObject]@{ UserName = $User; PolicyRoleBindings = @($Types | ForEach-Object -Process { [PSCustomObject]@{ Type = $_; Name = "Name of $_" } }) }
    }
    function script:New-App {
        param([string]$Name = 'SharePoint', [bool]$Admin = $false, [bool]$Claims = $true, $Properties = $null, $Policies = $null, [int]$Threshold = 5000, [int]$Warning = 3000, [switch]$PolicyThrows)
        if ($null -eq $Properties) { $Properties = @{ portalsuperuseraccount = 'i:0#.w|contoso\svcsuper'; portalsuperreaderaccount = 'i:0#.w|contoso\svcreader' } }
        if ($null -eq $Policies -and -not $PolicyThrows) { $Policies = @((New-Policy -User 'i:0#.w|contoso\svcsuper' -Types @('FullControl')), (New-Policy -User 'i:0#.w|contoso\svcreader' -Types @('FullRead'))) }
        if ($PolicyThrows) { $Policies = New-Object -TypeName SpsTestFailingPolicies }
        [PSCustomObject]@{ DisplayName = $Name; IsAdministrationWebApplication = $Admin; UseClaimsAuthentication = $Claims; Properties = [hashtable]$Properties; Policies = $Policies
            MaxItemsPerThrottledOperation = $Threshold; MaxItemsPerThrottledOperationWarningLevel = $Warning }
    }
    function script:Set-Farm {
        param($Apps = $null, $Designer = $null, $DesignerThrowFor = @(), [switch]$AppsThrow, [switch]$AppsWriteError, [switch]$DesignerWriteError)
        if ($null -eq $Apps) { $Apps = @((New-App)) }
        if ($null -eq $Designer) { $Designer = [PSCustomObject]@{ AllowDesigner = $false; AllowRevertFromTemplate = $false; AllowMasterPageEditing = $false; ShowURLStructure = $false; AllowCreateDeclarativeWorkflow = $false; AllowSavePublishDeclarativeWorkflow = $false; RequiredDesignerVersion = [System.Version]'15.0.0.0' } }
        $global:WebAppTest = @{ Apps = $Apps; Designer = $Designer; DesignerThrowFor = @($DesignerThrowFor); DesignerCalls = 0; AppsThrow = [bool]$AppsThrow; AppsWriteError = [bool]$AppsWriteError; DesignerWriteError = [bool]$DesignerWriteError; IncludedCentralAdministration = $false }
    }
    function script:Invoke-Fact {
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock $Arguments }
            Get-SPSWebApplicationFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
    }
}

AfterAll {
    foreach ($name in 'Get-SPWebApplication', 'Get-SPDesignerSettings') { Remove-Item -Path "Function:\$name" -ErrorAction SilentlyContinue }
    Remove-Variable -Name WebAppTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSWebApplicationFact: what it reads' {
    It 'reads the web applications once, with Central Administration, and says the farm' {
        Set-Farm -Apps @((New-App -Name 'SharePoint Central Administration v4' -Admin $true -Claims $false -Properties @{} -Policies @()), (New-App))
        $fact = Invoke-Fact
        $global:WebAppTest.IncludedCentralAdministration | Should -BeTrue
        $fact.Farm | Should -Be 'CONTENT'
        $fact.Error | Should -BeNullOrEmpty
        @($fact.WebApplications).Count | Should -Be 2
        $fact.WebApplications[0].Name | Should -Be 'SharePoint Central Administration v4'
        $fact.WebApplications[0].IsCentralAdministration | Should -BeTrue
        $fact.WebApplications[0].Claims | Should -BeFalse
        $fact.WebApplications[1].IsCentralAdministration | Should -BeFalse
        $fact.WebApplications[1].Claims | Should -BeTrue
    }

    It 'reads the list view threshold and its warning level' {
        Set-Farm -Apps @((New-App -Threshold 20000 -Warning 15000))
        $web = (Invoke-Fact).WebApplications[0]
        $web.ThrottleError | Should -BeNullOrEmpty
        $web.Throttle.Threshold | Should -Be 20000
        $web.Throttle.WarningLevel | Should -Be 15000
    }

    It 'reads a threshold that SharePoint gives as nothing as nothing, with no error, so that the judge says that it is not a number' {
        Set-Farm -Apps @((New-App))
        $global:WebAppTest.Apps[0].MaxItemsPerThrottledOperation = $null
        $web = (Invoke-Fact).WebApplications[0]
        $web.ThrottleError | Should -BeNullOrEmpty
        $web.Throttle.Threshold | Should -BeNullOrEmpty
        $web.Throttle.WarningLevel | Should -Be 3000
    }

    It 'reads the two object cache accounts as the properties give them, and the type of the policy that each has' {
        Set-Farm
        $web = (Invoke-Fact).WebApplications[0]
        $web.ObjectCacheError | Should -BeNullOrEmpty
        $web.ObjectCache.SuperUser | Should -Be 'i:0#.w|contoso\svcsuper'
        $web.ObjectCache.SuperReader | Should -Be 'i:0#.w|contoso\svcreader'
        @($web.ObjectCache.SuperUserPolicy) | Should -Be @('FullControl')
        @($web.ObjectCache.SuperReaderPolicy) | Should -Be @('FullRead')
    }

    It 'reads an account that is not set as empty text, with no policy, and not as an error (<Name>)' -ForEach @(
        @{ Name = 'no property at all'; Properties = @{} }
        @{ Name = 'a property that holds nothing'; Properties = @{ portalsuperuseraccount = ''; portalsuperreaderaccount = $null } }
        @{ Name = 'a property that is only spaces'; Properties = @{ portalsuperuseraccount = '   '; portalsuperreaderaccount = ' ' } }
    ) {
        Set-Farm -Apps @((New-App -Properties $Properties))
        $web = (Invoke-Fact).WebApplications[0]
        $web.ObjectCacheError | Should -BeNullOrEmpty
        $web.ObjectCache.SuperUser | Should -Be ''
        $web.ObjectCache.SuperReader | Should -Be ''
        @($web.ObjectCache.SuperUserPolicy).Count | Should -Be 0
        @($web.ObjectCache.SuperReaderPolicy).Count | Should -Be 0
    }

    It 'reads each account from its own property when only one of them is set (<Name>)' -ForEach @(
        @{ Name = 'only the Super User'; Properties = @{ portalsuperuseraccount = 'i:0#.w|contoso\svcsuper' }; User = 'i:0#.w|contoso\svcsuper'; Reader = '' }
        @{ Name = 'only the Super Reader'; Properties = @{ portalsuperreaderaccount = 'i:0#.w|contoso\svcreader' }; User = ''; Reader = 'i:0#.w|contoso\svcreader' }
    ) {
        Set-Farm -Apps @((New-App -Properties $Properties))
        $web = (Invoke-Fact).WebApplications[0]
        $web.ObjectCache.SuperUser | Should -Be $User
        $web.ObjectCache.SuperReader | Should -Be $Reader
    }

    It 'finds the policy of an account whatever the spaces around its name' {
        Set-Farm -Apps @((New-App -Policies @((New-Policy -User '  i:0#.w|contoso\svcsuper ' -Types @('FullControl')))))
        @((Invoke-Fact).WebApplications[0].ObjectCache.SuperUserPolicy) | Should -Be @('FullControl')
    }

    It 'gives no policy to an account that is not set, whatever the policies that have no name' {
        Set-Farm -Apps @((New-App -Properties @{} -Policies @((New-Policy -User '' -Types @('FullControl')))))
        $web = (Invoke-Fact).WebApplications[0]
        @($web.ObjectCache.SuperUserPolicy).Count | Should -Be 0
        @($web.ObjectCache.SuperReaderPolicy).Count | Should -Be 0
    }

    It 'finds the policy of an account whatever the case, and reads each type of role once, from the policies that name it' {
        $policies = @((New-Policy -User 'I:0#.W|CONTOSO\SVCSUPER' -Types @('FullControl', 'FullRead')), (New-Policy -User 'i:0#.w|contoso\svcsuper' -Types @('FullControl')), (New-Policy -User 'i:0#.w|contoso\other' -Types @('DenyAll')))
        Set-Farm -Apps @((New-App -Policies $policies))
        $web = (Invoke-Fact).WebApplications[0]
        @($web.ObjectCache.SuperUserPolicy | Sort-Object) | Should -Be @('FullControl', 'FullRead')
        @($web.ObjectCache.SuperReaderPolicy).Count | Should -Be 0
    }

    It 'does not take for the policy of an account the policy of a name that only looks like it' {
        $policies = @((New-Policy -User 'i:0#.w|contoso\svcsuper2' -Types @('FullControl')), (New-Policy -User 'contoso\svcsuper' -Types @('FullControl')))
        Set-Farm -Apps @((New-App -Policies $policies))
        @((Invoke-Fact).WebApplications[0].ObjectCache.SuperUserPolicy).Count | Should -Be 0
    }

    It 'reads the Designer settings, with the version as text' {
        Set-Farm -Designer ([PSCustomObject]@{ AllowDesigner = $true; AllowRevertFromTemplate = $false; AllowMasterPageEditing = $true; ShowURLStructure = $false; AllowCreateDeclarativeWorkflow = $false; AllowSavePublishDeclarativeWorkflow = $true; RequiredDesignerVersion = [System.Version]'16.0.0.0' })
        $designer = (Invoke-Fact).WebApplications[0].Designer
        $designer.AllowDesigner | Should -BeTrue
        $designer.AllowMasterPageEditing | Should -BeTrue
        $designer.AllowSavePublishDeclarativeWorkflow | Should -BeTrue
        $designer.AllowRevertFromTemplate | Should -BeFalse
        $designer.RequiredDesignerVersion | Should -BeOfType [System.String]
        $designer.RequiredDesignerVersion | Should -Be '16.0.0.0'
        @($designer.PSObject.Properties.Name) | Should -Be @('AllowDesigner', 'AllowRevertFromTemplate', 'AllowMasterPageEditing', 'ShowURLStructure', 'AllowCreateDeclarativeWorkflow', 'AllowSavePublishDeclarativeWorkflow', 'RequiredDesignerVersion')
    }

    It 'asks for the Designer settings of each web application, and never reads a password' {
        Set-Farm -Apps @((New-App -Name 'A'), (New-App -Name 'B'), (New-App -Name 'C'))
        $fact = Invoke-Fact
        $global:WebAppTest.DesignerCalls | Should -Be 3
        ($fact | ConvertTo-Json -Depth 8 -Compress) | Should -Not -Match -RegularExpression '(?i)password'
    }
}

Describe 'Get-SPSWebApplicationFact: a part that cannot be read' {
    It 'says it in the error of that part, leaves its values empty, and reads the other parts (<Name>)' -ForEach @(
        @{ Name = 'the object cache accounts'; Part = 'ObjectCache' }
        @{ Name = 'the Designer settings'; Part = 'Designer' }
    ) {
        $app = switch ($Part) {
            'ObjectCache' { New-App -PolicyThrows }
            default { New-App }
        }
        Set-Farm -Apps @($app) -DesignerThrowFor $(if ($Part -eq 'Designer') { @('SharePoint') } else { @() })
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        $web = $fact.WebApplications[0]
        $web."${Part}Error" | Should -Not -BeNullOrEmpty
        $web.$Part | Should -BeNullOrEmpty
        foreach ($other in @('Throttle', 'ObjectCache', 'Designer') | Where-Object { $_ -ne $Part }) {
            $web."${other}Error" | Should -BeNullOrEmpty
            $web.$other | Should -Not -BeNullOrEmpty
        }
    }

    It 'says it in the error of the Designer part when the cmdlet reports a non-terminating error' {
        Set-Farm -DesignerWriteError
        $web = (Invoke-Fact).WebApplications[0]
        $web.DesignerError | Should -Match 'the Designer settings cannot be read'
        $web.Designer | Should -BeNullOrEmpty
        $web.Throttle | Should -Not -BeNullOrEmpty
    }

    It 'keeps the web applications that could be read when the Designer settings of one cannot' {
        Set-Farm -Apps @((New-App -Name 'A'), (New-App -Name 'B')) -DesignerThrowFor @('A')
        $fact = Invoke-Fact
        $fact.WebApplications[0].DesignerError | Should -Match 'no Designer settings'
        $fact.WebApplications[1].DesignerError | Should -BeNullOrEmpty
        $fact.WebApplications[1].Designer.AllowDesigner | Should -BeFalse
    }
}

Describe 'Get-SPSWebApplicationFact: a read that fails' {
    It 'says it in an Error, never as a farm with no web application (<Name>)' -ForEach @(
        @{ Name = 'an exception'; Switch = 'AppsThrow'; Match = 'access denied to the web applications' }
        @{ Name = 'a non-terminating error of the cmdlet'; Switch = 'AppsWriteError'; Match = 'the web applications cannot be read' }
    ) {
        $args = @{}
        $args[$Switch] = $true
        Set-Farm @args
        $fact = Invoke-Fact
        $fact.Error | Should -Match $Match
        @($fact.WebApplications).Count | Should -Be 0
        $fact.Farm | Should -Be 'CONTENT'
    }

    It 'says that there is no answer when the remote side hands back nothing, and does not throw' {
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { }
            Get-SPSWebApplicationFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        $fact.Error | Should -Be 'no answer'
        @($fact.WebApplications).Count | Should -Be 0
    }

    It 'says the error that the remote side reports, which Invoke-Command hands back as an output' {
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the session broke'), 'Remote', [System.Management.Automation.ErrorCategory]::ConnectionError, $null) }
            Get-SPSWebApplicationFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
        }
        $fact.Error | Should -Match 'the session broke'
        @($fact.WebApplications).Count | Should -Be 0
    }

    It 'reads a farm that has no web application as that, with no error' {
        Set-Farm -Apps @()
        $global:WebAppTest.Apps = @()
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        @($fact.WebApplications).Count | Should -Be 0
    }
}
