# Version baseline

Whether a server is **too old** is a fact that changes every month: a CVE is published, a SharePoint Public Update comes out, an operating system
reaches the end of its support. SPSWeather could not see any of it. The *.NET version* row only says that .NET Framework 4.8 or later is installed, and
it never counts as a check or as a problem, so a server that does not have the fix for a critical CVE, that runs an operating system that Microsoft no
longer updates, or that runs a SharePoint build that is no longer supported, passed without a word.

Since **3.9.0** SPSWeather compares the versions that each server runs with a **version baseline**: a data file that holds the end of support of
Windows Server, the build that fixes each CVE, every Public Update of SharePoint Server Subscription Edition and the minimum version of a component.
Since **3.10.0** it also holds the end of support and the security updates of **SQL Server** (see [SQL Server](#sql-server)). It also judges the **applications that you declare** (Notepad++, SQL Server Management Studio, Visual Studio Code, a backup agent) from a few
lines of your own file, with no release of SPSWeather (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)). The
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
judged. An **entry that is not valid**, and a **custom file that cannot be used**, are **ignored** (every entry is read **apart from the others**: whatever is wrong with one
is a message about that entry and never an exception that would discard the whole file), so that one typo never stops the check, and each one is
reported as a **warning in the transcript of the run** (`Version baseline of farm 'CONTENT': ...`, once for each farm) and as a `[WARN]` line of
`Test-SPSWeatherReadiness.ps1`. These messages are about the **data files**, not about the configuration file: unlike the messages about the `VersionBaseline`
block (see [Configuration](#configuration)), they are **not written to the Event Log (Event ID 2001)**. Run `Test-SPSWeatherReadiness.ps1` after you edit the
custom file.

## What is read

One read-only remote session for each server of the farm, directly to it, with the account of the run (over CredSSP, like the other checks):

| What | From where |
|---|---|
| The Windows Server product name, build and revision (for instance 20348 and 5870) | `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion` (`ProductName`, `CurrentBuild`, `UBR`) |
| The .NET Framework `Release` key and its version text (`Version`, for instance `4.8.04161`), and the **file version of each file that a .NET Framework CVE of the baseline names** (`System.Web.dll` unless the advisory gives another file) | `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full` (`Release` and `Version`), and the folder `Microsoft.NET\Framework64\v4.0.30319` of the Windows folder. The registry key only says 4.8 or 4.8.1; the file is the one that the fix changes. The version text is what the rows of the *.NET Framework* section say (see [In the report, the cockpit and the journal](#in-the-report-the-cockpit-and-the-journal)) |
| The SharePoint build | The file version of `Microsoft.SharePoint.dll` in the `ISAPI` folder of the SharePoint root of **each server** |
| The SQL Server version of each SQL server of the farm | **Not read again**: the instances that the SQL checks already read in the same run (`SERVERPROPERTY('ProductVersion')`, `ProductLevel` and `ProductUpdateLevel`, see [SQL Server checks](Health-Checks#sql-server-checks)), with the account of the run. The SQL servers are the ones that the databases of the farm use |
| The programs installed on the server (name and version), **only when a file declares an application** | The same two uninstall keys (`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall` and its `WOW6432Node` view), read **once** whatever the number of applications: the `DisplayName` and the `DisplayVersion` of each program leave the server, nothing else (no path, no uninstall string). The baseline file is **never sent to a server**: the script that runs there is fixed, and the match is done by SPSWeather (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)). The reader tells two cases apart: **Read** and **Unreadable** (the keys could not be read) |
| The SharePoint Workflow Manager client, when it is installed | The uninstall registry (`Workflow Manager Client`, the highest version). The reader tells three cases apart: **Absent** (the list of the programs was read and holds no client: the server has nothing to say), **Installed** (with its version) and **Unreadable** (the list of the programs could not be read, or an entry of the client has no version) |

A value that cannot be read is left out and the others are still given: the row says which one was not read. A server that cannot be reached gives one
`NotChecked` row, and the other servers are still read. A farm whose **list of servers cannot be read** gets **one `NotChecked` row** (product `Versions`, no server: *The list
of the servers of the farm could not be read: the versions of the servers were not checked*) instead of nothing, unless the check is excluded; it is done again at the next run. That row is about
no product, so the report shows it in its own section, *Versions - Baseline and checks not done*.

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
last Public Update of the file is supported **at least until the end of that last update**. A `Verified` row says so (*supported at least until 2027-12-14*) only while that
day has not passed, and **never** when an exception or a check that is turned off covers the build. Once the end of the last update of the file has passed, the file is too old to
tell until when the build is supported: the server gets a `NotInBaseline` warning (*the baseline is too old to tell*), see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline).

**A CVE.** An advisory of the file gives the fixed build of each line and, for .NET Framework, the **file** that the fix changes (`File`, `System.Web.dll` by
default): the version of that file on the server is compared with the fixed build of its line. A build below it is a failure for a Critical CVE and a warning
for a CVE below Critical. `MinSeverity` sets the lowest severity that is judged.

- **.NET Framework: one row for a file that is not read.** A file that cannot be read gives **one** `NotChecked` row for that file, however many CVE name it, and the CVE that
  name another file are still judged. The **name of the file is the target of the row**: two files that cannot be read are two rows with two identities, so that the cockpit
  follows each one and neither hides the other.
- **Windows Server: the revision is a number.** The build and the revision (`20348.5870`) are compared with the fixed build. A revision that is **not a number** is a
  `NotChecked` row, it is never read as 0; `0` is a real revision and is judged like any other.

**What is fine is said.** A row `Verified` says what was judged and found fine (see below), so that the number of checks done shows in the email and in the
run history, and so that a silent report is not mistaken for a check that did not run.

## SQL Server

The SQL Server version of each SQL server of the farm is judged like the other products, with the same checks, but its updates have particularities of their own.

**The version comes from the instance.** The SQL checks read the version of each SQL server of the farm (`SQLInstanceStatus`) and the version baseline judges **those
instances**: there is no second connection and no remote session for it. The SQL servers are the ones that the **databases of the farm use**, reached as SharePoint reaches
them (an alias, a name). An instance that two aliases reach is judged **once**, by the name that SQL Server says, and a row of SQL Server is named by that name. The check needs
that read: when **every** SQL check is in `ExclusionRules` (`SQLInstanceStatus`, `SQLDatabaseStatus`, `SQLDiskStatus`, `SQLAvailabilityStatus` and `SQLAliasStatus`), the SQL servers are
not read, SQL Server is **not judged**, and the transcript of the run says so. An instance that cannot be reached is a `NotChecked` row that says why, and the others are still judged.

**A security update has two fixed builds, one for each servicing track.** The builds of SQL Server 2022 have three shapes:

| Shape | Example (SQL Server 2022) | Track |
|---|---|---|
| RTM, then **GDR** (General Distribution Release: the security fixes on the RTM base) | RTM `16.0.1000.6`, GDR `16.0.1230.4` | GDR, `16.0.1xxx` |
| **CU** (cumulative update, which carries its own security fixes) | CU1 `16.0.4003.1`, CU28 `16.0.4325.4` | CU, `16.0.4xxx` |
| **CU + GDR** (a security update on top of a cumulative update) | CU28 + GDR `16.0.4335.5` | CU, `16.0.4xxx`, above its CU |

A build is judged against the fixed build **of its own track**, and never as a raw number across the tracks: `16.0.1230.4` is under `16.0.4335.5` as a number, and is the fixed
build of the GDR track. Inside a track the builds only go up, and a later cumulative update contains the fixes of the earlier ones, so a build is fixed when it is **at or above
the fixed build of its track**. The track comes from the build: **a build under the first cumulative update of its major version (`CuStart` of its lifecycle entry,
`16.0.4003.1` for SQL Server 2022) is on the GDR track, any other build is on the CU track.** `ProductBuildType` is not used: a `CU28 + GDR` build is a GDR *release* on the CU *track*.
An update that gives no fixed build for the track of a build is not judged for it, and says nothing about it.

**One update fixes many CVE.** The baseline has one entry for each security update **and each major version** (`SQL2022-2026-12`), with the CVE that it fixes (`Cves`), its fixed
build on each track and its KB. The row says which update the build lacks, on which track, with which KB, and how many CVE the update fixes.

**Microsoft rates these updates Important.** The monthly security updates of SQL Server are rated Important by the update guide (for the update of December 8, 2026, 99 CVE over the
four versions, the highest CVSS score 8.8), so with the default `MinSeverity` (`Critical`) they are **neither reported nor said to be fixed**. Set `MinSeverity = 'Important'` to judge
them: a build under the fix is then a **warning**. The **end of support** of SQL Server is judged whatever `MinSeverity` says.

**A minimum build** (`Minimums`, product `SqlServer`) is a build of four components of one major version, and is compared with the servers of **that major version only**: a
minimum of `13.0.6300.2` (SQL Server 2016 Service Pack 3) says nothing about a SQL Server 2022.

**SQL Server 2016.** Its extended support ended on **2026-07-14**: every SQL Server 2016 is a `LifecycleEnded` failure, unless an Extended Security Update subscription covers it and
an exception says so (as for Windows Server 2016). It has no security update of December 2026, and the baseline holds none for it.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `LifecycleEnded` | Failure | Windows Server or SQL Server is **past the end of its extended support**: Microsoft no longer releases security updates for it. |
| `LifecycleEnding` | Warning | The end of the extended support of Windows Server or of SQL Server is **within `WarnBeforeEndDays` days** (90 by default). |
| `AdvisoryNotFixed` | Failure for a Critical CVE, Warning below Critical | The build of Windows, of .NET Framework (file version of the file that the CVE names, `System.Web.dll` by default, within its line), of SharePoint of SQL Server (within its track, see [SQL Server](#sql-server)) or of an application that a file declares (within its major version, see [Adding an application to the baseline](#adding-an-application-to-the-baseline)) is **under the build that fixes a CVE or a security update** of the baseline. The row gives the CVE or the update, the installed build and the fixed one. |
| `BuildOutOfSupport` | Failure | The SharePoint build is **no longer supported**: its Public Update is past its end of support, or it is older than the oldest Public Update of the file. |
| `BuildSupportEnding` | Warning | The support of the SharePoint build ends **within `WarnBeforeEndDays` days**. |
| `BelowMinimum` | Warning, or Failure when the entry says `Critical` | A component is **under the minimum version** of an entry of the `Minimums` list (the Workflow Manager client under 16.0.19127.20336, KB5002799, a SQL Server under the minimum build of its version, or an application that a file declares). The severity is the `Severity` of the entry. |
| `NotInBaseline` | Warning | The baseline **cannot judge** something that a server runs: it has no lifecycle entry for the Windows build, no fixed build for a .NET Framework older than 4.8, no SharePoint Public Update at all, or no Public Update that is recent enough for a SharePoint build that is newer than the last one of the file, no lifecycle entry for the major version of a SQL Server, no way to tell the track of a SQL Server build, or, for an application that a file declares, no fixed version of a CVE for its major version. What is not judged is said, never skipped in silence (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)). |
| `BaselineStale` | Warning | The baseline is **older than `StaleAfterDays` days** (60 by default), it has **no valid `UpdatedOn` date** (*no valid UpdatedOn*), or its date is **in the future** (*which is in the future*): a CVE or a Public Update published since is not in it, and what is said to be fine is only in line with that date, which a date that cannot be right does not give. |
| `NotChecked` | Warning | A version **could not be read** (a server that does not answer, a build, a revision or a file that cannot be read, including a file that a CVE names and that is not on the server, a Workflow Manager client that cannot be read, the list of the programs of a server, or an application whose entries have no version that is a version, a text that is not a version), the **list of the servers of the farm** could not be read, or the baseline could not be read. The check was not done: it is neither a problem found nor a clean result. |
| `Verified` | Information | What was judged and found fine (see below). It has no recommendation, so it counts as healthy and never raises an alert. |

`NotChecked` cannot be turned off and cannot be an exception: what could not be read is never hidden. `VersionBaselineStatus` in `ExclusionRules` turns the
whole check off.

The row of a check has the farm, the server, the product (`Windows Server`, `.NET Framework`, `SharePoint Server`, `Workflow Manager client`, `SQL Server`, the name of an application
that a file declares, or `Versions` for a row of the baseline itself), the check, a **target**, the detail and the recommendation. The product also decides the **section of the report** that shows the
row (see [In the report, the cockpit and the journal](#in-the-report-the-cockpit-and-the-journal)). The target is what an exception names:

| Check | The target holds |
|---|---|
| `LifecycleEnded`, `LifecycleEnding` | The `Id` of the lifecycle entry (`WindowsServer2016`, `SqlServer2016`) |
| `AdvisoryNotFixed` | The `Id` of the CVE (`CVE-2026-142748`), or of the SQL Server security update (`SQL2022-2026-12`) |
| `BuildOutOfSupport`, `BuildSupportEnding` | The SharePoint build (`16.0.19127.20100`) |
| `BelowMinimum` | The `Id` of the minimum (`WorkflowManagerClient-KB5002799`, `NotepadPlusPlus-8.6`) |
| `NotInBaseline` | The Windows build (`build 30000`), `.NET Framework older than 4.8`, `SharePointBuilds`, the SharePoint build (`16.0.20500.20000`), the version of SQL Server (`SQL Server 18.0`), the `Id` of a SQL Server update, or the `Id` of a CVE of an application (see below) |
| `BaselineStale` | `VersionBaseline.json` |
| `NotChecked`, `Verified` | Nothing |

### Why a row says NotInBaseline

`NotInBaseline` is the warning that says "the baseline cannot judge this", so that a gap in the baseline is seen and not mistaken for a clean server. It has eight
causes, and each one is one warning row for each server that it concerns:

| Cause | Product | Target | When | What to do |
|---|---|---|---|---|
| The Windows build is not known | `Windows Server` | `build 30000` | The `Lifecycle` list has no entry for the Windows build of the server (a new version of Windows Server) | Add a `Lifecycle` entry for the build to `VersionBaseline.custom.json`, or update SPSWeather |
| .NET Framework older than 4.8 | `.NET Framework` | `.NET Framework older than 4.8` | The `Release` key is under 528040 (4.7.2 and older, which SharePoint Server Subscription Edition does not support) and at least one .NET Framework CVE is judged (`MinSeverity`) | Update .NET Framework to 4.8 or later: its CVE are judged from then on |
| No SharePoint build in the baseline | `SharePoint Server` | `SharePointBuilds` | The `SharePointBuilds` list holds no Public Update, in the shipped file and the custom file together | Update SPSWeather, or add the Public Updates to `VersionBaseline.custom.json` |
| The baseline is too old to tell | `SharePoint Server` | `16.0.20500.20000` | The build of the server is newer than the last Public Update of the baseline, and the support of that update **has ended** (today is after its end date): the file cannot say until when the build is supported | Update SPSWeather, or add the Public Updates that were published since to `VersionBaseline.custom.json` |
| The SQL Server version is not known | `SQL Server` | `SQL Server 18.0` | The `Lifecycle` list has no entry for the major version of a SQL server (a new version of SQL Server): its end of support and its security updates are not judged | Add a `Lifecycle` entry for it (with its `CuStart`) to `VersionBaseline.custom.json`, or update SPSWeather |
| The track of a SQL Server build is not known | `SQL Server` | `SQL Server 16.0` | The lifecycle entry of the major version has **no `CuStart`**, and a security update that is judged (`MinSeverity`) gives fixed builds for that version | Add the `CuStart` (the build of the first cumulative update, as `16.0.4003.1`) to the lifecycle entry, or update SPSWeather |
| The major version of an application is not in the CVE | `Notepad++` | `CVE-2026-0001` | The `Fixed` table of a CVE of an application that a file declares has **no entry for the major version** of the installed version, and no `All` (the product is the name of the application, the target the `Id` of the CVE): the CVE is **not judged** for that server | Add the major version, or `All`, to `Fixed` of the entry in `VersionBaseline.custom.json`, or remove the entry if the application is not concerned |
| A fixed build is not on its track | `SQL Server` | `SQL2022-2026-12` | The fixed build that the update gives for a track (the target is the `Id` of the update) is not a build of that track: a GDR build from the first cumulative update on, or a CU build under it. The update is **not judged** for that server, so that a typo does not switch it off in silence | Correct the fixed builds of the entry in `VersionBaseline.custom.json`, or update SPSWeather |

An exception names the target, the product or the server of the row like any other, and `NotInBaseline` in `Disabled` turns the eight causes off.

## What a Verified row means

A `Verified` row says that the servers it lists are **in line with the baseline of its date**, and only for what was judged:

- `Windows Server 2022 is supported until 2031-10-14; mainstream support ended on 2026-10-13 (baseline of 2026-12-09)`
- `.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748 (baseline of 2026-12-09)`
- `build 16.0.20326.20278 (the November 2026 Public Update, KB5002945) is supported until 2027-11-09 (baseline of 2026-12-09)`
- `SQL Server 2022 is supported until 2033-01-11; build 16.0.4335.5 is on the CU track and has the fix for SQL2022-2026-12 (baseline of 2026-12-09)`
- `build 16.0.20500.20000 is newer than the last Public Update of the baseline (16.0.20326.20440, December 2026), supported at least until 2027-12-14 (baseline of 2026-12-09)`

The servers that have the same statement **share one row**, which lists their names. A row `Verified` is an **OK**, never an "all clear": it means "in line
with the baseline of that date", never "secure". A check that is **turned off**, a finding that an **exception** hides and a version that **was not read** are
**never said to be fine**, and a build that is newer than the last Public Update of the file is said to be fine only until the end of that update. The row says when the baseline is older than `StaleAfterDays`, so that nobody trusts a file that nobody updates.

## The baseline file

The shipped file and the file of your site have the same format: a JSON object with a `SchemaVersion` (`1`), an `UpdatedOn` date, an optional `Notes` text (ignored) and
four lists, and an optional fifth one, `Products`, for the applications that you declare (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)). All the dates are text, `yyyy-MM-dd`. **The dates of the end of support are the last day of support, as Microsoft publishes them**: a server is judged
from the day after. A list that is absent is an empty list. A file whose `SchemaVersion` is not the one that this version reads is not used. What the loader accepts is
summarised in [What is checked when the file is read](#what-is-checked-when-the-file-is-read).

### Lifecycle

The end of support of Windows Server, by Windows build, and of SQL Server, by major version.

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

`Id` (unique), `Product` (`WindowsServer`), `Name`, `WindowsBuild` (a whole number from 1 to 999999999), `MainstreamEnd` and `ExtendedEnd` (the extended end is not before the mainstream end),
and an optional `Source`, which the recommendation of a row repeats. Windows Server 2016, 2019, 2022 and 2025 are in the shipped file.

A **SQL Server** entry has the `Product` `SqlServer`, a **`SqlMajor`** (a whole number from 1 to 99: 16 is SQL Server 2022) instead of the `WindowsBuild`, and an optional
**`CuStart`**, the build of the **first cumulative update** of that version, which is where the CU track starts (see [SQL Server](#sql-server)). The `CuStart` is a build of four
components of the major version (`16.0.4003.1`); without it the track of a build is not known and the security updates of that version are not judged (`NotInBaseline`). SQL Server 2016, 2017, 2019, 2022 and 2025 are in the shipped file.

```json
{
  "Id": "SqlServer2022",
  "Product": "SqlServer",
  "Name": "SQL Server 2022",
  "SqlMajor": 16,
  "CuStart": "16.0.4003.1",
  "MainstreamEnd": "2028-01-11",
  "ExtendedEnd": "2033-01-11",
  "Source": "https://learn.microsoft.com/en-us/lifecycle/products/sql-server-2022"
}
```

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
| `Product` | `DotNetFramework`, `WindowsServer`, `SharePointServer`, `SqlServer` or the `Key` of an application that `Products` declares. |
| `Fixed` | The fixed build of **each line**, which is what the installed version is compared with. For `DotNetFramework` the lines are `4.8` and `4.8.1`. For `WindowsServer` the line is the Windows build (`"20348": "20348.5870"`, the build and the revision, **not** the `10.0.20348.5870` of the update guide). For `SharePointServer` it is `SE` (`"SE": "16.0.20326.20440"`). For `SqlServer` it is the major version and the minor, as `16.0`, and for each line the build of **each track** (`GDR`, `CU`): `"16.0": { "GDR": "16.0.1230.4", "CU": "16.0.4335.5" }`. The builds are checked for their product when the file is read (see below). A line that is not in the table is not judged. |
| `Kb` | Optional. The KB number to install, as a text. Its shape depends on the product (see below). The recommendation of the row names it. |
| `Cves` | Optional. The CVE that the entry fixes, as a list of CVE numbers (`"CVE-2026-116937"`), upper case, once each. For a SQL Server security update, which fixes many CVE: one entry for each update and each major version, with the list. The row says how many CVE the update fixes. The judge never asks for the list. |
| `File` | Optional, for a `DotNetFramework` CVE: the **name of the file** that the fix changes, read on every server. `System.Web.dll` when it is absent. It must be a plain DLL name (see below). |
| `Title`, `Published`, `Source` | Optional. For the people who read the row. |

**`Kb` for each product.** The KB numbers are **texts** (`"5137287"`, not a number). The update is not the same on every Windows build, so the shape follows the
product:

| Product | Shape of `Kb` | Example |
|---|---|---|
| `DotNetFramework` | A table by Windows build, then by line | `"Kb": { "20348": { "4.8": "5137287", "4.8.1": "5137284" } }` |
| `WindowsServer` | A table by Windows build, with the KB as a text | `"Kb": { "20348": "5041234" }` |
| `SharePointServer` | A table with the key `SE`, with the KB as a text | `"Kb": { "SE": "5002953" }` |
| `SqlServer` | A table by line (`16.0`), then by track, with the KB as a text | `"Kb": { "16.0": { "GDR": "5136059", "CU": "5133578" } }` |

A KB that the table does not give for the server is not an error: the recommendation then says "the update that fixes the CVE for this version" and names no KB.

**`Fixed` for each product.** The builds are **checked for their product** when the file is read, because a line that the judge never asks for, or a build that no
server can ever have, would switch the CVE off without a word:

| Product | The key (the line) | The value (the fixed build) | Refused, for instance |
|---|---|---|---|
| `DotNetFramework` | Exactly `4.8` or `4.8.1` | A build that starts with 4 (`4.8.4813.0`) | the line `4.8.0` or `4.7.2`; the build `10.0.4813.0` |
| `WindowsServer` | The Windows build, a whole number **without a leading zero** (`20348`) | `<build>.<revision>` (`20348.5900`): two numbers, the first one is the key | `10.0.20348.5900`; `20348.5900.1`; `17763.5000` under the key `20348`; the key `020348`, which no server has |
| `SharePointServer` | `SE` | A build of 16.0 (`16.0.20326.20440`) | the line `2019`; the build `15.0.5000.1000` |
| `SqlServer` | The major version and the minor, as `16.0` (a number from 1 to 99, then `.0`), then the track `GDR` or `CU` (without regard to case) | A build of four components of that major version (`16.0.4335.5`); when both tracks are given, the GDR build is **under** the CU build | the line `16` or `16.1`; the track `SP`; the build `15.0.2220.5` under the line `16.0`; the build `16.0.4335`; the two tracks swapped |
| An application | The **major version** of the installed version (`20`, a whole number of 1 to 9 digits, without regard to a leading zero), or `All` | A version of two to four components; under a major version it must be **of that major version** (`20.2.30.0` under `20`) | the key `20.2`; the key `latest`; `19.5.0.0` under the key `20`; the version `8` (one component); the keys `8` and `08` together |

**From the update guide to `Fixed` for Windows Server.** The Microsoft Security Response Center update guide gives the build of Windows as `10.0.20348.5900`: write
`20348.5900`, that is **remove the leading `10.0.`** (the key `20348` is the build, and the value starts with it). Left as `10.0.20348.5900` the build would never match a
server and the CVE would be switched off in silence, so the loader refuses it, with a message. A custom advisory that has the `Id` of a shipped one and a `Fixed` that is
not valid is refused like any other: it does not replace the shipped one, which **stays**.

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

`Version` is the file version of `Microsoft.SharePoint.dll` that the update gives (a build of 16.0, on four components: `16.0.20326` and `16.0.20326.0` are the same build), `Kb` is the KB number and `Released` is the date of release (`yyyy-MM-dd`, or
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

`Id`, `Product` (`WorkflowManagerClient`, `SqlServer` or the `Key` of an application that `Products` declares), `Minimum` (a version), `Severity` (`Warning` or `Critical`; a `Critical` minimum that is not reached is a failure),
and the optional `Kb`, `Reason` and `Source`. The first entry of the shipped file is the **SharePoint Workflow Manager client 16.0.19127.20336** (KB5002799): the
client must be updated on every server of the Workflow Manager farm and of the SharePoint farm.

For `SqlServer` the `Minimum` is a **build of four components of one major version** (`13.0.6300.2`: a minor version other than 0, or a build of fewer components, is refused), and it is compared
with the SQL servers **of that major version only** (see [SQL Server](#sql-server)). The shipped file holds none: a site adds one for a Service Pack or a build that it requires.

### What is checked when the file is read

Each entry is read **apart from the others**: an entry that does not follow the rules below is reported (a message, see [The two files](#the-two-files)) and **ignored**, and
the other entries are used. A number that is out of range, a year that does not exist or a value of another type is such a message, never an exception.

| Subject | Rule |
|---|---|
| The file | One JSON **object**: a file whose root is a **list** (`[ ... ]`) is refused. |
| `SchemaVersion` | Exactly the whole number `1`. A text (`"1"`), a decimal (`1.0`) or another number is refused, and the file is not used. |
| A date | `yyyy-MM-dd`, or `yyyy-MM` (the first day of that month: write the whole day for an end of support). The year is from **1990 to 2200**. A date that **has a time** (`2026-12-09T10:00:00`) is refused. |
| `WindowsBuild` | A whole number from **1 to 999999999**. |
| `SqlMajor` | A whole number from **1 to 99**. `CuStart`, when given, is a build of four components of that major version, with a minor version of 0 (`16.0.4003.1`). |
| `Version` of a SharePoint build | A build of 16.0 (`16.0.x.y`), compared on four components: `16.0.20326` and `16.0.20326.0` are the same build, and the same entry. |
| `Fixed` | The shape that its product needs (see above). |
| `Products` | A list of entries, each read apart (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)): a `Key` (`^[A-Za-z][A-Za-z0-9]{0,63}$`, never the key of a product that SPSWeather judges by itself), a `Name` (100 characters at most, one line, never the name of such a product) and a `Detect` of the type `UninstallEntry` whose `DisplayName` is an expression that starts with `^`, has a letter or a digit, is valid and has 200 characters at most. |
| `File` | A plain DLL name (see above). |
| `Cves` | A list of CVE numbers (`CVE-2026-116937`): a text, a number that is not a CVE or a null in the list refuses the entry. |

## Adding a CVE, a Public Update or a SQL Server update day to day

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

**A SQL Server security update.** The page of the update on Microsoft Support (*SQL Server 2022 build versions*, then the page of the update) gives the **fixed build of each track** and the
KB, and lists the CVE. One entry for each update and each major version, with the CVE in `Cves`, the GDR build **under** the first cumulative update and the CU build from it (see [SQL Server](#sql-server)):

```json
{
  "SchemaVersion": 1,
  "UpdatedOn": "2026-12-09",
  "Advisories": [
    {
      "Id": "SQL2022-2027-01",
      "Title": "SQL Server 2022 security update, January 2027",
      "Severity": "Important",
      "Published": "2027-01-12",
      "Product": "SqlServer",
      "Cves": [ "CVE-2027-0100", "CVE-2027-0101" ],
      "Fixed": { "16.0": { "GDR": "16.0.1240.6", "CU": "16.0.4345.2" } },
      "Kb": { "16.0": { "GDR": "5140001", "CU": "5140002" } },
      "Source": "https://support.microsoft.com/en-us/servicing/sql/sql-server-2022/"
    }
  ]
}
```

A new **major version** of SQL Server needs a `Lifecycle` entry (with its `CuStart`, the build of its first cumulative update), or its servers get a `NotInBaseline` warning.

The same custom file can hold the four lists. The end of support of that update is computed: 2027-12-14. Keep the `UpdatedOn` of the custom file honest: it is a
date that you checked the sources on, and the baseline is as recent as the later of the two dates (see [How the two files merge](#how-the-two-files-merge)). Check the file afterwards with
`Test-SPSWeatherReadiness.ps1`: it says how many entries each list holds, or which entry is not valid and is ignored.

## Adding an application to the baseline

SPSWeather judges Windows Server, SharePoint Server, .NET Framework, the Workflow Manager client and SQL Server by itself. **Any other program installed on your servers**
(Notepad++, SQL Server Management Studio, Visual Studio Code, a backup agent) can be judged too, from **your own file**, with **no release of SPSWeather and no code**: you say
how to recognise the program, and which version is too old. The same file also says which version fixes a CVE.

It works for a program that the server lists in its **uninstall registry** (`HKLM`, the two views), which is what *Programs and Features* shows: the name of the entry is its
`DisplayName`, and its version is its `DisplayVersion`. To find them on a server:

```powershell
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object { $_.DisplayName } | Select-Object DisplayName, DisplayVersion | Sort-Object DisplayName
```

### 1. Declare the application

In `Config\VersionBaseline.custom.json`, in the list `Products`, and then give it a minimum, a CVE, or both. A custom file that judges Notepad++:

```json
{
  "SchemaVersion": 1,
  "UpdatedOn": "2026-12-10",
  "Products": [
    {
      "Key": "NotepadPlusPlus",
      "Name": "Notepad++",
      "Detect": { "Type": "UninstallEntry", "DisplayName": "^Notepad\\+\\+" }
    }
  ],
  "Minimums": [
    { "Id": "NotepadPlusPlus-8.6", "Product": "NotepadPlusPlus", "Minimum": "8.6.0", "Severity": "Warning", "Reason": "Our packaging starts at 8.6." }
  ],
  "Advisories": [
    {
      "Id": "CVE-2026-0001",
      "Title": "Notepad++ arbitrary code execution",
      "Severity": "Critical",
      "Product": "NotepadPlusPlus",
      "Fixed": { "All": "8.7.0" },
      "Source": "https://example.com/advisory"
    }
  ]
}
```

| Field of an application | Meaning |
|---|---|
| `Key` | The name that `Minimums` and `Advisories` use for the application (`Product`). Letters and digits, 64 at most, starting with a letter. **Not** the key of a product that SPSWeather judges by itself (`WindowsServer`, `SharePointServer`, `DotNetFramework`, `WorkflowManagerClient`, `SqlServer`, `Applications`, `Versions`), without regard to case. |
| `Name` | The text of the `Product` column of its rows, which an exception names. 100 characters at most, on one line, and **not** the name of a product that SPSWeather judges by itself. Two applications never have the same name. |
| `Detect` | How it is recognised. `Type` is `UninstallEntry` (the only one for now), and `DisplayName` is a **regular expression** that is matched, **without regard to case**, with the `DisplayName` of every program of the server. |

**The pattern.** It must **start with `^`**, so that it names the beginning of a name and never a word in the middle of another (`^Notepad\+\+` is `Notepad++ (64-bit x64)`, and
is not `My Notepad++ plugin`), have a letter or a digit (`^.*` would be every program) and be valid, with 200 characters at most. In JSON a backslash is written twice. An entry
that does not follow the rules is **ignored with a message** (see [What is checked when the file is read](#what-is-checked-when-the-file-is-read)). The file is edited by a site, so a
match that takes more than **one second** is stopped, and gives a `NotChecked` row for that application: it never stops the run.

**`Fixed` for an application.** The key is the **major version** of the installed version, or `All`; the value is the first version that has the fix. A table for a program that has
several supported lines (SQL Server Management Studio 19 and 20), written once:

```json
{
  "SchemaVersion": 1,
  "UpdatedOn": "2026-12-10",
  "Products": [
    { "Key": "Ssms", "Name": "SQL Server Management Studio", "Detect": { "Type": "UninstallEntry", "DisplayName": "^SQL Server Management Studio" } }
  ],
  "Advisories": [
    {
      "Id": "CVE-2026-0002",
      "Severity": "Critical",
      "Product": "Ssms",
      "Fixed": { "20": "20.2.30.0", "19": "19.5.0.0" }
    }
  ]
}
```

A CVE is judged from the severity that `MinSeverity` says (`Critical` by default, see [Configuration](#configuration)). A server is judged on the fixed version **of its own major version**, never as a raw number across the lines; the major version that is listed wins over `All`, and `All` is for the
others. A version whose major version is **not listed**, with no `All`, is a `NotInBaseline` row for that CVE (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)): the
CVE is not judged for it, and nothing says it is fixed. Write `All` for an application that has one line.

### 2. What the rows say

The rows of every application are in **one section**, *Versions - Applications*, with the name of the application in the `Product` column. A new application adds rows and never a section.
No check is new: the checks and the severities are the ones of the other products.

| The server | The rows |
|---|---|
| The application is **not installed** (the list of the programs was read, and no name matches) | **Nothing**: no row, and nothing said to be fine |
| It is installed, **under the `Minimum`** | `BelowMinimum`, with the severity of the entry (`Critical` is a failure) and the minimum as its target |
| It is installed, **under the fixed version of a CVE** | `AdvisoryNotFixed`, with the severity of the CVE (`Critical` is a failure) and the CVE as its target |
| It is installed, and what the baseline asks is met | A `Verified` row, with the servers that have the same statement: *version 8.9.0 is at least the minimum 8.6.0; version 8.9.0 has the fix for CVE-2026-0001* |
| The **list of the programs could not be read**, the pattern is not valid or takes too long, or **no entry of the application has a version that is a version** | One `NotChecked` row for the application on that server, with the reason: never a clean result |

When several entries of the list match (the two views of the registry, two installs), the **highest version** is the one that is judged, by version and not by text (`8.10.0` is above
`8.9.0`), on four components (`8.6.9` and `8.6.9.0` are the same version). An application that the baseline has **no minimum and no CVE** for says nothing, whatever the list says.
The list of the programs of a server is read **once**, whatever the number of applications, **only when a file declares one**, and only the name and the version of each program
leave the server.

An exception names an application by its `Name` or by its `Key` in `Product`, with a `Check` (`BelowMinimum`, `AdvisoryNotFixed`, `NotInBaseline`), and may give a `Target` (the `Id`) and a
`Server` (see [Exceptions](#exceptions)). `NotChecked` cannot be turned off or be an exception. `Test-SPSWeatherReadiness.ps1` says how many applications the files declare, and gives a `[WARN]`
for each entry that is ignored: run it after you edit the file.

### 3. What an application is not

An application is **read from the uninstall registry of the machine** (`HKLM`). A program that is installed **for one user** (in `HKCU`), that has **no entry** in the uninstall registry (a
portable program, a service, a web application) or whose entry has **no version** is not seen, or is a `NotChecked` row when it matches and has none. Another way to recognise a program (a file
version, say) can be added later; it is not there yet.

## How the two files merge

The entries of the custom file are **added** to the shipped ones. An entry of the custom file **replaces** the shipped entry that has the same key, as a whole, without regard to case:

| List | The entry that is replaced |
|---|---|
| `Lifecycle` | The one that has the same `Id` **or the same `WindowsBuild`, or the same `SqlMajor`**: the judge looks a Windows build, or a SQL Server major version, up by that key, so an entry for build 20348 (or for major version 16) replaces the shipped one whatever its `Id`. An entry has one of the two keys, and never replaces an entry of the other product |
| `Advisories`, `Minimums` | The one that has the same `Id` |
| `Products` | The one that has the same `Key`. An application whose `Name` is the one of another application is ignored, with a message: the name is the text of its rows |
| `SharePointBuilds` | The one that has the same `Version`, on four components (`16.0.20326` is `16.0.20326.0`) |

So a site can correct a date, give a CVE another severity, or lower a minimum, without editing the shipped file. A replacement is an entry like any other: one that is not valid is
ignored, and **does not replace** the shipped one, which stays. The shipped file has to be valid for the check to run; a custom file that is not valid is ignored as a whole, with a message.

The `UpdatedOn` date of the baseline is the **later of the two dates** (the date of the shipped file when the custom file has none that is valid). A custom `UpdatedOn` that is **in the
future** is **not used**, and a message says so (*has an UpdatedOn in the future ... the date is not used*): a date that is wrong would hide a baseline that is old. It is the date that
`BaselineStale`, the `Verified` rows and `Test-SPSWeatherReadiness.ps1` use, so a custom file that you save with today's date makes the baseline look recent even
when the shipped file is old: write a date in it only after you checked the sources on that day.

## Exceptions

An exception is for a difference that is **deliberate**: a Windows Server 2016 server that goes on after the end of its extended support because an **Extended
Security Update** subscription covers it, a Workflow Manager client that is updated next week. It is a table with **`Check`** and at least one of **`Target`**,
**`Product`** (`Windows Server`, `.NET Framework`, `SharePoint Server`, `Workflow Manager client`, `SQL Server`, or the `Name` or the `Key` of an application that a baseline file declares) and **`Server`** (a short name or a name with its domain, see below), and an
optional **`Reason`** that is only for the people who read the file (it is never shown in the report or kept in the journal). Every part is matched **without
regard to case**; the target is the one of the table above.

```powershell
Exceptions = @(
    @{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'Extended Security Update subscription' }
    @{ Check = 'LifecycleEnding'; Target = 'WindowsServer2016'; Server = 'APP1'; Reason = 'Extended Security Update subscription' }
    @{ Check = 'BelowMinimum'; Product = 'Workflow Manager client'; Server = 'WFM1'; Reason = 'updated next week' }
    @{ Check = 'LifecycleEnded'; Target = 'SqlServer2016'; Reason = 'Extended Security Update subscription' }
    @{ Check = 'AdvisoryNotFixed'; Target = 'SQL2022-2026-12'; Server = 'SQL1'; Reason = 'patched on the next maintenance window' }
)
```

- An exception hides the finding, **and the statement that the subject is fine**: a server that an exception covers is not said to be in line with the baseline.
- **A server is matched by its name.** A **short name** (`APP1`) matches the server whatever its domain (`app1.contoso.com`, `app1.fabrikam.com`), and a name with a domain matches its own
  short name. Two names that **both have a domain**, or two **IPv4 addresses**, must be **identical**: `app1.contoso.com` does not cover `app1.fabrikam.com`, and `10.0.0.5` does not cover
  `10.0.0.9`.
- **A SQL Server instance is named `HOST\INSTANCE`**, and the name of the instance must be the same: `SQL1\INST2` and `SQL1.contoso.com\INST2` cover the same instance, but neither covers the default
  instance `SQL1`, and `SQL1` does not cover `SQL1\INST2`. Only the host follows the rule above.
- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- A value that cannot be used (a name that is not a check, a `Product` that is not one of the five, a text that is not text, `NotChecked`) is reported (transcript,
  Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.
- An exception that holds a **key that is not known** (`Sevrer` for `Server`, for instance) is **ignored as a whole**, and the message says so: kept without that key, an
  exception that was meant for one server would apply to **every** server, and hide the CVE everywhere.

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
| `WarnBeforeEndDays` | A whole number of days, from 0 to 3650. An end of support (Windows Server, SQL Server, a SharePoint Public Update) that is within that many days is a warning. |
| `StaleAfterDays` | A whole number of days, from 1 to 3650. A baseline that is older is a warning (`BaselineStale`). |
| `MinSeverity` | `Critical`, `Important`, `Moderate` or `Low`. A CVE below this severity is **neither reported nor said to be fixed**. Microsoft rates the security updates of SQL Server **Important**: set `Important` to have them judged (see [SQL Server](#sql-server)). |

`VersionBaselineStatus` in `ExclusionRules` turns **the whole check** off: nothing is read on the servers, and `Test-SPSWeatherReadiness.ps1` does not read the
baseline file either (a `[SKIP]` line), so a file that is stale or not valid raises nothing for a check that is off.

A value that cannot be used (a bad number, a severity that does not exist, a block that is not a table, a name that is not a check) is reported (transcript,
Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and the default is used; a run is never stopped by it.

## What to do

- **`LifecycleEnded`, `LifecycleEnding`.** Plan the move of the server to a supported version of Windows Server, or of the databases to a supported version of SQL Server. If an Extended Security Update subscription covers it,
  add an exception (above). SPSWeather never changes a server.
- **`AdvisoryNotFixed`.** Install the update that the row names (the KB, when the entry has one), then **restart the server**. Check the version afterwards:
  `$v = (Get-Item "$env:windir\Microsoft.NET\Framework64\v4.0.30319\System.Web.dll").VersionInfo; '{0}.{1}.{2}.{3}' -f $v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart`.
- **`AdvisoryNotFixed` on SQL Server.** Install the update that the row names (the KB of the **track** of the build), test it first, back up the databases, and plan the restart of the SQL Server
  service. Check the version afterwards: `SELECT SERVERPROPERTY('ProductVersion')`. The row says the track of the build (GDR or CU): stay on it, or move to the other one by installing the
  cumulative update that Microsoft documents for that, which is a choice of the database administrator and never SPSWeather's.
- **`BuildOutOfSupport`, `BuildSupportEnding`.** Install the latest Public Update of SharePoint Server Subscription Edition, then run the SharePoint Products
  Configuration Wizard on every server. Microsoft may ask for a supported build before it helps.
- **`BelowMinimum`.** Install the update that the row names: for the Workflow Manager client, uninstall the old one, install the new one, then the update; for SQL Server, the update that brings the build to the minimum.
- **`NotInBaseline`.** The target says why (see [Why a row says NotInBaseline](#why-a-row-says-notinbaseline)). For a Windows build, add a `Lifecycle` entry to
  `VersionBaseline.custom.json`, or update SPSWeather: a new version of Windows Server needs an entry. For a SQL Server, add a `Lifecycle` entry with its `SqlMajor` and its `CuStart`. For `.NET Framework older than 4.8`, update .NET Framework on the
  server. For `SharePointBuilds`, or for a SharePoint build that is newer than the last Public Update of a baseline that is too old to tell, update SPSWeather or add the Public Updates
  to `VersionBaseline.custom.json`.
- **`BaselineStale`.** Update SPSWeather (each release ships a new baseline), or add the recent entries to `VersionBaseline.custom.json` (see above).
- **`NotChecked`.** The row says what was not read. Check that the account of the run can reach the server (CredSSP, `Test-SPSWeatherReadiness.ps1`) and read its registry
  and files; the check is done again at the next run. For a baseline that could not be read, restore `VersionBaseline.json` from the package, or check the custom file. For a file that a CVE names and that
  is not found, check the `File` of the advisory: it must be a file of `Microsoft.NET\Framework64\v4.0.30319`. For a farm whose list of servers could not be read (product `Versions`, no
  server), check that the account of the run can read the servers of the farm (`Get-SPServer`). For a Workflow Manager client that cannot be read, check the uninstall registry of the server. For a SQL Server that cannot be read, check that the account of the run can connect to the instance (the same access as the SQL checks: Windows authentication).

## In the report, the cockpit and the journal

The check has its own **Versions** card in the dashboard, with **one section for each product**. The rows about the end of support and a CVE (`LifecycleEnded`, `LifecycleEnding`, `AdvisoryNotFixed`, `BuildOutOfSupport`, `BuildSupportEnding`) are shown in the **Security** card, the other checks stay in **Versions**; the table of detail of a section is one. Each section is a line of the card, with its own number
of OK and of alerts, and its own table of detail (the columns `Farm`, `Server`, `Product`, `Check`, `Target`, `Detail` and `Recommendation`), so that the card says at a
glance which product is fine and which is not:

| Product | Section key | Title in en-US | Title in fr-FR | What the section holds |
|---|---|---|---|---|
| `Windows Server` | `VersionWindowsServerStatus` | Versions - Windows Server | Versions - Windows Server | The rows about the Windows build of each server: its end of support and the CVE that its build fixes or not |
| `SharePoint Server` | `VersionSharePointServerStatus` | Versions - SharePoint Server | Versions - SharePoint Server | The rows about the SharePoint build of each server: the support of its Public Update, and the CVE that its build fixes or not |
| `.NET Framework` | `VersionDotNetFrameworkStatus` | Versions - .NET Framework | Versions - .NET Framework | The rows about .NET Framework: the CVE of its line, with the installed .NET version in the detail |
| `Workflow Manager client` | `VersionWorkflowManagerStatus` | Versions - Workflow Manager | Versions - Workflow Manager | The rows about the SharePoint Workflow Manager client: its minimum version |
| `SQL Server` | `VersionSqlServerStatus` | Versions - SQL Server | Versions - SQL Server | The rows about each SQL server of the farm: the end of support of its version, the security updates that its build lacks on its track, and its minimum build |
| `Applications` | `VersionApplicationStatus` | Versions - Applications | Versions - Applications | The rows about the applications that a baseline file declares, **one section for all of them**: the `Product` column says which (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)) |
| `Versions` | `VersionBaselineStatus` | Versions - Baseline and checks not done | Versions - Référentiel et contrôles non faits | What is about no product (see below) |

The sections are shown in this order. The last one holds what is **about no product**: the baseline file (`BaselineStale`, and a baseline that cannot be read), the list of the
servers of the farm that cannot be read (product `Versions`, no server), and a server whose versions cannot be read at all (`NotChecked`, product `Versions`). A row
with **no product** is there too, so that nothing is ever lost. A section that has no row is not shown, and the area is absent when none of its sections
has a row (en-US, fr-FR).

- A failure counts as a failure and a warning as a warning, like the other checks, in the section of its product; a `Verified` row counts as healthy (an OK in the counts of the
  dashboard, the email and the run history), so that a section that has only `Verified` rows is an OK line of the card.
- The rows of the *.NET Framework* section also say the **installed .NET version**: `.NET Framework 4.8 (4.8.04161): System.Web.dll 4.8.4813.0 has the fix for CVE-2026-142748
  (baseline of 2026-12-09)`, and the row of a build that does not have the fix gives it too. The version is part of the row that judges the CVE: a server for which an exception
  hides that row, or that the CVE does not judge (a .NET Framework older than 4.8, a file that cannot be read), has no version in this section: it is in the older table below.
- The older table **Versions - .NET Framework installed** (fr-FR: *Versions - .NET Framework installé*, the data of the report is `SYSDOTNETVersion`) is **read in every run** and
  **kept for the servers that the *.NET Framework* section says nothing about**: when `VersionBaselineStatus` is in `ExclusionRules`, when the check of the CVE is turned off
  (`Disabled = @('AdvisoryNotFixed')`, without regard to case), when an exception hides the row of a server, or when the baseline has nothing to judge for it. A server that a row
  of the section speaks about, whatever the check of the row (`Verified`, `AdvisoryNotFixed`, `NotChecked`, `NotInBaseline`), is not in it, so that no server is listed twice and
  none is left without its version. The table is not shown when every server is in the section; it sits in the same **Versions** card, after the sections of the
  products. It used to be in the **System** area (*System - .NET Framework*).
- The short alert email lists the rows under **Versions**, one area for all the sections (the rows about the end of support and a CVE are under **Security**), with the server, the product and the check, and the detail. A `Verified` row is not
  listed: it has no recommendation.
- The cockpit follows a row from one run to the next by its **identity**. In the five sections of a product the product is the section, so the identity is the **server, the check
  and the target**: the item is named `APP1 / AdvisoryNotFixed / CVE-2026-142748`. In *Versions - Baseline and checks not done* it is the **server, the check, the product and the target**.
  So it is in *Versions - Applications*, which holds the rows of every application: the item is named `WFE1 / BelowMinimum / Notepad++ / NPP-min`, and two applications never share one.
  A build that changes in the detail stays the same item. A `Verified` row is not an item to watch, and the cockpit lists only what differs from the run before.
- The journal of the runs records the **number** of exceptions (`VersionBaseline.Exceptions`), the two delays (`VersionBaseline.WarnBeforeEndDays`,
  `VersionBaseline.StaleAfterDays`) and the checks that are off (`VersionBaseline.<Check>`), never a server or a CVE.
- `Test-SPSWeatherReadiness.ps1` has a line `Key 'VersionBaseline'` when the block exists (a `[WARN]` for each value that cannot be used), and a line
  `Version baseline file` (in the `Config` folder next to the script):
  - `[ OK ]` with the date of the baseline, its age and the number of entries of each list (and of the **declared applications**), **only when there is no message at all** (no entry and no custom file is
    ignored) and the age is fine;
  - `[WARN]` when the file is missing or not valid (`...: the versions are not checked`), and once for each entry or custom file that is ignored. **In addition**, a `[WARN]` says
    that the baseline is **older than `StaleAfterDays`** (the value of the block, 60 by default), that its `UpdatedOn` date is **in the future** (`which is in the future`, with
    `(check the UpdatedOn date of the file)`: a date that is wrong would hide a baseline that is not updated), or that its date is unknown (`on an unknown date`). An entry
    that is ignored does not hide the age of the file: both are listed, one `[WARN]` line each;
  - `[SKIP]` when `VersionBaselineStatus` is in `ExclusionRules` (the file is not read: nothing is judged from it), and when `SPSWeather.Common` is not loaded. `ExclusionRules`
    is read as a run reads it (`ExclusionRules.Contains('VersionBaselineStatus')`): the name is written as here, with the same case, and a text that holds the name excludes the check too.

## What it does not check yet

- **A file version proves that the update is installed, not that the server restarted** afterwards. A server that installed the update and did not restart can still
  run the old files. A pending restart is a possible follow-up.
- **The Workflow Manager server is not covered yet**: its address would come from the SharePoint workflow configuration. Only the Workflow Manager **client** is read.
- **An application is read from the uninstall registry of the machine** (`HKLM`): a program installed for one user, with no entry there, or with no version, is not judged (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)).
- **SQL Server is judged from the instances that the SQL checks read**: a farm whose SQL checks are all excluded, or a SQL server that the farm does not use through its databases, is not judged. A SQL Server on **Linux**, an
  Azure SQL Managed Instance and the replicas of an availability group behind a listener (one name, several builds) are **not told apart**: the build that the connection reaches is the one that is judged.
- **SQL Server updates are judged from the build number**: the track (GDR or CU) is told from the first cumulative update of the version (`CuStart`), not from a property that the instance gives, and an update that
  the baseline does not hold is not known. SPSWeather does not say that the SQL Server service was restarted after an update, and does not judge a Service Pack or a Cumulative Update for itself: only the end of support,
  the security updates of the baseline and the minimum builds that a site adds.
- **Windows Server 2016**: its extended support ends on **2027-01-12**. From the next day a server that still runs it is a `LifecycleEnded` failure, unless an Extended Security Update subscription
  covers it and an exception says so, and the warning `LifecycleEnding` starts `WarnBeforeEndDays` days before.
- **A Public Update is supported until the second Tuesday of the same month of the next year.** A build between two Public Updates of the file is judged as the update below it.
- **The baseline is only as recent as its file**: nothing is downloaded. When SPSWeather does not know a CVE or a Public Update yet, it cannot say that a server lacks it; add
  it to `VersionBaseline.custom.json`, or update SPSWeather.
- **A client version of Windows** (Windows 10 or 11) is not judged here.
- **.NET Framework 4.7.2 and older is not supported by SharePoint Server Subscription Edition**, which needs 4.8 or later. Its CVE are not judged (the baseline holds no
  fixed build for it): the server gets a `NotInBaseline` warning, not a clean result.
- **A file that a CVE names must be in the folder `Microsoft.NET\Framework64\v4.0.30319`** of the Windows folder, and be named by its plain file name.

## Adding a product

This section is for the maintainer, and for a product that SPSWeather judges **by itself**. The check is built so that such a product is **an entry, a section and the code that reads and judges it**, and never a
change of what already exists. **SQL Server** is a product of the registry since **3.10.0** (it reads no server of its own: it judges the instances that the SQL checks read, see [SQL Server](#sql-server)). **An application** such as Notepad++,
SQL Server Management Studio or Visual Studio Code is **not code any more**: a site declares it in its own file (see [Adding an application to the baseline](#adding-an-application-to-the-baseline)), and its rows go to the one section of the registry that is for the applications. The Workflow Manager server comes
after (see [What it does not check yet](#what-it-does-not-check-yet)). No date is promised beyond that.

The products are listed in **one place**, the private function `Get-SPSVersionBaselineProduct` (`src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineProduct.ps1`). Each entry
has a `Key` (the name that the baseline file and the code use), a `Name` (the text of the `Product` column, which an exception names) and a `Section` (the key of its section in the
report). The entry `Applications` stands for the applications of the baseline file: its section holds the rows of every application, and a row whose product is none of the others goes to it. The last entry, `Versions`, is what is about no product, and the fallback: a row that has no product goes to its section. A declared application never takes the key or the name of an entry. The public function
`Get-SPSVersionBaselineSection` takes the rows of `Get-SPSVersionBaselineStatus` and **spreads them over the sections** of the registry, in the order of the card, and the entry
script (`SPSWeather.ps1`) calls it to build the report. A row never leaves it: the sections hold as many rows as the check gave.

To add a product:

1. **Add its entry to the registry**, before `Applications` and `Versions`, which stay the last ones.
2. **Add its section to the report.** The key of the section (`Version<Product>Status`) has to be known everywhere that a section of the check is known: the Versions area of the
   dashboard (`Export-SPSWeatherReport`), the short alert email (`ConvertTo-SPSWeatherEmailBody` and `Get-SPSWeatherAreaId`, in the **Versions** area, or **Security** for the end of support and the CVE), the identity of its
   rows (`Get-SPSWeatherItemIdentity`: server, check and target, like the other product sections), the report that the entry script builds, and its **title in each language**
   (`Section_<key>` in the `en-US` and `fr-FR` strings, which start with `Versions - `).
3. **Add the code that reads and judges it.** The collector reads the facts of each server, without changing anything (`Get-SPSVersionBaselineFact`), the judge compares them with the
   baseline (`Get-SPSVersionBaselineRow`, which takes the name of each product from the registry), and the baseline file and its loader get the data that the product needs.
4. **Tell it.** The table of the sections above, the checks and the targets of this page, the `Product` that an exception can name, the change log, and the tests of the sections.
