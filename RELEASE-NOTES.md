# SPSWeather - Release Notes

## [3.7.0] - 2026-12-03

SPSWeather now detects the **manual changes made in IIS** on the SharePoint servers, and lets you **name the Windows event IDs that
matter** in the Application event log, with what each event reports. **A farm that has manual changes in IIS shows new lines at its
first run**: it is the check doing its job, and the new `IisDrift` block lets you adapt it.

### Added

- **IIS drift: detect the manual changes made in IIS** (area *IIS*, section `IISDriftStatus`; English and French). All the IIS settings
  of a web application are stored in the SharePoint configuration database, so a binding, an application pool or a site name changed
  directly in IIS is not known to SharePoint: it works at first, then diverges, or disappears when the site is provisioned again or a
  server is added. Each run reads, on every server and **read-only** (nothing is changed in IIS, no secret and no pool identity is read),
  the IIS sites with their state, pool, bindings and the certificate of the secure ones, and compares them with what SharePoint expects of
  each zone of each web application, Central Administration included, and the servers with each other. Seven checks: `MissingSite` and
  `MissingBinding` (failures); `UnknownBinding`, `PoolMismatch`, `UnexpectedSite` and `ServerDifference`, the certificate of a binding
  between the servers (warnings); `AmbiguousBinding`, two started sites with the same binding (a failure) or a site that SharePoint does
  not manage with no host header on a port that a SharePoint site uses with one (a warning). **MinRole is respected**: a server is
  expected to host a web application only when the service instance *Microsoft SharePoint Foundation Web Application* is online on it
  (Central Administration: its own instance), never by the name of its role, so a server with no site and no reason to have one is not an
  anomaly. A server whose IIS cannot be read is an `Unreachable` failure when it should host a site, never an IIS with no site. The check
  is **active by default** and a farm with no difference adds **no row**. The new optional `IisDrift` block turns checks off (`Disabled`)
  and lists the differences that are deliberate (`Exceptions`, by `Site`, `Server` and `Binding`, written `address:port:host`), and
  `IISDriftStatus` in `ExclusionRules` turns the whole check off. The dashboard and the short alert email show the rows, the cockpit follows
  a row by its server, its check and its site, and the run journal records the number of exceptions and the checks that are off, never a
  name. `Test-SPSWeatherReadiness.ps1` reports an unusable value of the block. New wiki page *IIS drift*. See the change log for the
  details (#138).
- **Event log: name the event IDs that matter, as alerts or as warnings, with what each event reports.** The new optional `EventLog` block
  lists the IDs to watch (`Alert`, `Warning`), the IDs to leave out (`Exclude`), the window (`LookbackHours`, 24 by default, up to 168) and
  `AlertFromCount`, the number of events of one kind from which an alert is an alert instead of a warning. With `Alert` or `Warning`, only
  the listed IDs are reported, whatever the level of the event. **Without the block nothing changes**: the same read, the same rows. The check
  is still turned off by `EvtViewerStatus` in `ExclusionRules`, which the sample configuration has. Each server is asked only for the
  listed IDs, with a limit of 500 events, and a log that cannot be read makes the server `Unreachable` instead of looking healthy. A row
  says what the event reports: for the event 8313 (*EndpointFailure*) the process, the service and the server of the endpoint that
  failed, read from the insertion strings of the event; for any other event the first line of its message. The dashboard, the short alert
  email (English, French) and the cockpit show it, and the run journal records the window, the threshold and the number of IDs of each
  list, never an ID. New wiki page *Event log*. See the change log for the details (#151).

### Upgrade notes

- **No change is required.** The `IisDrift` and `EventLog` blocks are optional. See `Config\CONTOSO-PROD.example.psd1`.
- **Expect new lines at the first run if a farm has manual changes in IIS** (a binding added by hand, a *Default Web Site* answering on the
  same port, another certificate on one web front end). To accept a deliberate one, use `IisDrift.Exceptions`; to turn a check off, use
  `IisDrift.Disabled`, or `IISDriftStatus` in `ExclusionRules` for the whole check (see the wiki page *IIS drift*).
- To use the event log check, remove `EvtViewerStatus` from `ExclusionRules` (the sample configuration has it) and add the `EventLog` block
  (see the wiki page *Event log*).
- Replace the `Modules` folder and the scripts with the new ones (keep `Config\` and `Results\`).
- The IIS drift check opens one more remote session for each server, like the other IIS checks. On a four-server lab farm the runs lasted
  189 to 209 seconds, against 192 before: to be measured on larger farms.
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019 (out of support on 14 July 2026), stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- More than 1,800 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is
  clean. The new code is also checked by mutation: each change that was tried is caught by a test.
- **IIS drift, on a four-server Subscription Edition lab farm** (MinRole: two web front ends and two application servers): a normal run
  shows no row; with a binding added by hand on the SharePoint site of a web front end, the next run shows `UnknownBinding` as a warning, in the
  dashboard and in the cockpit; once the binding is removed, the next run shows nothing. The two reads were also run as written on the
  servers, read-only. A server whose IIS cannot be read, a failure of the SharePoint cmdlets, IPv6 addresses and overlapping addresses are
  tested with fake data, not on a farm.
- **Event log**: the order of the insertion strings of the event 8313 was checked on real events of a lab farm. **A complete scheduled run
  with an `EventLog` block on a farm that has real 8313 events has not been reported yet**; a report of what worked and what did not is
  welcome (https://github.com/luigilink/SPSWeather/issues).

### Known issues

- **Without the `EventLog` block, a log that cannot be read shows "No error found"** instead of making the server `Unreachable`, as it does
  with the block. The read without the block is the one of before and was left as it is (#153, planned for 4.0.0).
- **The note about Remote BLOB Storage does not show.** The size of a content database does not count the external BLOBs of Remote BLOB
  Storage, and the note that should say so on such a database is never added (#149). Nothing else depends on it.

### Not in this release

- The rest of the IIS drift check (the identity of the pool, the authentication providers, a certificate that does not cover the public
  URL, the alternate access mappings, loopback, and the drift over time; #158), checks of Office Online Server and of the Kerberos SPNs
  (#155, #156) and an offline `README.html` (#157) are planned for 3.8.0. The nightly activity indicators of the cockpit, editing the
  settings from the page, the removal of `-EnableSmtp` and securing the access to the hosted pages are planned for later versions
  (#112, #119, #140, #85).

A full list of changes can be found in the [change log](CHANGELOG.md).
