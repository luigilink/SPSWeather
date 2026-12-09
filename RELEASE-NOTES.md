# SPSWeather - Release Notes

## [3.9.0] - 2026-12-09

SPSWeather now checks **the versions that each server runs** against a **baseline file**: Windows Server past the end of its support, a **.NET Framework
without the fix for CVE-2026-142748** (critical), a SharePoint build that is no longer supported, and the Workflow Manager client. The check is
**read-only**, **on by default**, and **nothing is downloaded**: a new CVE or a new Public Update is a line in your own file the day it is published, with no
release of SPSWeather. **A farm that has a server out of support or without the December 2026 update shows new failures at its first run**: it is the check
doing its job. This release also fixes an exception with a misspelled key that hid more than it was written for.

### Added

- **Version baseline** (area *Versions & support*, one section for each product). Reads, on each server, the Windows Server build, the .NET Framework line
  and the version of the file that each CVE names (`System.Web.dll` by default), the SharePoint build and the Workflow Manager client, and compares them
  with `Config\VersionBaseline.json` (replaced by an update) and your `Config\VersionBaseline.custom.json` (never replaced): end of support of Windows
  Server, CVE with the fixed build of each line, every Public Update of SharePoint Server Subscription Edition (supported until the second Tuesday of its
  month the next year), minimum versions. A failure for a Windows Server past its extended support, a build under the fix of a Critical CVE or a
  SharePoint build out of support; a warning below that; a row that says what is **fine**; `NotChecked` for what could not be read, never a clean result.
  Block `VersionBaseline`; `VersionBaselineStatus` in `ExclusionRules`. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Version-Baseline) (#172).

### Changed

- **The installed .NET Framework version is in the Versions & support area.** The section *System - .NET Framework* is replaced by the rows of *Versions -
  .NET Framework*, which say the version next to the fix for the CVE. The old table is kept, and still read, for the servers that the new section says
  nothing about (check off, exception, nothing to judge). Its title changes to *Versions - .NET Framework installed* (#172).

### Fixed

- **An exception with a misspelled key hid more than it was written for.** In the `IisDrift`, `OfficeOnline` and `KerberosSpn` blocks, an exception with a
  key that is not known (`Sevrer` for `Server`, for instance) was kept without that key, so it applied to every server, site or web application. It is now
  **ignored as a whole**, with a message, and the difference is reported again until the key is corrected. It is the rule that `VersionBaseline` already
  has. An exception with only the known keys is unchanged (#174).

### Upgrade notes

- **No change is required.** The `VersionBaseline` block is optional. See `Config\CONTOSO-PROD.example.psd1`.
- **Expect new lines at the first run if something is wrong**: a server without the December 2026 .NET Framework update (failure, with the KB to install),
  a SharePoint build whose Public Update is no longer supported, a Windows Server past its extended support. **Windows Server 2016 ends on 2027-01-12**:
  from the next day a server that still runs it is a failure, unless an Extended Security Update subscription covers it and an exception says so.
  To accept a deliberate difference, use `Exceptions` of the block; to turn a check off, use its `Disabled`, or `VersionBaselineStatus` in `ExclusionRules`.
- **An exception with a misspelled key now shows the difference again.** Correct the key (`Test-SPSWeatherReadiness.ps1` names each exception that is ignored).
- **Keep the baseline up to date**: a baseline older than 60 days (`StaleAfterDays`) gives a warning. Update SPSWeather, or add the CVE and the Public
  Updates to `VersionBaseline.custom.json`. Run `Test-SPSWeatherReadiness.ps1` after you edit it.
- Replace the `Modules` folder, `Config\VersionBaseline.json` and the scripts with the new ones, and **extract the whole archive** (keep your own `Config\`
  files, `VersionBaseline.custom.json` and `Results\`).
- The check opens one more read-only remote session for each server of the farm.
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019 (out of support on 14 July 2026), stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- About 3,300 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is clean. The new code is
  also checked by mutation: more than 100 changes of the baseline code and 8 of the fix for #174 were tried, and each one is caught by a test.
- **Version baseline, on the lab farm, with the real reader on Windows PowerShell 5.1**: `System.Web.dll` 4.8.4813.0 on the servers that took the December
  update (fine), 4.8.4805.0 on the one that did not (failure, with KB5137287), the Workflow Manager client at 16.0.15601.20418 (under the minimum), and
  SharePoint at the November 2026 update (supported until 2027-11-09).
- **The scheduled task path** (CredSSP with the account of the run) **of this check has not been tried**; a report of what worked and what did not is
  welcome (https://github.com/luigilink/SPSWeather/issues).
- **Not tried on a farm**: a server on .NET Framework 4.8.1 (its fixed build is only known from the public file list of the update), a Workflow Manager
  client after KB5002799, a Windows Server other than 2022.

### Known issues

- **A file version proves that an update is installed, not that the server restarted afterwards.** A server that installed the update and did not restart
  can still run the old files.
- **A remote read that never answers blocks the whole run**, for every collector: `Invoke-SPSCommand` has no execution deadline (#167).
- **Without the `EventLog` block, a log that cannot be read shows "No error found"** instead of making the server `Unreachable` (#153, planned for 4.0.0).
- **The note about Remote BLOB Storage does not show** (#149). Nothing else depends on it.

### Not in this release

- Planned for 3.10.0: **SQL Server** in the baseline (#177), **applications declared in the data file** (#176), and the Workflow Manager **server**. The rest of
  the IIS drift check (#158, #168) and the checks of the settings of the web applications (#166) **moved from 3.9.0 to 3.10.0**.
- The offline documentation is in English only. The nightly activity indicators of the cockpit, editing the settings from the page, the removal of
  `-EnableSmtp` and securing the access to the hosted pages are planned for later versions (#112, #119, #140, #85).

The full list of changes, with the details of each check, is in the [change log](https://github.com/luigilink/SPSWeather/blob/v3.9.0/CHANGELOG.md).
