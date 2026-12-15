# SPSWeather - Release Notes

## [3.10.0] - 2026-12-15

SPSWeather now says **what it checked and found fine**, not only what is wrong: five more checks give a `Verified` row. The **IIS drift** check goes from 7 to **12 checks**
(identity of the pool, authentication, certificate, alternate access mapping URLs, loopback) and says **since when** a change is there. The version baseline now judges
**SQL Server** and the **applications that you declare** (SQL Server Management Studio, Notepad++, 7-Zip). A new check reads the **settings of each web application**.
Everything is **read-only** and **on by default**. **A farm with a manual change in IIS, a SQL Server without the December 2026 update or a loopback setting that is
missing shows new lines at its first run**: it is the check doing its job.

### Added

- **SQL Server in the version baseline.** Each SQL server of the farm is judged on its end of support (SQL Server 2016 to 2025) and on the security updates of December 8,
  2026, on the right servicing track (GDR or CU, never as one raw number). It reuses the versions that the SQL checks already read: no new connection. Microsoft rates
  these updates Important, so they are judged from `MinSeverity = 'Important'`. New section *Versions - SQL Server* (#177).
- **Applications in the version baseline.** Declare an application in `Products` of `VersionBaseline.custom.json` (a `Key`, a `Name` and how to recognise it) and judge it with
  `Minimums` and `Advisories`, with no release of SPSWeather. The rows are in one section, *Versions - Applications*. `Config\VersionBaseline.custom.example.json` gives four
  examples (#176).
- **Web applications: the settings of each web application** against what Microsoft documents: the list view threshold above 5,000, the object cache accounts, the SharePoint
  Designer settings. New block `WebApplications` and new wiki page (#166).
- **IIS drift, batch 2: five more checks.** `PoolIdentity`, `AuthenticationMismatch`, `CertificateCoverage`, `UrlNotBound` and `LoopbackCheck`. A part that could not be read is
  a `NotChecked` row, never a pass (#158).
- **IIS drift over time.** A finding about something that changed now says **since when** (`added about 2026-12-10 14:15`), read from the configuration history that IIS keeps
  on the server. Who made the change is not said (#168, #187). New check name `ConfigurationHistory`, which adds no row.
- **`Verified` rows** for the web applications, Kerberos SPN, IIS drift, limits and Search crawl checks: a row that says what was judged and found fine, counted as healthy in the
  dashboard, the email and the cockpit, never an alert (#183).

### Fixed

- **Supported limits: the note about Remote BLOB Storage now shows.** `Enabled` is a property, not a method, so the note never showed on a farm (#149).

### Upgrade notes

- **No change is required.** Every new block (`WebApplications`) and file (`VersionBaseline.custom.json`) is optional. See `Config\CONTOSO-PROD.example.psd1`.
- **Expect new lines at the first run if something is wrong**: a SQL Server without the December 2026 update (a warning at `MinSeverity = 'Important'`), an IIS site that does
  not match SharePoint, a host name that resolves to the server and is not in `BackConnectionHostNames` while `DisableLoopbackCheck` is not 1 (a 401 for an NTLM call from the
  server to itself). To accept a deliberate difference use `Exceptions` of the block; to turn a check off use its `Disabled`.
- **The dashboard has more rows**: the `Verified` statements are in the cards. A review of the cards is planned (#189).
- Replace the `Modules` folder, `Config\VersionBaseline.json` and the scripts with the new ones, and **extract the whole archive** (keep your own `Config\` files,
  `VersionBaseline.custom.json` and `Results\`).
- The IIS checks open one more read-only remote session for each server, and read the history only on a server that has a finding to date.
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019 (out of support on 14 July 2026), stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- About 4,700 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is clean. The new code is also checked by
  mutation: a change of the code is tried, and a test catches it.
- **On the lab farm (read-only, from the scheduled task)**: the run of `main` gives `Verified` rows for every check, one `LoopbackCheck` on a server that has neither
  `BackConnectionHostNames` nor `DisableLoopbackCheck` (a real result), a SQL Server 2022 on CU28 reported as not fixed (KB5133578), and no `NotChecked` row.
- **Not tried on a farm**: the real IIS configuration history (the dates of a change), a SQL Server on a GDR track with a recent update, and an IIS audit log.
