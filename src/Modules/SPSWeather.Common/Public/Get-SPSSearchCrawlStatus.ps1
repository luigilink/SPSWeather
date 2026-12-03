function Get-SPSSearchCrawlStatus {
    <#
        .SYNOPSIS
        Checks the crawl settings of the Search service application against the Microsoft best practices: the schedules, the continuous
        crawl, the age of the last crawl and the number of content sources.

        .DESCRIPTION
        The Search crawl settings check of the report (section SearchCrawlStatus). A search index that is never refreshed, or a crawl that
        silently stopped, is not an error of the content source: the section Search - Last Crawl says OK as long as a source is not in error.
        See the wiki page Search-Crawl.

        It reads the content sources once (Get-SPSSearchCrawlFact, read-only, through the install account) and judges them with
        Get-SPSSearchCrawlRow. A farm with no Search service application adds nothing. A configuration that cannot be read gives one
        NotChecked row: the check is not done, which is neither a problem found nor a clean result. Nothing is ever changed: a content
        source, a schedule or a crawl. Whatever goes wrong, the run is never stopped.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Setting
        The result of Get-SPSWeatherSearchCrawlSetting. Without it the check works with its defaults.

        .EXAMPLE
        $tbSearchCrawlStatus += Get-SPSSearchCrawlStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Setting $searchCrawlSetting
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter()]
        [AllowNull()]
        $Setting
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherSearchCrawlSetting -Config $null }

    # Nothing to read when every check is off
    if (@($Setting.Disabled).Count -ge @($Setting.Checks).Count) { return @() }

    $fact = $null
    try {
        $fact = Get-SPSSearchCrawlFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm
        if ($null -eq $fact) { $fact = [PSCustomObject]@{ Present = $false; Sources = @(); WebApplicationUrls = @(); Truncated = $false; Error = 'no answer' } }
    }
    catch {
        $fact = [PSCustomObject]@{ Present = $false; Sources = @(); WebApplicationUrls = @(); Truncated = $false; Error = "$($_.Exception.Message)" }
    }

    if ([string]::IsNullOrEmpty("$($fact.Error)")) {
        if ($fact.Truncated) {
            Write-Warning -Message "Search crawl settings of farm '$Farm': there are more content sources than the check reads; only the first ones are judged."
        }
        $unread = @($fact.Sources | Where-Object -FilterScript { $null -ne $_ -and @($_.StartAddresses).Count -eq 0 })
        if ($unread.Count -gt 0) {
            Write-Warning -Message "Search crawl settings of farm '$Farm': the start addresses of $($unread.Count) content source(s) could not be read; they are left out of the count of the sources of a type and of the search for the web application URLs."
        }
    }

    try {
        return @(Get-SPSSearchCrawlRow -Farm $Farm -Setting $Setting -Fact $fact)
    }
    catch {
        Write-Warning -Message "Search crawl settings of farm '$Farm': the content sources could not be judged ($($_.Exception.Message))."
        return @()
    }
}
