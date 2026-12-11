# Tests of the collector of the Search crawl settings check (#161): Get-SPSSearchCrawlStatus. The reader is mocked: what it reads and when (once,
# and not at all when every check is off), a farm with no Search service application that adds nothing, a configuration that cannot be read
# that is "not checked" and never an empty result, and that it never stops a run.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    function script:New-Src {
        param([string]$Name = 'Local SharePoint sites', [bool]$Continuous = $false, [bool]$Incremental = $false, [string[]]$Start = @('https://sharepoint.contoso.com'), $Completed = (Get-Date).AddDays(-1))
        [PSCustomObject]@{ Name = $Name; Type = 'SharePoint'; CrawlState = 'Idle'; CrawlStarted = $Completed; CrawlCompleted = $Completed; ContinuousCrawl = $Continuous; IncrementalSchedule = $Incremental; FullSchedule = $false; StartAddresses = @($Start) }
    }
    function script:New-Fact {
        param($Sources = @(), [bool]$Present = $true, [string]$Error = '', [bool]$Truncated = $false)
        [PSCustomObject]@{ Farm = 'CONTENT'; Present = $Present; Sources = @($Sources); WebApplicationUrls = @('https://sharepoint.contoso.com'); Truncated = $Truncated; Error = $Error }
    }
    function script:Invoke-Status {
        param($Fact = (New-Fact -Sources @((New-Src -Continuous $true))), $Setting = $null, [switch]$FactThrows, [switch]$NullFact, [switch]$JudgeThrows)
        $global:CrawlStatusTest = @{ Fact = $Fact; FactThrows = [bool]$FactThrows; NullFact = [bool]$NullFact; JudgeThrows = [bool]$JudgeThrows; FactCalls = 0; Warnings = @() }
        $global:CrawlStatusSetting = $Setting
        $found = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Get-SPSSearchCrawlFact {
                $global:CrawlStatusTest.FactCalls++
                if ($global:CrawlStatusTest.FactThrows) { throw 'no CredSSP' }
                if ($global:CrawlStatusTest.NullFact) { return $null }
                $global:CrawlStatusTest.Fact
            }
            if ($global:CrawlStatusTest.JudgeThrows) { Mock Get-SPSSearchCrawlRow { throw 'broken' } }
            Mock Write-Warning { $global:CrawlStatusTest.Warnings += @($Message) }
            $arguments = @{ Server = 'APP1.contoso.com'; InstallAccount = $Cred; Farm = 'CONTENT' }
            if ($null -ne $global:CrawlStatusSetting) { $arguments.Setting = $global:CrawlStatusSetting }
            @(Get-SPSSearchCrawlStatus @arguments)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
}

AfterAll {
    Remove-Variable -Name CrawlStatusTest, CrawlStatusSetting -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSearchCrawlStatus: what it reads' {
    It 'gives only Verified rows when the crawl settings are compliant, so that the run does not change, and reads once' {
        $rows = Invoke-Status
        $rows.Count | Should -Be 2
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 0
        $global:CrawlStatusTest.FactCalls | Should -Be 1
        $global:CrawlStatusTest.Warnings.Count | Should -Be 0
    }

    It 'adds nothing for a farm with no Search service application' {
        (Invoke-Status -Fact (New-Fact -Present $false)).Count | Should -Be 0
        $global:CrawlStatusTest.Warnings.Count | Should -Be 0
    }

    It 'reads nothing when every check is off' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = @('NoCrawlSchedule', 'ContinuousCrawlOff', 'StaleCrawl', 'TooManyContentSources') } }
        (Invoke-Status -Setting $setting).Count | Should -Be 0
        $global:CrawlStatusTest.FactCalls | Should -Be 0
    }

    It 'still reads when only some checks are off' {
        $setting = Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ Disabled = @('StaleCrawl') } }
        $null = Invoke-Status -Setting $setting
        $global:CrawlStatusTest.FactCalls | Should -Be 1
    }

    It 'works with its defaults without a setting' {
        $rows = Invoke-Status -Fact (New-Fact -Sources @((New-Src)))
        @($rows | Where-Object { $_.Check -ne 'Verified' }).Count | Should -Be 1
        @($rows | Where-Object { $_.Check -ne 'Verified' })[0].Check | Should -Be 'NoCrawlSchedule'
    }
}

Describe 'Get-SPSSearchCrawlStatus: the rows' {
    It 'gives the rows of the judge for the farm, a failure for the source that holds a web application URL when it is stale' {
        $stale = New-Src -Incremental $true -Completed ((Get-Date).AddDays(-40))
        $rows = Invoke-Status -Fact (New-Fact -Sources @($stale))
        $failure = @($rows | Where-Object { $_.Check -eq 'StaleCrawl' })
        $failure.Count | Should -Be 1
        $failure[0].Farm | Should -Be 'CONTENT'
        $failure[0].IsInfo | Should -BeFalse
    }

    It 'applies the thresholds of the setting' {
        $source = New-Src -Incremental $true -Completed ((Get-Date).AddDays(-10))
        $default = Invoke-Status -Fact (New-Fact -Sources @($source))
        $lenient = Invoke-Status -Fact (New-Fact -Sources @($source)) -Setting (Get-SPSWeatherSearchCrawlSetting -Config @{ SearchCrawl = @{ StaleAfterDays = 30 } })
        @($default | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 1
        @($lenient | Where-Object { $_.Check -eq 'StaleCrawl' }).Count | Should -Be 0
    }
}

Describe 'Get-SPSSearchCrawlStatus: a configuration that cannot be read is not checked, never an empty result' {
    It 'gives a NotChecked row with the reason when the reader reports an error' {
        $rows = Invoke-Status -Fact (New-Fact -Present $true -Error 'Login failed for user')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'Login failed for user'
    }

    It 'gives a NotChecked row when the reader throws' {
        $rows = Invoke-Status -FactThrows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'no CredSSP'
    }

    It 'gives a NotChecked row when the reader gives no answer' {
        $rows = Invoke-Status -NullFact
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'no answer'
    }

    It 'adds nothing and writes a warning, and does not stop the run, when the judge breaks' {
        $rows = Invoke-Status -JudgeThrows
        $rows.Count | Should -Be 0
        ($global:CrawlStatusTest.Warnings -join "`n") | Should -Match "could not be judged \(broken\)"
    }
}

Describe 'Get-SPSSearchCrawlStatus: what it says in the transcript' {
    It 'warns when there are more content sources than it reads' {
        $null = Invoke-Status -Fact (New-Fact -Sources @((New-Src -Continuous $true)) -Truncated $true)
        ($global:CrawlStatusTest.Warnings -join "`n") | Should -Match "farm 'CONTENT'.*more content sources than the check reads"
    }

    It 'warns when the start addresses of a source could not be read, with the number of sources and not their names' {
        $null = Invoke-Status -Fact (New-Fact -Sources @((New-Src -Name 'Secret name' -Continuous $true -Start @()), (New-Src -Name 'Other' -Continuous $true)))
        $text = $global:CrawlStatusTest.Warnings -join "`n"
        $text | Should -Match 'start addresses of 1 content source\(s\) could not be read'
        $text | Should -Not -Match 'Secret name'
    }

    It 'does not warn about the sources when the read itself failed' {
        $null = Invoke-Status -Fact (New-Fact -Error 'boom' -Truncated $true)
        $global:CrawlStatusTest.Warnings.Count | Should -Be 0
    }
}
