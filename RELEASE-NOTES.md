# SPSWeather - Release Notes

## [3.11.0] - 2026-12-17

The dashboard is easier to read: its **13 cards become nine, grouped by who fixes the problem**, and the same nine areas are used by the emails and the cockpit. A card says
**what needs attention first, then what was verified**. **The percentage and the weather now count one unit for each kind of check**, not one for each row, so they no
longer move with the number of databases. A new check makes a **MAXDOP other than 1 on a SQL Server a failure**, with the date of the change. **The totals of a farm
change at the first run, and its history is counted again with the new rule**: it is not a regression.

### Added

- **SQL - MAXDOP.** A max degree of parallelism other than 1 on an instance is a **failure**, with the value, the date and the values of the last change (message 15457
  of the SQL Server error log) and the command that sets it back. A value that waits for `RECONFIGURE` is said. Read-only, on by default, `SQLMaxDopStatus` in
  `ExclusionRules`. Only the instance is read, not the databases or Resource Governor. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Health-Checks) (#195).
- **A remote read can have a deadline.** `Invoke-SPSCommand` has an optional `-TimeoutSeconds`; the Search crawl read and the Kerberos SPN directory read use it (120
  seconds). The default of every other read is unchanged (#167).

### Changed

- **Dashboard: nine cards (#189).** Farm health, Search, Web applications, IIS, Security, Versions, Servers, SQL Server, Databases. The *Capacity & limits* card is gone:
  each limit is in the card of the object it judges. The end of support and the CVE of the version baseline are in *Security*, with the SSL certificates. The cockpit
  groups its causes, its matrix and its list by the same areas, and the two emails go from 15 areas to the nine. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Dashboard).
- **A card says what needs attention, then what was verified (#189).** A section whose rows say that something was fine shows `N verified` and, when it is one row, its
  sentence.
- **The percentage, the weather, the history and the counts of the emails count one unit for each kind of check (#189).** 33 failing databases are one failure. What
  needs attention stays listed by row. The dashboard says under the donut how many kinds of check and how many items were checked.
- **IIS - Application Pools are judged by what SharePoint says they are (#193).** One row for each pool of a web application and of Central Administration on the servers
  that should host it, a failure when it is stopped or missing; the system pools are no longer counted one by one. New column `Kind`.

### Fixed

- **Event log: without the `EventLog` block, a log that cannot be read no longer shows "No error found" (#153).** It is an `Unreachable` row of that server.

### Upgrade notes

- **No change is required.** There is no new setting.
- **Expect different totals at the first run**: a farm that showed about 190 checks shows about 30 kinds of check, the percentage and the weather are not comparable with those of
  3.10.0, and the history bars are counted again with the new rule. A farm with a SQL Server whose MAXDOP is not 1 shows a failure.
- **A server whose Application log could not be read now shows as unreachable** instead of quiet.
- Replace the `Modules` folder and the scripts, and **extract the whole archive** (keep your own `Config\` files, `VersionBaseline.custom.json` and `Results\`).
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019, stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- About 4,850 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is clean. Windows PowerShell 5.1 showed
  that `Sort-Object` does not keep the order of equal keys: the sections of a card are sorted on their own order.
- **On the lab farm, read-only**: the dashboard with nine cards (30 kinds of check, 188 items checked), the cockpit grouped by area, the short email, a MAXDOP of 1 with its
  `Verified` rows, and a real warning in *Security* for a SQL Server on CU28 that does not have the December 2026 update.
- The Search crawl and Kerberos deadlines were tried with a command that never answers, on a Windows PowerShell 5.1 server.
- **Not tried on a farm**: a MAXDOP other than 1 (the failure and its date), a value that waits for `RECONFIGURE`, the date read from the error log with an account that
  may read it (the lab account could not read the log), the consolidated email with several farms.

### Known issues

- **A file version proves that an update is installed, not that the server restarted afterwards.**
- **The total no longer says how many checks exist**: the kinds of check change only with a new section. A list of every check, with its state on each farm, is planned (#198).

### Not in this release

- Planned for 3.12.0: a list of every check in the wiki and the cockpit (#198), a theme and icons for the pages (#179), movable cards (#190), a Top 5 card (#139).
- Planned for 4.0.0: the IIS audit log to say who made a change (#187), editing the settings from the cockpit, the removal of `-EnableSmtp`, the nightly activity indicators of
  the cockpit (#119, #140, #112). Securing the access to the hosted pages is planned for later (#85).

The full list of changes, with the details of each check, is in the [change log](https://github.com/luigilink/SPSWeather/blob/v3.11.0/CHANGELOG.md).
