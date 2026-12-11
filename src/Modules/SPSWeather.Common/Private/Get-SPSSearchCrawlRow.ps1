function Get-SPSSearchCrawlRow {
    <#
        .SYNOPSIS
        Judges the crawl settings of the content sources of the Search service application and returns the rows of the Search crawl
        settings section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSSearchCrawlFact.
        A farm with no Search service application gives no row. A fact that carries an Error (the configuration could not be read) gives
        one NotChecked row: the check was not done, which is neither a problem found nor a clean result.

        The checks (see the wiki page Search-Crawl):
        NoCrawlSchedule (warning): a SharePoint sites source with neither continuous crawl nor an incremental crawl schedule.
        ContinuousCrawlOff (information): a SharePoint sites source without continuous crawl but with an incremental schedule.
        StaleCrawl (warning, failure for the source that holds the URLs of a web application): the last crawl finished more than
        StaleAfterDays days ago, or never, and no crawl is running. A source with continuous crawl is not judged: the date of its last
        crawl does not follow the continuous crawl.
        TooManyContentSources (warning): more than MaxContentSourcesPerType sources of the same type in one Search service application. The
        People source (only sps3:// or sps3s:// start addresses), a source with no start address that could be read, and a source named in an
        exception are not counted.

        NoCrawlSchedule and ContinuousCrawlOff are only judged for a source whose start addresses could be read: without them the People
        source cannot be told from a sites source.

        A source that no check of the section raised a finding for (before the exceptions are applied) gets one Verified row that says in
        plain words what was checked and found fine, and so does each type of source that is within MaxContentSourcesPerType. The row has
        IsInfo set and no recommendation, so it counts as OK. It only says what an enabled check judged: a check that is turned off never
        speaks for a source, a source that no enabled check judged gets no row, and a source that an exception drops a finding for gets no
        row either (an exception is a deliberate difference, not a pass).

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by check and content source name, whatever the Search
        service application). Every row has the same columns (Farm, SearchService, ContentSource, Check, Detail, Recommendation, IsInfo).
        The rows are sorted by severity, then by check, Search service application and content source.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherSearchCrawlSetting.

        .PARAMETER Fact
        The result of Get-SPSSearchCrawlFact.

        .PARAMETER Now
        The date used to age a crawl.

        .EXAMPLE
        Get-SPSSearchCrawlRow -Farm 'CONTENT' -Setting $searchCrawlSetting -Fact $fact
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter(Mandatory = $true)]
        $Setting,

        [Parameter()]
        [AllowNull()]
        $Fact,

        [Parameter()]
        [System.DateTime]
        $Now = (Get-Date)
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherSearchCrawlSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })
    $staleAfterDays = [int]$Setting.StaleAfterDays
    $maxPerType = [int]$Setting.MaxContentSourcesPerType

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Test-SameText { param($Left, $Right) return ("$Left".Trim() -ieq "$Right".Trim()) }
    function ConvertTo-CrawlDate {
        param($Raw)
        if ($null -eq $Raw) { return $null }
        $date = [datetime]::MinValue
        if ($Raw -is [System.DateTime]) { $date = $Raw }
        elseif (-not [datetime]::TryParse("$Raw", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$date)) { return $null }
        if ($date.Year -lt 1990) { return $null }
        return $date
    }
    # A start address is on a web application when it is its URL or is under it
    function Test-WebApplicationAddress {
        param([string]$Address, [string[]]$Url)
        $address = $Address.Trim().TrimEnd('/')
        foreach ($candidate in @($Url | Where-Object -FilterScript { $_ })) {
            $candidate = "$candidate".Trim().TrimEnd('/')
            if ($address -ieq $candidate -or $address.StartsWith("$candidate/", [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }

    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$Service, [string]$Source, [string]$Detail, [string]$Recommendation)
        if ($disabled -contains $Check) { return }
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; Service = $Service; Source = $Source; Detail = $Detail; Recommendation = $Recommendation })
    }

    $present = [bool](Get-Value -Object $Fact -Name 'Present')
    $readError = "$(Get-Value -Object $Fact -Name 'Error')".Trim()
    if ($null -eq $Fact -or (-not $present -and -not $readError)) { return @() }

    $rows = New-Object -TypeName System.Collections.ArrayList
    if ($readError) {
        return @([PSCustomObject][ordered]@{
                Farm           = $Farm
                SearchService  = ''
                ContentSource  = ''
                Check          = 'NotChecked'
                Detail         = "The crawl settings of the Search service application could not be read ($readError): the check was not done."
                Recommendation = 'This is not a finding about the crawl. Check that the account of the run can read the Search service application (the search administration database, Get-SPEnterpriseSearchCrawlContentSource) and that the Search service answers; the check is done again at the next run.'
                IsInfo         = $true
            })
    }

    $factTruncated = ((Get-Value -Object $Fact -Name 'Truncated') -eq $true)
    $webUrls = @(Get-Value -Object $Fact -Name 'WebApplicationUrls' | Where-Object -FilterScript { $_ } | ForEach-Object -Process { "$_" })
    $sources = New-Object -TypeName System.Collections.ArrayList
    foreach ($item in @(Get-Value -Object $Fact -Name 'Sources' | Where-Object -FilterScript { $null -ne $_ })) {
        $name = "$(Get-Value -Object $item -Name 'Name')".Trim()
        if (-not $name) { continue }
        $addresses = @(Get-Value -Object $item -Name 'StartAddresses' | Where-Object -FilterScript { "$_".Trim() } | ForEach-Object -Process { "$_".Trim() })
        $continuous = Get-Value -Object $item -Name 'ContinuousCrawl'
        [void]$sources.Add([PSCustomObject]@{
                Service      = "$(Get-Value -Object $item -Name 'SearchService')".Trim()
                Name         = $name
                Type         = "$(Get-Value -Object $item -Name 'Type')".Trim()
                State        = "$(Get-Value -Object $item -Name 'CrawlState')".Trim()
                Completed    = (ConvertTo-CrawlDate -Raw (Get-Value -Object $item -Name 'CrawlCompleted'))
                Continuous   = ($continuous -eq $true)
                Incremental  = ((Get-Value -Object $item -Name 'IncrementalSchedule') -eq $true)
                Addresses    = $addresses
                IsPeople     = ($addresses.Count -gt 0 -and @($addresses | Where-Object -FilterScript { $_ -notmatch '^(?i)sps3s?://' }).Count -eq 0)
                HoldsWebApp  = (@($addresses | Where-Object -FilterScript { Test-WebApplicationAddress -Address $_ -Url $webUrls }).Count -gt 0)
            })
    }

    $scheduleChecked = $disabled -notcontains 'NoCrawlSchedule'
    $staleChecked = $disabled -notcontains 'StaleCrawl'
    $passes = New-Object -TypeName System.Collections.ArrayList
    foreach ($source in $sources) {
        # What the enabled checks found fine about this source, kept only for a source with no finding (see below)
        $statements = New-Object -TypeName System.Collections.ArrayList
        [void]$passes.Add([PSCustomObject]@{ Service = $source.Service; Name = $source.Name; Statements = $statements })
        # The schedule checks need the start addresses: without them the People source cannot be told from a sites source
        $isSites = $source.Type -ieq 'SharePoint' -and $source.Addresses.Count -gt 0 -and -not $source.IsPeople

        if ($isSites -and -not $source.Continuous -and -not $source.Incremental) {
            Add-Finding -Check 'NoCrawlSchedule' -Severity 'warn' -Service $source.Service -Source $source.Name `
                -Detail 'This SharePoint sites source has neither continuous crawl nor an incremental crawl schedule: nothing refreshes its content.' `
                -Recommendation 'Microsoft recommends scheduled incremental crawls or continuous crawls so that content is crawled regularly (the preconfigured Local SharePoint sites source has no schedule by default). Edit the content source in Search Administration and select Enable Continuous Crawls, or add a schedule for the incremental crawl (Set-SPEnterpriseSearchCrawlContentSource -EnableContinuousCrawls $true). SPSWeather never changes a content source.'
        }
        elseif ($isSites -and -not $source.Continuous) {
            Add-Finding -Check 'ContinuousCrawlOff' -Severity 'info' -Service $source.Service -Source $source.Name `
                -Detail 'This SharePoint sites source has an incremental crawl schedule and no continuous crawl. It is compliant; continuous crawl is the option that keeps search results fresh between two incremental crawls.' `
                -Recommendation ''
        }

        $continuousSaid = $false
        if ($isSites -and $scheduleChecked) {
            if ($source.Continuous) {
                $continuousSaid = $staleChecked
                [void]$statements.Add($(if ($staleChecked) { 'has continuous crawl on, which keeps it up to date' } else { 'has continuous crawl on' }))
            }
            elseif ($source.Incremental) { [void]$statements.Add('has an incremental crawl schedule') }
        }

        # A continuous crawl runs apart from the date of the last crawl of the source: that date says nothing about it
        if ($source.Continuous) {
            if ($staleChecked -and -not $continuousSaid) { [void]$statements.Add('uses continuous crawl, which keeps it up to date') }
            continue
        }
        # Only a crawl that is Idle or paused is judged: any other state is a crawl that runs, and no state is a crawl that may run
        if ($source.State -notmatch '^(?i)(Idle|CrawlPaused)$') { continue }
        if ($null -eq $source.Completed) {
            $detail = 'This source has never finished a crawl, and no crawl is running.'
        }
        else {
            $age = ($Now - $source.Completed).TotalDays
            if ($age -le $staleAfterDays) {
                if ($staleChecked) { [void]$statements.Add("finished its last crawl on $($source.Completed.ToString('yyyy-MM-dd')), $([math]::Max(0, [math]::Floor($age))) days ago (within the $staleAfterDays days allowed)") }
                continue
            }
            $detail = "The last crawl of this source finished on $($source.Completed.ToString('yyyy-MM-dd')), $([math]::Floor($age)) days ago (more than $staleAfterDays), and no crawl is running."
        }
        if ($source.HoldsWebApp) { $detail += ' It holds the address of a web application of the farm: its search results are out of date.' }
        Add-Finding -Check 'StaleCrawl' -Severity $(if ($source.HoldsWebApp) { 'fail' } else { 'warn' }) -Service $source.Service -Source $source.Name -Detail $detail `
            -Recommendation 'Look at the crawl log of the content source for the reason, then start an incremental crawl. To keep it from happening again, give the source continuous crawl or an incremental schedule. A full crawl is only needed for the reasons that Microsoft lists (a new source, a changed managed property or crawl rule, a corrupted index). SPSWeather never starts a crawl.'
    }

    # The sources of one type of one Search service application, before the exceptions take any out of the count
    $rawCounted = @($sources | Where-Object -FilterScript { -not $_.IsPeople -and $_.Addresses.Count -gt 0 -and $_.Type })

    # The sources of one type of one Search service application, without the People source, the ones with no readable start address and the ones that an exception names
    $counted = @($sources | Where-Object -FilterScript {
            $source = $_
            -not $source.IsPeople -and $source.Addresses.Count -gt 0 -and $source.Type -and
            @($exceptions | Where-Object -FilterScript { $_.Check -ieq 'TooManyContentSources' -and (Test-SameText -Left $_.Source -Right $source.Name) }).Count -eq 0
        })
    foreach ($group in @($counted | Group-Object -Property { "$($_.Service)|$($_.Type)".ToLowerInvariant() })) {
        if ($group.Count -le $maxPerType) { continue }
        $type = $group.Group[0].Type
        Add-Finding -Check 'TooManyContentSources' -Severity 'warn' -Service $group.Group[0].Service -Source "type $type" `
            -Detail "There are $($group.Count) content sources of type ${type}: $((@($group.Group | ForEach-Object -Process { $_.Name } | Sort-Object)) -join ', '). The limit is $maxPerType." `
            -Recommendation 'Microsoft recommends the smallest number of content sources that satisfies the other operational requirements. Several sources are legitimate for another type of content, another crawl schedule or priority, or a different amount of content; continuous crawl needs no separate source for the schedule or the priority. If these sources have the same schedule and priority, merge their start addresses in one source. The People start address (sps3://) belongs in its own source, which is not counted. To keep a source out of the count, name it in SearchCrawl.Exceptions.'
    }

    # A source with a finding of a check, even one that an exception drops below, is not verified
    $withFinding = @{}
    foreach ($finding in $findings) {
        if ($finding.Check -ne 'TooManyContentSources') { $withFinding["$($finding.Service)|$($finding.Source)".ToLowerInvariant()] = $true }
    }
    $verified = @{}
    foreach ($pass in $passes) {
        $key = "$($pass.Service)|$($pass.Name)".ToLowerInvariant()
        if ($pass.Statements.Count -eq 0 -or $withFinding.ContainsKey($key) -or $verified.ContainsKey($key)) { continue }
        $verified[$key] = $true
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                SearchService  = $pass.Service
                ContentSource  = $pass.Name
                Check          = 'Verified'
                Detail         = "This source $(@($pass.Statements) -join ' and ')."
                Recommendation = ''
                IsInfo         = $true
            })
    }
    if ($disabled -notcontains 'TooManyContentSources') {
        foreach ($group in @($rawCounted | Group-Object -Property { "$($_.Service)|$($_.Type)".ToLowerInvariant() })) {
            # Over the limit, a finding is raised or an exception took a source out of the count: neither is a pass
            if ($group.Count -gt $maxPerType) { continue }
            # The count is only a pass when it is whole: the sources may have been read in part, or one of this type may have no start address that could be read
            if ($factTruncated) { continue }
            $groupKey = $group.Name
            if (@($sources | Where-Object -FilterScript { "$($_.Service)|$($_.Type)".ToLowerInvariant() -eq $groupKey -and $_.Addresses.Count -eq 0 }).Count -gt 0) { continue }
            $type = $group.Group[0].Type
            $key = "$($group.Group[0].Service)|type $type".ToLowerInvariant()
            if ($verified.ContainsKey($key)) { continue }
            $verified[$key] = $true
            $verb = if ($group.Count -eq 1) { 'is 1 content source' } else { "are $($group.Count) content sources" }
            [void]$rows.Add([PSCustomObject][ordered]@{
                    Farm           = $Farm
                    SearchService  = $group.Group[0].Service
                    ContentSource  = "type $type"
                    Check          = 'Verified'
                    Detail         = "There $verb of type $type, within the limit of $maxPerType."
                    Recommendation = ''
                    IsInfo         = $true
                })
        }
    }

    foreach ($finding in $findings) {
        $drop = $false
        if ($finding.Check -ne 'TooManyContentSources') {
            foreach ($exception in @($exceptions | Where-Object -FilterScript { $_.Check -ieq $finding.Check })) {
                if (Test-SameText -Left $exception.Source -Right $finding.Source) { $drop = $true; break }
            }
        }
        if ($drop) { continue }
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                SearchService  = $finding.Service
                ContentSource  = $finding.Source
                Check          = $finding.Check
                Detail         = $finding.Detail
                Recommendation = $finding.Recommendation
                IsInfo         = ($finding.Severity -ne 'fail')
            })
    }
    return @($rows | Sort-Object -Property @{ Expression = { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } } }, @{ Expression = { $_.Check } }, @{ Expression = { $_.SearchService } }, @{ Expression = { $_.ContentSource } })
}
