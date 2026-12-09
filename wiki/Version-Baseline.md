# Version baseline

Whether a server is **too old** is a fact that changes every month: a CVE is published, a SharePoint Public Update comes out, an operating system
reaches the end of its support. SPSWeather could not see any of it. The *.NET version* row only says that .NET Framework 4.8 or later is installed, and
it never counts as a check or as a problem, so a server that does not have the fix for a critical CVE, that runs an operating system that Microsoft no
longer updates, or that runs a SharePoint build that is no longer supported, passed without a word.

Since **3.9.0** SPSWeather compares the versions that each server runs with a **version baseline**: a data file that holds the end of support of
Windows Server, the build that fixes each CVE, every Public Update of SharePoint Server Subscription Edition and the minimum version of a component. The
facts that decide "too old" change every month and must not wait for a release of SPSWeather, so they are in a file, and the code only reads versions and
compares them. A new CVE or a new Public Update is a line in a file.

The check only **reads**: it never installs an update, and it **never downloads anything**. The servers that run SPSWeather often have no Internet
access, and a remote file that raises red alerts would be a trust risk. The baseline is the file that was shipped with your version of SPSWeather,
and the one that you complete yourself.

The check is **on by default**.

## The two files

| File | Who owns it | What happens to it |
|---|---|---|
| `Config\VersionBaseline.json` | SPSWeather | Shipped with each release and **replaced by an update** of SPSWeather. Do not edit it. |
| `Config\VersionBaseline.custom.json` | You | Optional. **Never replaced** by an update. Its entries are added to the shipped ones, and replace the shipped entry that has the same `Id` (see [How the two files merge](#how-the-two-files-merge)). |

The shipped file that is **missing, not JSON, or in a schema that this version does not know** gives one `NotChecked` row and nothing else: nothing can be
judged. An **entry that is not valid**, and a **custom file that cannot be used**, are **ignored**, so that one typo never stops the check, and each one is
reported as a **warning in the transcript of the run** (`Version baseline of farm 'CONTENT': ...`, once for each farm) and as a `[WARN]` line of
`Test-SPSWeatherReadiness.ps1`. These messages are about the **data files**, not about the configuration file: unlike the messages about the `VersionBaseline`
block (see [Configuration](#configuration)), they are **not written to the Event Log (Event ID 2001)**. Run `Test-SPSWeatherReadiness.ps1` after you edit the
custom file.

## What is read

One read-only remote session for each server of the farm, directly to it, with the account of the run (over CredSSP, like the other checks):

| What | From where |
|---|---|
| The Windows Server product name, build and revision (for instance 20348 and 5870) | `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion` (`ProductName`, `CurrentBuild`, `UBR`) |
| The .NET Framework `Release` key, and the **file version of each file that a .NET Framework CVE of the baseline names** (`System.Web.dll` unless the advisory gives another file) | `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full`, and the folder `Microsoft.NET\Framework64\v4.0.30319` of the Windows folder. The registry key only says 4.8 or 4.8.1; the file is the one that the fix changes |
| The SharePoint build | The file version of `Microsoft.SharePoint.dll` in the `ISAPI` folder of the SharePoint root of **each server** |
| The SharePoint Workflow Manager client, when it is installed | The uninstall registry (`Workflow Manager Client`, the highest version). A server without the client has nothing to say |

A value that cannot be read is left out and the others are still given: the row says which one was not read. A server that cannot be reached gives one
`NotChecked` row, and the other servers are still read.

## What is judged

**Within the same line, never as a raw number.** The same product ships in several lines, and each has its own fixed build. .NET Framework 4.8 is fixed at
`4.8.4813.0` and 4.8.1 at `4.8.9366.0` for CVE-2026-142748: a build `4.8.4806.0` of the 4.8.1 line is not fixed, though a raw comparison with `4.8.4813.0`
would pass it. The line of .NET Framework comes from the `Release` key (533320 or more is 4.8.1, 528040 or more is 4.8). **.NET Framework 4.7.2 and older is not supported by
SharePoint Server Subscription Edition**, which needs 4.8 or later: the baseline holds no fixed build for it, so a server that still has it is not judged
against the CVE, and it gets a `NotInBaseline` warning instead of silence (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)). The versions are
compared on four components, so `20348.5870` and `20348.5870.0.0` are the same build.

**Windows Server.** Its build gives its entry in the `Lifecycle` list (`20348` is Windows Server 2022). **Mainstream support ended while extended support
still runs is no problem**: it is said in the detail of the row that says the server is fine. What counts is the end of the **extended** support, on the day
that Microsoft gives as the last day: the server is judged from the day after.

**SharePoint Server Subscription Edition.** Every Public Update is supported for **one year: until the second Tuesday of the same month of the next
year** (the Microsoft servicing policy), and a farm must run a supported build. The end date is **computed** from the month of release, it is not typed in the
file: the November 2026 Public Update (`16.0.20326.20278`) is supported until 2027-11-09. The build of a server is matched with the most recent Public Update
of the file that is not above it. A build that is older than the oldest Public Update of the file is no longer supported. A build that is **newer** than the
last Public Update of the file is not a problem: it only means that the file does not know that update yet (the age of the file says whether it matters).

**A CVE.** An advisory of the file gives the fixed build of each line and, for .NET Framework, the **file** that the fix changes (`File`, `System.Web.dll` by
default): the version of that file on the server is compared with the fixed build of its line. A build below it is a failure for a Critical CVE and a warning
for a CVE below Critical. `MinSeverity` sets the lowest severity that is judged.

**What is fine is said.** A row `Verified` says what was judged and found fine (see below), so that the number of checks done shows in the email and in the
run history, and so that a silent report is not mistaken for a check that did not run.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `LifecycleEnded` | Failure | Windows Server is **past the end of its extended support**: Microsoft no longer releases security updates for it. |
| `LifecycleEnding` | Warning | The end of the extended support of Windows Server is **within `WarnBeforeEndDays` days** (90 by default). |
| `AdvisoryNotFixed` | Failure for a Critical CVE, Warning below Critical | The build of Windows, of .NET Framework (file version of the file that the CVE names, `System.Web.dll` by default, within its line) or of SharePoint is **under the build that fixes a CVE** of the baseline. The row gives the CVE, the installed build and the fixed one. |
| `BuildOutOfSupport` | Failure | The SharePoint build is **no longer supported**: its Public Update is past its end of support, or it is older than the oldest Public Update of the file. |
| `BuildSupportEnding` | Warning | The support of the SharePoint build ends **within `WarnBeforeEndDays` days**. |
| `BelowMinimum` | Warning, or Failure when the entry says `Critical` | A component is **under the minimum version** of an entry of the `Minimums` list (the Workflow Manager client under 16.0.19127.20336, KB5002799). The severity is the `Severity` of the entry. |
| `NotInBaseline` | Warning | The baseline **cannot judge** something that a server runs: it has no lifecycle entry for the Windows build, no fixed build for a .NET Framework older than 4.8, or no SharePoint Public Update at all. What is not judged is said, never skipped in silence (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)). |
| `BaselineStale` | Warning | The baseline is **older than `StaleAfterDays` days** (60 by default): a CVE or a Public Update published since is not in it, and what is said to be fine is only in line with that date. |
| `NotChecked` | Warning | A version **could not be read** (a server that does not answer, a build or a file that cannot be read, including a file that a CVE names and that is not on the server, a text that is not a version), or the baseline could not be read. The check was not done: it is neither a problem found nor a clean result. |
| `Verified` | Information | What was judged and found fine (see below). It has no recommendation, so it counts as healthy and never raises an alert. |

`NotChecked` cannot be turned off and cannot be an exception: what could not be read is never hidden. `VersionBaselineStatus` in `ExclusionRules` turns the
whole check off.

The row of a check has the farm, the server, the product (`Windows Server`, `.NET Framework`, `SharePoint Server`, `Workflow Manager client`, or `Versions`
for a row of the baseline itself), the check, a **target**, the detail and the recommendation. The target is what an exception names:

| Check | The target holds |
|---|---|
| `LifecycleEnded`, `LifecycleEnding` | The `Id` of the lifecycle entry (`WindowsServer2016`) |
| `AdvisoryNotFixed` | The `Id` of the CVE (`CVE-2026-142748`) |
| `BuildOutOfSupport`, `BuildSupportEnding` | The SharePoint build (`16.0.19127.20100`) |
| `BelowMinimum` | The `Id` of the minimum (`WorkflowManagerClient-KB5002799`) |
| `NotInBaseline` | The Windows build (`build 30000`), `.NET Framework older than 4.8` or `SharePointBuilds` (see below) |
| `BaselineStale` | `VersionBaseline.json` |
| `NotChecked`, `Verified` | Nothing |

### Why a row says NotInBaseline

`NotInBaseline` is the warning that says "the baseline cannot judge this", so that a gap in the baseline is seen and not mistaken for a clean server. It has three
causes, and each one is one warning row for each server that it concerns:

| Cause | Product | Target | When | What to do |
|---|---|---|---|---|
| The Windows build is not known | `Windows Server` | `build 30000` | The `Lifecycle` list has no entry for the Windows build of the server (a new version of Windows Server) | Add a `Lifecycle` entry for the build to `VersionBaseline.custom.json`, or update SPSWeather |
| .NET Framework older than 4.8 | `.NET Framework` | `.NET Framework older than 4.8` | The `Release` key is under 528040 (4.7.2 and older, which SharePoint Server Subscription Edition does not support) and at least one .NET Framework CVE is judged (`MinSeverity`) | Update .NET Framework to 4.8 or later: its CVE are judged from then on |
| No SharePoint build in the baseline | `SharePoint Server` | `SharePointBuilds` | The `SharePointBuilds` list holds no Public Update, in the shipped file and the custom file together | Update SPSWeather, or add the Public Updates to `VersionBaseline.custom.json` |

An exception names the target, the product or the server of the row like any other, and `NotInBaseline` in `Disabled` turns the three causes off.

## What a Verified row means

A `Verified` row says that the servers it lists are **in line with the baseline of its date**, and only for what was judged:

- `Windows Server 2022 is supported until 2031-10-14; mainstream support ended on 2026-10-13 (baseline of 2026-12-09)`
- `.NET Framework 4.8: System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748 (baseline of 2026-12-09)`
- `build 16.0.20326.20278 (the November 2026 Public Update, KB5002945) is supported until 2027-11-09 (baseline of 2026-12-09)`

The servers that have the same statement **share one row**, which lists their names. A row `Verified` is an **OK**, never an "all clear": it means "in line
with the baseline of that date", never "secure". A check that is **turned off**, a finding that an **exception** hides and a version that **was not read** are
**never said to be fine**. The row says when the baseline is older than `StaleAfterDays`, so that nobody trusts a file that nobody updates.

## The baseline file

The shipped file and the file of your site have the same format: a JSON object with a `SchemaVersion` (`1`), an `UpdatedOn` date, an optional `Notes` text (ignored) and
four lists. All the dates are text, `yyyy-MM-dd`. **The dates of the end of support are the last day of support, as Microsoft publishes them**: a server is judged
from the day after. A list that is absent is an empty list. A file whose `SchemaVersion` is not the one that this version reads is not used.

### Lifecycle

The end of support of Windows Server, by Windows build.

```json
{
  "Id": "WindowsServer2022",
  "Product": "WindowsServer",
  "Name": "Windows Server 2022",
  "WindowsBuild": 20348,
  "MainstreamEnd": "2026-10-13",
  "ExtendedEnd": "2031-10-14",
  "Source": "https://learn.microsoft.com/en-us/lifecycle/products/windows-server-2022"
}
```

`Id` (unique), `Product` (`WindowsServer`), `Name`, `WindowsBuild` (a number), `MainstreamEnd` and `ExtendedEnd` (the extended end is not before the mainstream end),
and an optional `Source`, which the recommendation of a row repeats. Windows Server 2016, 2019, 2022 and 2025 are in the shipped file.

### Advisories

A CVE, with the **fixed build of each line**.

```json
{
  "Id": "CVE-2026-142748",
  "Title": ".NET Framework Remote Code Execution Vulnerability",
  "Severity": "Critical",
  "Published": "2026-12-08",
  "Product": "DotNetFramework",
  "File": "System.Web.dll",
  "Fixed": { "4.8": "4.8.4813.0", "4.8.1": "4.8.9366.0" },
  "Kb": { "20348": { "4.8": "5137287", "4.8.1": "5137284" } },
  "Source": "https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-142748"
}
```

| Field | Meaning |
|---|---|
| `Id` | The CVE. It is the target of an exception. |
| `Severity` | `Critical` (a failure), `Important`, `Moderate` or `Low` (a warning). |
| `Product` | `DotNetFramework`, `WindowsServer` or `SharePointServer`. |
| `Fixed` | The fixed build of **each line**, which is what the installed version is compared with. For `DotNetFramework` the lines are `4.8` and `4.8.1`. For `WindowsServer` the line is the Windows build (`"20348": "20348.5870"`, the build and the revision). For `SharePointServer` it is `SE` (`"SE": "16.0.20326.20440"`). A line that is not in the table is not judged. |
| `Kb` | Optional. The KB number to install, as a text. Its shape depends on the product (see below). The recommendation of the row names it. |
| `File` | Optional, for a `DotNetFramework` CVE: the **name of the file** that the fix changes, read on every server. `System.Web.dll` when it is absent. It must be a plain DLL name (see below). |
| `Title`, `Published`, `Source` | Optional. For the people who read the row. |

**`Kb` for each product.** The KB numbers are **texts** (`"5137287"`, not a number). The update is not the same on every Windows build, so the shape follows the
product:

| Product | Shape of `Kb` | Example |
|---|---|---|
| `DotNetFramework` | A table by Windows build, then by line | `"Kb": { "20348": { "4.8": "5137287", "4.8.1": "5137284" } }` |
| `WindowsServer` | A table by Windows build, with the KB as a text | `"Kb": { "20348": "5041234" }` |
| `SharePointServer` | A table with the key `SE`, with the KB as a text | `"Kb": { "SE": "5002953" }` |

A KB that the table does not give for the server is not an error: the recommendation then says "the update that fixes the CVE for this version" and names no KB.

**`File`: a name, never a path.** For a .NET Framework CVE the check reads the version of the file that the fix changes, in the folder
`Microsoft.NET\Framework64\v4.0.30319` of the Windows folder of each server. The default is `System.Web.dll`, the file of CVE-2026-142748: a CVE that an update
fixes in another file of that folder (`System.Data.dll`, say) needs no release of SPSWeather, only the name of that file in its `File`. The value must be a **plain DLL
name**: letters, digits, `_`, `-` and `.`, ending in `.dll`, without `..` (the pattern `^[A-Za-z0-9_.-]+\.dll$`), **never a path**. The reason is that the name is sent to
every server and joined to that folder: a data file that you or an update can replace must never be able to make SPSWeather read another place of a server. An
advisory whose `File` is not such a name is **ignored**, with a message (the reader on the server refuses such a name again). `File` is checked for every advisory, but only a
`DotNetFramework` advisory uses it. A file that is not in that folder of a server gives a `NotChecked` row for it, never a clean result.

### SharePointBuilds

**Every** Public Update of SharePoint Server Subscription Edition, added at each new update. The end of support is **not typed**: it is computed.

```json
{ "Version": "16.0.20326.20440", "Kb": "5002953", "Released": "2026-12-08" }
```

`Version` is the file version of `Microsoft.SharePoint.dll` that the update gives, `Kb` is the KB number and `Released` is the date of release (`yyyy-MM-dd`, or
`yyyy-MM` for a month). The support of the update ends on the **second Tuesday of the month of `Released`, one year later**: this entry is supported until 2027-12-14.
An optional `SupportEnd` (`yyyy-MM-dd`) replaces the computed date for an update that Microsoft supports for a different time.

### Minimums

A minimum version that is neither a CVE nor an end of support, with its reason.

```json
{
  "Id": "WorkflowManagerClient-KB5002799",
  "Product": "WorkflowManagerClient",
  "Minimum": "16.0.19127.20336",
  "Severity": "Warning",
  "Kb": "5002799",
  "Reason": "The November 11, 2025 update fixes a bug that prevents workflows from loading correctly.",
  "Source": "https://support.microsoft.com/en-us/servicing/office/hotfix/sharepoint/november-11-2025-update-for-sharepoint-workflow-manager-kb5002799"
}
```

`Id`, `Product` (`WorkflowManagerClient`), `Minimum` (a version), `Severity` (`Warning` or `Critical`; a `Critical` minimum that is not reached is a failure),
and the optional `Kb`, `Reason` and `Source`. The first entry of the shipped file is the **SharePoint Workflow Manager client 16.0.19127.20336** (KB5002799): the
client must be updated on every server of the Workflow Manager farm and of the SharePoint farm.

## Adding a CVE or a Public Update day to day

Put it in `Config\VersionBaseline.custom.json`, the day it is published. Nothing else is needed: no release of SPSWeather, no restart of anything. The file is
read at each run.

**A CVE.** The page of the CVE in the Microsoft Security Response Center update guide gives the severity and the KB of each operating system, and the file list
of the update gives the version of the file for each line, and the name of the file when it is not `System.Web.dll` (add it as `File`). A custom file that adds a
.NET Framework CVE:

```json
{
  "SchemaVersion": 1,
  "UpdatedOn": "2026-12-09",
  "Advisories": [
    {
      "Id": "CVE-2027-0001",
      "Title": ".NET Framework Elevation of Privilege Vulnerability",
      "Severity": "Important",
      "Product": "DotNetFramework",
      "Fixed": { "4.8": "4.8.4820.0", "4.8.1": "4.8.9380.0" },
      "Kb": { "20348": { "4.8": "5140001", "4.8.1": "5140002" } },
      "Source": "https://msrc.microsoft.com/update-guide/vulnerability/CVE-2027-0001"
    }
  ]
}
```

**A Public Update.** Add the update that a server runs, from the Microsoft Learn page that lists the updates of SharePoint Server Subscription Edition:

```json
{
  "SchemaVersion": 1,
  "UpdatedOn": "2026-12-09",
  "SharePointBuilds": [
    { "Version": "16.0.20326.20500", "Kb": "5002960", "Released": "2026-12-09" }
  ]
}
```

The same custom file can hold the four lists. The end of support of that update is computed: 2027-12-14. Keep the `UpdatedOn` of the custom file honest: it is a
date that you checked the sources on, and the baseline is as recent as the later of the two dates (see [How the two files merge](#how-the-two-files-merge)). Check the file afterwards with
`Test-SPSWeatherReadiness.ps1`: it says how many entries each list holds, or which entry is not valid and is ignored.

## How the two files merge

The entries of the custom file are **added** to the shipped ones. An entry of the custom file **replaces** the shipped entry that has the same key, as a whole:
the `Id` for `Lifecycle`, `Advisories` and `Minimums`, and the `Version` for `SharePointBuilds`, without regard to case. So a site can correct a date, give a
CVE another severity, or lower a minimum, without editing the shipped file. The shipped file has to be valid for the check to run; a custom file that is not valid is ignored as a whole, with a message.

The `UpdatedOn` date of the baseline is the **later of the two dates** (the date of the shipped file when the custom file has none that is valid). It is the date that
`BaselineStale`, the `Verified` rows and `Test-SPSWeatherReadiness.ps1` use, so a custom file that you save with today's date makes the baseline look recent even
when the shipped file is old: write a date in it only after you checked the sources on that day.

## Exceptions

An exception is for a difference that is **deliberate**: a Windows Server 2016 server that goes on after the end of its extended support because an **Extended
Security Update** subscription covers it, a Workflow Manager client that is updated next week. It is a table with **`Check`** and at least one of **`Target`**,
**`Product`** (`Windows Server`, `.NET Framework`, `SharePoint Server` or `Workflow Manager client`) and **`Server`** (the short name or the FQDN), and an
optional **`Reason`** that is only for the people who read the file (it is never shown in the report or kept in the journal). Every part is matched **without
regard to case**; the target is the one of the table above.

```powershell
Exceptions = @(
    @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'Extended Security Update subscription' }
    @{ Check = 'LifecycleEnding'; Target = 'WindowsServer2016'; Server = 'APP1'; Reason = 'Extended Security Update subscription' }
    @{ Check = 'BelowMinimum'; Product = 'Workflow Manager client'; Server = 'WFM1'; Reason = 'updated next week' }
)
```

- An exception hides the finding, **and the statement that the subject is fine**: a server that an exception covers is not said to be in line with the baseline.
- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- A value that cannot be used (a name that is not a check, a `Product` that is not one of the four, a text that is not text, `NotChecked`) is reported (transcript,
  Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

## Configuration

An optional `VersionBaseline` block. The values below are the defaults:

```powershell
VersionBaseline = @{
    Disabled          = @()          # checks to turn off
    Exceptions        = @()          # deliberate differences
    WarnBeforeEndDays = 90           # days before an end of support from which a warning starts, from 0 to 3650
    StaleAfterDays    = 60           # age of the baseline file from which a warning says that it may be out of date, from 1 to 3650
    MinSeverity       = 'Critical'   # the lowest severity of a CVE that is judged
}
```

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `LifecycleEnded`, `LifecycleEnding`, `AdvisoryNotFixed`, `BuildOutOfSupport`, `BuildSupportEnding`, `BelowMinimum`, `NotInBaseline`, `BaselineStale` (without regard to case). A check that is turned off **also stops saying that its subject is fine**. Nothing is read when all eight are off. `NotChecked` cannot be turned off. |
| `Exceptions` | A list of tables, for the differences that are deliberate (see above). |
| `WarnBeforeEndDays` | A whole number of days, from 0 to 3650. An end of support (Windows Server, a SharePoint Public Update) that is within that many days is a warning. |
| `StaleAfterDays` | A whole number of days, from 1 to 3650. A baseline that is older is a warning (`BaselineStale`). |
| `MinSeverity` | `Critical`, `Important`, `Moderate` or `Low`. A CVE below this severity is **neither reported nor said to be fixed**. |

`VersionBaselineStatus` in `ExclusionRules` turns **the whole check** off: nothing is read on the servers, and `Test-SPSWeatherReadiness.ps1` does not read the
baseline file either (a `[SKIP]` line), so a file that is stale or not valid raises nothing for a check that is off.

A value that cannot be used (a bad number, a severity that does not exist, a block that is not a table, a name that is not a check) is reported (transcript,
Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and the default is used; a run is never stopped by it.

## What to do

- **`LifecycleEnded`, `LifecycleEnding`.** Plan the move of the server to a supported version of Windows Server. If an Extended Security Update subscription covers it,
  add an exception (above). SPSWeather never changes a server.
- **`AdvisoryNotFixed`.** Install the update that the row names (the KB, when the entry has one), then **restart the server**. Check the version afterwards:
  `$v = (Get-Item "$env:windir\Microsoft.NET\Framework64\v4.0.30319\System.Web.dll").VersionInfo; '{0}.{1}.{2}.{3}' -f $v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart`.
- **`BuildOutOfSupport`, `BuildSupportEnding`.** Install the latest Public Update of SharePoint Server Subscription Edition, then run the SharePoint Products
  Configuration Wizard on every server. Microsoft may ask for a supported build before it helps.
- **`BelowMinimum`.** Install the update that the row names: uninstall the old Workflow Manager client, install the new one, then the update.
- **`NotInBaseline`.** The target says why (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)). For a Windows build, add a `Lifecycle` entry to
  `VersionBaseline.custom.json`, or update SPSWeather: a new version of Windows Server needs an entry. For `.NET Framework older than 4.8`, update .NET Framework on the
  server. For `SharePointBuilds`, update SPSWeather or add the Public Updates to `VersionBaseline.custom.json`.
- **`BaselineStale`.** Update SPSWeather (each release ships a new baseline), or add the recent entries to `VersionBaseline.custom.json` (see above).
- **`NotChecked`.** The row says what was not read. Check that the account of the run can reach the server (CredSSP, `Test-SPSWeatherReadiness.ps1`) and read its registry
  and files; the check is done again at the next run. For a baseline that could not be read, restore `VersionBaseline.json` from the package, or check the custom file. For a file that a CVE names and that
  is not found, check the `File` of the advisory: it must be a file of `Microsoft.NET\Framework64\v4.0.30319`.

## In the report, the cockpit and the journal

- The dashboard has a section **Versions - Support and security updates** in its own **Versions & support** area, with the columns `Farm`, `Server`, `Product`,
  `Check`, `Target`, `Detail` and `Recommendation`. A failure counts as a failure and a warning as a warning, like the other checks; a `Verified` row counts as
  healthy (an OK in the counts of the dashboard, the email and the run history). The area is absent when there is no row (en-US, fr-FR).
- The short alert email lists the rows under **Versions**, with the server, the product and the check, and the detail. A `Verified` row is not listed: it has no
  recommendation.
- The cockpit follows a row from one run to the next by its **server, its check, its product and its target**: a build that changes in the detail stays the same item.
  A `Verified` row is not an item to watch.
- The journal of the runs records the **number** of exceptions (`VersionBaseline.Exceptions`), the two delays (`VersionBaseline.WarnBeforeEndDays`,
  `VersionBaseline.StaleAfterDays`) and the checks that are off (`VersionBaseline.<Check>`), never a server or a CVE.
- `Test-SPSWeatherReadiness.ps1` has a line `Key 'VersionBaseline'` when the block exists (a `[WARN]` for each value that cannot be used), and a line
  `Version baseline file` (in the `Config` folder next to the script):
  - `[ OK ]` with the date of the baseline, its age and the number of entries of each list;
  - `[WARN]` when the file is missing or not valid (`...: the versions are not checked`), once for each entry or custom file that is ignored, when the baseline is
    **older than `StaleAfterDays`** (the value of the block, 60 by default), and when its `UpdatedOn` date is **in the future** (`which is in the future`, with
    `(check the UpdatedOn date of the file)`: a date that is wrong would hide a baseline that is not updated);
  - `[SKIP]` when `VersionBaselineStatus` is in `ExclusionRules` (the file is not read: nothing is judged from it), and when `SPSWeather.Common` is not loaded.

## What it does not check yet

- **A file version proves that the update is installed, not that the server restarted** afterwards. A server that installed the update and did not restart can still
  run the old files. A pending restart is a possible follow-up.
- **The Workflow Manager server and SQL Server are not covered yet** (planned for 3.10.0): the lifecycle of SQL Server depends on the GDR or CU branch of each build, and the
  address of the Workflow Manager server would come from the SharePoint workflow configuration. Only the Workflow Manager **client** is read.
- **Windows Server 2016**: its extended support ends on **2027-01-12**. From the next day a server that still runs it is a `LifecycleEnded` failure, unless an Extended Security Update subscription
  covers it and an exception says so, and the warning `LifecycleEnding` starts `WarnBeforeEndDays` days before.
- **A Public Update is supported until the second Tuesday of the same month of the next year.** A build between two Public Updates of the file is judged as the update below it.
- **The baseline is only as recent as its file**: nothing is downloaded. When SPSWeather does not know a CVE or a Public Update yet, it cannot say that a server lacks it; add
  it to `VersionBaseline.custom.json`, or update SPSWeather.
- **A client version of Windows** (Windows 10 or 11) is not judged here.
- **.NET Framework 4.7.2 and older is not supported by SharePoint Server Subscription Edition**, which needs 4.8 or later. Its CVE are not judged (the baseline holds no
  fixed build for it): the server gets a `NotInBaseline` warning, not a clean result.
- **A file that a CVE names must be in the folder `Microsoft.NET\Framework64\v4.0.30319`** of the Windows folder, and be named by its plain file name.
