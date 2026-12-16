@{
    # =================================================================================
    # SPSWeather - environment configuration (example)
    #
    # Copy this file to a real config (e.g. contoso-PROD.psd1) and edit the values for
    # your environment, then run:  .\SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1'
    #
    # Real config files (Config\*.psd1) are gitignored so internal infrastructure
    # details (server names, SMTP, domains) never land in version control. Only
    # *.example.psd1 templates are committed.
    # =================================================================================

    # ConfigurationName : free-form environment identifier (e.g. PROD, PPRD, DEV).
    ConfigurationName = 'PROD'

    # ApplicationName : free-form application code, used in result/log file names.
    ApplicationName   = 'contoso'

    # Domain : DNS suffix appended to each farm server short name below.
    Domain            = 'contoso.com'

    # Email behavior.
    #   SMTPEnabled : $true sends the alert email (one per farm), $false does not. When the key
    #                 is absent, the deprecated -EnableSmtp switch of SPSWeather.ps1 still
    #                 decides (removed in 4.0.0); when present, this key takes precedence.
    #   SMTPPreview : $true also writes the email body to Results\<App>-<Env>-<Farm>-mail.html
    #                 (Results\<App>-<Env>-mail.html with EmailMode = 'Consolidated'), overwritten
    #                 at each run, so it can be reviewed without an SMTP relay.
    #                 Independent from SMTPEnabled. Default: $false.
    #   EmailMode   : 'PerFarm' (default) sends one short email per farm; 'Consolidated' sends ONE
    #                 email for all the farms, with a card per farm (status, counts, main areas
    #                 and a link to its dashboard). A farm that cannot be reached gets its own card.
    # The three settings below are required whenever emails are sent (SMTPEnabled = $true, or
    # the deprecated -EnableSmtp switch); not needed when sending is off.
    SMTPEnabled       = $true
    SMTPPreview       = $false
    EmailMode         = 'PerFarm'
    SMTPToAddress     = @('admin-farm@contoso.com', 'admin-setup@contoso.com')
    SMTPFromAddress   = 'noreply@contoso.com'
    SMTPServer        = 'smtp.contoso.com'

    # CredentialKey : name of the entry in Config\secrets.psd1 that holds the
    # service account used to reach the farms (CredSSP remoting). Populate it by
    # running -Action Install as that account, or generate it manually with
    # ConvertFrom-SecureString. See Config\secrets.example.psd1.
    CredentialKey     = 'PROD-ADM'

    # ExclusionRules : checks to skip. Authorized values: None, APIHttpStatus,
    # SPSiteHttpStatus, EvtViewerStatus, IISW3WPStatus, HealthStatus, WSPStatus,
    # FailedTimerJob, TimerServiceStatus, SQLInstanceStatus, SQLDatabaseStatus,
    # SQLDiskStatus, SQLAvailabilityStatus, SQLAliasStatus, SQLMaxDopStatus, LimitStatus, IISDriftStatus, OfficeOnlineStatus, KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus, VersionBaselineStatus.
    ExclusionRules    = @(
        'SPSiteHttpStatus'
        'EvtViewerStatus'
        'IISW3WPStatus'
        'WSPStatus'
    )

    # SQL thresholds (optional; defaults shown). A SQL volume below
    # SQLDiskFreeThresholdPercent free, or a database whose last full backup is
    # older than SQLBackupMaxAgeDays, raises an alert. The key must be at the top level
    # of this file and hold a whole number of 0 or more: anything else is reported and
    # the default is used. The footer of the dashboard shows the configuration file and
    # these two values, with "(default)" when the file does not set them.
    SQLDiskFreeThresholdPercent = 15
    SQLBackupMaxAgeDays         = 3

    # JsonHistoryRetentionDays: how many days of JSON snapshots are kept under
    # Results\history for the report trend (Backup-SPSWeatherJsonFile). 0 disables
    # pruning. Default: 30.
    JsonHistoryRetentionDays    = 30

    # EmailMaxItemsPerArea: maximum number of items listed per area in the short alert
    # email; the rest is summarized as "+ N more" (the dashboard holds the full list).
    # Counters are never capped. 0 lists everything. Default: 10.
    EmailMaxItemsPerArea        = 10

    # Language : display language of the dashboard and of the alert email. A culture name
    # (en-US or fr-FR), or 'auto' for the UI culture of the account that runs the script. Only the
    # labels are translated; the values of the checks stay as collected. An unknown value falls
    # back to en-US with a warning. Default: en-US.
    Language                    = 'en-US'

    # LogRetentionDays: how many days of *.log transcript files are kept under
    # Logs\ by Clear-SPSLog. 0 disables pruning. Default: 180.
    LogRetentionDays            = 180

    # Limits (optional): the supported limits of SharePoint (content database size, site collections
    # per database, content databases and web applications per farm, managed paths, Distributed Cache
    # memory, application pools per server, search topology). A farm below every threshold adds
    # nothing to the report. Every key is optional and the values below are the defaults.
    #   Warning : the value from which a warning is raised.
    #   Failure : the limit; a value above it is a failure.
    # A number of 0 or more, or $null for none. A value that cannot be used is reported and the
    # default is used. ContentDatabaseSize is in GB of DATA (the log is not counted).
    # SearchTopology has fixed limits: only Disabled and Exempt apply to it.
    # See the wiki page Limits (source: Microsoft software boundaries and limits).
    #   Disabled   : checks to turn off, e.g. @('ManagedPaths'); LimitStatus in ExclusionRules
    #                turns them all off.
    #   Exceptions : a different threshold, or Exempt = $true, for ONE object (a database, a
    #                server or a web application; the name is matched without regard to case);
    #                Reason is shown with the alert. Example, a document archive that is
    #                supported up to 4 TB:
    #                @{ Limit = 'ContentDatabaseSize'; Object = 'WSS_Content_Archive'; Warning = 3072; Failure = 4096; Reason = 'document archive' }
    Limits                      = @{
        ContentDatabaseSize       = @{ Warning = 150; Failure = 200 }
        SiteCountPerDatabase      = @{ Warning = 5000; Failure = 10000 }
        ContentDatabasesPerFarm   = @{ Warning = 375; Failure = 500 }
        WebApplicationsPerFarm    = @{ Warning = 15; Failure = 20 }
        ManagedPaths              = @{ Warning = 15; Failure = 20 }
        DistributedCacheSize      = @{ Failure = 16 }
        ApplicationPoolsPerServer = @{ Warning = 11 }
        Disabled                  = @()
        Exceptions                = @()
    }

    # EventLog (optional): the Windows event IDs to watch in the Application log of each server,
    # as alerts or as warnings, with what each event reports. It only applies when EvtViewerStatus
    # is NOT in ExclusionRules (the sample above turns the check off: remove it to use this block).
    # Without Alert and Warning the check keeps its behaviour of before (every Error event of the
    # window, one row for each ID, minus Exclude). With one of them, only the listed IDs are
    # reported, whatever the level of the event. The values below are the defaults.
    #   LookbackHours  : the window, a whole number of hours from 1 to 168.
    #   AlertFromCount : the number of events of one kind from which an ID of Alert is an alert;
    #                    below it, it is a warning. A whole number of 1 or more.
    #   Alert, Warning : the IDs to report as an alert / as a warning.
    #   Exclude        : the IDs never reported.
    # An entry is an ID, or @{ Id = 1000; Provider = 'Contoso-Provider' } for an ID that several
    # providers use. An ID in two lists follows the order Exclude, Alert, Warning. A value that
    # cannot be used is reported and ignored. See the wiki page Event log. For example, to watch
    # the failure of an endpoint of a service application (event 8313) and not to report one or
    # two events after a restart as an alert:
    #   EventLog = @{
    #       LookbackHours  = 24
    #       AlertFromCount = 3
    #       Alert          = @(8313)
    #   }
    EventLog                    = @{
        LookbackHours  = 24
        AlertFromCount = 1
        Alert          = @()
        Warning        = @()
        Exclude        = @()
    }

    # IisDrift (optional): the IIS drift check, which is ON by default. It compares the IIS sites of
    # each server with what SharePoint expects (bindings, application pool and its account, the
    # authentication, the certificate that covers the host name, each URL of the alternate access
    # mappings, a site that is missing or that should not be there), the servers with each other (the
    # certificate of a binding) and BackConnectionHostNames, and follows MinRole: a server that does
    # not run the web application is not expected to have its site. It only reads, and a site that
    # matches gets a Verified row. The values below are the defaults.
    #   Disabled   : checks to turn off, among MissingSite, MissingBinding, UnknownBinding,
    #                PoolMismatch, UnexpectedSite, AmbiguousBinding, ServerDifference, PoolIdentity,
    #                AuthenticationMismatch, CertificateCoverage, UrlNotBound, LoopbackCheck,
    #                ConfigurationHistory (the dates that say since when a binding, a pool or a site
    #                changed, from the configuration history of IIS);
    #                IISDriftStatus in ExclusionRules turns them all off.
    #   Exceptions : deliberate differences (monitoring, warm-up, a crawl address). A table with
    #                Check and at least one of Site, Server and Binding (as IIS writes it,
    #                address:port:host, with * or nothing for all the addresses); Reason is for the
    #                people who read this file. A Binding takes only that binding out of the row
    #                (CertificateCoverage and UrlNotBound too); LoopbackCheck is about a server, so
    #                it is narrowed by Server only. The names are matched without regard to case. Example:
    #                @{ Check = 'UnknownBinding'; Site = 'SharePoint'; Binding = '*:8081:probe.contoso.com'; Reason = 'monitoring' }
    # A value that cannot be used is reported and ignored. See the wiki page IIS drift.
    IisDrift                    = @{
        Disabled   = @()
        Exceptions = @()
    }

    # OfficeOnline (optional): the Office Online Server check, which is ON by default. When SharePoint
    # has WOPI bindings (New-SPWOPIBinding), it reads the discovery that each Office Online Server
    # publishes, from the SharePoint servers that host the web applications, and compares the proof key
    # that SharePoint holds with the one that is published, the WOPI zone, AllowOAuthOverHttp and the
    # authentication mode of the web applications. It only reads, no key leaves a server, and a farm
    # with no WOPI binding adds nothing to the report. The values below are the defaults.
    #   Disabled   : checks to turn off, among DiscoveryUnreachable, ProofKeyMismatch, ZoneMismatch,
    #                OAuthOverHttp, ClassicAuthentication; OfficeOnlineStatus in ExclusionRules turns
    #                them all off.
    #   Exceptions : deliberate differences. A table with Check and at least one of Server (a
    #                SharePoint server, short name) and Target (the Office Online Server, or the web
    #                application); Reason is for the people who read this file. Example:
    #                @{ Check = 'ClassicAuthentication'; Target = 'SharePoint - legacy.contoso.com80'; Reason = 'does not use Office Online' }
    #   AllServers : $true tests the discovery from every server, and not only from those that host
    #                the web applications.
    # A value that cannot be used is reported and ignored. See the wiki page Office Online Server.
    OfficeOnline                = @{
        Disabled   = @()
        Exceptions = @()
        AllServers = $false
    }

    # SearchCrawl (optional): the Search crawl settings check, which is ON by default. For each content
    # source of the Search service application it reads the schedules, the continuous crawl flag, the
    # date of the last crawl and the start addresses, and compares them with the Microsoft best
    # practices. It only reads (a content source, a schedule or a crawl is never changed), and a farm
    # with no Search service application adds nothing to the report. The values below are the defaults.
    #   Disabled                 : checks to turn off, among NoCrawlSchedule, ContinuousCrawlOff,
    #                              StaleCrawl, TooManyContentSources; SearchCrawlStatus in
    #                              ExclusionRules turns them all off.
    #   Exceptions               : deliberate differences. A table with Check and Source (the name of a
    #                              content source); Reason is for the people who read this file. For
    #                              TooManyContentSources the source is left out of the count. Example:
    #                              @{ Check = 'StaleCrawl'; Source = 'Archive'; Reason = 'crawled by hand' }
    #   StaleAfterDays           : age, in days, from which the last crawl of a source is stale.
    #   MaxContentSourcesPerType : number of content sources of one type from which
    #                              TooManyContentSources is raised.
    # A value that cannot be used is reported and ignored. See the wiki page Search crawl settings.
    SearchCrawl                 = @{
        Disabled                 = @()
        Exceptions               = @()
        StaleAfterDays           = 7
        MaxContentSourcesPerType = 1
    }

    # KerberosSpn (optional): the Kerberos SPN check, which is ON by default. For each web application
    # that uses Kerberos (a zone that uses Windows authentication with Kerberos not disabled), it
    # reads from the global catalog who holds the SPN HTTP/<host name> of each name the web
    # application serves, and reports a name that is registered on no account, on another account
    # than the one of the application pool, or on two accounts. The SPNs of the accounts of the farm
    # that SharePoint does not serve are only reported for information when another account holds
    # them too. It only reads: it never registers or removes an SPN, and a farm with no Kerberos
    # web application adds nothing to the report. The values below are the defaults.
    #   Disabled   : checks to turn off, among SpnMissing, SpnOnOtherAccount, SpnDuplicate,
    #                SpnDuplicateUnused; KerberosSpnStatus in ExclusionRules turns them all off.
    #                NotChecked (the directory could not be read) cannot be turned off.
    #   Exceptions : deliberate differences. A table with Check and at least one of Spn
    #                (HTTP/<host name>, the HTTP/ prefix may be left out) and WebApplication (its
    #                display name); Reason is for the people who read this file. Example:
    #                @{ Check = 'SpnMissing'; Spn = 'HTTP/legacy.contoso.com'; Reason = 'NTLM only, on purpose' }
    #   MaxQueries : the most queries to the directory that one run makes, from 10 to 1000.
    # A value that cannot be used is reported and ignored. See the wiki page Kerberos SPNs.
    KerberosSpn                 = @{
        Disabled   = @()
        Exceptions = @()
        MaxQueries = 200
    }

    # WebApplications (optional): the web application settings check, which is ON by default. For each
    # web application it reports a list view threshold above the 5,000 that Microsoft documents (or a
    # warning level above the threshold), object cache accounts that are not set as Microsoft asks
    # (no Portal Super Reader on a claims web application, the same account twice, an account with no
    # user policy) and, only when Designer says what to expect, a SharePoint Designer setting that
    # differs. It only reads: it never changes a setting, and a farm with nothing to report adds
    # nothing to the report. The values below are the defaults.
    #   Disabled   : checks to turn off, among ListViewThresholdRaised, ObjectCacheAccounts,
    #                DesignerPolicy; WebApplicationsStatus in ExclusionRules turns them all off.
    #                NotChecked (a setting could not be read) cannot be turned off.
    #   Exceptions : deliberate differences. A table with Check and at least one of WebApplication
    #                (its display name) and Setting (the setting that the row is about); Reason is
    #                for the people who read this file. Example (a web application with no
    #                publishing, so no object cache accounts):
    #                @{ Check = 'ObjectCacheAccounts'; WebApplication = 'Team sites'; Reason = 'no publishing' }
    #   Designer   : the values that the SharePoint Designer settings of a web application should
    #                have, among AllowDesigner, AllowRevertFromTemplate, AllowMasterPageEditing,
    #                ShowURLStructure, AllowCreateDeclarativeWorkflow,
    #                AllowSavePublishDeclarativeWorkflow ($true or $false) and
    #                RequiredDesignerVersion (as 15.0.0.0). No value is assumed: without one the
    #                Designer settings are not judged. Central Administration is not judged.
    #                Example: Designer = @{ AllowDesigner = $false }
    # A value that cannot be used is reported and ignored. See the wiki page Web applications.
    WebApplications             = @{
        Disabled   = @()
        Exceptions = @()
        Designer   = @{}
    }

    # VersionBaseline (optional): the version baseline check, which is ON by default. It compares the
    # versions that each server of the farm runs with the file Config\VersionBaseline.json (shipped with
    # SPSWeather, replaced by an update) and the optional Config\VersionBaseline.custom.json (yours,
    # never replaced: add a CVE or a Public Update there the day it is published). It reports Windows
    # Server past the end of its extended support, a SharePoint Server Subscription Edition build whose
    # Public Update is no longer supported (a Public Update is supported one year), a build under the
    # one that fixes a critical CVE (.NET Framework, Windows, SharePoint), and a component under its
    # minimum version (Workflow Manager client). It also judges SQL Server from the instances that the
    # SQL checks read: the end of support of its version and its security updates (Microsoft rates them
    # Important: set MinSeverity = 'Important' to have them judged). What is fine is said too, with the
    # date of the baseline. It only reads: it never installs an update. The values below are the defaults.
    #   Disabled          : checks to turn off, among LifecycleEnded, LifecycleEnding, AdvisoryNotFixed,
    #                       BuildOutOfSupport, BuildSupportEnding, BelowMinimum, NotInBaseline,
    #                       BaselineStale; VersionBaselineStatus in ExclusionRules turns them all off.
    #                       NotChecked (a version could not be read) cannot be turned off.
    #   Exceptions        : deliberate differences. A table with Check and at least one of Target (the
    #                       Id of a CVE, of a lifecycle entry or of a minimum), Product (Windows Server,
    #                       .NET Framework, SharePoint Server, Workflow Manager client, SQL Server, or the
    #                       Name of an application that Config\VersionBaseline.custom.json declares in its
    #                       list Products) and Server; Reason is for the people who read this file. Example (Windows Server 2016
    #                       under an Extended Security Update subscription):
    #                       @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' }
    #   WarnBeforeEndDays : how many days before an end of support the warning starts (0 to 3650).
    #   StaleAfterDays    : the age of the baseline file after which a warning says that it may be out of
    #                       date (1 to 3650).
    #   MinSeverity       : the lowest severity of a CVE that is judged: Critical, Important, Moderate or
    #                       Low. Below it a CVE is neither reported nor said to be fixed.
    # A value that cannot be used is reported and ignored. See the wiki page Version baseline.
    VersionBaseline             = @{
        Disabled          = @()
        Exceptions        = @()
        WarnBeforeEndDays = 90
        StaleAfterDays    = 60
        MinSeverity       = 'Critical'
    }

    # Dashboard : where the per-farm dashboard HTML is written and how the email CTA
    # links to it. Provision the hosting target once with New-SPSDashboardSite.ps1.
    #   OutputPath : folder (local or UNC share) that receives
    #                <App>-<Env>-<Farm>-dashboard.html. Empty = Results\ (local only).
    #   Url        : public base URL serving that folder over IIS. The email button
    #                points to <Url>/<App>-<Env>-<Farm>-dashboard.html. Empty = no button.
    #   Cockpit    : $true also writes <App>-<Env>-cockpit.html, the page that shows every
    #                farm of the environment (health, trend, causes, run journal, settings),
    #                in OutputPath (Results\ when empty). Written at the end of the run, after
    #                the emails; a failure to write it never fails the run. With
    #                EmailMode = 'Consolidated' and a Url, the email gets a button to it.
    #                Optional, $false by default: nothing changes unless it is set.
    Dashboard                   = @{
        OutputPath = ''
        Url        = ''
        Cockpit    = $false
    }

    # Farms : one entry per trusted farm to check. Server is the short name; the
    # Domain above is appended to build the FQDN targeted for remoting. SqlServers
    # is OPTIONAL: the SQL client alias(es) (cliconfg) or server name(s) this farm
    # uses. SPSWeather always auto-discovers the SQL servers from Get-SPDatabase;
    # declaring them here lets it validate 'declared vs discovered' and resolve the
    # cliconfg alias to the real server/instance/port.
    Farms = @(
        @{ Name = 'SEARCH'; Server = 'srvcontososearch'; SqlServers = @('SPSQLSEARCH') }
        @{ Name = 'SERVICES'; Server = 'srvcontososervices'; SqlServers = @('SPSQLSERVICES') }
        @{ Name = 'CONTENT'; Server = 'srvcontosocontent'; SqlServers = @('SPSQLCONTENT') }
    )
}
