# Tests of Get-SPSIisConfigHistory (#168): the read of the IIS configuration history of a server, with real files (a history folder
# and a live applicationHost.config built under TestDrive). The remote session is mocked: the script block runs here, and the
# cmdlet of IIS that gives the settings of the history is replaced by a fake.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))
    $script:secret = 'S3cr3t-P@ssw0rd-XYZ'
    $script:canary = 'CANARY-CONTENT-OF-A-LOCAL-FILE'

    # The cmdlet of the WebAdministration module, that only exists on a server that has IIS
    function global:Get-WebConfigurationProperty {
        [CmdletBinding()]
        param($PSPath, $Filter, $Name)
        [void]$global:IisHistoryTest.Calls.Add("$PSPath|$Filter|$Name")
        $mode = $global:IisHistoryTest.Mode
        if ($mode -eq 'unreadable') { throw 'the configuration cannot be read' }
        if ($mode -eq 'pathfails' -and $Name -eq 'path') { throw 'the path cannot be read' }
        # A value that is not set gives nothing
        if ($mode -eq 'absent') { return $null }
        if ($Name -eq 'enabled') { return $mode -ne 'disabled' }
        if ($Name -eq 'path') { return $global:IisHistoryTest.Path }
    }
    function script:Set-Iis { param([string]$Mode = 'enabled', [string]$Path = '') $global:IisHistoryTest = @{ Mode = $Mode; Path = $Path; Calls = New-Object -TypeName System.Collections.ArrayList } }

    function script:New-HostConfig {
        param([string]$Sites = '', [string]$Pools = '', [string]$DefaultIdentity = 'NetworkService', [string]$DefaultUser = '')
        @"
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <system.applicationHost>
    <applicationPools>
      <add name="DefaultAppPool" />
      <applicationPoolDefaults managedRuntimeVersion="v4.0">
        <processModel identityType="$DefaultIdentity"$(if ($DefaultUser) { " userName=`"$DefaultUser`"" }) password="$($script:secret)" />
      </applicationPoolDefaults>
$Pools
    </applicationPools>
    <sites>
      <applicationDefaults applicationPool="DefaultAppPool" />
$Sites
    </sites>
  </system.applicationHost>
</configuration>
"@
    }
    function script:New-SiteXml {
        param([string]$Name = 'SharePoint', [int]$Id = 100, [string]$Pool = 'PoolIntranet', [string[]]$Bindings = @('http|*:80:intranet.contoso.com'))
        $lines = foreach ($binding in $Bindings) { $parts = $binding -split '\|', 2; "          <binding protocol=`"$($parts[0])`" bindingInformation=`"$($parts[1])`" />" }
        @"
      <site name="$Name" id="$Id">
        <application path="/" applicationPool="$Pool"><virtualDirectory path="/" physicalPath="C:\inetpub\wwwroot" userName="CONTOSO\vdir" password="$($script:secret)" /></application>
        <bindings>
$($lines -join "`n")
        </bindings>
      </site>
"@
    }
    function script:New-PoolXml {
        param([string]$Name, [string]$IdentityType = '', [string]$User = '', [switch]$NoProcessModel)
        if ($NoProcessModel) { return "      <add name=`"$Name`" />" }
        $type = if ($IdentityType) { " identityType=`"$IdentityType`"" } else { '' }
        $userName = if ($User) { " userName=`"$User`"" } else { '' }
        "      <add name=`"$Name`"><processModel$type$userName password=`"$($script:secret)`" /></add>"
    }
    # A version of the history: the folder name, the content and the time of the file (the folder gets another time on purpose)
    function script:Add-Version {
        param([string]$History, [string]$Name, [string]$Content, [datetime]$Time)
        $folder = Join-Path -Path $History -ChildPath $Name
        $null = New-Item -Path $folder -ItemType Directory -Force
        $file = Join-Path -Path $folder -ChildPath 'applicationHost.config'
        [System.IO.File]::WriteAllText($file, $Content)
        [System.IO.File]::SetLastWriteTime($file, $Time)
        [System.IO.Directory]::SetLastWriteTime($folder, $Time.AddMinutes(2))
    }
    function script:New-Fixture {
        param([switch]$LiveIsNewest, [switch]$NoHistory)
        $root = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $history = Join-Path -Path $root -ChildPath 'history'
        $null = New-Item -Path $root -ItemType Directory -Force
        if (-not $NoHistory) {
            $null = New-Item -Path $history -ItemType Directory -Force
            $pools9 = (New-PoolXml -Name 'PoolIntranet' -IdentityType 'SpecificUser' -User 'CONTOSO\svcold')
            Add-Version -History $history -Name 'CFGHISTORY_9' -Time ([datetime]'2026-01-09 09:00:00') -Content (New-HostConfig -Sites (New-SiteXml -Bindings @('http|*:80:intranet.contoso.com')) -Pools $pools9)
            $sites10 = (New-SiteXml -Bindings @('HTTPS|:443:Intranet.Contoso.com', 'net.tcp|808:*', 'net.pipe|*', 'http|*:80:intranet.contoso.com'))
            $pools10 = (New-PoolXml -Name 'PoolIntranet' -IdentityType 'SpecificUser' -User 'CONTOSO\svcnew') + "`n" + (New-PoolXml -Name 'PoolDefault') + "`n" + (New-PoolXml -Name 'PoolNoModel' -NoProcessModel) + "`n" + (New-PoolXml -Name 'PoolApi' -IdentityType 'ApplicationPoolIdentity' -User 'CONTOSO\stale')
            Add-Version -History $history -Name 'CFGHISTORY_10' -Time ([datetime]'2026-01-10 10:00:00') -Content (New-HostConfig -Sites $sites10 -Pools $pools10)
            Add-Version -History $history -Name 'CFGHISTORY_0000000011' -Time ([datetime]'2026-01-11 11:00:00') -Content (New-HostConfig -Sites ((New-SiteXml) + (New-SiteXml -Name 'Extra' -Id 2 -Pool 'PoolApi' -Bindings @('https|*:8443:'))) -Pools $pools10)
        }
        $live = Join-Path -Path $root -ChildPath 'applicationHost.config'
        $liveTime = if ($LiveIsNewest) { [datetime]'2026-01-12 12:00:00' } else { [datetime]'2026-01-11 11:00:00' }
        [System.IO.File]::WriteAllText($live, (New-HostConfig -Sites ((New-SiteXml) + (New-SiteXml -Name 'Extra' -Id 2 -Pool 'PoolApi' -Bindings @('https|*:8443:'))) -Pools (New-PoolXml -Name 'PoolApi' -IdentityType 'LocalService')))
        [System.IO.File]::SetLastWriteTime($live, $liveTime)
        @{ Root = $root; History = $history; Live = $live }
    }
    # A history of one copy (older than the live file) of the given content, the live file having the same content
    function script:New-OneCopyFixture {
        param([string]$Content)
        $f = New-Fixture -NoHistory
        $null = New-Item -Path $f.History -ItemType Directory -Force
        Add-Version -History $f.History -Name 'CFGHISTORY_1' -Time ([datetime]'2026-01-01 08:00:00') -Content $Content
        [System.IO.File]::WriteAllText($f.Live, $Content)
        [System.IO.File]::SetLastWriteTime($f.Live, [datetime]'2026-01-02 08:00:00')
        $f
    }
    function script:Invoke-History {
        param([string]$HistoryPath = '', [string]$ConfigPath = '')
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; H = $HistoryPath; C = $ConfigPath } {
            param($Cred, $H, $C)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSIisConfigHistory -Server 'WFE1.contoso.com' -InstallAccount $Cred -HistoryPath $H -ConfigPath $C
        }
    }
    function script:Get-Stamp { param($Version) $Version.Time.ToString('yyyy-MM-dd HH:mm:ss') }
}

AfterAll {
    Remove-Item -Path 'Function:\Get-WebConfigurationProperty' -ErrorAction SilentlyContinue
    Remove-Variable -Name IisHistoryTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSIisConfigHistory: the versions' {
    BeforeEach { Set-Iis }

    It 'orders the versions by the number of their folder, not by its text, and ends with the live configuration' {
        $f = New-Fixture -LiveIsNewest
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $read.Enabled | Should -BeTrue
        $read.Error | Should -Be ''
        @($read.Versions | ForEach-Object -Process { $_.Name }) | Should -Be @('CFGHISTORY_9', 'CFGHISTORY_10', 'CFGHISTORY_0000000011', 'live')
    }

    It 'dates a version by the time of its file, not by the time of its folder' {
        $f = New-Fixture -LiveIsNewest
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($read.Versions | ForEach-Object -Process { Get-Stamp $_ }) | Should -Be @('2026-01-09 09:00:00', '2026-01-10 10:00:00', '2026-01-11 11:00:00', '2026-01-12 12:00:00')
        (Get-Item -LiteralPath (Join-Path -Path $f.History -ChildPath 'CFGHISTORY_9')).LastWriteTime | Should -Not -Be $read.Versions[0].Time
    }

    It 'keeps the live configuration alone when the newest version has the same time as the live file' {
        $f = New-Fixture
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($read.Versions | ForEach-Object -Process { $_.Name }) | Should -Be @('CFGHISTORY_9', 'CFGHISTORY_10', 'live')
        @($read.Versions | Where-Object -FilterScript { $_.Time -eq [datetime]'2026-01-11 11:00:00' }).Count | Should -Be 1
    }

    It 'reads the sites: name, identifier, pool of the root application, the HTTP and HTTPS bindings as written with the protocol in lower case, and no other protocol' {
        $f = New-Fixture -LiveIsNewest
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $site = @($read.Versions[1].Sites)[0]
        $site.Name | Should -Be 'SharePoint'
        $site.Id | Should -Be '100'
        $site.Pool | Should -Be 'PoolIntranet'
        # The protocol is in lower case and the rest as IIS wrote it (a compare that is not case-sensitive would not see the difference)
        (@($site.Bindings) -join '/') | Should -BeExactly 'https :443:Intranet.Contoso.com/http *:80:intranet.contoso.com'
        @($read.Versions[0].Sites[0].Bindings) | Should -Be @('http *:80:intranet.contoso.com')
        $extra = @($read.Versions[2].Sites | Where-Object -FilterScript { $_.Name -eq 'Extra' })[0]
        $extra.Id | Should -Be '2'
        $extra.Pool | Should -Be 'PoolApi'
        @($extra.Bindings) | Should -Be @('https *:8443:')
    }

    It 'takes the pool of a site from its root application, else from the defaults of the site, else from the defaults of all the sites, else DefaultAppPool' {
        $sites = @(
            '<site name="Own" id="1"><application path="/other" applicationPool="Wrong" /><application path="/" applicationPool="PoolOwn" /><applicationDefaults applicationPool="PoolSite" /></site>'
            '<site name="SiteDefault" id="2"><application path="/other" applicationPool="Wrong" /><applicationDefaults applicationPool="PoolSite" /></site>'
            '<site name="NoRoot" id="3"><application path="/" /></site>'
        ) -join "`n"
        $withGlobal = '<configuration><system.applicationHost><sites><applicationDefaults applicationPool="PoolGlobal" />' + $sites + '</sites></system.applicationHost></configuration>'
        $f = New-OneCopyFixture -Content $withGlobal
        $live = (Invoke-History -HistoryPath $f.History -ConfigPath $f.Live).Versions[-1]
        @($live.Sites | ForEach-Object -Process { "$($_.Name)=$($_.Pool)" }) | Should -Be @('Own=PoolOwn', 'SiteDefault=PoolSite', 'NoRoot=PoolGlobal')
        $withoutGlobal = '<configuration><system.applicationHost><sites>' + $sites + '</sites></system.applicationHost></configuration>'
        $f = New-OneCopyFixture -Content $withoutGlobal
        $live = (Invoke-History -HistoryPath $f.History -ConfigPath $f.Live).Versions[-1]
        @($live.Sites | ForEach-Object -Process { "$($_.Name)=$($_.Pool)" }) | Should -Be @('Own=PoolOwn', 'SiteDefault=PoolSite', 'NoRoot=DefaultAppPool')
    }

    It 'reads the pools: the identity type, the default of the pool defaults when there is none, and the user of a specific account only' {
        $f = New-Fixture -LiveIsNewest
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $pools = @($read.Versions[1].Pools)
        $pools.Count | Should -Be 5
        $intranet = @($pools | Where-Object -FilterScript { $_.Name -eq 'PoolIntranet' })[0]
        $intranet.IdentityType | Should -Be 'SpecificUser'
        $intranet.User | Should -Be 'CONTOSO\svcnew'
        @($read.Versions[0].Pools | Where-Object -FilterScript { $_.Name -eq 'PoolIntranet' })[0].User | Should -Be 'CONTOSO\svcold'
        $default = @($pools | Where-Object -FilterScript { $_.Name -eq 'PoolDefault' })[0]
        $default.IdentityType | Should -Be 'NetworkService'
        $default.User | Should -Be ''
        @($pools | Where-Object -FilterScript { $_.Name -eq 'PoolNoModel' })[0].IdentityType | Should -Be 'NetworkService'
        $api = @($pools | Where-Object -FilterScript { $_.Name -eq 'PoolApi' })[0]
        $api.IdentityType | Should -Be 'ApplicationPoolIdentity'
        $api.User | Should -Be ''
        @($read.Versions[-1].Pools | Where-Object -FilterScript { $_.Name -eq 'PoolApi' })[0].IdentityType | Should -Be 'LocalService'
    }

    It 'uses ApplicationPoolIdentity when neither the pool nor the defaults say' {
        $content = '<configuration><system.applicationHost><applicationPools><add name="P" /></applicationPools><sites /></system.applicationHost></configuration>'
        $f = New-OneCopyFixture -Content $content
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $read.Versions[-1].Pools[0].IdentityType | Should -Be 'ApplicationPoolIdentity'
        $read.Versions[-1].Pools[0].User | Should -Be ''
        @($read.Versions[-1].Sites).Count | Should -Be 0
    }

    It 'inherits the user name of the pool defaults like the identity type, and keeps the user of a pool that has its own' {
        $pools = (New-PoolXml -Name 'Inherits') + "`n" + (New-PoolXml -Name 'Own' -IdentityType 'SpecificUser' -User 'CONTOSO\own') + "`n" + (New-PoolXml -Name 'TypeOnly' -IdentityType 'SpecificUser') + "`n" + (New-PoolXml -Name 'Overridden' -IdentityType 'ApplicationPoolIdentity') + "`n" + (New-PoolXml -Name 'NoModel' -NoProcessModel) + "`n" + (New-PoolXml -Name 'OwnTypeOverUser' -IdentityType 'NetworkService' -User 'CONTOSO\ignored')
        $f = New-OneCopyFixture -Content (New-HostConfig -Pools $pools -DefaultIdentity 'SpecificUser' -DefaultUser 'CONTOSO\default')
        $live = (Invoke-History -HistoryPath $f.History -ConfigPath $f.Live).Versions[-1]
        @($live.Pools | Where-Object -FilterScript { $_.Name -in 'Inherits', 'Own', 'TypeOnly', 'Overridden', 'NoModel', 'OwnTypeOverUser' } | ForEach-Object -Process { "$($_.Name)=$($_.IdentityType)/$($_.User)" }) | Should -Be @(
            'Inherits=SpecificUser/CONTOSO\default'
            'Own=SpecificUser/CONTOSO\own'
            'TypeOnly=SpecificUser/CONTOSO\default'
            'Overridden=ApplicationPoolIdentity/'
            'NoModel=SpecificUser/CONTOSO\default'
            'OwnTypeOverUser=NetworkService/'
        )
        ($live | ConvertTo-Json -Depth 10) | Should -Not -Match 'assword'
    }

    It 'gives no user to a pool that overrides the identity type with ApplicationPoolIdentity while the defaults have a user' {
        $f = New-OneCopyFixture -Content (New-HostConfig -Pools (New-PoolXml -Name 'Plain' -IdentityType 'ApplicationPoolIdentity') -DefaultIdentity 'SpecificUser' -DefaultUser 'CONTOSO\default')
        $plain = @((Invoke-History -HistoryPath $f.History -ConfigPath $f.Live).Versions[-1].Pools | Where-Object -FilterScript { $_.Name -eq 'Plain' })[0]
        $plain.IdentityType | Should -Be 'ApplicationPoolIdentity'
        $plain.User | Should -BeExactly ''
    }

    It 'never reads or returns a password' {
        $f = New-Fixture -LiveIsNewest
        [System.IO.File]::ReadAllText($f.Live) | Should -Match ([regex]::Escape($script:secret))
        [System.IO.File]::ReadAllText((Join-Path -Path $f.History -ChildPath 'CFGHISTORY_9/applicationHost.config')) | Should -Match ([regex]::Escape($script:secret))
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $json = $read | ConvertTo-Json -Depth 10
        $json | Should -Not -Match ([regex]::Escape($script:secret))
        $json | Should -Not -Match 'assword'
        $json | Should -Not -Match 'vdir'
        @($read.Versions | ForEach-Object -Process { $_.Pools } | ForEach-Object -Process { $_.PSObject.Properties.Name } | Select-Object -Unique) | Should -Be @('Name', 'IdentityType', 'User')
    }

    It 'gives the exact shape of the answer' {
        $f = New-Fixture
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($read.PSObject.Properties.Name) | Should -Be @('Enabled', 'Versions', 'Error')
        @($read.Versions[0].PSObject.Properties.Name) | Should -Be @('Name', 'Time', 'Sites', 'Pools')
        @($read.Versions[0].Sites[0].PSObject.Properties.Name) | Should -Be @('Name', 'Id', 'Pool', 'Bindings')
        $read.Versions[0].Time | Should -BeOfType [datetime]
    }
}

Describe 'Get-SPSIisConfigHistory: what goes wrong' {
    BeforeEach { Set-Iis }

    It 'fails, naming the copy, when a copy of the history cannot be parsed: a gap would let a change be dated across it' {
        $f = New-Fixture -LiveIsNewest
        Add-Version -History $f.History -Name 'CFGHISTORY_0000000012' -Time ([datetime]'2026-01-11 12:00:00') -Content '<configuration><system.applicationHost><sites>'
        { Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } | Should -Throw "*the IIS configuration history of 'WFE1.contoso.com' could not be read: CFGHISTORY_0000000012 (*"
    }

    It 'fails, naming each of the copies, when copies have no applicationHost.config, and leaves other folders alone' {
        $f = New-Fixture -LiveIsNewest
        $null = New-Item -Path (Join-Path -Path $f.History -ChildPath 'CFGHISTORY_13') -ItemType Directory
        $null = New-Item -Path (Join-Path -Path $f.History -ChildPath 'CFGHISTORY_14') -ItemType Directory
        $null = New-Item -Path (Join-Path -Path $f.History -ChildPath 'OTHER_15') -ItemType Directory
        $message = ''
        try { $null = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } catch { $message = $_.Exception.Message }
        $message | Should -Match 'CFGHISTORY_13 \(.*; CFGHISTORY_14 \('
        $message | Should -Not -Match 'OTHER_15'
        $message | Should -Not -Match 'CFGHISTORY_9|CFGHISTORY_10'
    }

    It 'does not resolve a DTD or an external entity of a copy: the read fails and nothing of the local file is read' {
        $f = New-Fixture -LiveIsNewest
        $target = Join-Path -Path $f.Root -ChildPath 'canary.txt'
        [System.IO.File]::WriteAllText($target, $script:canary)
        $uri = ([System.Uri]::new($target)).AbsoluteUri
        $xxe = "<?xml version=`"1.0`"?><!DOCTYPE configuration [<!ENTITY xxe SYSTEM `"$uri`">]><configuration><system.applicationHost><sites><site name=`"&xxe;`" id=`"1`"><bindings /></site></sites></system.applicationHost></configuration>"
        Add-Version -History $f.History -Name 'CFGHISTORY_15' -Time ([datetime]'2026-01-11 12:30:00') -Content $xxe
        $message = ''
        try { $null = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } catch { $message = $_.Exception.Message }
        $message | Should -Match 'CFGHISTORY_15'
        $message | Should -Not -Match $script:canary
    }

    It 'refuses a copy that has a DTD, even one with an entity of its own' {
        $f = New-Fixture -LiveIsNewest
        $dtd = '<?xml version="1.0"?><!DOCTYPE configuration [<!ENTITY own "expanded">]><configuration><system.applicationHost><sites><site name="&own;" id="1"><bindings /></site></sites></system.applicationHost></configuration>'
        Add-Version -History $f.History -Name 'CFGHISTORY_16' -Time ([datetime]'2026-01-11 12:40:00') -Content $dtd
        { Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } | Should -Throw '*CFGHISTORY_16*'
    }

    It 'does not read a copy that has the time of the live file, even a corrupt one: it is the live file' {
        $f = New-Fixture
        Add-Version -History $f.History -Name 'CFGHISTORY_0000000012' -Time ([datetime]'2026-01-11 11:00:00') -Content 'not xml at all'
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($read.Versions | ForEach-Object -Process { $_.Name }) | Should -Be @('CFGHISTORY_9', 'CFGHISTORY_10', 'live')
    }

    It 'throws when the live configuration cannot be read' {
        $f = New-Fixture
        Remove-Item -LiteralPath $f.Live
        { Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } | Should -Throw '*could not be read*'
        [System.IO.File]::WriteAllText($f.Live, '<configuration')
        { Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } | Should -Throw '*WFE1.contoso.com*'
    }

    It 'throws when the remote session gives no answer, or the error of the remote side' {
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { $null }
            { Get-SPSIisConfigHistory -Server 'WFE1.contoso.com' -InstallAccount $Cred } | Should -Throw '*no answer*'
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('access denied'), 'x', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null) }
            { Get-SPSIisConfigHistory -Server 'WFE1.contoso.com' -InstallAccount $Cred } | Should -Throw '*access denied*'
        }
    }

    It 'gives no version and a history that is not enabled when the folder does not exist' {
        $f = New-Fixture -NoHistory
        $read = Invoke-History -HistoryPath (Join-Path -Path $f.Root -ChildPath 'missing') -ConfigPath $f.Live
        $read.Enabled | Should -BeFalse
        @($read.Versions).Count | Should -Be 0
        $read.Error | Should -Be ''
    }

    It 'gives no version, and not even the live configuration, when the history is turned off in IIS' {
        Set-Iis -Mode 'disabled'
        $f = New-Fixture
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $read.Enabled | Should -BeFalse
        @($read.Versions).Count | Should -Be 0
        $read.Error | Should -Be ''
    }

    It 'fails, and does not guess a state, when the settings of the history cannot be read' {
        Set-Iis -Mode 'unreadable'
        $f = New-Fixture
        { Invoke-History -HistoryPath $f.History -ConfigPath $f.Live } | Should -Throw '*could not be read*the configuration cannot be read*'
    }

    It 'fails when the path of the history cannot be read, and does not fall back to the default folder' {
        Set-Iis -Mode 'pathfails'
        $f = New-Fixture
        { Invoke-History -ConfigPath $f.Live } | Should -Throw '*the path cannot be read*'
    }

    It 'takes the defaults of IIS for a setting that is not set: enabled, with the folder it was given' {
        Set-Iis -Mode 'absent'
        $f = New-Fixture
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $read.Enabled | Should -BeTrue
        @($read.Versions).Count | Should -Be 3
    }

    It 'gives no version, without reading the live configuration, when the folder is there and empty' {
        $f = New-Fixture -NoHistory
        $null = New-Item -Path $f.History -ItemType Directory -Force
        $null = New-Item -Path (Join-Path -Path $f.History -ChildPath 'OTHER_1') -ItemType Directory
        Remove-Item -LiteralPath $f.Live
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        $read.Enabled | Should -BeTrue
        @($read.Versions).Count | Should -Be 0
        $read.Error | Should -Be ''
    }

    It 'keeps the live configuration as the last version when a real copy has its time' {
        $f = New-OneCopyFixture -Content (New-HostConfig -Sites (New-SiteXml))
        [System.IO.File]::SetLastWriteTime((Join-Path -Path $f.History -ChildPath 'CFGHISTORY_1/applicationHost.config'), [System.IO.File]::GetLastWriteTime($f.Live))
        $read = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($read.Versions | ForEach-Object -Process { $_.Name }) | Should -Be @('live')
    }
}

Describe 'Get-SPSIisConfigHistory: where the history is read from' {
    BeforeEach { Set-Iis }

    It 'reads the folder from the path of the configHistory section of IIS, with its environment variables expanded, when no path is given' {
        $f = New-Fixture -LiveIsNewest
        $env:SPSWEATHER_TEST_ROOT = $f.Root
        try {
            Set-Iis -Path '%SPSWEATHER_TEST_ROOT%/history'
            $read = Invoke-History -ConfigPath $f.Live
        }
        finally { Remove-Item -Path 'Env:\SPSWEATHER_TEST_ROOT' -ErrorAction SilentlyContinue }
        @($read.Versions | ForEach-Object -Process { $_.Name }) | Should -Be @('CFGHISTORY_9', 'CFGHISTORY_10', 'CFGHISTORY_0000000011', 'live')
        @($global:IisHistoryTest.Calls) | Should -Contain 'MACHINE/WEBROOT/APPHOST|system.applicationHost/configHistory|path'
        @($global:IisHistoryTest.Calls) | Should -Contain 'MACHINE/WEBROOT/APPHOST|system.applicationHost/configHistory|enabled'
    }

    It 'does not ask IIS for the path when it is given' {
        $f = New-Fixture
        $null = Invoke-History -HistoryPath $f.History -ConfigPath $f.Live
        @($global:IisHistoryTest.Calls | Where-Object -FilterScript { $_ -like '*|path' }).Count | Should -Be 0
    }
}
