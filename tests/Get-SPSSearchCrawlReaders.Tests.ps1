# Tests of the read of the Search crawl settings check (#161): Get-SPSSearchCrawlFact, with fake SharePoint cmdlets. The remote session is mocked:
# the script block runs here. Invoke-Command does not throw for an error of the remote side (#154): the reader says so in an Error and never
# hands back an empty list of content sources. The properties that it reads are the ones to confirm on a farm: a property that does not exist
# is an error of the read.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    # The reader tells the Search service application by its .NET type name
    if (-not ('SearchServiceApplication' -as [type])) { Add-Type -TypeDefinition 'public class SearchServiceApplication { public string Name; }' }
    if (-not ('OtherServiceApplication' -as [type])) { Add-Type -TypeDefinition 'public class OtherServiceApplication { public string Name; }' }
    # A start address of SharePoint is an object, not a string or a Uri: its text is the address
    if (-not ('FakeStartAddress' -as [type])) { Add-Type -TypeDefinition 'public class FakeStartAddress { public string Value; public override string ToString() { return Value; } }' }

    function global:Get-SPServiceApplication {
        [CmdletBinding()]
        param()
        if ($global:CrawlTest.ServiceThrow) { throw 'access denied to the service applications' }
        $global:CrawlTest.Services
    }
    function global:Get-SPEnterpriseSearchCrawlContentSource {
        [CmdletBinding()]
        param($SearchApplication)
        $global:CrawlTest.Calls.Sources++
        if ($global:CrawlTest.SourcesThrow) { throw 'Login failed for user the search administration database' }
        if ($global:CrawlTest.SourcesWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the content sources cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        if ($global:CrawlTest.SourcesByService) { return $global:CrawlTest.SourcesByService["$($SearchApplication.Name)"] }
        $global:CrawlTest.Sources
    }
    function global:Get-SPWebApplication {
        [CmdletBinding()]
        param()
        if ($global:CrawlTest.WebApplicationsWriteError) { $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('the web applications cannot be read'), 'FakeFailure', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)); return }
        $global:CrawlTest.WebApplications
    }

    function script:New-RawSource {
        param([string]$Name = 'Local SharePoint sites', [string]$Type = 'SharePoint', [string]$State = 'Idle', $Completed = [datetime]'2026-09-28T13:04:00', $Continuous = $true, $Incremental = $null, $Full = $null, $Start = @('https://sharepoint.contoso.com'), [string[]]$Without = @())
        $source = [ordered]@{
            Name = $Name; Type = $Type; CrawlState = $State; CrawlStarted = $Completed; CrawlCompleted = $Completed
            EnableContinuousCrawls = $Continuous; IncrementalCrawlSchedule = $Incremental; FullCrawlSchedule = $Full; StartAddresses = $Start
        }
        foreach ($name in $Without) { $source.Remove($name) }
        [PSCustomObject]$source
    }
    function script:Set-Farm {
        param($Services = $null, $Sources = $null, $SourcesByService = $null, $WebApplications = $null, [switch]$ServiceThrow, [switch]$SourcesThrow, [switch]$SourcesWriteError, [switch]$WebApplicationsWriteError)
        if ($null -eq $Services) { $Services = @([PSCustomObject]@{ Name = 'Other' }, (New-Object -TypeName SearchServiceApplication -Property @{ Name = 'SVCSearchService' })) }
        if ($null -eq $Sources) { $Sources = @((New-RawSource)) }
        if ($null -eq $WebApplications) { $WebApplications = @([PSCustomObject]@{ Url = 'https://sharepoint.contoso.com/'; AlternateUrls = @([PSCustomObject]@{ IncomingUrl = 'https://sharepoint.contoso.com'; Zone = 'Default' }, [PSCustomObject]@{ IncomingUrl = 'https://intranet.contoso.com'; Zone = 'Intranet' }) }) }
        $global:CrawlTest = @{
            Services = $Services; Sources = $Sources; SourcesByService = $SourcesByService; WebApplications = $WebApplications; Calls = @{ Sources = 0 }
            ServiceThrow = [bool]$ServiceThrow; SourcesThrow = [bool]$SourcesThrow; SourcesWriteError = [bool]$SourcesWriteError; WebApplicationsWriteError = [bool]$WebApplicationsWriteError
        }
    }
    function script:Invoke-Fact {
        param([int]$MaxSources = 100, [int]$TimeoutSeconds = 120)
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred; Max = $MaxSources; Timeout = $TimeoutSeconds } {
            param($Cred, $Max, $Timeout)
            Mock Invoke-SPSCommand { & $ScriptBlock @($Arguments) }
            Get-SPSSearchCrawlFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT' -MaxSources $Max -TimeoutSeconds $Timeout
        }
    }
}

AfterAll {
    Remove-Variable -Name CrawlTest -Scope Global -ErrorAction SilentlyContinue
    Remove-Item -Path Function:\Get-SPServiceApplication, Function:\Get-SPEnterpriseSearchCrawlContentSource, Function:\Get-SPWebApplication -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSearchCrawlFact: what it reads' {
    It 'reads the content sources with their settings, and the URLs of every zone of the web applications' {
        Set-Farm -Sources @(
            (New-RawSource -Name 'Local SharePoint sites' -Continuous $true -Incremental ([PSCustomObject]@{ Kind = 'Daily' }) -Full $null),
            (New-RawSource -Name 'SharePoint Profiles' -Continuous $false -Start @([uri]'sps3s://sharepoint.contoso.com', 'https://x.contoso.com')))
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        $fact.Present | Should -BeTrue
        $fact.Farm | Should -Be 'CONTENT'
        @($fact.Sources).Count | Should -Be 2
        $sites = $fact.Sources[0]
        $sites.Name | Should -Be 'Local SharePoint sites'
        $sites.Type | Should -Be 'SharePoint'
        $sites.CrawlState | Should -Be 'Idle'
        $sites.CrawlCompleted | Should -Be ([datetime]'2026-09-28T13:04:00')
        $sites.ContinuousCrawl | Should -BeTrue
        $sites.IncrementalSchedule | Should -BeTrue
        $sites.FullSchedule | Should -BeFalse
        @($sites.StartAddresses) | Should -Be @('https://sharepoint.contoso.com')
        $fact.Sources[1].ContinuousCrawl | Should -BeFalse
        $fact.Sources[1].IncrementalSchedule | Should -BeFalse
        @($fact.Sources[1].StartAddresses) | Should -Be @('sps3s://sharepoint.contoso.com', 'https://x.contoso.com')
        @($fact.WebApplicationUrls | Sort-Object) | Should -Be @('https://intranet.contoso.com', 'https://sharepoint.contoso.com', 'https://sharepoint.contoso.com/')
        $fact.Truncated | Should -BeFalse
    }

    It 'reads a start address that is an object of SharePoint, by its text, and a schedule that is an object, as there being one' {
        $schedule = [PSCustomObject]@{ DaysInterval = 1; Description = 'Every 15 minute(s) from 6:00 AM for 16 hour(s) every day'; NextRunTime = [datetime]'2026-12-03T15:15:00' }
        $addresses = @((New-Object -TypeName FakeStartAddress -Property @{ Value = 'sps3s://sharepoint.contoso.com/' }))
        Set-Farm -Sources @((New-RawSource -Name 'SharePoint Profiles' -Continuous $false -Incremental $schedule -Full $schedule -Start $addresses -Completed ([datetime]'2026-12-03T14:57:20')))
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources[0].StartAddresses) | Should -Be @('sps3s://sharepoint.contoso.com/')
        $fact.Sources[0].IncrementalSchedule | Should -BeTrue
        $fact.Sources[0].FullSchedule | Should -BeTrue
        $fact.Sources[0].ContinuousCrawl | Should -BeFalse
    }

    It 'reads the sources of every Search service application, with the name of the one that holds them, and the cap counts them all' {
        $a = New-Object -TypeName SearchServiceApplication -Property @{ Name = 'SearchA' }
        $b = New-Object -TypeName SearchServiceApplication -Property @{ Name = 'SearchB' }
        Set-Farm -Services @($a, [PSCustomObject]@{ Name = 'Other' }, $b) -SourcesByService @{ SearchA = @((New-RawSource -Name 'S1'), (New-RawSource -Name 'S2')); SearchB = @((New-RawSource -Name 'S1')) }
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources | ForEach-Object { "$($_.SearchService)/$($_.Name)" }) | Should -Be @('SearchA/S1', 'SearchA/S2', 'SearchB/S1')
        $global:CrawlTest.Calls.Sources | Should -Be 2
        $fact.Truncated | Should -BeFalse
        $capped = Invoke-Fact -MaxSources 2
        @($capped.Sources).Count | Should -Be 2
        $capped.Truncated | Should -BeTrue
    }

    It 'does not require EnableContinuousCrawls on a source that is not a SharePoint source, which has none, and gives it no continuous crawl (<Type>)' -ForEach @(
        @{ Type = 'File' }
        @{ Type = 'Web' }
    ) {
        Set-Farm -Sources @((New-RawSource -Name 'Shares' -Type $Type -Start @('\\files\share') -Without @('EnableContinuousCrawls')), (New-RawSource -Name 'Sites'))
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources).Count | Should -Be 2
        $fact.Sources[0].Type | Should -Be $Type
        $fact.Sources[0].ContinuousCrawl | Should -BeFalse
        $fact.Sources[1].ContinuousCrawl | Should -BeTrue
    }

    It 'asks the content sources once' {
        Set-Farm
        $null = Invoke-Fact
        $global:CrawlTest.Calls.Sources | Should -Be 1
    }

    It 'keeps a date that is empty, and a start address that is not given' {
        Set-Farm -Sources @((New-RawSource -Completed $null -Start $null))
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        $fact.Sources[0].CrawlCompleted | Should -BeNullOrEmpty
        @($fact.Sources[0].StartAddresses).Count | Should -Be 0
    }

    It 'reads a date that SharePoint gives as an empty text, as no date, and not as a failed read (<Name>)' -ForEach @(
        @{ Name = 'empty'; Raw = '' }
        @{ Name = 'blank'; Raw = '   ' }
    ) {
        # A source that is crawling for the first time has no end date: the lab gave it as an empty text, the read stopped on it
        $source = New-RawSource -Name 'SharePoint Profiles' -State 'CrawlStarting' -Completed $Raw
        Set-Farm -Sources @((New-RawSource), $source)
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources).Count | Should -Be 2
        $fact.Sources[1].CrawlState | Should -Be 'CrawlStarting'
        $fact.Sources[1].CrawlCompleted | Should -BeNullOrEmpty
        $fact.Sources[1].CrawlStarted | Should -BeNullOrEmpty
        $fact.Sources[0].CrawlCompleted | Should -Be ([datetime]'2026-09-28T13:04:00')
    }

    It 'says so when a date is a text that is not a date, and does not take the source for one that never crawled' {
        Set-Farm -Sources @((New-RawSource -Completed 'not a date'))
        $fact = Invoke-Fact
        $fact.Error | Should -Match "gives Crawl(Started|Completed) as 'not a date', which is not a date"
        @($fact.Sources).Count | Should -Be 0
    }

    It 'reads a date that SharePoint gives as a text of the invariant format' {
        Set-Farm -Sources @((New-RawSource -Completed '09/28/2026 13:04:02'))
        $fact = Invoke-Fact
        $fact.Error | Should -BeNullOrEmpty
        $fact.Sources[0].CrawlCompleted | Should -Be ([datetime]'2026-09-28T13:04:02')
    }

    It 'gives a farm with no Search service application as not present, with no error, so that it adds nothing (<Name>)' -ForEach @(
        @{ Name = 'no service application'; Other = $false }
        @{ Name = 'a service application of another type'; Other = $true }
    ) {
        $services = @([PSCustomObject]@{ Name = 'Other' })
        if ($Other) { $services = @((New-Object -TypeName OtherServiceApplication)) }
        Set-Farm -Services $services
        $fact = Invoke-Fact
        $fact.Present | Should -BeFalse
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources).Count | Should -Be 0
        $global:CrawlTest.Calls.Sources | Should -Be 0
    }

    It 'gives a Search service application with no content source as present, with no source' {
        Set-Farm -Sources @()
        $fact = Invoke-Fact
        $fact.Present | Should -BeTrue
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources).Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlFact: a read that fails is an error of the read, never an empty result' {
    It 'says so when the service applications cannot be read' {
        Set-Farm -ServiceThrow
        $fact = Invoke-Fact
        $fact.Error | Should -Match 'access denied'
        @($fact.Sources).Count | Should -Be 0
    }

    It 'says so when the content sources cannot be read, for a terminating error or an error that is only written (<Name>)' -ForEach @(
        @{ Name = 'terminating'; Switch = 'SourcesThrow'; Message = 'Login failed' }
        @{ Name = 'non-terminating'; Switch = 'SourcesWriteError'; Message = 'cannot be read' }
    ) {
        $arguments = @{ $Switch = $true }
        Set-Farm @arguments
        $fact = Invoke-Fact
        $fact.Error | Should -Match $Message
        @($fact.Sources).Count | Should -Be 0
        $fact.WebApplicationUrls.Count | Should -Be 0
    }

    It 'says so when the web applications cannot be read, and gives no source rather than a partial answer' {
        Set-Farm -WebApplicationsWriteError
        $fact = Invoke-Fact
        $fact.Error | Should -Match 'web applications cannot be read'
        @($fact.Sources).Count | Should -Be 0
    }

    It 'says which property does not exist on a content source, so that the name to read can be corrected (<Missing>)' -ForEach @(
        @{ Missing = 'EnableContinuousCrawls' }
        @{ Missing = 'IncrementalCrawlSchedule' }
        @{ Missing = 'FullCrawlSchedule' }
        @{ Missing = 'StartAddresses' }
        @{ Missing = 'Type' }
        @{ Missing = 'CrawlCompleted' }
    ) {
        Set-Farm -Sources @((New-RawSource -Without @($Missing)))
        $fact = Invoke-Fact
        $fact.Error | Should -Match "no property.*$Missing"
        @($fact.Sources).Count | Should -Be 0
    }

    It 'says so when the answer of the remote side is an error record, or nothing' {
        $messages = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            $first = $null
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The WinRM client cannot process the request'), 'Remote', [System.Management.Automation.ErrorCategory]::ConnectionError, $null) }
            $first = Get-SPSSearchCrawlFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
            Mock Invoke-SPSCommand { }
            $second = Get-SPSSearchCrawlFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
            @($first.Error, $second.Error, $first.Present, @($second.Sources).Count)
        }
        $messages[0] | Should -Match 'WinRM client'
        $messages[1] | Should -Be 'no answer'
        $messages[2] | Should -BeFalse
        $messages[3] | Should -Be 0
    }

    It 'gives the remote command an execution deadline 60 seconds after its own time limit (#167)' {
        $asked = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            $global:DeadlineAsked = New-Object -TypeName System.Collections.ArrayList
            Mock Invoke-SPSCommand { [void]$global:DeadlineAsked.Add($TimeoutSeconds) }
            $null = Get-SPSSearchCrawlFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT' -TimeoutSeconds 90
            $null = Get-SPSSearchCrawlFact -Server 'APP1.contoso.com' -InstallAccount $Cred -Farm 'CONTENT'
            $list = @($global:DeadlineAsked); Remove-Variable -Name DeadlineAsked -Scope Global
            $list
        }
        $asked | Should -Be @(150, 180)
    }
}

Describe 'Get-SPSSearchCrawlFact: the cap and the time limit' {
    It 'reads at most MaxSources content sources and says there are more' {
        Set-Farm -Sources @((New-RawSource -Name 'S1'), (New-RawSource -Name 'S2'), (New-RawSource -Name 'S3'))
        $fact = Invoke-Fact -MaxSources 2
        $fact.Error | Should -BeNullOrEmpty
        @($fact.Sources | ForEach-Object { $_.Name }) | Should -Be @('S1', 'S2')
        $fact.Truncated | Should -BeTrue
    }

    It 'does not say there are more when there are exactly MaxSources' {
        Set-Farm -Sources @((New-RawSource -Name 'S1'), (New-RawSource -Name 'S2'))
        (Invoke-Fact -MaxSources 2).Truncated | Should -BeFalse
    }

    It 'stops with an error, not with a partial list, when the time is up' {
        Set-Farm -Sources @((New-RawSource -Name 'S1'), (New-RawSource -Name 'S2'))
        $fact = Invoke-Fact -TimeoutSeconds -1
        $fact.Error | Should -Match 'took more than'
        @($fact.Sources).Count | Should -Be 0
    }
}
