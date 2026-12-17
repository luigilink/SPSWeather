# The nine areas of the report (the cards of the dashboard, the groups of the emails, the groups of the cockpit), in order. One definition,
# used by every rendering. An area is grouped by who fixes the problem. Icons are HTML entities.
$script:SPSWeatherAreaOrder = @(
    @{ Id = 'FarmHealth'; Icon = '&#127970;' }
    @{ Id = 'Search'; Icon = '&#128269;' }
    @{ Id = 'WebApplications'; Icon = '&#128273;' }
    @{ Id = 'IIS'; Icon = '&#128421;' }
    @{ Id = 'Security'; Icon = '&#128274;' }
    @{ Id = 'Versions'; Icon = '&#128230;' }
    @{ Id = 'Servers'; Icon = '&#129513;' }
    @{ Id = 'SQLServer'; Icon = '&#128451;' }
    @{ Id = 'Databases'; Icon = '&#128190;' }
)

# The area of each section, in the order in which the sections are listed in a card. A section that is not here is counted in the totals
# but is not listed under an area. Some sections are split by row (see Get-SPSWeatherRowArea).
$script:SPSWeatherSectionArea = [ordered]@{
    SPUpgradeStatus               = 'FarmHealth'
    SPAPIHttpStatus               = 'FarmHealth'
    SPSSitesHttpStatus            = 'FarmHealth'
    AppFabricStatus               = 'FarmHealth'
    SPTimerServiceStatus          = 'FarmHealth'
    SPFailedTimerJobs             = 'FarmHealth'
    SPSolutionDeployment          = 'FarmHealth'
    USPAudienceStatus             = 'FarmHealth'
    SPHealthAnalyzer              = 'FarmHealth'
    SPSearchLastCrawlStatus       = 'Search'
    SPSearchCrawlLogs             = 'Search'
    SPSSearchEntTopology          = 'Search'
    SearchCrawlStatus             = 'Search'
    WebApplicationsStatus         = 'WebApplications'
    KerberosSpnStatus             = 'WebApplications'
    OfficeOnlineStatus            = 'WebApplications'
    IISApplicationPoolStatus      = 'IIS'
    IISWorkerProcessStatus        = 'IIS'
    IISDriftStatus                = 'IIS'
    IISWebSiteCertStatus          = 'Security'
    VersionWindowsServerStatus    = 'Versions'
    VersionSharePointServerStatus = 'Versions'
    VersionDotNetFrameworkStatus  = 'Versions'
    VersionWorkflowManagerStatus  = 'Versions'
    VersionSqlServerStatus        = 'Versions'
    VersionApplicationStatus      = 'Versions'
    VersionBaselineStatus         = 'Versions'
    SYSDOTNETVersion              = 'Versions'
    SYSDiskUsageStatus            = 'Servers'
    SYSLastRebootStatus           = 'Servers'
    SYSEventViewerAppErrors       = 'Servers'
    SQLInstanceStatus             = 'SQLServer'
    SQLDiskStatus                 = 'SQLServer'
    SQLAvailabilityStatus         = 'SQLServer'
    SQLAliasStatus                = 'SQLServer'
    SQLMaxDopStatus               = 'SQLServer'
    SPSContentDBStatus            = 'Databases'
    SQLDatabaseStatus             = 'Databases'
    SPSLimitStatus                = 'FarmHealth'
}

# The limit that a row of the limits judges belongs to the area of the object it judges
$script:SPSWeatherLimitArea = @{
    ApplicationPoolsPerServer = 'IIS'
    ContentDatabaseSize       = 'Databases'
    ContentDatabasesPerFarm   = 'Databases'
    SiteCountPerDatabase      = 'Databases'
    DistributedCacheSize      = 'FarmHealth'
    ManagedPaths              = 'WebApplications'
    WebApplicationsPerFarm    = 'WebApplications'
    SearchTopology            = 'Search'
}

# The checks of the version baseline that are about security: a build that is out of support or does not fix a CVE
$script:SPSWeatherSecurityChecks = @('LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding')

function Get-SPSWeatherAreaId {
    <#
        .SYNOPSIS
        Gives the identifiers of the nine areas of the report, in order.

        .DESCRIPTION
        The order in which the dashboard, the emails and the cockpit list the areas. The label of an area is the resource Area_<id>.

        .EXAMPLE
        Get-SPSWeatherAreaId
    #>
    [CmdletBinding()]
    [OutputType([System.String[]])]
    param()

    return @($script:SPSWeatherAreaOrder | ForEach-Object { $_.Id })
}
