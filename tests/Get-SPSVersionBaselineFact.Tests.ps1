# Tests of the reader of the version baseline check (#172): Get-SPSVersionBaselineFact reads, on each server and apart from the others, the
# Windows build, the .NET Framework Release key and the file version of System.Web.dll, the SharePoint build and the Workflow Manager client.
# The remote session and the registry are mocked: what is read, from where, that one value that cannot be read does not hide the others, and
# that a server that cannot be reached gives a fact with an Error and never stops the others.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:windir = $env:windir
    $env:windir = 'C:\Windows'

    function script:New-Registry {
        param([hashtable]$Override = @{})
        $registry = @{
            Windows = [PSCustomObject]@{ ProductName = 'Windows Server 2022 Datacenter'; CurrentBuild = '20348'; UBR = 5870 }
            Net     = [PSCustomObject]@{ Release = 528449; Version = '4.8.04161' }
            Web     = [PSCustomObject]@{ Location = 'C:\Program Files\Common Files\Microsoft Shared\Web Server Extensions\16\' }
            Apps    = @(
                [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' },
                [PSCustomObject]@{ DisplayName = 'Microsoft Edge'; DisplayVersion = '120.0.1' })
            Files   = @{ 'System.Web.dll' = @(4, 8, 4805, 0); 'Microsoft.SharePoint.dll' = @(16, 0, 20326, 20278) }
            Throws  = @()
        }
        foreach ($key in $Override.Keys) { $registry[$key] = $Override[$key] }
        $registry
    }
    function script:Invoke-Fact {
        param($Servers = @('WFE1', 'WFE2'), $Registry = (New-Registry), [string]$Server = 'APP1.contoso.com', $ServerThrows = @(), $ServerAnswers = @{}, [switch]$NoServers, $Files = $null, [switch]$ReadPrograms)
        $global:FactTest = @{ Registry = $Registry; Calls = (New-Object -TypeName System.Collections.ArrayList); ServerThrows = @($ServerThrows); ServerAnswers = $ServerAnswers }
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; Servers = $Servers; Entry = $Server; NoServers = [bool]$NoServers; Files = $Files; Programs = [bool]$ReadPrograms } {
            param($Cred, $Servers, $Entry, $NoServers, $Files, $Programs)
            Mock Get-SPSServerFqdn { "$Server.contoso.com" }
            Mock Invoke-SPSCommand {
                [void]$global:FactTest.Calls.Add(@{ Server = $Server; Arguments = $Arguments })
                if (@($global:FactTest.ServerThrows) -contains $Server) { throw "cannot reach $Server" }
                if ($global:FactTest.ServerAnswers.ContainsKey($Server)) { return $global:FactTest.ServerAnswers[$Server] }
                & $ScriptBlock @($Arguments)
            }
            Mock Get-ItemProperty {
                $registry = $global:FactTest.Registry
                $joined = @($Path) -join '|'
                $kind = if ($joined -like '*CurrentVersion' -and $joined -like '*Windows NT*') { 'Windows' } elseif ($joined -like '*NET Framework Setup*') { 'Net' } elseif ($joined -like '*Web Server Extensions*') { 'Web' } elseif ($joined -like '*Uninstall*') { 'Apps' } else { 'Other' }
                if (@($registry.Throws) -contains $kind) { throw "cannot read $kind" }
                if ($kind -eq 'Other') { return $null }
                $registry[$kind]
            }
            Mock Test-Path {
                # An access that is refused is an error that is only written, and the answer is false: only -ErrorAction Stop makes it an error that is caught
                if ($Path -and @($global:FactTest.Registry.Throws) -contains 'ProbeDenied' -and "$Path" -like '*Uninstall*') {
                    $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.UnauthorizedAccessException]::new('Access is denied'), 'ProbeDenied', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null))
                    return $false
                }
                if ($Path) { return $true }
                $name = ("$LiteralPath" -split '[\\/]')[-1]
                $global:FactTest.Registry.Files.ContainsKey($name)
            }
            Mock Get-Item {
                $name = ("$LiteralPath" -split '[\\/]')[-1]
                $parts = $global:FactTest.Registry.Files[$name]
                [PSCustomObject]@{ VersionInfo = [PSCustomObject]@{ FileMajorPart = $parts[0]; FileMinorPart = $parts[1]; FileBuildPart = $parts[2]; FilePrivatePart = $parts[3]; FileVersion = "$($parts -join '.') built by: NET48REL1LAST_B" } }
            }
            $arguments = @{ Server = $Entry; InstallAccount = $Cred; Farm = 'CONTENT' }
            if (-not $NoServers) { $arguments.Servers = $Servers }
            if ($null -ne $Files) { $arguments.DotNetFile = $Files }
            if ($Programs) { $arguments.ReadPrograms = $true }
            @(Get-SPSVersionBaselineFact @arguments)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
}

AfterAll {
    $env:windir = $script:windir
    Remove-Variable -Name FactTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineFact: the servers' {
    It 'reads each server with its own session, on the name built from the entry point, in the order given' {
        $facts = Invoke-Fact -Servers @('WFE1', 'WFE2', 'APP1')
        $facts.Count | Should -Be 3
        @($facts | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE1', 'WFE2', 'APP1')
        @($global:FactTest.Calls | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE1.contoso.com', 'WFE2.contoso.com', 'APP1.contoso.com')
        foreach ($fact in $facts) { $fact.Farm | Should -Be 'CONTENT' }
    }

    It 'reads the entry point alone when no server is given' {
        $facts = Invoke-Fact -NoServers
        $facts.Count | Should -Be 1
        $facts[0].Server | Should -Be 'APP1.contoso.com'
    }

    It 'skips an empty name' {
        $facts = Invoke-Fact -Servers @('WFE1', '', $null, 'WFE2')
        @($facts | ForEach-Object -Process { $_.Server }) | Should -Be @('WFE1', 'WFE2')
    }

    It 'gives a server that cannot be reached a fact with an Error, and reads the others' {
        $facts = Invoke-Fact -Servers @('WFE1', 'WFE2', 'APP1') -ServerThrows @('WFE2.contoso.com')
        $facts.Count | Should -Be 3
        $facts[1].Server | Should -Be 'WFE2'
        $facts[1].Error | Should -Match 'cannot reach WFE2'
        $facts[0].Error | Should -BeNullOrEmpty
        $facts[0].OsBuild | Should -Be 20348
        $facts[2].OsBuild | Should -Be 20348
    }

    It 'gives the error of the remote side, which Invoke-Command hands back as an output and does not throw' {
        $record = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WinRM client cannot process the request'), 'WinRM', [System.Management.Automation.ErrorCategory]::ConnectionError, $null)
        $facts = Invoke-Fact -Servers @('WFE1') -ServerAnswers @{ 'WFE1.contoso.com' = $record }
        $facts[0].Error | Should -Match 'WinRM client cannot process'
        $facts[0].PSObject.Properties['OsBuild'] | Should -BeNullOrEmpty
    }

    It 'gives a server that answers nothing a fact with an Error' {
        $facts = Invoke-Fact -Servers @('WFE1') -ServerAnswers @{ 'WFE1.contoso.com' = $null }
        $facts[0].Error | Should -Be 'no answer'
    }

    It 'does not take an answer that is not a fact for one' {
        $facts = Invoke-Fact -Servers @('WFE1') -ServerAnswers @{ 'WFE1.contoso.com' = 'a text' }
        $facts[0].Error | Should -Be 'no answer'
    }
}

Describe 'Get-SPSVersionBaselineFact: what is read on a server' {
    It 'reads the Windows product, build and revision, the .NET Framework Release and the file version of System.Web.dll' {
        $fact = (Invoke-Fact -Servers @('WFE1'))[0]
        $fact.Error | Should -BeNullOrEmpty
        $fact.OsName | Should -Be 'Windows Server 2022 Datacenter'
        $fact.OsBuild | Should -Be 20348
        $fact.OsBuild | Should -BeOfType [System.Int32]
        $fact.OsUbr | Should -Be 5870
        $fact.DotNetRelease | Should -Be 528449
        $fact.DotNetVersion | Should -Be '4.8.04161'
        @($fact.DotNetFiles).Count | Should -Be 1
        $fact.DotNetFiles[0].Name | Should -Be 'System.Web.dll'
        $fact.DotNetFiles[0].Version | Should -Be '4.8.4805.0'
    }

    It 'gives the file version from its four parts, without the text that the file adds ("built by")' {
        $registry = New-Registry -Override @{ Files = @{ 'System.Web.dll' = @(4, 8, 4813, 0); 'Microsoft.SharePoint.dll' = @(16, 0, 20326, 20440) } }
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry $registry)[0]
        $fact.DotNetFiles[0].Version | Should -Be '4.8.4813.0'
        $fact.SharePointBuild | Should -Be '16.0.20326.20440'
    }

    It 'reads the SharePoint build from the file in the folder that the registry gives, not from a fixed path' {
        $fact = (Invoke-Fact -Servers @('WFE1'))[0]
        $fact.SharePointBuild | Should -Be '16.0.20326.20278'
        Should -Invoke -CommandName Get-ItemProperty -ModuleName SPSWeather.Common -ParameterFilter { @($Path) -like '*Web Server Extensions*' } -Times 1 -Exactly
    }

    It 'reads the version of the Workflow Manager client, and never takes another program or the server of Workflow Manager for it' {
        $registry = New-Registry -Override @{ Apps = @(
                [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager'; DisplayVersion = '16.0.99999.1' },
                [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' },
                [PSCustomObject]@{ DisplayName = 'Service Bus 1.1'; DisplayVersion = '9.9.9.9' }) }
        (Invoke-Fact -Servers @('WFE1') -Registry $registry)[0].WorkflowManagerClient | Should -Be '16.0.15601.20418'
    }

    It 'takes the highest version when the client is listed twice (the two views of the registry), by version and not by text' {
        $registry = New-Registry -Override @{ Apps = @(
                [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.9999.1' },
                [PSCustomObject]@{ DisplayName = 'Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' }) }
        (Invoke-Fact -Servers @('WFE1') -Registry $registry)[0].WorkflowManagerClient | Should -Be '16.0.15601.20418'
    }

    It 'takes the highest version whatever the order of the entries, and not the first or the last' {
        foreach ($order in @(@('16.0.20326.1', '16.0.15601.20418', '16.0.9999.1'), @('16.0.9999.1', '16.0.15601.20418', '16.0.20326.1'), @('16.0.15601.20418', '16.0.20326.1', '16.0.9999.1'))) {
            $apps = @($order | ForEach-Object -Process { [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = $_ } })
            (Invoke-Fact -Servers @('WFE1') -Registry (New-Registry -Override @{ Apps = $apps }))[0].WorkflowManagerClient | Should -Be '16.0.20326.1'
        }
    }

    It 'reads the files that it is asked for, and System.Web.dll when it is asked for nothing (<Name>)' -ForEach @(
        @{ Name = 'by default'; Files = $null; Expected = @('System.Web.dll') }
        @{ Name = 'two files'; Files = @('System.Web.dll', 'mscorlib.dll'); Expected = @('System.Web.dll', 'mscorlib.dll') }
        @{ Name = 'the same file twice'; Files = @('mscorlib.dll', 'mscorlib.dll'); Expected = @('mscorlib.dll') }
    ) {
        $registry = New-Registry -Override @{ Files = @{ 'System.Web.dll' = @(4, 8, 4805, 0); 'mscorlib.dll' = @(4, 8, 4811, 0); 'Microsoft.SharePoint.dll' = @(16, 0, 1, 1) } }
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry $registry -Files $Files)[0]
        @($fact.DotNetFiles | ForEach-Object -Process { $_.Name }) | Should -Be $Expected
    }

    It 'gives the version of each file apart, and an empty version for a file that is not there' {
        $registry = New-Registry -Override @{ Files = @{ 'mscorlib.dll' = @(4, 8, 4811, 0); 'Microsoft.SharePoint.dll' = @(16, 0, 1, 1) } }
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry $registry -Files @('mscorlib.dll', 'System.Web.dll'))[0]
        ($fact.DotNetFiles | Where-Object -FilterScript { $_.Name -eq 'mscorlib.dll' }).Version | Should -Be '4.8.4811.0'
        ($fact.DotNetFiles | Where-Object -FilterScript { $_.Name -eq 'System.Web.dll' }).Version | Should -Be ''
    }

    It 'never reads a file that is given as a path, which a file of the site could use to read anything (<Name>)' -ForEach @(
        @{ Name = 'a relative path'; Path = '..\..\secret.dll' }
        @{ Name = 'a full path'; Path = 'C:\Windows\System32\config\SAM' }
        @{ Name = 'a path with a slash'; Path = 'sub/System.Web.dll' }
    ) {
        $registry = New-Registry -Override @{ Files = @{ 'System.Web.dll' = @(4, 8, 4805, 0) } }
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry $registry -Files @($Path, 'System.Web.dll'))[0]
        @($fact.DotNetFiles | ForEach-Object -Process { $_.Name }) | Should -Be @('System.Web.dll')
    }

    It 'says that the Workflow Manager client is Installed, Absent or Unreadable, and never takes unreadable for absent (<Name>)' -ForEach @(
        @{ Name = 'installed'; Apps = @([PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' }); Throws = @(); State = 'Installed'; Version = '16.0.15601.20418' }
        @{ Name = 'absent: the list was read and holds no client'; Apps = @([PSCustomObject]@{ DisplayName = 'Microsoft Edge'; DisplayVersion = '1.0' }); Throws = @(); State = 'Absent'; Version = '' }
        @{ Name = 'absent: an empty list'; Apps = @(); Throws = @(); State = 'Absent'; Version = '' }
        @{ Name = 'unreadable: the list cannot be read'; Apps = @(); Throws = @('Apps'); State = 'Unreadable'; Version = '' }
        @{ Name = 'unreadable: the key is refused to the probe, which only writes an error and says false'; Apps = @([PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' }); Throws = @('ProbeDenied'); State = 'Unreadable'; Version = '' }
        @{ Name = 'unreadable: an entry of the client has no version'; Apps = @([PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = $null }); Throws = @(); State = 'Unreadable'; Version = '' }
        @{ Name = 'installed: another entry of the client has a version'; Apps = @([PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = $null }, [PSCustomObject]@{ DisplayName = 'Workflow Manager Client'; DisplayVersion = '16.0.9.1' }); Throws = @(); State = 'Installed'; Version = '16.0.9.1' }
    ) {
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry (New-Registry -Override @{ Apps = $Apps; Throws = $Throws }))[0]
        $fact.WorkflowManagerClientState | Should -Be $State
        $fact.WorkflowManagerClient | Should -Be $Version
    }

    It 'asks the remote session for the plain DLL names only: a name that is a path never leaves the collector' {
        $null = Invoke-Fact -Servers @('WFE1') -Files @('..\..\x.dll', 'C:\Windows\a.dll', 'ok.dll', 'sub/b.dll', 'OK.dll', 'a..b.dll')
        $asked = @($global:FactTest.Calls[0].Arguments.DotNetFile)
        $asked | Should -Be @('ok.dll', 'OK.dll')
    }

    It 'refuses a name that is a path again in the remote block, whatever the collector sent it (<Name>)' -ForEach @(
        @{ Name = 'a relative path'; Sent = '..\..\secret.dll' }
        @{ Name = 'a full path'; Sent = 'C:\Windows\System32\x.dll' }
        @{ Name = 'a name with a slash'; Sent = 'sub/x.dll' }
        @{ Name = 'two dots'; Sent = 'a..b.dll' }
        @{ Name = 'not a DLL'; Sent = 'x.exe' }
    ) {
        $registry = New-Registry -Override @{ Files = @{ 'System.Web.dll' = @(4, 8, 4805, 0); 'secret.dll' = @(9, 9, 9, 9); 'x.dll' = @(9, 9, 9, 9); 'x.exe' = @(9, 9, 9, 9); 'b.dll' = @(9, 9, 9, 9) } }
        $global:FactTest = @{ Registry = $registry; Calls = (New-Object -TypeName System.Collections.ArrayList); ServerThrows = @(); ServerAnswers = @{} }
        $fact = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; Sent = $Sent } {
            param($Cred, $Sent)
            Mock Get-SPSServerFqdn { "$Server.contoso.com" }
            Mock Invoke-SPSCommand {
                # The remote block receives what was sent, as if the collector had not filtered it
                $Arguments[0].DotNetFile = @($Sent, 'System.Web.dll')
                & $ScriptBlock @($Arguments)
            }
            Mock Get-ItemProperty { $registry = $global:FactTest.Registry; if ("$Path" -like '*Uninstall*') { return $registry.Apps }; if ("$Path" -like '*NET Framework Setup*') { return $registry.Net }; if ("$Path" -like '*Windows NT*') { return $registry.Windows }; $registry.Web }
            Mock Test-Path { if ($Path) { return $true }; $global:FactTest.Registry.Files.ContainsKey(("$LiteralPath" -split '[\\/]')[-1]) }
            Mock Get-Item { $parts = $global:FactTest.Registry.Files[("$LiteralPath" -split '[\\/]')[-1]]; [PSCustomObject]@{ VersionInfo = [PSCustomObject]@{ FileMajorPart = $parts[0]; FileMinorPart = $parts[1]; FileBuildPart = $parts[2]; FilePrivatePart = $parts[3] } } }
            @(Get-SPSVersionBaselineFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT' -Servers @('WFE1'))
        }
        @($fact[0].DotNetFiles | ForEach-Object -Process { $_.Name }) | Should -Be @('System.Web.dll')
    }

    It 'gives an empty version when the Workflow Manager client is not installed' {
        $registry = New-Registry -Override @{ Apps = @([PSCustomObject]@{ DisplayName = 'Microsoft Edge'; DisplayVersion = '1.0' }) }
        (Invoke-Fact -Servers @('WFE1') -Registry $registry)[0].WorkflowManagerClient | Should -BeNullOrEmpty
    }

    It 'does not let a value that cannot be read hide the others (<Missing>)' -ForEach @(
        @{ Missing = 'Windows'; Check = { $_.OsBuild -eq 0 -and $_.OsUbr -eq -1 -and $_.DotNetRelease -eq 528449 -and $_.SharePointBuild -eq '16.0.20326.20278' } }
        @{ Missing = 'Net'; Check = { $_.DotNetRelease -eq 0 -and @($_.DotNetFiles).Count -eq 1 -and $_.OsBuild -eq 20348 -and $_.SharePointBuild -eq '16.0.20326.20278' } }
        @{ Missing = 'Web'; Check = { $_.SharePointBuild -eq '' -and $_.OsBuild -eq 20348 -and $_.DotNetRelease -eq 528449 } }
        @{ Missing = 'Apps'; Check = { $_.WorkflowManagerClient -eq '' -and $_.OsBuild -eq 20348 -and $_.SharePointBuild -eq '16.0.20326.20278' } }
    ) {
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry (New-Registry -Override @{ Throws = @($Missing) }))[0]
        $fact.Error | Should -BeNullOrEmpty
        @($fact | Where-Object -FilterScript $Check).Count | Should -Be 1
    }

    It 'gives 0, -1 and an empty text for what is not there, never a wrong value' {
        $registry = New-Registry -Override @{ Files = @{}; Windows = [PSCustomObject]@{ ProductName = 'Windows Server 2022'; CurrentBuild = '20348' }; Net = [PSCustomObject]@{ }; Apps = @() }
        $fact = (Invoke-Fact -Servers @('WFE1') -Registry $registry)[0]
        $fact.OsUbr | Should -Be -1
        $fact.DotNetRelease | Should -Be 0
        @($fact.DotNetFiles).Count | Should -Be 1
        $fact.DotNetFiles[0].Version | Should -Be ''
        $fact.SharePointBuild | Should -Be ''
        $fact.WorkflowManagerClient | Should -Be ''
    }

    It 'has the same properties on every fact that it reads, so that the judge never meets a missing one' {
        $fact = (Invoke-Fact -Servers @('WFE1'))[0]
        @($fact.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Error', 'OsName', 'OsBuild', 'OsUbr', 'DotNetRelease', 'DotNetVersion', 'DotNetFiles', 'SharePointBuild', 'WorkflowManagerClient', 'WorkflowManagerClientState', 'ProgramsState', 'Programs')
    }

    It 'does not read the list of the programs unless it is asked for it, and says that it did not' {
        $fact = (Invoke-Fact -Servers @('WFE1'))[0]
        $fact.ProgramsState | Should -Be 'NotRead'
        @($fact.Programs).Count | Should -Be 0
        $global:FactTest.Calls[0].Arguments.ReadPrograms | Should -BeFalse
    }

    It 'gives, when it is asked for them, the name and the version of each program of the two uninstall keys, and nothing else of them' {
        $apps = @(
            [PSCustomObject]@{ DisplayName = 'Notepad++ (64-bit x64)'; DisplayVersion = ' 8.6.9 '; UninstallString = 'C:\secret\uninstall.exe'; InstallLocation = 'C:\Program Files\Notepad++' },
            [PSCustomObject]@{ DisplayName = 'SQL Server Management Studio'; DisplayVersion = $null },
            [PSCustomObject]@{ DisplayName = $null; DisplayVersion = '1.0' },
            [PSCustomObject]@{ DisplayName = 'SharePoint Workflow Manager Client'; DisplayVersion = '16.0.15601.20418' })
        $fact = (Invoke-Fact -Servers @('WFE1') -ReadPrograms -Registry (New-Registry -Override @{ Apps = $apps }))[0]
        $global:FactTest.Calls[0].Arguments.ReadPrograms | Should -BeTrue
        $fact.ProgramsState | Should -Be 'Read'
        # The fake registry gives the same list for the two keys, as a program that is in both views is listed twice
        @($fact.Programs).Count | Should -Be 6
        @($fact.Programs | ForEach-Object -Process { $_.Name } | Select-Object -Unique).Count | Should -Be 3
        @($fact.Programs | ForEach-Object -Process { $_.PSObject.Properties.Name } | Select-Object -Unique) | Should -Be @('Name', 'Version')
        $fact.Programs[0].Name | Should -Be 'Notepad++ (64-bit x64)'
        $fact.Programs[0].Version | Should -Be '8.6.9'
        $fact.Programs[1].Name | Should -Be 'SQL Server Management Studio'
        $fact.Programs[1].Version | Should -Be ''
        ($fact.Programs | ConvertTo-Json -Compress) | Should -Not -Match 'secret|InstallLocation'
    }

    It 'reads the Workflow Manager client from the same list, as when the programs are not asked for' {
        $without = (Invoke-Fact -Servers @('WFE1'))[0]
        $with = (Invoke-Fact -Servers @('WFE1') -ReadPrograms)[0]
        $with.WorkflowManagerClient | Should -Be $without.WorkflowManagerClient
        $with.WorkflowManagerClientState | Should -Be 'Installed'
    }

    It 'says that the list of the programs is Unreadable, empty, when a key cannot be read, and never an empty list that was read (<Name>)' -ForEach @(
        @{ Name = 'the list cannot be read'; Throws = @('Apps') }
        @{ Name = 'the key is refused to the probe'; Throws = @('ProbeDenied') }
    ) {
        $fact = (Invoke-Fact -Servers @('WFE1') -ReadPrograms -Registry (New-Registry -Override @{ Throws = $Throws }))[0]
        $fact.ProgramsState | Should -Be 'Unreadable'
        @($fact.Programs).Count | Should -Be 0
        $fact.WorkflowManagerClientState | Should -Be 'Unreadable'
    }

    It 'says that an empty list that was read is read, with no program' {
        $fact = (Invoke-Fact -Servers @('WFE1') -ReadPrograms -Registry (New-Registry -Override @{ Apps = @() }))[0]
        $fact.ProgramsState | Should -Be 'Read'
        @($fact.Programs).Count | Should -Be 0
    }

    It 'sends the remote session nothing but the farm, the server, the files and whether to read the programs: the baseline file never leaves the collector' {
        $null = Invoke-Fact -Servers @('WFE1') -ReadPrograms
        @($global:FactTest.Calls[0].Arguments.Keys | Sort-Object) | Should -Be @('DotNetFile', 'Farm', 'ReadPrograms', 'Server')
    }

    It 'only reads: the reader holds no command that writes, installs, starts or downloads' {
        $source = Get-Content -LiteralPath (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8
        $source | Should -Not -Match '\b(Set-ItemProperty|New-ItemProperty|Remove-ItemProperty|Remove-Item|Set-Content|Add-Content|Out-File|Start-Process|Restart-Service|Stop-Service|Install-\w+|Invoke-WebRequest|Invoke-RestMethod|Set-Service|Restart-Computer)\b'
    }
}
