# SPSWeather - Release Notes

## [3.10.0] - 2026-12-15

SPSWeather now says **what it checked and found fine**, not only what is wrong. The **IIS drift** check goes from 7 to **12 checks** and says **since when** a change is
there, the version baseline judges **SQL Server** and the **applications that you declare**, and a new check reads the **settings of each web application**.
Everything is **read-only** and **on by default**. **A farm with a manual change in IIS, a SQL Server without the December 2026 update or a missing loopback setting
shows new lines at its first run**: it is the check doing its job.

### Added

- **SQL Server in the version baseline.** Each SQL server is judged on its end of support (2016 to 2025) and on the security updates of December 8, 2026, on its own
  servicing track (GDR or CU). No new connection. Rated Important, so from `MinSeverity = 'Important'`. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Version-Baseline) (#177).
- **Applications in the version baseline.** Declare an application (SSMS, Notepad++, 7-Zip) in `Products` of `VersionBaseline.custom.json` and judge it with no
  release of SPSWeather. Example in `Config\VersionBaseline.custom.example.json` (#176).
- **Web applications: the settings of each web application** against what Microsoft documents (list view threshold, object cache accounts, SharePoint Designer).
  Optional block `WebApplications`. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Web-Applications) (#166).
- **IIS drift, batch 2: five more checks.** Identity of the pool, authentication, certificate, alternate access mapping URLs, loopback. A part that could not be
  read is a `NotChecked` row, never a pass. [Wiki](https://github.com/luigilink/SPSWeather/wiki/IIS-Drift) (#158).
- **IIS drift over time.** A finding about a change says since when (`added about 2026-12-10 14:15`), from the configuration history that IIS keeps. Who made
  the change is not said (#168, #187).
- **`Verified` rows** for the web applications, Kerberos SPN, IIS drift, limits and Search crawl checks: what was judged and found fine, counted as healthy, never
  an alert (#183).

### Fixed

- **Supported limits: the note about Remote BLOB Storage now shows.** `Enabled` is a property, not a method (#149).

### Upgrade notes

- **No change is required.** The `WebApplications` block and `VersionBaseline.custom.json` are optional. See `Config\CONTOSO-PROD.example.psd1`.
- **Expect new lines at the first run if something is wrong**: a SQL Server without the December 2026 update, an IIS site that does not match SharePoint, a host
  name that resolves to the server and is in neither `BackConnectionHostNames` nor covered by `DisableLoopbackCheck = 1` (a 401 on an NTLM call from the server to
  itself). To accept a deliberate difference, use `Exceptions` of the block; to turn a check off, use its `Disabled`.
- **The dashboard has more rows**, since the `Verified` statements are in the cards.
- Replace the `Modules` folder, `Config\VersionBaseline.json` and the scripts, and **extract the whole archive** (keep your own `Config\` files,
  `VersionBaseline.custom.json` and `Results\`).
- The IIS checks open one more read-only remote session for each server. The history is read only on a server that has a finding to date.
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019, stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- About 4,700 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is clean.
- **On the lab farm, read-only, from the scheduled task**: `Verified` rows for every check, one `LoopbackCheck` on a server with neither `BackConnectionHostNames`
  nor `DisableLoopbackCheck` (a real result), a SQL Server 2022 on CU28 reported as not fixed (KB5133578), no `NotChecked` row.
- **Not tried on a farm**: the real IIS configuration history (the dates of a change), a SQL Server on the GDR track with a recent update.

### Known issues

- **A file version proves that an update is installed, not that the server restarted afterwards.**
- **A remote read that never answers blocks the whole run**: `Invoke-SPSCommand` has no execution deadline (#167).
- **Without the `EventLog` block, a log that cannot be read shows "No error found"** (#153, planned for 4.0.0).
- **The cards of the dashboard are longer**, with the `Verified` details out of sight (#189).

### Not in this release

- Planned for 4.0.0: a review of the cards (#189), moving the cards (#190), the IIS audit log to say who made a change (#187).
- The nightly activity indicators of the cockpit, editing the settings from the page, the removal of `-EnableSmtp` and securing the access to the hosted pages are
  planned for later versions (#112, #119, #140, #85).

The full list of changes, with the details of each check, is in the [change log](https://github.com/luigilink/SPSWeather/blob/v3.10.0/CHANGELOG.md).
