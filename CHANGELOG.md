# Change log for SPSWeather

The format is based on and uses the types of changes according to [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.11.0] - 2026-12-17

### Added

- **A remote read that never answers no longer blocks the whole run (#167).** `Invoke-SPSCommand` had no execution deadline: a SharePoint call or a property that never answered held the run for ever, whatever time limit a collector advertised (the limit is checked between two reads, so it cannot interrupt a call). It now has an optional `-TimeoutSeconds`: the command runs as a job, and when the deadline passes the job is stopped (the wait for a cancel is cut to 15 seconds instead of 60 on that session), the session is removed and the call fails with a clear error that each reader already turns into the error of its read, never an empty result. **The default is unchanged (no deadline)**; a collector opts in. The two collectors that advertise a time limit do: the Search crawl read (`Get-SPSSearchCrawlFact`, 120 seconds, a `NotChecked` row) and the Kerberos SPN directory read (`Get-SPSKerberosSpnDirectory`, 120 seconds, an error of the read), each stopped 60 seconds after its own limit, so that the limit of the collector, which keeps what was read, still comes first. Tested with a command that never answers, and read on a Windows PowerShell 5.1 server (a job stops and its session is removed at once). New sentence in the wiki page *Search crawl settings*.

### Changed

- **Dashboard: nine cards, the same areas in the dashboard, the emails and the cockpit, and a percentage that counts kinds of check (#189).** The 13 cards (6 of them with a single section, *Versions* with 7 and *SQL* with 6) become **nine, grouped by who fixes the problem**: *Farm health*, *Search*, *Web applications*, *IIS*, *Security* (the SSL certificates, and the end of support and the CVE of the version baseline), *Versions*, *Servers*, *SQL Server* and *Databases*. The *Capacity & limits* card goes away: each limit is shown in the card of the object it judges. The area of a section is defined once (`Get-SPSWeatherAreaId`, with `Get-SPSWeatherRowArea` for the sections whose rows belong to different areas) and used by the dashboard, the two emails (which went from 15 areas to the nine) and the cockpit (its causes, its matrix and its list are grouped by area). A card now says **what needs attention first, then what was verified**: a section whose rows say that something was verified shows `N verified` and, when it is one row, the sentence of that row. **The percentage, the weather, the history bars, the tiles of the emails and the daily counts of the cockpit count one unit for each kind of check** (each section, with its worst status) instead of one for each row: 33 failing databases are one failure, not 33, and a section of 33 databases no longer weighs a third of the report. The lists of what needs attention stay by row, and *N item(s) need attention* counts rows. `Summary` keeps the rows too (`RowOk`, `RowWarn`, `RowFail`). The history of the runs that were archived is counted again with the same rule. Since the total no longer follows the number of rows, the dashboard says under the donut how many kinds of check and how many items were checked.

- **SQL: a MAXDOP other than 1 is a failure, with the date of the change, in a new section SQL - MAXDOP (#195).** SharePoint supports a max degree of parallelism of 1 only, and a SQL team that sets 4 left the farm with an orange advisory in *SQL - Instances* and no date. The section **SQL - MAXDOP** (`SQLMaxDopStatus` in `ExclusionRules`) now reads the value of each instance, read-only: a value in use other than 1 is a **failure**, with the value, the date and the values of the last change (message 15457 of the SQL Server error log, `sp_readerrorlog`, newest log first) and the command that sets it back. A log that cannot be read, or that holds no such message, says so: it is never taken for "no change". A value that waits for `RECONFIGURE` (configured different from in use) is a failure when it is not 1, a warning when it is the fix that waits. A value of 1 gives a `Verified` row. The MAXDOP note is gone from *SQL - Instances*. Who changed it needs a SQL Server audit or an Extended Events session and is not read.

- **IIS - Application Pools: the pools are judged by what SharePoint says they are, and the system pools are no longer counted one by one (#193).** The section listed every pool that IIS has, on every server, and counted each as a healthy check: 19 rows on a lab farm with one web application, most of them not web application pools, and the *SharePoint Web Services Root* pool, which is stopped on purpose, shown as `Stopped` among the healthy rows. A web application pool that was **missing** from a server that should have it was not seen. SharePoint is now read once for the farm (`Get-SPWebApplication -IncludeCentralAdministration`, `Get-SPServiceApplicationPool`, and the servers where the web application and Central Administration service instances are online), and the section has a new column, `Kind`. `WebApplication` and `CentralAdministration` (its own row, never counted with the web applications): one row for each pool and each server that should host it, a failure when the pool is not started or is `Missing`. `ServiceApplication` (the pools of the service applications, the Security Token Service pool included): one summary row for each server while they are all started, and a failure row for each pool that is not, since a stopped Security Token Service pool stops every claims sign-in. `IISOnly` (the pool of the *SharePoint Web Services* root site): no row while it is stopped, a failure row when it is started. A pool that is not SharePoint's (the default pool of IIS, another product) has no row, except on a server that would otherwise have none: one `NotChecked` row (*Other application pools*) then says how many pools IIS holds there, so that the limit of pools per server still counts them. The command to start a service pool that IIS names by its Id now uses that Id, not the friendly name. A server whose pools cannot be read is an `Unreachable` row, and **when SharePoint cannot be read each server has a `NotChecked` warning**, never a pass. A web application whose pool cannot be read has one `NotChecked` row for the farm. The new `Pools` column (hidden in the dashboard) carries the number of pools that IIS holds on the server, so that the supported limit of 10 application pools per web server still counts **every** pool and not the rows of the section. A server that has a single pool is now read (`Get-WebAppPoolState` gives one object, not a list, and the old read took the `SyncRoot` of it). **A farm sees fewer rows in this section** (the system pools say nothing while they are started), and a pool that is stopped or missing is a failure as before. New wiki section *IIS application pools* in *Health checks*.

### Fixed

- **Event log: without the `EventLog` block, a log that cannot be read no longer shows "No error found" (#153).** The read without the block hid every error of `Get-WinEvent` (`-ErrorAction SilentlyContinue`), so an Application log that could not be read (access denied, a log that does not exist, a failure of the Event Log service) gave an empty result, and the row said that the server had no error in the last 24 hours. It now follows the rule that the block already had: only *NoMatchingEventsFound* is an empty result, and any other error gives the `Unreachable` row of that server, which never stops the run. **A farm that had such a server now sees it as unreachable instead of quiet**: it is the check saying what it could not read. The remote read is called with `-ErrorAction Stop`, so that an error that is only written on the remote side is not lost either. A server with no error keeps its "No error found" row. The wiki page *Event log* says it.

## [3.10.0] - 2026-12-15

### Added

- **IIS drift over time: a finding about something that changed in IIS now says since when (#168).** The check said that a binding was unknown or a pool was not the right one, not since when. For a finding about something that **changed**, the `Detail` now carries the date, read from the **configuration history that IIS keeps** on the server (`%SystemDrive%\inetpub\history`, a copy of the configuration each time it changes, dated with the moment that its content was last written; IIS looks for a change every 2 minutes, so a change is dated *about* that time). `UnknownBinding` and `MissingBinding` date each binding (`added about 2026-12-10 14:15`, `removed about ...`, or `not in any of the 4 IIS configurations kept since ...`), `PoolMismatch` and `PoolIdentity` say since when the pool is as it is and what it was before (the account only, never a password), `MissingSite` and `UnexpectedSite` say when the site left or came. A change that is older than the history says `since at least` the date of its oldest copy. The history is read **only on the servers that have a finding to date**, so a farm with no difference reads nothing more than before, the XML is read without any external entity or DTD, and only the sites, their bindings, the application pools and the identity of the pools are taken from it (the password attribute is never read). It is a new check name, `ConfigurationHistory`, listed in `IisDrift.Disabled`, that adds no row of its own: turning it off removes the dates and nothing else. A server whose history cannot be read (a setting of the history, or a single copy of it: a gap would let a date claim more than is known) has one `NotChecked` row without a site, and a server whose history is turned off or empty says nothing. **Who** made a change is not said: it needs the IIS configuration audit log, which is turned off by default (#187). The certificate, the authentication, the alternate access mapping URLs and the loopback settings are not dated, since the history file does not hold them. New wiki content in *IIS drift*.

- **IIS drift, batch 2: five more checks, the identity of the pool, the authentication, the certificate that covers the host name, the URLs of the alternate access mappings and the loopback check (#158).** The check compared the sites, the bindings, the pool and the certificate between the servers; it now also compares each IIS site with what SharePoint holds for its zone, and the servers with themselves. `PoolIdentity` (warning): the pool does not run as the account that SharePoint holds for the web application (the account only, never the password; the two accounts are compared by their SID, never by their names, and an account that cannot be resolved is not judged). `AuthenticationMismatch` (failure when SharePoint needs Windows authentication and IIS has it off, warning for the rest): Windows, Basic and anonymous authentication and the Windows providers (`NTLM` only when Kerberos is off); the anonymous authentication that SharePoint turns on in IIS for a claims zone is never reported. `CertificateCoverage` (failure when the certificate of a binding is not in the store, warning when its subject alternative names do not cover the host name; a wildcard covers one label). `UrlNotBound` (warning): a URL of the alternate access mappings that no binding of the site serves. `LoopbackCheck` (warning): a host name that resolves to the server itself and is in neither `BackConnectionHostNames` nor covered by `DisableLoopbackCheck = 1`, the usual cause of a 401 on a crawl; a name that cannot be resolved is never judged. The checks are on by default, read only, listed in `IisDrift.Disabled`, and an exception names a `Check` and a `Site`, a `Server` or a `Binding` (`CertificateCoverage` and `UrlNotBound` list bindings; `LoopbackCheck` is about a server). A read that fails is never an empty result or a pass: a part that could not be read (the account or the identity of a pool, the authentication, the URLs, the certificates, the loopback settings) is a `NotChecked` row that says which part and why, which cannot be turned off, and a site that matches gets a `Verified` statement for each enabled check. A Windows authentication with no provider is a difference, a certificate is looked up in the store that its binding names, and a binding with no host header is judged on the URLs that no named binding serves. New wiki content in *IIS drift*. The first run can show new lines on a farm that has manual changes or a certificate that does not cover its URL: that is what the checks are for.

- **A check that passes is counted: the web applications, Kerberos SPN, IIS drift, limits and Search crawl checks now give a `Verified` row for what they judged and found fine.** These five checks only returned what differed, so a healthy farm gave no row and no card, and the number of checks did not move when one passed. They now do what the version baseline and Office Online already did: a row with the check `Verified`, no recommendation, and a `Detail` that says what was judged, which counts as healthy in the dashboard, the email and the cockpit and is never an alert. One row for each web application and setting (`Throttling`, `ObjectCache`, `Designer`), each Kerberos name registered on the account of its application pool and on no other, each site that matches SharePoint on each server, each content source (and each type of content source within its limit), and one row for each kind of limit (the `Note` says how many objects were judged and which is the closest to its limit). A check that is turned off says nothing, something that could not be read stays a `NotChecked` row, and an object that has a finding, even one that an exception hides, never gets a `Verified` row: an exception is a deliberate difference, not a pass (#183).

- **Applications in the version baseline: declare the ones that you want judged (Notepad++, SQL Server Management Studio, Visual Studio Code, a backup agent) in the data file, with no release of SPSWeather.**
  A new product used to need code in five places, so a site could not add the application it cares about and had to wait for a release. A site now declares it in the new optional list `Products` of
  `VersionBaseline.custom.json` (or of the shipped file): a `Key`, a `Name` (the text of the `Product` column, which an exception names) and a `Detect`, how the program is recognised among the programs
  of a server (`Type` `UninstallEntry`, and a `DisplayName` that is a **regular expression that starts with `^`**, matched without regard to case). `Minimums` and `Advisories` then accept that `Key` as their
  `Product`, with the same checks and severities as the other products and **no new check name**: `BelowMinimum`, `AdvisoryNotFixed`, `Verified`, `NotChecked` and `NotInBaseline`. The `Fixed` table of a
  CVE of an application gives the fixed version for the **major version** of the installed version (`"20": "20.2.30.0"`), or `All`; the major version that is listed wins over `All`, and a major version
  that is not listed, with no `All`, is a `NotInBaseline` row, never a clean result. An application that is **not installed says nothing**, and the highest version of the entries that match is the one
  that is judged, by version and not by text. The collector reads the **list of the programs once** for each server, only when a file declares an application, and only the name and the version of each
  program leave the server: **the data file is never sent to a server**, the script that runs there stays fixed, and the match is done by SPSWeather, where it is tested. The file is edited by a site, so
  an entry that is not valid is ignored with a message and never discards the file (a key or a name that is the one of a product that SPSWeather judges by itself, a pattern that is not anchored, that has no
  letter or digit, that is not valid or that is longer than 200 characters), a pattern that takes **more than one second** to match is stopped and gives a `NotChecked` row, and an entry that names an
  application that no file declares is ignored. The two files merge by `Key`, and `SchemaVersion` stays `1`: an older SPSWeather ignores the list `Products`, and ignores with a message the entries that name an application. The
  rows of every application are in **one new section**, *Versions - Applications* (fr-FR *Versions - Applications*), told apart by the `Product` column, so that the dashboard, the email, the cockpit
  (identity: server, check, product and target) and the area map do not change for each application; a row whose product is none of the others goes to it, and a row with no product still goes to
  *Versions - Baseline and checks not done*. An exception can name an application by its name or its key, `Get-SPSWeatherVersionBaselineSetting` has a `-ConfigFolder` (and a `-DeclaredProduct`) for it,
  and `Test-SPSWeatherReadiness.ps1` says how many applications the files declare and gives a `[WARN]` for each entry that is ignored. A program installed for one user, or with no entry in the uninstall
  registry, is not seen: the wiki says so. New wiki section *Adding an application to the baseline* of the page *Version baseline*, and *Adding a product* now says that an application is not code (#176).

- **Web applications: check the settings of each web application against what Microsoft documents.** SPSWeather looked at the farm, the servers, IIS, SQL, search and the limits, but not at what an
  administrator changed on a web application: settings that are easy to change, hard to notice afterwards, and that explain problems that nothing else in the report explains (a list view that stops
  working at 5,000 items, *Access Denied* on a publishing site). SPSWeather now reads, **read-only** and once for the farm (Central Administration included), the list view threshold and its warning
  level, the object cache accounts and the user policy that each has, and the SharePoint Designer settings, and reports: a list view threshold **above the 5,000 that Microsoft documents**, or a warning
  level above the threshold (`ListViewThresholdRaised`, a warning, with the value and what Microsoft says of exceeding a threshold); object cache accounts that are **not set as Microsoft asks**
  (`ObjectCacheAccounts`, a warning): the Portal Super Reader **not set on a claims web application**, where the default account is not resolved and a publishing site gets *Access Denied*, the Super User
  and the Super Reader being the **same account**, or an account with **no user policy** (Full Control for the Super User, Full Read, or Full Control, for the Super Reader, found by the type of the role
  and not by its name, so that it does not depend on the language); and a SharePoint Designer setting that differs from the value that the configuration expects (`DesignerPolicy`, for information).
  **No Designer value is assumed**, since no Microsoft page recommends one: the check says nothing until `WebApplications.Designer` does, and Central Administration is not judged. A web application, or a part of one
  (the throttling settings, the object cache accounts, the Designer settings), that could not be read is a `NotChecked` warning that says what was not checked, never a clean result, and cannot be turned off.
  A web application that passes a check gets a `Verified` row for it. The rows are in the new section *Web applications - Settings* (fr-FR *Applications web - Paramètres*), in a **Web applications** area that the
  **Kerberos - SPNs of the web applications** section **moves to** (it was the **Kerberos** area): the heading of the card changes, not the identity of an item of the cockpit, which follows the section, the
  check and the object, so no history is lost. An optional `WebApplications` block turns checks off (`Disabled`), lists deliberate differences (`Exceptions`, by `WebApplication` and `Setting`; an exception that holds a key
  that is not known, a misspelled `WebApplication` for instance, is ignored as a whole) and gives the expected Designer values (`Designer`); `WebApplicationsStatus` in `ExclusionRules` turns the whole check off,
  `Test-SPSWeatherReadiness.ps1` reports each value that cannot be used as a `[WARN]`, and the run journal records the number of exceptions and of expected Designer values and the checks that are off, never a web
  application or an account. New wiki page *Web applications* (#166).

- **SQL Server in the version baseline: its end of support and its security updates.** The version baseline did not look at SQL Server, which holds every SharePoint database:
  a farm on a SQL Server past its extended support, or on a build without a security update, passed without a word. SPSWeather now judges **each SQL server of the farm**, in
  its own section of the *Versions & support* area (*Versions - SQL Server*), with the same checks as the other products and no new read of a server: the versions are those of the
  **instances that the SQL checks already read** in the run (`SERVERPROPERTY('ProductVersion')`), so it opens no connection and no remote session of its own. An instance that
  two aliases reach is judged once, by the name that SQL Server says, from the read that has a version (a query that failed later on the same connection does not hide it); an instance that cannot be reached is a `NotChecked` row that says why.
  An exception names an instance as `HOST\INSTANCE`: the instance name must be the same, and only the host follows the short-name rule. The baseline file gets the **end of
  support of SQL Server 2016, 2017, 2019, 2022 and 2025** (`Lifecycle`, found by the major version `SqlMajor`, with the `CuStart` of the version: the build of its first cumulative
  update) and **the security updates of December 8, 2026** for 2017, 2019, 2022 and 2025 (`Advisories`, `Product` `SqlServer`): **one entry for each update and each major
  version**, with its CVE (`Cves`, 58 to 93 of them), its KB and its **fixed build on each servicing track**. A SQL Server build is on the **GDR track** (the security fixes on the RTM
  base, `16.0.1xxx` for SQL Server 2022) or on the **CU track** (the cumulative updates, which carry their own security fixes, `16.0.4xxx`, a `CU28 + GDR` build included), told
  from the first cumulative update of the version, and it is compared with the fixed build **of its own track, never as one raw number across the tracks** (`16.0.1230.4` is under
  `16.0.4335.5` as a number, and is the fix of the GDR track). The lab SQL Server, a SQL Server 2022 RTM `16.0.1000.6` that no update ever touched, is found under the fix of the GDR
  track, with KB5136059. **Microsoft rates these monthly updates Important**, so they are judged from `MinSeverity = 'Important'` (a warning); with the default (`Critical`) they are
  neither reported nor said to be fixed. The **end of support** is judged whatever `MinSeverity` says: a SQL Server past its extended support is a `LifecycleEnded` failure (every SQL
  Server 2016 since 2026-07-14, unless an exception says that an Extended Security Update subscription covers it), and `LifecycleEnding` warns `WarnBeforeEndDays` days before. `Minimums`
  accepts `SqlServer` (a build of four components, compared with the SQL servers of that major version only), and `Exceptions` accept the product `SQL Server`, by the `Id` of the lifecycle
  entry or of the update. What the baseline cannot judge is a `NotInBaseline` warning, never silence: a major version that has no lifecycle entry, a version that has no `CuStart` (the track of
  a build is then not known) and a fixed build that is not on its track (a GDR build from the first cumulative update on, a CU build under it), which the loader also does not let switch an update off
  by a typo: a `Fixed` table whose line is not a major version followed by `.0` (`16.0`), whose track is not `GDR` or `CU`, whose build is not of that major version or whose GDR build is not under its CU build is refused. The
  entry script now judges the baseline **after the SQL checks**, and says in the transcript when every SQL check is in `ExclusionRules` and SQL Server was therefore not judged. The report, the
  short alert email, the cockpit (identity: server, check and target) and the titles in en-US and fr-FR follow the other product sections. New wiki section *SQL Server* of the page *Version baseline*,
  and its day-to-day how-to *Adding a CVE, a Public Update or a SQL Server update* (#177).

### Fixed

- **Supported limits: the note about Remote BLOB Storage now shows (#149).** The collector called `RemoteBlobStorageSettings.Enabled()`, a method that does not exist: `Enabled` is a property of `SPRemoteBlobStorageSettings` (read on a Subscription Edition farm, where the call failed and the error was swallowed, so `Rbs` stayed empty for every database). The row of a database that uses Remote BLOB Storage now says that the limit includes the external BLOBs, which are not counted, and such a database never gets a `Verified` size. A settings object that is missing, or a value that is not true or false, still gives no answer rather than `false`. The test used a mocked `Enabled()` method and passed whatever the farm did: it now has the shape of the real object, and fails with the old code.

## [3.9.0] - 2026-12-09

### Added

- **Version baseline: compare the versions that each server runs with the end of support and the fixes that Microsoft publishes.** Whether a server is too old
  changes every month, and SPSWeather could not see it: the *.NET version* row only says that .NET Framework 4.8 or later is installed, so a server without
  the fix for a critical CVE, on a Windows Server that Microsoft no longer updates, or on a SharePoint build that is no longer supported, passed without a
  word. SPSWeather now reads, **read-only** (it never installs an update), one time for each server, the Windows Server build and revision, the .NET Framework
  line (4.8 or 4.8.1) with the file version that each CVE names (`System.Web.dll` by default, set by the `File` of the advisory, which must be a plain DLL
  name and never a path), the file version of `Microsoft.SharePoint.dll` and the SharePoint Workflow Manager client, and compares them with a **version
  baseline**: the data file `Config\VersionBaseline.json`, shipped with each release and replaced by an update, completed by your own
  `Config\VersionBaseline.custom.json`, which an update never replaces and whose entries are merged by `Id` (by `Id` or Windows build for the lifecycle, by
  `Version` for the Public Updates). It holds the end of mainstream and extended support of Windows Server by Windows build (`Lifecycle`), the CVE with its
  severity and the fixed build of each line (`Advisories`, for instance .NET Framework 4.8 at 4.8.4813.0 and 4.8.1 at 4.8.9366.0 for CVE-2026-142748, with the
  KB to install by Windows build), **every Public Update** of SharePoint Server Subscription Edition (`SharePointBuilds`), whose support ends on the second
  Tuesday of the month of its release in the following year, computed and not typed, and the minimum versions (`Minimums`, the Workflow Manager client
  16.0.19127.20336, KB5002799). **Nothing is downloaded at run time**: a new CVE or a new Public Update is a line in the custom file the day it is published,
  and the builds are compared within their own line, never as one raw number. SPSWeather reports a failure for a Windows Server past the end of its extended
  support (`LifecycleEnded`), a warning that starts `WarnBeforeEndDays` days before (`LifecycleEnding`, 90 by default), a failure for a build under the fix of
  a Critical CVE and a warning for a CVE below Critical (`AdvisoryNotFixed`, only from `MinSeverity`), a failure for a SharePoint build that is no longer
  supported (`BuildOutOfSupport`) and a warning when its support ends soon (`BuildSupportEnding`), a warning for a component under its minimum
  (`BelowMinimum`, a failure when the entry says Critical), a warning when the baseline cannot judge what a server runs (`NotInBaseline`: a Windows build that
  it does not know, a .NET Framework older than 4.8, which SharePoint Server Subscription Edition does not support, a baseline with no Public Update, or a
  SharePoint build newer than the last Public Update of a baseline whose end of support has passed) and for a baseline older than `StaleAfterDays` days,
  with no valid date or dated in the future (`BaselineStale`, 60 by default). A version that could not be read, or a farm whose servers cannot be listed, gives a `NotChecked`
  warning that says what was not checked: it is never taken for a clean server, and cannot be turned off. What is **fine is said too**: a `Verified` row lists
  the servers that are in line with the baseline of its date (for instance *Windows Server 2022 is supported until 2031-10-14*), as information that never
  raises an alert, and an exception or a check that is off never says that its subject is fine. The rows have their own area, *Versions & support*, in the
  dashboard, the short alert email, the cockpit and the journal (en-US, fr-FR), with **one section for each product**: each is a line of the card with its own
  count of OK and of alerts and its own table of detail, so that the card says at a glance which product is fine and which is not (*Versions - Windows
  Server*, *Versions - SharePoint Server*, *Versions - .NET Framework*, *Versions - Workflow Manager*, and *Versions - Baseline and checks not done*, in
  French *Versions - Référentiel et contrôles non faits*, for what is about no product: the baseline file, the list of the servers of the farm that cannot be
  read, a server whose versions cannot be read, and any product that has no section yet, so that no row is ever lost). The rows of the *.NET Framework*
  section say the installed .NET version (*.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748*). The cockpit follows a
  row of a product section by its server, its check and its target (`APP1 / AdvisoryNotFixed / CVE-2026-142748`), since the section says the product, and a
  row of the last section by its server, its check, its product and its target. The products are listed in one place (`Get-SPSVersionBaselineProduct`), so
  that SQL Server (planned for 3.10.0) and, after it, applications such as Notepad++, SQL Server Management Studio or Visual Studio Code are an entry in that
  list, a section in the report and the code that reads and judges them. An optional `VersionBaseline` block turns checks off (`Disabled`), lists deliberate
  differences (`Exceptions`, by `Target`, `Product` and `Server`, for instance a Windows Server 2016 under an Extended Security Update subscription; an
  exception that holds a key that is not known, a misspelled `Server` for instance, is ignored as a whole, since it would apply to every server) and sets
  `WarnBeforeEndDays`, `StaleAfterDays` and `MinSeverity`; `VersionBaselineStatus` in `ExclusionRules` turns the whole check off, and
  `Test-SPSWeatherReadiness.ps1` reports each problem of the block and of the baseline file (missing, not valid, an entry that is ignored, older than
  `StaleAfterDays` days, dated in the future: the age is told in addition to the ignored entries) as a `[WARN]`, and skips the file when the check is
  excluded, reading `ExclusionRules` as a run does. Each entry of the baseline is read apart and checked for its product (a fixed build that would never match, such as the `10.0.20348.5900` of the
  update guide for `20348.5900`, or the key `020348`, is refused instead of switching a CVE off): one that is not valid is ignored and reported as a warning of the transcript of
  the run, not as an event, and a custom `UpdatedOn` in the future is not used. The Workflow Manager server and SQL Server are not covered yet. New wiki page
  *Version baseline* (#172).

### Changed

- **The installed .NET Framework version is in the Versions & support area.** The section *System - .NET Framework*, which gave the installed .NET Framework
  version of each server, is gone from the *System* area: the version is now said in the rows of the *Versions - .NET Framework* section of the *Versions &
  support* area (*.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748*), next to the fix for a critical CVE that the
  version baseline judges on the same servers. The old table (`SYSDOTNETVersion`) is still read in every run and is kept for the servers that the *Versions -
  .NET Framework* section says nothing about: when `VersionBaselineStatus` is in `ExclusionRules`, when the check of the CVE is turned off
  (`Disabled = @('AdvisoryNotFixed')`), when an exception hides the row of a server, or when the baseline has nothing to judge for it. A server that a row of
  the section speaks about is not in the old table, so that no server is listed twice and none is left without its version. Its title changes (*Versions - .NET Framework
  installed*, in French *Versions - .NET Framework installé*) and it moves to the *Versions & support* area, after the sections of the products. The table
  itself does not change: its data in the report (`SYSDOTNETVersion`), its columns, the history and the comparison of two runs are the same (#172).

### Fixed

- **An exception with a misspelled key hid more than it was written for.** In the `IisDrift`, `OfficeOnline` and `KerberosSpn` blocks, an exception that held a key that
  is not known (`Sevrer` for `Server`, `WebApplicaton` for `WebApplication`, for instance) was kept **without** that key, so that an exception meant for one server,
  one site or one web application applied to every one of them and hid the difference everywhere, with only a warning that nobody reads in a scheduled run. Such an
  exception is now **ignored as a whole**, and the message says so (*the exception is ignored, since without it the exception would apply more widely than written*,
  in the transcript, in Event ID 2001 and in `Test-SPSWeatherReadiness.ps1`): the difference is reported again until the key is corrected. It is the rule that the
  `VersionBaseline` block already has. An exception that holds only the known keys, `Reason` included, is unchanged. `SearchCrawl` is not concerned: its only
  narrowing key is `Source`, and an exception without it is already refused (#174).

## [3.8.0] - 2026-12-03

### Added

- **Offline documentation in the release package, for the servers without Internet access.** The servers that run SPSWeather often cannot reach the wiki
  on GitHub. The package (`SPSWeather-vX.Y.Z.zip`) now holds an HTML copy of the wiki, one page per wiki page with the menu of the wiki on each of them
  and the version of the release, in `docs\` (open `docs\index.html`), and a `README.html` next to `SPSWeather.ps1` that gives the version and opens it
  with a double click. The pages need no network (no script, no web font, no CDN; the `https://` links to GitHub only work with a connection). They are
  generated from `wiki/` when the release is built, so the wiki stays the only source. A new check (`docs.yml`) builds the pages and the package on every
  pull request that touches the wiki, and fails on a missing page, a broken link or anchor, or a resource that needs the network. The *Release process*
  wiki page says how it is built and how to build it by hand (#157).

- **Search crawl settings: check the crawl settings of the content sources against the Microsoft best practices.** The section *Search - Last Crawl*
  says OK as soon as a content source is not in error, whatever the age of its last crawl, so an index that is never refreshed, or a crawl that
  silently stopped, goes unnoticed. SPSWeather now reads, **read-only** (a content source, a schedule or a crawl is never changed), the content sources
  of the Search service application once for the farm (type, state and end of the last crawl, continuous crawl, incremental and full schedules, start
  addresses) and the URLs of the web applications, and reports a warning for a SharePoint sites source with neither continuous crawl nor an incremental
  schedule (`NoCrawlSchedule`), a warning for a last crawl older than `StaleAfterDays` days (7 by default) when no crawl is running (`StaleCrawl`, a
  **failure** for the source that holds the URLs of a web application; a source with continuous crawl is not judged, since the date of its last crawl
  does not follow the continuous crawl), a warning for more than `MaxContentSourcesPerType` sources of the same type (`TooManyContentSources`, 1 by
  default; the People source, with only `sps3://` or `sps3s://` start addresses, is left out of the count), and an information row for a source that has an
  incremental schedule and no continuous crawl (`ContinuousCrawlOff`). A configuration that cannot be read is shown as `NotChecked`, never as no problem and
  never as a failure; a farm with no Search service application adds nothing. The rows join the *Search* area of the dashboard (section *Search - Crawl
  Settings*), the short alert email, the cockpit and the journal (en-US, fr-FR). An optional `SearchCrawl` block turns checks off (`Disabled`), lists
  deliberate differences (`Exceptions`, by `Check` and `Source`) and sets `StaleAfterDays` and `MaxContentSourcesPerType`; `SearchCrawlStatus` in
  `ExclusionRules` turns the whole check off, and `Test-SPSWeatherReadiness.ps1` reports each problem of the block as a `[WARN]`. The properties of a
  content source are read in one place (`Get-SPSSearchCrawlFact`), and the names of the properties were read on a lab farm. The end date of a crawl that has
  not finished (a source that crawls for the first time) is an empty text on SharePoint, and is read as no date. New wiki page *Search crawl settings* (#161).

- **Office Online Server: check the link between SharePoint and the Office Online Server.** SharePoint opens the documents in the browser through
  an Office Online Server farm, and two things tie the farms together: the **discovery** that the Office Online Server publishes (SharePoint binds the
  file types to its applications with it) and the **proof key** that signs its requests (SharePoint checks the signature of each one). When one of
  them goes wrong the documents stop opening, and nothing in the farm tells why. SPSWeather now reads, **read-only** (nothing is changed, and no
  key leaves a server: only a fingerprint is compared), the bindings, the WOPI zone and the proof keys of SharePoint once for the farm, then asks
  for the discovery of each Office Online Server from each server that hosts the web applications (the MinRole rule of the IIS drift check, or every
  server with `AllServers`), and reports a failure when a server does not get the discovery (`DiscoveryUnreachable`, a server that cannot test is
  shown as `Unreachable`) or when the key that SharePoint holds is not the published one (`ProofKeyMismatch`, which says when SharePoint holds the
  previous key), and a warning for a WOPI zone that the Office Online Server does not answer for (`ZoneMismatch`), `AllowOAuthOverHttp` on an HTTPS zone
  (`OAuthOverHttp`) and a web application in classic mode authentication (`ClassicAuthentication`). A farm with no WOPI binding adds nothing. The
  rows have their own area in the dashboard, the short alert email, the cockpit and the journal (en-US, fr-FR). An optional `OfficeOnline` block
  turns checks off (`Disabled`), lists deliberate differences (`Exceptions`, by `Server` and `Target`) and asks for every server to test
  (`AllServers`); `OfficeOnlineStatus` in `ExclusionRules` turns the whole check off, and `Test-SPSWeatherReadiness.ps1` reports each problem of
  the block as a `[WARN]`. The proof keys are kept in an object that SharePoint does not expose, read by reflection and verified on build
  16.0.20326.20278 of SharePoint Server Subscription Edition: on a build that changes it, the check of the keys turns itself off with a warning in the
  transcript, and the others go on. New wiki page *Office Online Server* (#155).

- **Kerberos SPNs: check the SPNs of the web applications that use Kerberos.** A web application that uses Kerberos needs the SPN
  `HTTP/<host name>` on the account that runs its application pool, for each name it serves. When it is missing the clients fall back to NTLM
  without a word, on another account the authentication fails, and on two accounts Kerberos cannot work. SPSWeather now reads, **read-only** (it never
  registers or removes an SPN), from the global catalog and from a SharePoint server, who holds each name that the Kerberos zones serve (the zones
  with Kerberos not disabled and Windows authentication, the hosts of their alternate access mappings and host headers), and reports a failure for a
  name that is registered on another account only (`SpnOnOtherAccount`) or on two accounts (`SpnDuplicate`), a warning for a name that is registered on
  none (`SpnMissing`), and, for information only and never as a failure, an SPN of an account of the farm that SharePoint does not serve and that
  another account holds too (`SpnDuplicateUnused`). The accounts are told apart by their SID. A directory that cannot be read, or not for every name
  (a failed query, the limit of queries), a pool that does not run as a domain account and an account that is not in the directory give a `NotChecked`
  warning that says what was not checked: it is never taken for a farm with no problem, and cannot be turned off. A farm with no Kerberos web
  application adds nothing. The rows have their own area in the dashboard, the short alert email, the cockpit and the journal (en-US, fr-FR). An
  optional `KerberosSpn` block turns checks off (`Disabled`), lists deliberate differences (`Exceptions`, by `Spn` and `WebApplication`) and caps
  the number of queries (`MaxQueries`); `KerberosSpnStatus` in `ExclusionRules` turns the whole check off, and `Test-SPSWeatherReadiness.ps1` reports
  each problem of the block as a `[WARN]`. New wiki page *Kerberos SPNs* (#156).

### Changed

- **Office Online Server: a healthy farm is shown, and what could not be read is a row.** The Office Online Server area only appeared when something was
  wrong, so a farm that is fine could not be told from a check that was turned off, that did not run, or a farm that does not use Office Online Server.
  On a farm with WOPI bindings the area is now always there: a `Verified` row (information, no recommendation, so it counts as healthy and never raises
  an alert or appears in the short alert email) says what was judged for each Office Online Server (the servers that reached its discovery, the
  fingerprint of the key that matches, the zone that it answers for) and for the settings of SharePoint (`AllowOAuthOverHttp`, the web applications that
  use claims). It only says what a check really judged: a check that is turned off, a finding (even one that an exception drops) and a key that could not
  be compared are never said to be fine, and a key that could not be compared, or a discovery that no server reached while its check is turned off, is a
  `NotChecked` warning row when nothing else can be said for that Office Online Server. When SharePoint cannot be read, or the facts cannot be judged, a
  `NotChecked` warning row says so, besides the warning of the transcript; it cannot be turned off. A farm with no WOPI binding still adds nothing (#165).
- The reading of a remote answer (an error record that `Invoke-Command` returns as output, an answer with no result) is shared by the readers of
  the IIS drift and the Office Online Server checks (`Get-SPSRemoteAnswer`); nothing changes for the IIS drift check (#155).

## [3.7.0] - 2026-12-03

### Added

- **IIS drift: detect the manual changes made in IIS on the SharePoint servers.** All the IIS settings of a web application are stored in the
  configuration database of SharePoint, so a binding, an application pool or a site name changed directly in IIS is not known to SharePoint: it
  works at first, then diverges, or disappears when the site is provisioned again or a server is added, and it is a recurring cause of incidents
  that are hard to explain (a URL works and another does not, the authentication fails for one server name, different results from one web front
  end to another). SPSWeather now reads, on every server and **read-only** (nothing is changed in IIS, no secret and no pool identity is read), the
  sites with their state, pool, bindings and the certificate of the secure ones, and compares them with what SharePoint expects of each zone of each
  web application, Central Administration included. Seven checks: `MissingSite` and `MissingBinding` (failures), `UnknownBinding`,
  `PoolMismatch`, `UnexpectedSite` and `ServerDifference` (the certificate of a binding between the servers; warnings), and `AmbiguousBinding`
  (two started sites with the same binding, a failure; a site that SharePoint does not manage with no host header on a port that a SharePoint site
  uses with one, a warning). **MinRole is respected**: a server is expected to host a web application only when the service instance *Microsoft
  SharePoint Foundation Web Application* is online on it (Central Administration: its own instance), never according to the name of its role, so
  that a server with no site and no reason to have one is not an anomaly, and the servers are only compared with each other when they are expected.
  **On by default**, like the limits: a first run can show new lines on a farm that has manual changes. A farm with no difference adds nothing to
  the report. A new optional `IisDrift` block of the configuration turns checks off (`Disabled`) and lists the differences that are deliberate
  (`Exceptions`, by `Site`, `Server` and `Binding` written `address:port:host`; a `Binding` takes only that binding out of a row), and
  `IISDriftStatus` in `ExclusionRules` turns the whole check off. The dashboard has a new section *IIS - Drift from SharePoint* (en-US, fr-FR),
  the short alert email lists the rows under IIS, the cockpit follows a row by its server, its check and its site, and the run journal records the
  number of exceptions and the checks that are off, never a name. New public functions `Get-SPSIisDriftStatus` and `Get-SPSWeatherIisDriftSetting`;
  `Test-SPSWeatherReadiness.ps1` reports each problem of the block as a `[WARN]`; new wiki page *IIS drift* (#138).

- **Event log: name the event IDs that matter, as alerts or as warnings, with what each event reports.** The check of the Application event
  log reported every Error event of the last 24 hours as a failure, one line for each ID, with nothing to say what the event was about, so the
  sample configuration turns it off. A new optional `EventLog` block of the configuration lists the IDs to watch (`Alert`, `Warning`), the IDs to
  leave out (`Exclude`), the window (`LookbackHours`, 24 by default, up to 168) and `AlertFromCount`, the number of events of one kind from which
  an ID of `Alert` is an alert instead of a warning (1 by default, so a lone event after a restart can be a warning). When `Alert` or `Warning` is
  given, only the listed IDs are reported, **whatever the level of the event**; an ID in two lists follows the order Exclude, Alert, Warning and
  the run says so (Event ID 2001). **Without the block nothing changes**: the same read, the same rows. The check is still turned off by
  `EvtViewerStatus` in `ExclusionRules`, which the sample configuration has, and the run and the readiness check warn when IDs are listed next
  to it. Each server is asked only for the listed IDs, with a limit of 500 events, and the events are judged on the machine that runs the script,
  so no threshold reaches a server. A row says what the event reports: for the event 8313 (*EndpointFailure*) the process, the service and the
  server of the endpoint that failed, with the active and failed endpoints, read from the insertion strings of the event (not from its message,
  which follows the language of the server); for any other event the first line of its message. The dashboard shows two new columns, `Detail` and
  `LastSeen`, for these rows; the short alert email names the server and the ID, says what the event reports and how many times (en-US, fr-FR);
  the cockpit follows a finding from one run to the next (two services that fail on one server stay two items) and shows the window in hours. The
  run journal records the window, the threshold and the number of IDs of each list, never an ID. New public function
  `Get-SPSWeatherEventLogSetting`; `Get-SYSEvtAppErrors` takes the setting; `Test-SPSWeatherReadiness.ps1` reports each problem of the block as a
  `[WARN]`; new wiki page *Event log* (#151).

## [3.6.0] - 2026-11-27

### Added

- **Readiness: a warning when the scheduled task still carries the deprecated `-EnableSMTP` switch**, to prepare for 4.0.0, which
  removes it: the script would then refuse to start and the morning run would not happen, with an error that only shows in the Task
  Scheduler. `Test-SPSWeatherReadiness.ps1` has a new *Scheduled task* section that reads the task of the configuration
  (`\SharePoint\SPSWeather-<App>-<Env>`, read-only: it never registers, changes or deletes a task) and shows a `[WARN]` when its arguments
  contain `-EnableSMTP` (any case, `-EnableSMTP:$false` too; an abbreviation of the name is not looked for, as the script writes the task
  itself), with what to do: run `-Action Install` again when `SMTPEnabled` is already defined, or add `SMTPEnabled` first when it is not.
  The line is `[SKIP]`, information only and never a failure, when the task does not exist on that host, when the host is not Windows, or
  when the task cannot be read. The decision is the new public function `Get-SPSScheduledTaskSmtpCheck`, and the name of the task is built
  in one place, the new `Get-SPSWeatherTaskName`, used by the entry script and the check, so the two cannot name it differently. Nothing
  else in the output of the readiness script changes (#136).
- **The dashboard and the cockpit link to each other.** With `Dashboard.Cockpit = $true`, the header of the dashboard of each farm has an
  *Open the cockpit* link (translated: en-US, fr-FR), and the cockpit has an *Open the farm dashboard* link on the card of each farm of the
  *Executive* tab and in its detail on the *IT* tab. The links are **relative** (the file name alone, encoded): the dashboards and the page are
  written to the same folder, so they work from IIS, a file share or a local folder, and need no `Dashboard.Url`. The link of the dashboard
  is there only when the run produces the cockpit (new optional parameter `-CockpitFile` of `Export-SPSWeatherReport`, given by the entry script
  from the cockpit setting); the page links to a dashboard only when that file is in its folder (the dataset gives each farm a `dashboard` field,
  new and optional, `null` when there is none). Without `Dashboard.Cockpit` the dashboard is **byte for byte the one of 3.5.0**: the tests compare
  it, with the time of the run masked, with the SHA-256 of the page that 3.5.0 produces. If the page could not be written in a run (Event ID 3002),
  the dashboards keep their link to the page of the previous run (#141).
- **Supported limits of SharePoint.** Each run now compares the farm with the limits that Microsoft supports and reports the ones that
  are reached, in a new area *Capacity & limits* (section `SPSLimitStatus`, translated: en-US, fr-FR): the data size of each content
  database (warning from 150 GB, failure above 200 GB; the log is not counted), the site collections per content database (5000 / 10000),
  the content databases per farm (375 / 500), the web applications per farm (15 / 20), the managed paths (15 / 20 per web
  application and for host-named site collections), the memory of each Distributed Cache host (failure above 16 GB), the application
  pools per web server (a warning above 10) and the fixed limits of the search topology (a failure when one is exceeded). The check is
  **read-only and active by default**; a farm below every threshold adds **no row**, so its report is the one of before. **A farm that
  is already above a threshold gets a new alert at its first run** (a content database of 180 GB is a warning): that is the check
  working, and the thresholds and exceptions below are there to adapt it. The size of a database is the used size of its data, read
  **only for a database whose allocated size already reaches the warning threshold** (`FILEPROPERTY(name, 'SpaceUsed')`, integrated
  security, a read-only query); otherwise the allocated size of the data files, an upper bound, from the SQL section; the row says
  which one it used. The size does not count the external BLOBs of Remote BLOB Storage, which SQL Server cannot see, and the note that
  should say so on such a database **does not show yet** (#149).
  New optional `Limits` block of the configuration: a `Warning` and a `Failure` for each check (a number of 0 or more, `$null` for none;
  an unusable value is reported, Event ID 2001, and the default is used), `Disabled` to turn checks off, and `Exceptions` for one object
  (a different threshold or `Exempt = $true`, with a `Reason` shown in the row), for instance a document archive supported up to 4 TB;
  `LimitStatus` in `ExclusionRules` turns every limit check off. The thresholds join the settings recorded by each run and shown by the
  cockpit (`Limits.<Check>.Warning|Failure`, `Limits.<Check>` for a check that is off, `Limits.Exceptions` for the number of valid exceptions);
  the name of an object is never recorded. The reads of the used size have a time budget of two minutes for all the databases, and a size is
  always the one of the database on its own SQL server.
  `Test-SPSWeatherReadiness.ps1` reports an unusable value of the block as a `[WARN]`. New public functions `Get-SPSLimitStatus` and
  `Get-SPSWeatherLimitSetting`; new wiki page *Limits* (#137).

### Changed

- The wiki *Usage* and *Configuration* pages say that the `-EnableSmtp` switch is removed in 4.0.0 and how to get ready (#136).

### Fixed

- **The wiki and the README showed `-Install` and `-Uninstall` as switches of `SPSWeather.ps1`, which has `-Action Install|Uninstall|Default`.**
  Someone who copied the installation command of the wiki got a parameter error at the first step. The pages *Usage*, *Getting Started*
  and *Configuration* now show `-Action Install -InstallAccount (Get-Credential)` and `-Action Uninstall`, with a row for `-Action` in the
  parameter table. A test reads the parameters of the script and fails when a page of the wiki or the README shows a parameter that the
  script does not have, so the two cannot drift again (#145).
- **The scheduled task registered by `-Action Install` could not find a relative `-ConfigFile`, and split a path that holds a space.** The
  task has no working directory, and its arguments were written as they were typed and without quotation marks: with
  `-ConfigFile 'Config\contoso-PROD.psd1'` the run of 06:00 stopped with `Missing ...`, and a script folder such as `D:\My Scripts\SPSWeather`
  became several arguments. `-Action Install` now writes the **full path** of the configuration file (`Convert-Path`, which also stops
  the installation when the file does not exist) and registers the arguments in the `-File` form, with the script and the configuration
  file between double quotation marks: `-ExecutionPolicy Bypass -File "D:\SCRIPT\SPSWeather\SPSWeather.ps1" -ConfigFile "D:\SCRIPT\SPSWeather\Config\contoso-PROD.psd1"`.
  The arguments are built in one place, the new public function `Get-SPSWeatherTaskArgument`, and a test starts them for real with Windows
  PowerShell 5.1 from a folder with spaces. A task registered by an earlier version keeps working as it was and gets the new arguments the
  next time `-Action Install` runs; the readiness check reads both forms. The wiki no longer asks for an absolute path or for a folder
  without space (#147).

### Documentation

- *Prerequisites* has a new section on **the service account**: the maintainer uses the SharePoint farm account and suggests it, with the
  rights that SPSWeather needs on the run server, on each farm server, on SQL Server and on the dashboard folder, and a reminder to check them
  against one's own farm, since SharePoint grants the farm account part of them only (Microsoft's description of the account is linked). It
  also lists **what the script changes on the run server** (the High Performance power plan at every elevated run, the Event Log source, and
  with `-Action Install` the scheduled task, the secret and the CredSSP client). The scheduled task table of *Usage* shows the real
  task: its account, its trigger and its arguments (#145).

## [3.5.0] - 2026-11-26

### Added

- **Cockpit page**: new public function `Export-SPSWeatherCockpit` writes the multi-farm page of an environment as **one
  self-contained HTML file** (style, script, data and strings inside, nothing loaded from outside, nothing collected from
  the farms), built from the snapshots, the run journal and the settings that the runs leave in `Results`. Tabs:
  Executive (health, days without failure, open attention items, collection, farms, trend, weather, items that need
  attention), IT (causes grouped, farms by section, stability, detail per farm), Data quality, Collection tracking (run
  journal) and Settings & method (settings in effect and their changes, how the figures are computed). The period, the
  language, the theme and the tab are kept in the URL (`#tab=it&p=14&lang=fr-FR&theme=dark`); the page is responsive
  from 390 px, keyboard accessible and follows the light or dark system setting. Every label comes from the resource
  files (new `Cockpit...` keys in en-US and fr-FR) and the page holds every shipped language. Every value that comes from
  the farms is HTML-escaped, and the embedded JSON cannot close the script element. A red banner replaces a blank page
  when the script fails. The file is replaced in one step. The run produces it when `Dashboard.Cockpit` is `$true` (next entry). New wiki page
  *Cockpit page* (#109).
- **Cockpit page, produced by the run (opt-in)**: new optional key `Dashboard.Cockpit` (a boolean, `$false` by default). When it is `$true` the run writes
  `<App>-<Env>-cockpit.html` into `Dashboard.OutputPath` (`Results` when it is empty), at the end of the run: after the emails, so it never delays an
  alert, and after the run journal, so it shows the run that has just finished. With the key absent or `$false` a run writes exactly what it wrote
  before, and the consolidated email is byte for byte the one of 3.4.1 (the tests compare it with the body that 3.4.1 produces). With
  `EmailMode = 'Consolidated'` and a `Dashboard.Url`, the consolidated email gets an *Open the cockpit* button (new `OpenCockpit` string in en-US and
  fr-FR, `-CockpitUrl` parameter of `ConvertTo-SPSWeatherConsolidatedEmail`); without `Url` there is no button. The key is read in one place, the new
  public function `Resolve-SPSCockpitSetting`: only `$true`, `$false` and their text forms are accepted, any other value (`'maybe'`, a number, `$null`) is
  reported (transcript, Event ID 2001, readiness `[WARN]`) and the page is not produced; a value is never cast, since the text `'false'` would become
  `$true`. A failure to write the page (a share that is down, a folder that refuses the file) is written in the transcript and recorded in the Event
  Log with the new ID **3002**; the run goes on. `Test-SPSWeatherReadiness.ps1` reports the key, the page it will write, whether the folder accepts a file
  (a small temporary file written and removed at once, a folder that lets a file be created but not removed is a warning; a relative folder is made
  absolute the way the run does; a folder that does not exist yet is judged by its nearest existing parent and is not created, and
  a path that goes through a file is reported) and the address of the button. `New-SPSDashboardSite.ps1` documents that the same folder serves the
  page, and prints its address. Example configuration and wiki (*Configuration*, *Dashboard*, *Usage*, *Health Checks*, *Cockpit page*) updated (#111).
- **Insight sentences on the cockpit page**: the four cards of the Executive tab and the weather card now say what their figure
  means, with fixed rules on the data (no external service, the same data always gives the same text): the change of health against the
  average of the previous period and the section where most failures are, the last day without failure, the cause shared by most open
  items or else the oldest item, the farm that was unreachable, and since when a farm has failed at every snapshot. When a list is capped
  the page claims no share and no common cause. The sentences are `CockpitInsight...` resource strings in en-US and fr-FR. The dataset gives each farm
  `failingSince` and `failingSinceIsLowerBound`, read from every snapshot, so a clean snapshot in the morning breaks the streak even when the
  last snapshot of the day has failures; the age of the oldest item is counted to the latest snapshot of its own farm; and an unreachable run
  next to a snapshot is told (#110).
- **Run journal**: every run now appends one record to `Results\<App>-<Env>.runs.json` (new public function
  `Add-SPSWeatherRunJournalEntry`, private reader `Read-SPSWeatherRunJournal`): start time, duration, script version,
  display language, email mode, the outcome of the email (`sent`, `preview`, `disabled`, `failed`, `none`) and, for
  each configured farm, whether it was collected or unreachable with its counts of checks. A farm that cannot be
  reached leaves no JSON snapshot, so this journal is the only trace of it over time; the multi-farm cockpit page
  reads it. Nothing new is collected from the farms. The name has a dot (`.runs.json`) so that it
  can never be the name of the snapshot of a farm, which only holds letters, digits, `_` and `-`. The file is written
  through a temporary file that replaces the journal (a crash never truncates it), is pruned with
  `JsonHistoryRetentionDays` (0 keeps every record) and never holds more than 1000 records. Two overlapping runs
  of the same environment (a manual run next to the scheduled task) are serialized with an exclusive lock on
  `<name>.lock`, a small empty file that stays next to the journal, so neither loses its record; a run that cannot
  get the lock within 20 seconds gives up with a warning. A journal that cannot be read (not valid JSON, `runs` is not
  a list, newer schema) is kept aside as `<name>.corrupt` and a new one starts; fields of the journal that this
  version does not know are kept when it is rewritten. A journal that cannot be written only produces a warning,
  never a failed run (#107).
- **Settings in effect, recorded for each run.** The run journal now stores, in the `settings` of each record, the
  name of the configuration file (no folder), the value of each threshold (`SQLDiskFreeThresholdPercent`,
  `SQLBackupMaxAgeDays`, `JsonHistoryRetentionDays`, `EmailMaxItemsPerArea`, `LogRetentionDays`) with its source
  (`config`, or `default` when the file does not set it, plus `invalid` when it held a value that could not be used)
  and the names listed in `ExclusionRules`. Nothing else of the configuration is recorded (no server, address,
  credential key, URL or path): the new function `Get-SPSWeatherRunSetting` builds the record from a fixed list of keys,
  and records the exclusions that the run really applies, asking the value of `ExclusionRules` the same question as the entry script does (`Contains('Name')`), so the record and the run agree whatever the form of the value; a typo, a server name or a path typed there excludes nothing and is not recorded. A journal written before this change is
  still valid. The multi-farm cockpit shows these values in its *Settings* tab (#117).
- The footer of the per-farm dashboard says which configuration file the run used and which SQL thresholds it
  applied (`SQL backup max age`, `SQL free space minimum`), with `(default)` next to a value that the file does not
  set, so that an alert that looks wrong can be explained at once. Translated (`en-US`, `fr-FR`) (#117).
- **The dataset of the multi-farm cockpit page** (private function `Get-SPSWeatherCockpitData`; the cockpit
  page shows it). It reads, read-only, the archived snapshots of every farm, the snapshot of
  the last run and the run journal, and builds one structure (`schemaVersion` 1) with: the days (one per calendar
  day, with the weekends), for each farm and day the OK / warning / failure counts of the last snapshot of that
  day, the weather and the number of runs and of unreachable runs, what needs attention in the last snapshot of each
  farm with **since when** (the day of the first snapshot of the unbroken series of snapshots, every usable
  snapshot counting, so an item that was fixed and came back the same day starts again; and whether that is only a lower
  bound), the run journal and the **settings in effect** with what changed between two records, and a reserved empty
  `kpi` section for the nightly activity run planned for 4.0.0. The periods offered (7, 14, 30 and 60 days) are
  limited by `JsonHistoryRetentionDays`, which is not changed and deletes nothing. A snapshot that is missing, empty
  or not valid JSON is skipped with a warning (and listed), a journal that cannot be read is ignored: the dataset can
  never make a run fail; at most 400 snapshots are read for a farm (the most recent ones, flagged and reported), and
  only the files of the application and the environment are read from a farm folder that environments share (#108).
- Three private helpers shared by the dashboard and the page, so that they cannot disagree:
  `Get-SPSWeatherSnapshotSummary` (the counting of a snapshot, with the list of items that need attention),
  `Get-SPSWeatherWeatherKey` (the weather rule) and `Get-SPSWeatherItemIdentity` (how an item is recognised from one
  run to the next although its figures change, and the cause it is grouped under) (#108).

### Changed

- `Resolve-SPSSmtpSetting` also returns `SendRequested`: sending was asked for, even when a missing relay setting
  turned `Send` off. The run journal uses it to record `failed` (an email was expected and none went out) instead of
  `disabled` (#107).
- The thresholds are now resolved in one place, `Get-SPSWeatherRunSetting`, instead of one inline expression per
  key in the entry script, so the values a run uses and the values its journal shows cannot drift apart. With a
  valid configuration nothing changes. A value that is not a whole number of 0 or more (`abc`, a blank, `-1`) used to
  give an undefined result (an error, or a threshold of 0 that flagged everything): it is now reported (transcript,
  Event ID 2001) and the default is used. `EmailMaxItemsPerArea` keeps its rule that a negative number counts as 0 (#117).
- `Get-SPSWeatherHistory` (the bars of the dashboard) now counts with `Get-SPSWeatherSnapshotSummary`, the same
  function as the multi-farm page. The numbers are the same as before (#108).
- The README and the wiki home page now send the users of SharePoint Server 2016 and 2019 to
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1), the release of the `support/2.x` line, instead of
  v2.3.7. It is built from 3.4.1 with the support for 2016 and 2019 restored, it carries the fix of #126 (the Failed timer jobs
  check reports again), and it is not marked as the latest release (#124, #132).

### Fixed

- **The history of a farm is no longer shared between environments.** The archive folder of a farm
  (`Results\history\<Farm>\`) is shared by the environments of an installation that name a farm the same (`CONTENT` in a
  `PROD` and a `QUAL` configuration), and only the file name carries the application and the environment. The bars of the
  dashboard showed the runs of every environment as their own, and the retention of one environment (`JsonHistoryRetentionDays`)
  deleted the archives of the others. The retention now only removes the archives of its own file (the files whose name starts
  with `<App>-<Env>-<Farm>-`), and `Get-SPSWeatherHistory` has an optional `-NamePrefix` that the entry script uses to read
  only the runs of its own application and environment. Without the parameter the reader reads every file of the folder, as
  before. Archives of another environment that were already deleted by a retention are gone; nothing else changes (#120).
- **The Failed timer jobs check reports in a real run again, and the collectors keep their default values.** A collector
  handed its parameters to the remote script block as they were written by the caller, so a parameter that was left out and
  kept its default (`-LookbackHours 24`, `-FailureThresholdPercent 5`, `-Farm 'SPS'`) reached the block empty. The entry
  script calls `Get-SPSFailedTimerJob` with only `-Server`, `-InstallAccount` and `-Farm`: the look-back window was zero hours,
  no run was ever inside it, and the check returned no row, so a timer job that failed was never reported. The collectors
  that read a farm label now hand the block the value they resolved (`Get-SPSFailedTimerJob` also hands the look-back and the
  threshold). The farm label of the other eleven collectors was already written by the entry script, so only the Failed timer
  jobs result changes: a job that failed more often than the threshold over the last 24 hours now appears in the dashboard
  and in the alerts of the email, which it did not before. `Get-SPSSqlStatus` already read its defaults safely and is
  unchanged. The defect has been there since 2.0.0; the 2.x line has the same fix in 2.4.1 (#126, #132).

## [3.4.1] - 2026-11-26

### Added

- Issue template **Translation Request** (`.github/ISSUE_TEMPLATE/5_translation_request.yml`): asks for the
  culture name, how the requester can help (review as a native speaker, translate the file) and the
  SharePoint terminology to align on, with the new `localization` label. The wiki page *Localization* explains how to
  ask for a language and what a reviewer looks at (#98).

### Changed

- Tests only, no change to the shipped module: the language tests no longer assume which languages are
  shipped. The language that stands for an unavailable one is `qaa-QM` (the ISO 639 range reserved for
  private use, so it can never be shipped), the list of available languages is read from the folders on
  disk, and new tests prove that a new language is picked up as soon as its folder exists (by name, by
  language, by region and with `auto`) and rendered by the dashboard and the email, without any other change (#98).

### Fixed

- Dashboard: the **View detail →** link of an area card now opens the matching section. It jumped to the section
  but left it collapsed, because a fragment link only reveals a `<details>` that *contains* its target, never the
  `<details>` that *is* the target, and the page had no script to open it (since 3.1.0). A small script now opens
  the targeted section when a card link is clicked (also a second time, after the user closed it) and when the page is
  opened with a `#d-<Section>` fragment (a link pasted in a mail or a chat). *Expand all* and *Collapse all* are
  unchanged (#114).

## [3.4.0] - 2026-11-25

### Added

- **New check: every Timer service instance of the farm must be `Online`.** One row per instance of
  `(Get-SPFarm).TimerService.Instances`; any status other than `Online` is a failure, because a single
  instance in another state breaks the communication between the servers, which notably blocks the
  deployment of a WSP. A farm that returns no instance, or a query that fails, is reported as a failure
  (`No instance` / `Unreachable`), never as healthy. The section *Timer Service - Instances* is shown in
  the *Timer Jobs* card of the dashboard and under *Timer Jobs* in the alert emails (per-farm and
  consolidated). The check is read-only (it never changes the status of an instance), enabled by
  default and disabled with the new `ExclusionRules` value `TimerServiceStatus`. New exported function
  `Get-SPSTimerServiceStatus`; labels in the resource files (`en-US`, `fr-FR`) (#103).
- **One consolidated email for all the farms** of an environment. The new optional key `EmailMode`
  of the environment configuration is `PerFarm` (default, one short email per farm, unchanged) or
  `Consolidated`: a single email with the totals of checks across the farms on top, then one card per
  farm (worst first) with its status, health bar, counts, the three areas that need the most attention
  and a button to its dashboard. A farm that cannot be reached gets an `UNREACHABLE` card instead of
  being left out of the report. The subject is `[ALERT] <App>/<Env> - 3 farms (1 ALERT, 1 WARN, 1 OK) - SPSWeather`
  (the tag is the worst status, an unreachable farm counting as `ALERT`; English like the per-farm
  email, so inbox rules keep working) and the priority is High when a farm is in alert or unreachable.
  The dashboards, the history and the JSON snapshots are unchanged; `SMTPPreview` writes
  `Results\<App>-<Env>-mail.html`. An invalid `EmailMode` is reported (transcript, Event ID 2001,
  readiness `[WARN]`) and treated as `PerFarm`. New exported function
  `ConvertTo-SPSWeatherConsolidatedEmail`; the labels are in the resource files (`en-US`, `fr-FR`) (#101).
- Localization of the dashboard and of the alert email, with a French (`fr-FR`) translation.
  The labels live in resource files, one per culture (`<module>\<culture>\SPSWeather.Common.Strings.psd1`),
  and the new `Language` key of the environment configuration (`en-US` by default, `fr-FR`, or
  `auto`) selects the language. A culture missing a translation shows the English text, and an
  unavailable language falls back to English with a warning (transcript, Event Log ID 2001,
  readiness `[WARN]`). With the default language the output is byte-identical to the previous
  version. Only the display is translated: the values of the checks, the detail-table column headers,
  the email subject tags `[ALERT]`/`[WARN]`/`[OK]` and the Event Log messages stay in English, because
  the severity model, the history and existing mail rules rely on them. New exported function
  `Resolve-SPSWeatherLanguage`; `-Language` on `Export-SPSWeatherReport` and
  `ConvertTo-SPSWeatherEmailBody`. See the wiki page *Localization* (#96).
- A translation file is validated before use (`Culture` equal to its folder, placeholders that exist
  in the English text, no stray brace). A defective file, a value that is not text, or a label that
  cannot be formatted never stops a report: the English text is shown and the reason is reported
  like any unavailable language (#96).

### Fixed

- The history title of the dashboard said `last 1 runs` on the first run; it now reads `last run`
  (singular and plural are separate labels). The dates under the history bars follow the language
  (`dd/MM` in French) and no longer depend on the culture of the host (#96).

## [3.3.0] - 2026-11-15

### Added

- Email settings in the environment configuration: `SMTPEnabled` (`$true`/`$false`) decides
  whether the alert email is sent, and `SMTPPreview` writes the email body to
  `Results\<App>-<Env>-<Farm>-mail.html` (overwritten at each run, before any send attempt) so
  it can be reviewed without an SMTP relay. The two keys are independent. The decision is
  taken by the new `Resolve-SPSSmtpSetting` function: non-boolean values are reported and
  treated as disabled, and sending is skipped with a clear warning when `SMTPToAddress`,
  `SMTPFromAddress` or `SMTPServer` is missing or empty. These warnings are shown in the
  transcript and recorded in the `SPSWeather` Event Log (ID 2001), so an unattended run that
  stops sending the email leaves a trace (#93).

### Changed

- `-EnableSmtp` is **deprecated** and will be removed in 4.0.0. While `SMTPEnabled` is not
  defined in the configuration it still sends the email (with a deprecation warning), so
  existing configurations and scheduled tasks keep working; when `SMTPEnabled` is defined,
  the configuration takes precedence and the switch is ignored. `-Action Install` registers
  the scheduled task without the switch only when the configuration defines `SMTPEnabled`;
  otherwise it keeps `-EnableSMTP` and warns to add the key and run `-Install` again (#93).
- `Test-SPSWeatherReadiness.ps1` validates `SMTPEnabled`/`SMTPPreview` as booleans and no
  longer requires `SMTPToAddress`, `SMTPFromAddress` and `SMTPServer` when
  `SMTPEnabled = $false` (a lab without a relay can pass the pre-flight) (#93).

## [3.2.0] - 2026-11-13

### Changed

- The short alert email now lists at most 10 items per area (`-MaxItemsPerArea` on
  `ConvertTo-SPSWeatherEmailBody`, `EmailMaxItemsPerArea` in the environment config; `0`
  lists everything, as before). Failures are listed before warnings, the remainder is
  summarized as "+ N more (X failures, Y warnings)", and every counter (KPI strip, intro,
  area header, subject, outcome) still counts all items. The dashboard keeps the full
  list (#88).
- Test suite restructured to the house standard: the monolithic
  `SPSWeather.Common.Tests.ps1` is split into one `<Function>.Tests.ps1` per function
  (mirroring the Public/Private split) with broader mock-based coverage of the
  collectors, `Resolve-SPSSqlAlias`, `Set-SPSCredSSPClient`, `Get-SPSWeatherHistory`,
  `Get-SPSWeatherRowSeverity` and `New-SPSDashboardSite`. Tests only, no change to
  shipped module behavior (#68).
- CI: the Pester workflow gains a `test-ps51` job running the suite under Windows
  PowerShell 5.1 (the production runtime), PSScriptAnalyzer now analyzes `./src -Recurse`
  (including `New-SPSDashboardSite.ps1`), and the Windows-only test guards no longer rely on
  `$IsWindows` (undefined on 5.1) (#68).

### Fixed

- SQL alias mapping: the declared-vs-discovered check now also compares the real server an
  alias resolves to, not only the alias name. Declaring the real SQL server in
  `Farms[].SqlServers` while SharePoint reaches it through cliconfg aliases no longer
  produces the contradictory "used by SharePoint but not declared in config" /
  "declared in config but not used by any database" notes; the declared server is shown as
  used through its aliases. Host names are compared case-insensitively on the short name,
  and a named instance must still match exactly, including for named-pipe aliases
  (`\\SQL1\pipe\MSSQL$SP\sql\query` is `SQL1\SP`) (#86).
- An unreachable server is now counted as a failure in the Event Log errors section too:
  the fallback row of `Get-SYSEvtAppErrors` hard-coded `Severity = 'Warning'`, which the
  shared severity model reads before `IsInfo`, so it only raised a warning while the six
  other per-server collectors raised a failure (#90).

## [3.1.0] - 2026-11-13

### Added

- New cards dashboard: `Export-SPSWeatherReport` now renders a modern per-farm
  dashboard (overall-health donut, 30-run history bar chart with trend arrows,
  functional-area cards (up to nine) with collapsible detail tables) in place of the
  legacy table report. One `<App>-<Env>-<Farm>-dashboard.html` per farm, meant
  to be hosted on an IIS site like SPSUpdate (#62).
- `ConvertTo-SPSWeatherEmailBody`: short, Outlook-safe alert email that lists
  only the items needing attention, grouped by area, with a KPI strip and a CTA
  button linking to the hosted dashboard (#63).
- `New-SPSDashboardSite.ps1`: standalone, idempotent, `-WhatIf`-aware helper that
  provisions the IIS hosting target (folder + SMB share + NTFS + static-file
  `web.config` + dedicated site or sub-application) for the dashboard (#64).
- `Get-SPSWeatherHistory`: builds the Ok/Warn/Fail history series for the dashboard
  chart from the per-farm JSON snapshots (#62). It is exported by the module so the entry
  script can call it (#77).
- Config: new `Dashboard = @{ OutputPath; Url }` block — `OutputPath` is where the
  per-farm HTML is written (fallback `Results\`), `Url` is the public IIS base used
  to build the email CTA link (#64).
- `Set-SPSCredSSPClient`: enables the CredSSP **client** role and fresh-credentials
  delegation (scoped to the farm FQDNs) so SPSWeather can run from a non-SharePoint
  host (e.g. an orchestration/PULL server). Called automatically by `-Action Install`,
  deriving the targets from `Farms[].Server` + `Domain`; the CredSSP server role stays
  owned by DSC on the farms. Idempotent, `-WhatIf`-aware, Windows-only (#67). It now
  detects a pre-existing (possibly GPO-enforced) delegation policy and appends only its
  SPNs without overwriting the policy switches (#73).
- A single shared severity model (`Get-SPSWeatherRowSeverity`) used by the dashboard,
  the email, the history chart and the per-farm outcome, so unreachable servers and
  advisory SQL/alias recommendations are classified consistently (#72).
- `Invoke-SPSCommand` gained an opt-in `-AllowFallback` switch: when CredSSP cannot be
  established it falls back to a Negotiate session with a clear warning, and reports an
  aggregated error listing every attempted method when all fail (#74).

### Fixed

- `Start-Transcript` no longer fails on a fresh host: the `Logs\` folder is created
  before transcription starts (previously only `Results\` and `Config\` were
  initialized, and after `Start-Transcript`) (#66).
- The per-farm block no longer called `Export-SPSWeatherReport` with removed
  `-Summary`/`-Trend` parameters, and the broad `Trap { Continue }` that hid such
  failures is replaced by a per-farm `try/catch`. Only farms actually reached are
  rendered (an unreachable farm is no longer published/emailed as healthy), the history
  chart requests 29 past runs (not the day-based retention value), and the per-farm
  outcome/subject derives from the shared severity counts (#71).
- Dashboard Expand/Collapse controls are real `<button>` elements (keyboard-focusable),
  and `New-SPSDashboardSite.ps1` normalizes the existing-share path before comparing (#75).
- `New-SPSDashboardSite.ps1` can host the dashboard as an IIS **virtual directory**
  (`-AsVirtualDirectory`) under an existing site, served by the parent application pool
  like static content. A nested IIS *application* under a pull-server site returns HTTP
  403.18 for the static dashboard; the virtual directory (SPSUpdate's model) avoids it (#76).
- `Get-SPSWeatherHistory` is now exported (and the leftover private copy removed), so the
  entry script can build the dashboard history series instead of failing with "term not
  recognized" (#77).
- The dashboard donut/KPI now counts only actual checks toward OK (excluding pure
  info-only rows such as reboot time and .NET version), so its OK total matches the short
  email KPI and the report Summary for the same run. Info-only section cards show "N info"
  instead of "N OK", and the email alert lines carry a meaningful detail per section
  (upgrade status/build, SQL recommendation/state, certificate expiry, free disk %, ...) (#80).
  The history chart aggregation applies the same "actual check" rule, so a run keeps the
  same OK total once it moves from the current bar into history; the email alert-line
  detail fields use each collector's real property names (failed timer job server and
  title, solution operation result, availability-group detail, disk status, ...); free
  disk percentages (system and SQL volumes) are rendered with a `%` unit using the invariant
  culture, and an info-only run no longer draws a fully red history bar (#80, #81).
- SQL alias mapping rows are classified as Info/OK again (not Warning): the shared severity
  model only treats a genuine `Recommendation` as an advisory, while a descriptive `Note`
  (the alias discovered-vs-declared metadata) no longer raises a warning (#82).
- `-Action Install` now extends the CredSSP client delegation beyond the farm entry
  point: it enumerates each farm's member servers remotely through the entry point and
  delegates fresh credentials to all of them, so the per-server system collectors
  (which open a CredSSP session to every member) are no longer refused. Enumeration
  failures degrade gracefully, keeping the entry-point delegation (#78).

### Changed

- The entry script now produces one dashboard and one short email per farm
  (Opt.1): the aggregate report is sliced by farm, and each farm gets its own
  dashboard file, JSON snapshot, history folder and alert email (#65).

### Removed

- `Join-HtmlBodyFromPSo` and the private `Join-HtmlTable` helper (the legacy
  full-table HTML report) are replaced by the dashboard and the short email (#63).

## [3.0.0] - 2026-08-25

### Removed

- **BREAKING**: dropped SharePoint Server 2016 and 2019 support. Both reached
  end of support on 14 July 2026; only Subscription Edition remains a
  supported on-premises SharePoint release, and SPSWeather now targets it
  exclusively (#60).
- Removed the `Microsoft.SharePoint.PowerShell` PSSnapin loader path from
  `Import-SPSSharePointCommand` and from `Invoke-SPSCommand`'s remote
  baseScript. SPSWeather now always loads the `SharePointServer` module.
- Removed the AppFabric branch of `Get-AppFabricStatus` (`Use-CacheCluster` /
  `Get-CacheHost` / `Get-AFCacheHostConfiguration`); only the SE cluster path
  (`Get-SPCacheClusterInfo` + local `Use-SPCacheCluster` +
  `Get-SPCacheHostConfig`) remains.

### Changed

- `Get-SPSInstalledProductVersion` is now a plain "SharePoint installed?"
  check; the 2013/2016/2019 vs Subscription Edition build heuristic is gone.
- Documentation (`README.md`, `wiki/Home.md`, `wiki/Usage.md`) states the
  Subscription Edition requirement and points 2016/2019 customers at the
  previous major release (v2.3.7).

### Migration

Customers still running SharePoint Server 2016 or 2019 must stay on
**SPSWeather v2.3.7** and are encouraged to migrate their farm to
Subscription Edition. Upgrading a farm to SPSWeather 3.0.0 requires no
config change: the `SharePointServer` module is already loaded by
Subscription Edition's built-in module auto-loading.

## [2.3.7] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) builds the per-cache-host CredSSP target
  as `<short>.<suffix>` (suffix derived from the farm entry FQDN), mirroring
  the per-server SYS fix. Previously the call used the short name; on VMs
  where DNS resolves to the short form, Kerberos failed silently
  (`0x80090322`), the inner `Get-SPCacheHostConfig` was never reached and the
  row fell back to the SE tier label. The Size column now shows the real
  value in MB (e.g. `2048`) (#55).

## [2.3.6] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) now reports the real cache Size in MB
  (e.g. '2048 MB') and the actual CachePort. `Get-SPCacheHostConfig` only
  returns its full payload when executed locally on the cache host after
  `Use-SPCacheCluster`; the function now does exactly that, opening a
  CredSSP session per cache host and calling `Get-SPCacheHostConfig
  -HostName $env:COMPUTERNAME` from inside. When the local lookup still
  fails, the row falls back to the SE cluster tier (Small/Medium/Large)
  suffixed ' (tier)'. The 2016/2019 (AppFabric) branch is unchanged
  (#51, #53).

## [2.3.6] - 2026-06-29

### Fixed

- Distributed Cache: the email body header for the cache size column is now
  'Size' (it was 'Size (MB)' but the value was the SE sizing tier - Small /
  Medium / Large - when Get-SPCacheHostConfig is null). The fallback value
  is now displayed as 'Small (tier)' / 'Medium (tier)' / ... to make clear
  it is not a raw MB number (#53).

## [2.3.5] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) no longer reports a phantom 'Microsoft'
  cache host: v2.3.4 iterated `(Get-SPCacheClusterHealth).Hosts`, which is a
  collection of HostInfo objects whose `ToString()` starts with
  `Microsoft.SharePoint.Internal.Caching...`, yielding 'Microsoft' as a fake
  short name and pushing the real DC host into the 'Not a cache host' list.
  Iteration is back on `SPDistributedCacheServiceInstance` (Server.Address is
  the correct short name); `Get-SPCacheClusterInfo.Size` is still used for
  the cluster Size (#51).

## [2.3.4] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) now uses `Get-SPCacheClusterHealth.Hosts`
  (canonical FQDN list) and `Get-SPCacheClusterInfo.Size` as the source of
  truth, instead of relying on `Get-SPCacheHostConfig` which returns null on
  several SE builds. Port/Size/ServiceName/CacheStatus degrade gracefully to
  the SP DC defaults (22233, AppFabricCachingService, Up when the SP service
  instance is Online) when `Get-SPCacheHostConfig` cannot resolve the host.
  Removes the dead AppFabric fallback added in 2.3.3 (those cmdlets are not
  present on SE) (#49).

## [2.3.3] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) falls back to the historical AppFabric
  cmdlets (`Use-CacheCluster` + `Get-CacheHost` + `Get-AFCacheHostConfiguration`)
  when `Get-SPCacheHostConfig` returns null on Subscription Edition. Port / Size
  / ServiceName / CacheStatus are now populated on hosts where the SE-native
  cmdlet cannot resolve the host name (#47).

## [2.3.2] - 2026-06-29

### Fixed

- `Get-AppFabricStatus` (SE branch) iterates Distributed Cache hosts via
  `Get-SPServiceInstance` (filtered on `SPDistributedCacheServiceInstance`) and
  uses the instance's `Server.Address`, falling back to the short name when the
  cluster stores a different form. This fixes the missing Port / Size /
  ServiceName / CacheStatus on the actual DC host (typically a WFE) on
  SharePoint Subscription Edition (#45).

### Changed

- Farm servers that are not part of the Distributed Cache cluster are now
  reported as 'Not a cache host' (informational, `IsInfo = $true`) instead of
  a red 'SPService Not Found' alert, since hosting Distributed Cache on a
  subset of servers (often a single WFE) is a legitimate topology (#45).

## [2.3.1] - 2026-06-29

### Fixed

- `Clear-SPSLog` no longer filters on an undefined `$logFileName` variable (which
  resolved to `*`, accidentally working but never targeting `.log` files
  specifically). It now takes a `-Filter` parameter (default `*.log`) and honors
  `-Retention 0` to disable pruning (#42).

### Changed

- Log retention is no longer hardcoded to 180 days: new config setting
  `LogRetentionDays` (default 180, 0 disables pruning), mirroring
  `JsonHistoryRetentionDays` (#42).

## [2.3.0] - 2026-06-29

### Added

- New `Export-SPSWeatherReport` produces a self-contained rich HTML report
  (sticky top banner with overall status + OK/Alert counts, side nav, sticky
  table headers, live filter, alert row highlight). Written next to the email
  body as `<file>-rich.html`. The Outlook email body keeps its inline-style
  layout and now embeds a small Outlook-safe summary banner (#38).
- New `Backup-SPSWeatherJsonFile` + `Compare-SPSWeatherSnapshots` and a
  `Results\history\` folder of timestamped JSON snapshots; the previous run is
  archived before overwrite and a trend (`Alert N -> M`) is rendered in the
  email banner and as a KPI in the standalone report. New config setting
  `JsonHistoryRetentionDays` (default 30 days; 0 disables pruning) (#39).

### Changed

- **Breaking**: replaced the `-Install` / `-Uninstall` switches with a single
  `-Action [Install|Uninstall|Default]` parameter (default `Default`),
  mirroring SPSUpdate/SPSWakeUp. There is no back-compat alias - existing
  scheduled tasks installed by 2.2.x still run the same `-ConfigFile` argument
  set, only the install/uninstall command lines change (#40).
- Per-server SYS checks (IIS app pools, W3WP, certs, last reboot, .NET, disks,
  event log) now open one direct CredSSP session per server via
  `Invoke-SPSCommand` instead of fanning out `Invoke-Command` from the entry
  session. This removes the double-hop and collects nodes that previously
  failed with `0x80090322` (e.g. WFE1) (#37).
- IIS Application Pool report renders 'Unreachable' rows explicitly (red) so
  the cell is no longer empty when a node is down.

## [2.2.5] - 2026-06-29

### Fixed

- `Add-SPSWeatherEvent` no longer returns silently when its source is already
  registered against another log (legacy flat scripts could bind 'SPSWeather'
  to Application): it now re-points the source to the SPSWeather log and only
  warns if the registration/write fails. This is why no SPSWeather log or events
  appeared on a fresh install (#35).
- Per-server SYS checks (IIS app pools, W3WP, certs, last reboot, .NET, disks,
  event log) wrap each server in try/catch: an unreachable node yields a single
  'Unreachable' row instead of dumping a raw 0x80090322 double-hop error and
  aborting the whole farm's collection (#33). Fixed a `$nulll` typo that always
  blanked the .NET version.
- Search checks (crawl status, crawl logs, topology) wrap the Search admin calls
  in try/catch: a down Search topology host yields one 'Search unavailable' row
  instead of a raw 503 stack trace (#34).

## [2.2.4] - 2026-06-29

### Fixed

- `Add-SPSSheduledTask` no longer warns and skips when the task already exists:
  it now registers the task in create-or-update mode (logon type 6) so `-Install`
  reliably creates or refreshes the SharePoint task. Registration failures now
  `throw` (with arguments and exception detail) instead of being swallowed by
  `Write-Error`, so a failed install is visible (#30).
- `Get-SPSSecret` / `Set-SPSSecret` are now exported by the module. The entry
  script called them directly, but they lived in `Private/`, so the scheduled run
  could not resolve the stored credential and fell back to an interactive
  credential prompt. Exporting them fixes the unattended run (#32).
- `-Install` / `-Uninstall` write a dedicated entry to the SPSWeather Event Log
  (EventID 1003 / 1002) and print an explicit success line, so the installation
  outcome is traceable in Event Viewer.

### Added

- `Add-SPSSheduledTask` gains an optional `-Description` parameter for the task
  registration metadata.

## [2.2.3] - 2026-06-29

### Changed

- `Test-SPSWeatherReadiness.ps1` probes WinRM with a short, configurable timeout
  (`-TimeoutSeconds`, default 5) via a CIM session, so an unreachable farm server
  can no longer hang the pre-flight. An unreachable server is now a WARN (the run
  skips it) instead of a blocking FAIL.
- `Invoke-SPSCommand` opens the CredSSP PSSession with a 30s `-OpenTimeout` so a
  down server fails fast instead of waiting the default connect timeout.

## [2.2.2] - 2026-06-29

### Added

- Port `Get-SPSInstalledProductVersion` and `Import-SPSSharePointCommand` from
  SPSUserSync: detect the SharePoint version and load the right command surface
  (2016/2019 -> Microsoft.SharePoint.PowerShell snap-in, Subscription Edition ->
  SharePointServer module).
- `Test-SPSWeatherReadiness.ps1` now enumerates every server of the local farm
  with `Get-SPServer` (role <> Invalid) and tests WinRM/CredSSP on each, merged
  with the per-farm servers declared in the config, instead of only the declared
  entry point. Use `-SkipSharePoint` to fall back to declared servers (#26).

## [2.2.1] - 2026-06-29

### Fixed

- `Test-SPSWeatherReadiness.ps1` skipped the secret check ("Module not loaded;
  cannot validate the secret") because it looked up the private `Get-SPSSecret`
  with `Get-Command`, which only sees exported functions. It now calls
  `Get-SPSSecret` inside the module session state, so secrets.psd1 is actually
  validated (DPAPI decrypt).

## [2.2.0] - 2026-06-28

### Added

- SQL alias resolution and per-farm SQL declaration (#22). SharePoint reaches SQL
  through cliconfg client aliases, so `Get-SPDatabase` returns the alias rather
  than the real server. SPSWeather now:
  - resolves each SQL alias from the cliconfg registry (64-bit `ConnectTo` and
    32-bit `Wow6432Node`) to the real server\instance, protocol, port and bitness
    (new `Resolve-SPSSqlAlias` public function and a new `SQLAliasStatus` report
    section / ExclusionRules key);
  - accepts an optional per-farm `SqlServers` array in the config and cross-checks
    declared vs discovered SQL servers, flagging mismatches and 32/64-bit alias
    inconsistencies as advisories.

## [2.1.0] - 2026-06-28

### Added

- `Test-SPSWeatherReadiness.ps1`: a read-only pre-flight check that validates the
  module import, the configuration `.psd1` and its required keys, the
  DPAPI-decryptable `secrets.psd1` credential, Administrator rights and per-farm
  WinRM/CredSSP reachability before a run (#19).
- SQL Server health checks (`Get-SPSSqlStatus`), collected from a SharePoint
  server with dependency-free ADO.NET (no `SqlServer` module). SQL servers are
  discovered via `Get-SPDatabase`. Four new report sections / ExclusionRules
  keys: `SQLInstanceStatus`, `SQLDatabaseStatus`, `SQLDiskStatus`,
  `SQLAvailabilityStatus`, covering instance config (MAXDOP, memory, TempDB),
  databases (state, recovery model, sizes, last full backup), volume free space
  (`sys.dm_os_volume_stats`) and AlwaysOn/Agent. Thresholds
  `SQLDiskFreeThresholdPercent` (15) and `SQLBackupMaxAgeDays` (3) are
  configurable (#17).
- Per-farm resilience: a farm whose server is unreachable over CredSSP is now
  logged (console warning + SPSWeather event ID 3001) and skipped, instead of
  letting the failure abort the whole run (#18).

### Changed

- Refactor the report assembly in `SPSWeather.ps1` into a testable
  `ConvertTo-SPSWeatherReport` module function with identical output, replacing
  ~140 lines of repeated per-section `Add-Member` blocks (#18).

## [2.0.1] - 2026-06-28

### Fixed

- `Invoke-SPSCommand` no longer runs the SharePoint command on the **local**
  server when the CredSSP session cannot be opened. It used to add the remote
  session only when `New-PSSession` succeeded, so a session failure (CredSSP
  misconfigured or server unreachable) silently executed the scriptblock
  locally; it now fails with a clear, server-scoped error (#15).

### Removed

- Dead code: the orphaned public functions `Get-SQLInstancesStatus` /
  `Get-SQLDatabasesStatus` (never called, and broken — they wrote to a
  `$jsonObject` that did not exist in their scope) and the unused private helper
  `Invoke-SPSWebRequestUrl`. A proper SQL Server health check is planned for
  2.1.0 (#16, see #17).

## [2.0.0] - 2026-06-28

This is a major modernization release. The flat helper modules become a real
`SPSWeather.Common` PowerShell module, the embedded CredentialManager dependency
is replaced by a DPAPI `secrets.psd1`, the configuration moves to a `.psd1` data
file, and the tool gains Windows Event Log instrumentation. See the migration
notes in `RELEASE-NOTES.md`.

### Added

- `src/Modules/SPSWeather.Common/` — a proper module with a manifest, a loader
  that dot-sources `Private/` then `Public/`, and a Public/Private split (one file
  per function). `ModuleVersion` is the single source of truth for the version (#3, #4).
- `.gitattributes`, `.editorconfig` and `PSScriptAnalyzerSettings.psd1` to enforce
  the UTF-8 BOM + CRLF (PowerShell) / LF (yml, md, json) encoding policy and lint
  rules (#2).
- Cross-platform Pester structural test suite and a `pester.yml` CI workflow
  running Pester and PSScriptAnalyzer on pull requests (#5).
- DPAPI credential store: `Get-SPSSecret` / `Set-SPSSecret`, `Config/secrets.psd1`
  (gitignored) and `Config/secrets.example.psd1` (#9).
- `Add-SPSWeatherEvent` and a dedicated `SPSWeather` Windows Event Log; the entry
  script emits start (1000), completion (1001), ALERT (2000) and email-failure
  (3000) events (#10).
- `wiki/_Sidebar.md` and `wiki/Release-Process.md`; the whole wiki was rewritten
  for the 2.0.0 layout (#11).
- `Get-SPSFailedTimerJob` now evaluates failures over a configurable lookback
  window with failure-ratio metrics (failed runs, total runs, failure percentage,
  threshold percentage, IsInfo), and the report gained the matching columns.

### Changed

- Move the script tree from `scripts/` to `src/` (#3).
- `SPSWeather.ps1` imports the `SPSWeather.Common` manifest instead of the
  `util.psm1` chain and derives its displayed version from `ModuleVersion` (#4).
- Migrate the environment configuration from JSON to a `.psd1` data file read with
  `Import-PowerShellDataFile`; the `StoredCredential` field becomes `CredentialKey` (#8).
- `Join-HtmlBodyFromPSo` builds a self-contained HTML document with email-optimized
  CSS (no reliance on caller-scope variables) (#7).
- `release.yml` packages the contents of `src/` so the ZIP extracts straight to
  `SPSWeather.ps1`, `Config/` and `Modules/` (#6).
- `Remove-SPSSheduledTask` now declares `SupportsShouldProcess` (#3).
- Below-threshold timer-job failures are rendered as warnings instead of hard
  failures.

### Removed

- The embedded third-party CredentialManager dependency (signed DLLs + UTF-16
  manifest) and all Windows Credential Manager usage, replaced by the DPAPI
  `secrets.psd1` store (#9).
- The legacy flat `scripts/Modules/*.util.psm1` helper modules (#3).

### Fixed

- Restore the report's HTML `<head>`/CSS wrapper that previously lived in the
  `html.util.psm1` module scope and was otherwise lost in the module split (#7).

## [1.0.3] - 2023-10-16

### Added

- scripts/SPSWeather.ps1 - Add Installation process:

  - New parameters: Install, Uninstall and InstallAccount
  - New functions: Add-SPSSheduledTask and Remove-SPSSheduledTask

- Wiki Documentation in repository - Add :
  - wiki/Configuration.md
  - wiki/Getting-Started.md
  - wiki/Home.md
  - wiki/Usage.md
  - .github/workflows/wiki.yml

### Changed

- scripts/SPSWeather.ps1 - Remove ExclusionRules parameter
- scripts/Config/CONTOSO-PROD.json - Add ExclusionRules parameter

## [1.0.2] - 2023-10-10

### Added

- README.md
  - Add code_of_conduct.md badge
- Add CODE_OF_CONDUCT.md file
- Add Issue Templates files:
  - 1_bug_report.yml
  - 2_feature_request.yml
  - 3_documentation_request.yml
  - 4_improvement_request.yml
  - config.yml

### Changed

- release.yml
  - Zip scripts folder and mane it with Tag version
- PULL_REQUEST_TEMPLATE.md => Remove examples and unit test tasks

## [1.0.1] - 2023-10-09

### Changed

- README.md
  - Add Requirement and Changelog sections

### Added

- Add RELEASE-NOTES.md file
- Add CHANGELOG.md file
- Add CONTRIBUTING.md file
- Add release.yml file
- Add scripts folder with first version of SPSWeather
