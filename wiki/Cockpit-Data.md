# Cockpit data

What a run leaves in `Results\` for the multi-farm page (the *cockpit*), and how it is read. It describes version **3.5.0**: this page documents the data that the [Cockpit page](Cockpit-Page) is built from. Everything here is
**read-only**: nothing is collected from the farms for it.

## Run journal

`Results\<App>-<Env>.runs.json` holds one record per run. The name has a dot (`.runs.json`) so that it can never be the name of the
snapshot of a farm (`<App>-<Env>-<Farm>.json`, where a farm name only keeps letters, digits, `_` and `-`).

| Field | Content |
|---|---|
| `started`, `durationSeconds` | When the run started (ISO 8601 with the offset) and how long it took. |
| `version`, `language`, `emailMode` | Version of SPSWeather, display language, `PerFarm` or `Consolidated`. |
| `mail` | The outcome of the email, see below. |
| `farms` | For each configured farm: `name`, `outcome` (`ok` or `unreachable`) and, when it was reached, `ok`, `warn` and `fail`. A farm that cannot be reached leaves no JSON snapshot, so this is its only trace over time. |
| `settings` | The settings in effect, see below. Absent in a journal written before 3.5.0. |

The `mail` outcome:

| Value | Meaning |
|---|---|
| `sent` | Every email that was expected went out: one per reached farm in `PerFarm` mode, the single email in `Consolidated` mode. |
| `preview` | Sending is off and the preview file was written. |
| `disabled` | Neither sending nor the preview is on. |
| `failed` | At least one expected email did not go out: a send error (in `PerFarm` mode, one farm whose email fails makes the run `failed` even if the others went out), or sending was requested and a relay setting (server, sender or recipient) is missing. |
| `none` | Sending is on and there was nothing to send. In `PerFarm` mode an unreachable farm gets no email, so `none` means that every farm was unreachable. In `Consolidated` mode the email is still sent, with a card for each unreachable farm: `none` only happens when no farm is configured. |

How it is written:

- Through a temporary file that replaces the journal in one step, so a crash never leaves a truncated file.
- Under an exclusive lock on `<name>.lock` (an empty file that stays next to the journal), so that a manual run and the scheduled task
  cannot drop each other's record. A run that cannot get the lock within 20 seconds gives up with a warning.
- Pruned with `JsonHistoryRetentionDays` (0 keeps everything) and never more than 1000 records.
- A journal that cannot be read (not valid JSON, the root is not an object, `runs` is not a list, a newer schema) is kept aside as
  `<name>.corrupt` and a new one starts. A file that exists but cannot be opened (a lock, access denied) is **not** treated as corrupt.
- Fields that this version does not know are kept when the journal is rewritten.
- A failure to write the journal is a warning, never a failed run.

## Settings in effect

Each record of the journal says which thresholds the run really used, so that "which threshold applied?" has an answer:

- `configFile`: the file name of the configuration, without its folder.
- `thresholds`: for `SQLDiskFreeThresholdPercent`, `SQLBackupMaxAgeDays`, `JsonHistoryRetentionDays`, `EmailMaxItemsPerArea` and
  `LogRetentionDays`, the `value` and its `source`: `config`, or `default` when the file does not set it (`invalid: true` when it held
  a value that could not be used). Since 3.6.0 it also holds the thresholds of the [limit checks](Limits), one entry for each
  `Limits.<Check>.Warning` and `Limits.<Check>.Failure` (the `value` is `null` when the check has no such threshold). It also holds the
  settings of the [event log](Event-Log) check: `EventLog.LookbackHours`, `EventLog.AlertFromCount` and the number of IDs of each list
  (`EventLog.AlertIds`, `EventLog.WarningIds`, `EventLog.ExcludedIds`), never an ID, and the number of exceptions of the [IIS drift](IIS-Drift)
  check (`IisDrift.Exceptions`), never a site, a server or a binding, and the number of exceptions of the [Office Online Server](Office-Online) check
  (`OfficeOnline.Exceptions`), never a server or a target, the number of exceptions and of queries of the [Kerberos SPNs](Kerberos-Spn) check
  (`KerberosSpn.Exceptions`, `KerberosSpn.MaxQueries`), never an SPN, a web application or an account, the number of exceptions and of expected Designer values of the [Web applications](Web-Applications) check
  (`WebApplications.Exceptions`, `WebApplications.DesignerValues`), never a web application, an account or a value, and the two thresholds and the number of exceptions
  of the [Search crawl settings](Search-Crawl) check (`SearchCrawl.StaleAfterDays`, `SearchCrawl.MaxContentSourcesPerType`, `SearchCrawl.Exceptions`), never a content source, and the number of exceptions and the two delays of the
  [Version baseline](Version-Baseline) check (`VersionBaseline.Exceptions`, `VersionBaseline.WarnBeforeEndDays`, `VersionBaseline.StaleAfterDays`), never a server or a CVE.
- `exclusionRules`: the exclusions that the run really applies. They are asked the same question as the entry script does
  (`Contains('Name')`), so a list matches exact names and a single string matches as a substring; a typo or a path typed there
  excludes nothing and is not recorded. The limit checks that are turned off with `Limits.Disabled` are listed as `Limits.<Check>`;
  the number of valid exceptions of the `Limits` block is recorded as `Limits.Exceptions`, and the name of an object never is. The checks of
  the [IIS drift](IIS-Drift) check that are turned off with `IisDrift.Disabled` are listed as `IisDrift.<Check>`, and the ones of the [Office Online Server](Office-Online) check that are turned off with
  `OfficeOnline.Disabled` as `OfficeOnline.<Check>`, the ones of the [Kerberos SPNs](Kerberos-Spn) check as `KerberosSpn.<Check>`, the ones of the [Web applications](Web-Applications) check as `WebApplications.<Check>`, and the ones of the
  [Search crawl settings](Search-Crawl) check that are turned off with `SearchCrawl.Disabled` as `SearchCrawl.<Check>`, and the ones of the
  [Version baseline](Version-Baseline) check that are turned off with `VersionBaseline.Disabled` as `VersionBaseline.<Check>`.

Nothing else of the configuration is recorded: no server, address, credential key, URL or path. The list of keys is fixed in
`Get-SPSWeatherRunSetting`, which is also the only place that resolves these thresholds.

A threshold is converted to a whole number first, then it must be 0 or more:

- `8.4` counts as `8`, `8.5` as `8` and `9.5` as `10` (rounding to the nearest even number, as .NET does), and the text `'8'` as `8`,
  without any message.
- A key that is missing, or set to `$null`, takes its default silently (source `default`).
- A value that cannot be converted (`abc`), a blank string or a negative number is reported (transcript, Event ID 2001) and the default is
  used (`invalid: true` in the record).
- `EmailMaxItemsPerArea` is the exception for a negative number: it counts as 0, which lists everything, without any message.

The footer of the per-farm dashboard shows the configuration file and the SQL thresholds applied, with `(default)` next to a value
that the file does not set.

## The dataset

`Get-SPSWeatherCockpitData` (private) reads the snapshots of each farm, the journal and the settings, and returns one structure
(`schemaVersion` 1) ready for `ConvertTo-Json`.

| Section | Content |
|---|---|
| `period` | The periods offered, `firstDay`, `lastDay`. |
| `days`, `weekend` | One entry per calendar day, from the first day with data to today. |
| `farms[].daily` | For each day, aligned with `days`: `ok`, `warn`, `fail`, `weather`, `snapshots` (files of the day), `unreachable` (runs of the day, from the journal); `null` when nothing is known. |
| `farms[].dashboard` | The file name of the dashboard of the farm (`<App>-<Env>-<Farm>-dashboard.html`) when that file is in the folder of the page, else `null`. The page builds its relative link from it. |
| `farms[].failingSince`, `failingSinceIsLowerBound` | The day of the first snapshot of the unbroken series of snapshots, ending at the latest one, that all had failures; `null` when the latest snapshot has none. The series is read from **every** snapshot, not from the last one of each day, so a clean snapshot in between breaks it. True when the series starts at the oldest snapshot read. |
| `farms[].attention` | What needs attention in the last snapshot: `section`, `id`, `name`, `severity`, `cause`, `detail`, `count`, `since`, `sinceIsLowerBound`. |
| `runs`, `settings` | The journal records of the period, the settings of the last record that has some, and what changed between two records. |
| `skipped` | The files that were not used, by name (at most 20). |
| `kpi` | `null`: reserved for the nightly activity run. |

Rules:

- **Periods.** 7, 14, 30 and 60 days, limited by `JsonHistoryRetentionDays` (a retention of 0 offers all of them). The retention is
  never changed and nothing is deleted.
- **A day** is described by its last usable snapshot. The date of a snapshot is the time its file was written, which the archive keeps.
  Nothing dated after today is read.
- **Since when.** Every usable snapshot counts: the `since` of an item is the day of the first snapshot of the unbroken series of
  snapshots in which it also needed attention, so an item fixed and back the same day starts again. A day without snapshot (the farm was
  not reached) does not break the series. `sinceIsLowerBound` is true when the series starts at the oldest snapshot read.
- **Identity of an item.** An item is recognised from one run to the next by the columns that name the thing (the server, the database, the
  application pool, the volume...), never by the columns that describe its state or its figures. The role of an availability group
  replica (`PRIMARY` / `SECONDARY`) is a state, so a failover does not restart `since`. A section that is not listed uses every column
  except the noise of remoting and the state columns.
- **Cause.** The detail of an item with its numbers replaced by `#`, so that "last full backup 4.5 d ago" and "last full backup 6 d ago" group together.
- **Failing since.** Same rule as `since`, applied to the farm: the failures of the farm, not of one item (`failingSince`).
- **Weather.** No failure and no warning is `sunny`, no failure is `fair`, up to 5 failures is `cloudy`, more is `stormy` (the rule of the
  per-farm dashboard).
- **Counting.** One function counts a snapshot (OK, warnings, failures) for the bars of the dashboard and for the page, so they cannot disagree.
- **Several environments.** The archive folder of a farm is shared by the environments of an installation that name a farm the same.
  The dataset only reads the files named `<App>-<Env>-<Farm>-*.json`. Since 3.5.0 the retention of an environment also only removes its
  own archives (#120); in 3.4.1 and before it removed every `.json` of the folder that was older than its own retention, so environments
  that share a farm folder lose each other's history unless they use the same retention.
- **Limits.** At most 400 snapshots are read for a farm (the most recent ones, flagged with `snapshotsTruncated`) and 300 items are listed
  for a farm (`attentionTruncated`).
- **Files that cannot be used** (missing, empty, not valid JSON, the root is not an object, a list of one object) are skipped with a warning
  and listed in `skipped`. A journal that cannot be read is ignored. The dataset never makes a run fail.

Speed: with 4 farms, 60 days and about 460 rows per snapshot, one run a day, building the dataset takes about 6 seconds in PowerShell 7
and about 40 seconds in Windows PowerShell 5.1 (mostly the severity model applied to every row and `ConvertFrom-Json`). A typical farm is several times faster.
