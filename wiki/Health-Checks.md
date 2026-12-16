# Health Checks

This page lists every check SPSWeather runs against each farm in scope, what it reports, and the `ExclusionRules` key that disables it (see [Configuration → ExclusionRules](Configuration#exclusionrules)).

## SharePoint checks

| Check | Reports | ExclusionRules key |
|---|---|---|
| SharePoint version | Build/version of each SharePoint server | _(always)_ |
| Servers | The SharePoint servers of the farm | _(always)_ |
| Upgrade status | Whether a configuration upgrade action is required | _(always)_ |
| Health Analyzer | Failing Health Analyzer rules surfaced in Central Administration | `HealthStatus` |
| Trust farm API | HTTP status of the trusted-farm REST API | `APIHttpStatus` |
| Site collections | HTTP status of the monitored site collections | `SPSiteHttpStatus` |
| Timer service instances | Status of the Timer service instance of every server of the farm: all must be `Online` (see below) | `TimerServiceStatus` |
| Failed timer jobs | Timer-job failures over a lookback window, with a failure-ratio threshold | `FailedTimerJob` |
| Solutions (WSP) | Farm solution deployment status | `WSPStatus` |
| Content databases | Status and size of each content database | _(always)_ |
| User Profile audiences | Audience compilation status | _(always)_ |

### Timer service instances

Every server of the farm must have its **Timer service instance** `Online`. SPSWeather lists one row per
instance (`(Get-SPFarm).TimerService.Instances`) in the *Timer Service - Instances* section of the
*Timer Jobs* card, and **any status other than `Online` is a failure**: a single instance in another
state breaks the communication between the servers, which notably blocks the deployment of a WSP (the job
that deploys it never runs on that server). A farm that returns no instance, or a query that fails, is also
reported as a failure (`No instance` / `Unreachable`), never as healthy.

The check is **read-only**: SPSWeather detects and reports, it never changes the status of an instance. The
manual check, and the fix that some administrators apply once the cause is understood (it changes the farm:
test it first), are:

```powershell
$farm = Get-SPFarm
$farm.TimerService.Instances | Select-Object @{ n = 'Server'; e = { $_.Server.Name } }, Status

$notOnline = $farm.TimerService.Instances | Where-Object { $_.Status -ne 'Online' }
foreach ($instance in $notOnline) {
    $instance.Status = [Microsoft.SharePoint.Administration.SPObjectStatus]::Online
    $instance.Update()
}
```

Add `TimerServiceStatus` to `ExclusionRules` to skip the check.

## Search checks

| Check | Reports | ExclusionRules key |
|---|---|---|
| Crawl status | Last crawl status per content source | _(always)_ |
| Crawl logs | Crawl log error/warning counts | _(always)_ |
| Search topology | State of the search topology components | _(always)_ |
| Crawl settings | The crawl settings of each content source against the Microsoft best practices: a schedule or continuous crawl, the age of the last crawl, the number of content sources of one type (see [Search crawl settings](Search-Crawl)) | `SearchCrawlStatus` |

## System / IIS checks

| Check | Reports | ExclusionRules key |
|---|---|---|
| Distributed Cache | AppFabric / Distributed Cache instance status | _(always)_ |
| IIS application pools | State of the application pools of the web applications and of Central Administration on the servers that should host them, and of the pools of the service applications (see [IIS application pools](#iis-application-pools)) | _(always)_ |
| IIS worker processes | `w3wp.exe` resource usage | `IISW3WPStatus` |
| IIS site certificates | TLS certificate validity/expiry per IIS site | _(always)_ |
| IIS drift | Manual changes in IIS: the sites, bindings and pools against what SharePoint expects (MinRole aware), and the certificate of a binding between the servers (see [IIS drift](IIS-Drift)) | `IISDriftStatus` |
| Office Online Server | The link between SharePoint and Office Online Server: the discovery that each Office Online Server publishes, read from the web servers, the proof key that SharePoint holds against the one published, the WOPI zone, `AllowOAuthOverHttp` and the web applications in classic mode authentication; a farm that is fine shows what was verified (see [Office Online Server](Office-Online)) | `OfficeOnlineStatus` |
| Kerberos SPNs | The SPNs of the web applications that use Kerberos: the name that each serves, registered on the account of its application pool, and on no other, read from the global catalog (see [Kerberos SPNs](Kerberos-Spn)) | `KerberosSpnStatus` |
| Web applications | The settings of each web application against what Microsoft documents: a list view threshold above 5,000, object cache accounts that are not set as Microsoft asks, and the SharePoint Designer settings that the configuration expects (see [Web applications](Web-Applications)) | `WebApplicationsStatus` |
| Version baseline | The versions that each server runs against a data file: Windows Server past the end of its extended support, a build under the one that fixes a critical CVE (.NET Framework, Windows, SharePoint), a SharePoint Public Update that is no longer supported (one year), the end of support and the security updates of SQL Server (judged from the instances that the SQL checks read), and the minimum version of the Workflow Manager client; a server that is fine shows what was verified, with the date of the baseline; each product has its own section in the *Versions & support* area (see [Version baseline](Version-Baseline)) | `VersionBaselineStatus` |
| Last reboot | Last reboot time of each server | _(always)_ |
| .NET version | Installed .NET Framework version, in its own table of the *Versions & support* area. The table is kept for the servers that the [Version baseline](Version-Baseline) says nothing about in the rows of its *.NET Framework* section: when `VersionBaselineStatus` is excluded, when its `AdvisoryNotFixed` check is turned off, or when an exception hides the row of a server | _(none: follows the version baseline)_ |
| Application event errors | Recent errors in the Windows Application event log, or the event IDs that you choose, with what each event reports (see [Event log](Event-Log)) | `EvtViewerStatus` |
| Disk usage | Drive size and free space | _(always)_ |

### IIS application pools

Since **3.11.0** the pools are judged by **what SharePoint says they are**, not one by one as IIS lists them. SharePoint is read once for the farm
(the web applications and their pool, the service application pools, and the servers that have the web application or Central Administration online),
then the pools that IIS holds are read on each server. The section has a `Kind` column:

| Kind | What it is | Rows |
|---|---|---|
| `WebApplication` | The pool of a web application | One for each pool and each server that should host the web application. `Started` is fine, any other state is a **failure**, and a pool that IIS does not have on such a server is a **failure** (`Missing`). A web application pool on a server that does not host the web application is not judged. |
| `CentralAdministration` | The pool of Central Administration | One for each server that hosts it, with its own row (it is never counted with the web applications). A pool that is not started, or missing, is a failure. |
| `ServiceApplication` | The pools of the service applications, the Security Token Service pool included | **One row for each server** while they are all started ("3 application pools of service applications are started"). A pool that is not started has its own row, a **failure**, and that server has no summary row. A stopped Security Token Service pool stops every claims sign-in, and a stopped service application pool stops the service applications it hosts. |
| `IISOnly` | The pool of the *SharePoint Web Services* root site, which SharePoint does not hold and which is stopped on purpose | No row while it is stopped; a failure row when it is started. |

A pool that is none of these (the default pool of IIS, the pool of another product) has **no row**, unless the server has no other row: one `NotChecked` row (*Other application pools*) then says how many pools IIS holds there. It is still counted in the *application pools per web
server* limit (see [Limits](Limits)), which counts every pool that IIS holds. A server that cannot be reached is an `Unreachable` row, and when SharePoint
cannot be read each server has a `NotChecked` row (a warning): the pools are never taken for fine when they could not be told apart. A web application whose pool
cannot be read has one `NotChecked` row for the farm. Before 3.11.0 every pool had a row, a stopped *SharePoint Web Services Root* pool was shown in the
healthy rows, and a web application pool missing from a server was not seen.

## SQL Server checks

SQL data is collected from a SharePoint server with dependency-free ADO.NET
(`System.Data.SqlClient` — no `SqlServer` module needed). The SQL servers are
discovered from `Get-SPDatabase`, so checks follow the farm's own databases. The
service account needs `VIEW SERVER STATE` and read access to `master`/`msdb`. An
unreachable instance produces a single red row instead of failing the run. The versions that these checks read are also the ones that the
[Version baseline](Version-Baseline#sql-server) judges (the end of support of the SQL Server version and its security updates): it opens no connection of its own.

| Check | Reports | ExclusionRules key |
|---|---|---|
| Alias mapping | cliconfg alias → real server\instance, protocol (TCP/NP), port, bitness (32/64); declared-vs-discovered validation | `SQLAliasStatus` |
| Instances | Edition/version/build, max server memory, TempDB file count vs CPUs | `SQLInstanceStatus` |
| MAXDOP | The max degree of parallelism of the instance: a value in use other than 1 is a **failure**, with the date and the values of the last change (message 15457 of the SQL Server error log) and the command that sets it back; a value that waits for `RECONFIGURE`; a `Verified` row when it is 1 | `SQLMaxDopStatus` |
| Databases | State, recovery model, data/log size, last full backup age, compatibility level, AutoShrink/AutoClose | `SQLDatabaseStatus` |
| Disk volumes | Free space per volume hosting SQL files (`sys.dm_os_volume_stats`) | `SQLDiskStatus` |
| Availability | AlwaysOn AG replica sync health and recent failed SQL Agent jobs | `SQLAvailabilityStatus` |

SharePoint best practice is to reach SQL through **cliconfg client aliases**, so
`Get-SPDatabase` returns the alias rather than the real server. The alias is
enough to connect (`System.Data.SqlClient` resolves it via SNI on the SharePoint
server, exactly like SharePoint), and SPSWeather additionally **resolves the
alias from the registry** to show the real target. You can optionally declare the
SQL alias(es)/server(s) per farm with a `SqlServers` array in the config; SPSWeather
then cross-checks **declared vs discovered** and flags any mismatch (and 32/64-bit
alias inconsistencies) as advisories. A declared entry matches either the alias name or
the real server the alias resolves to, so declaring the real SQL server is enough when
SharePoint reaches it through aliases (host names are compared case-insensitively on the
short name; a named instance must match exactly).

SQL alert thresholds are configurable in the environment config: `SQLDiskFreeThresholdPercent`
(default 15) and `SQLBackupMaxAgeDays` (default 3). Each key sits at the top level of the file and holds a
whole number of 0 or more; a value that cannot be used is reported (transcript, Event ID 2001) and the default
is applied. The footer of the dashboard says which configuration file was used and which values were applied,
with `(default)` next to a value that the file does not set. Database offline state, a
missing/old full backup, low volume free space, an unhealthy AG replica, a failed
backup job, an unreachable instance, or a MAXDOP other than 1 raise an alert; best-practice deviations
(memory, TempDB, AutoShrink/AutoClose) are shown as orange advisories
without raising the global alert.

### SQL MAXDOP

SharePoint supports a **max degree of parallelism of 1** only ([Best practices for SQL Server in a SharePoint Server farm](https://learn.microsoft.com/en-us/sharepoint/administration/best-practices-for-sql-server-in-a-sharepoint-server-farm)). The section **SQL - MAXDOP** reads `sys.configurations` of each SQL server of the farm (read-only) and judges the value in use:

| Check | Severity | Says |
|---|---|---|
| `Instance` | failure | The value in use is not 1, with the value, the date of the last change and the values it changed from and to, and the command that sets it back |
| `Pending` | failure if the value that waits is not 1, otherwise warning | The configured value is not the one in use: the change waits for `RECONFIGURE` |
| `NotChecked` | warning | The instance could not be read |
| `Verified` | information | The value in use is 1 |

The **date** comes from the SQL Server error log (`sp_readerrorlog`, message 15457, *Configuration option 'max degree of parallelism' changed from 1 to 4*), from every retained log, newest first. A log that cannot be read (the account needs `sysadmin` or `securityadmin`; the row says which log), or that holds no such message because it was recycled, is said in the row: it is never an empty result taken for "no change". The date is read only when the value in use is not 1. **Who** changed it is not in the error log (no login in the message); it needs a SQL Server audit or an Extended Events session.

A MAXDOP set on a database or in a Resource Governor workload group is not read.

## Capacity & limits

Since **3.6.0**, SPSWeather compares the farm with the supported limits of SharePoint: the data size of each content database, the site
collections per database, the content databases and web applications per farm, the managed paths, the memory of the Distributed Cache
hosts, the application pools per web server and the search topology. It is read-only, active by default, and it adds a row **only when
a threshold is reached** (section `SPSLimitStatus`, area *Capacity & limits*): a failure above the limit raises the alert, a warning
from 75 % of it does not. See [Limits](Limits) for the thresholds, the exceptions and how the size of a database is measured.

## How an ALERT is raised

Every check returns rows flagged as informational or not (an internal `IsInfo` flag). When **any** collected check contains at least one **non-informational (failed)** row, SPSWeather:

- tags the email subject with `[ALERT]` (otherwise `[INFO]`), and
- raises the email priority to **High**, and
- writes a **Warning** (event ID 2000) to the [SPSWeather Event Log](Usage#windows-event-log).

In the HTML report, failing rows use the `tdfailed` (red) style, below-threshold timer-job failures use `tdwarning` (orange), and healthy rows use `tdsuccess` (green).

## Disabling checks

Add the corresponding key to `ExclusionRules` in your config to skip a check. Authorized values:

`None`, `APIHttpStatus`, `SPSiteHttpStatus`, `EvtViewerStatus`, `IISW3WPStatus`, `HealthStatus`, `WSPStatus`, `FailedTimerJob`, `TimerServiceStatus`, `SQLAliasStatus`, `SQLInstanceStatus`, `SQLDatabaseStatus`, `SQLDiskStatus`, `SQLAvailabilityStatus`, `LimitStatus`.

Checks marked _(always)_ above are not individually excludable.

## The checks and the cockpit page

The [Cockpit page](Cockpit-Page) (`Dashboard.Cockpit = $true`) collects **nothing** from the farms: it counts what the runs have already recorded. It follows the rules of this page:
a check that is excluded with `ExclusionRules` is not collected, so it is absent from the counts, and the page lists the excluded checks (*Data quality* and *Settings & method* tabs) so that a
missing check is never mistaken for a healthy one.

## See also

- [Configuration](Configuration) — the `config.psd1` reference
- [Usage](Usage) — running, scheduling, the event log and troubleshooting
