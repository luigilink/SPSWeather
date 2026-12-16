function Get-SPSSearchCrawlFact {
    <#
        .SYNOPSIS
        Reads, once, the crawl settings of the content sources of the Search service application, and the URLs of the web applications.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSSearchCrawlRow). This
        is the only place that names the properties of a content source (Name, Type, CrawlState, CrawlCompleted, EnableContinuousCrawls,
        IncrementalCrawlSchedule, FullCrawlSchedule, StartAddresses): when one of them has another name or another shape on a build, it is
        corrected here and nowhere else.

        Returns Present ($false when the farm has no Search service application), Sources (SearchService, Name, Type, CrawlState, CrawlStarted,
        CrawlCompleted, ContinuousCrawl, IncrementalSchedule, FullSchedule, StartAddresses) for every Search service application, WebApplicationUrls
        (the URLs of every zone of every web application), Truncated (more than MaxSources sources: the first ones are read) and Error. EnableContinuousCrawls
        only exists on the SharePoint sources: ContinuousCrawl is $false for the others. A read that fails (no right,
        a service that does not answer, a property that does not exist, the time that is up) is returned as an Error text, never thrown and
        never as an empty list of sources. The time is checked between two reads: it ends a slow read, it cannot interrupt a SharePoint call
        that does not answer.

        .PARAMETER Server
        FQDN of the farm entry point, where the read runs once.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the result.

        .PARAMETER MaxSources
        The number of content sources read at most.

        .PARAMETER TimeoutSeconds
        The time after which the read stops with an Error. A call that does not answer is stopped 60 seconds later (an execution deadline of the
        remote command, which gives an Error too).
    #>
    [CmdletBinding()]
    [OutputType([System.Object])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter()]
        [System.String]
        $Farm = 'SPS',

        [Parameter()]
        [System.Int32]
        $MaxSources = 100,

        [Parameter()]
        [System.Int32]
        $TimeoutSeconds = 120
    )

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ Farm = $Farm; MaxSources = $MaxSources; TimeoutSeconds = $TimeoutSeconds } `
        -Server $Server `
        -TimeoutSeconds ($TimeoutSeconds + 60) `
        -ScriptBlock {
        $params = $args[0]
        $fact = [ordered]@{ Farm = "$($params.Farm)"; Present = $false; Sources = @(); WebApplicationUrls = @(); Truncated = $false; Error = '' }
        try {
            # The cmdlets of SharePoint report many failures as non-terminating errors: every read stops on the first, so that an incomplete
            # read is an Error and never a farm that has no content source
            $ErrorActionPreference = 'Stop'
            $clock = [System.Diagnostics.Stopwatch]::StartNew()

            # The properties of a content source: the only place that names them. EnableContinuousCrawls belongs to the SharePoint sources only
            $required = @('Name', 'Type', 'CrawlState', 'CrawlStarted', 'CrawlCompleted', 'IncrementalCrawlSchedule', 'FullCrawlSchedule', 'StartAddresses')
            function Test-Deadline {
                if ($clock.Elapsed.TotalSeconds -gt [int]$params.TimeoutSeconds) { throw "the read of the content sources took more than $([int]$params.TimeoutSeconds) seconds" }
            }
            # SharePoint gives the date of a crawl that is running as an empty String, not as $null (seen on the lab): no date. A text that is not a date is an error, not a source that never crawled
            function ConvertTo-CrawlDate {
                param($Raw, [string]$Property)
                if ($null -eq $Raw) { return $null }
                if ($Raw -is [System.DateTime]) { return $Raw }
                $text = "$Raw".Trim()
                if ($text.Length -eq 0) { return $null }
                $date = [System.DateTime]::MinValue
                if ([System.DateTime]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$date)) { return $date }
                throw "a content source gives $Property as '$text', which is not a date"
            }
            function Read-ContentSource {
                param($Source, [string]$ServiceName)
                $missing = @($required | Where-Object -FilterScript { $null -eq $Source.PSObject.Properties[$_] })
                $isSharePoint = "$($Source.Type)" -ieq 'SharePoint'
                if ($isSharePoint -and $null -eq $Source.PSObject.Properties['EnableContinuousCrawls']) { $missing += 'EnableContinuousCrawls' }
                if ($missing.Count -gt 0) { throw "a content source has no property $($missing -join ', ')" }
                $addresses = New-Object -TypeName System.Collections.ArrayList
                foreach ($address in @($Source.StartAddresses)) {
                    if ($null -eq $address) { continue }
                    $text = if ($address -is [System.Uri]) { $address.OriginalString } else { "$address" }
                    if (-not [string]::IsNullOrWhiteSpace($text)) { [void]$addresses.Add($text.Trim()) }
                }
                return [PSCustomObject]@{
                    SearchService       = $ServiceName
                    Name                = "$($Source.Name)"
                    Type                = "$($Source.Type)"
                    CrawlState          = "$($Source.CrawlState)"
                    CrawlStarted        = (ConvertTo-CrawlDate -Raw $Source.CrawlStarted -Property 'CrawlStarted')
                    CrawlCompleted      = (ConvertTo-CrawlDate -Raw $Source.CrawlCompleted -Property 'CrawlCompleted')
                    ContinuousCrawl     = $(if ($isSharePoint) { [System.Boolean]$Source.EnableContinuousCrawls } else { $false })
                    IncrementalSchedule = ($null -ne $Source.IncrementalCrawlSchedule)
                    FullSchedule        = ($null -ne $Source.FullCrawlSchedule)
                    StartAddresses      = @($addresses)
                }
            }

            $searchApplications = @(Get-SPServiceApplication -ErrorAction Stop | Where-Object -FilterScript { $null -ne $_ -and $_.GetType().Name -eq 'SearchServiceApplication' })
            if ($searchApplications.Count -eq 0) { return [PSCustomObject]$fact }
            $fact.Present = $true

            $found = New-Object -TypeName System.Collections.ArrayList
            foreach ($searchApplication in $searchApplications) {
                Test-Deadline
                foreach ($source in @(Get-SPEnterpriseSearchCrawlContentSource -SearchApplication $searchApplication -ErrorAction Stop | Where-Object -FilterScript { $null -ne $_ })) {
                    [void]$found.Add([PSCustomObject]@{ Service = "$($searchApplication.Name)"; Source = $source })
                }
            }
            $fact.Truncated = ($found.Count -gt [int]$params.MaxSources)
            $sources = New-Object -TypeName System.Collections.ArrayList
            foreach ($item in @($found | Select-Object -First ([int]$params.MaxSources))) {
                Test-Deadline
                [void]$sources.Add((Read-ContentSource -Source $item.Source -ServiceName $item.Service))
            }
            $fact.Sources = @($sources)

            Test-Deadline
            $urls = New-Object -TypeName System.Collections.ArrayList
            foreach ($webApplication in @(Get-SPWebApplication -ErrorAction Stop)) {
                if ($null -eq $webApplication) { continue }
                if ($null -ne $webApplication.Url) { [void]$urls.Add("$($webApplication.Url)") }
                foreach ($alternate in @($webApplication.AlternateUrls)) {
                    if ($null -ne $alternate -and $alternate.IncomingUrl) { [void]$urls.Add("$($alternate.IncomingUrl)") }
                }
            }
            Test-Deadline
            $fact.WebApplicationUrls = @($urls | Select-Object -Unique)
            return [PSCustomObject]$fact
        }
        catch {
            $fact.Sources = @()
            $fact.WebApplicationUrls = @()
            $fact.Error = "$($_.Exception.Message)"
            return [PSCustomObject]$fact
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Present'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; Present = $false; Sources = @(); WebApplicationUrls = @(); Truncated = $false; Error = "$($read.Error)" }
    }
    return $read.Answer
}
