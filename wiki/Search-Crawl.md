# Search crawl settings

The *Search - Last Crawl* section of the dashboard says OK as soon as a content source is not in error, whatever the age of its last crawl: a search
index that is never refreshed, or a crawl that silently stopped, looks healthy. Since **3.8.0** SPSWeather also checks the **crawl settings** of the
content sources of the Search service application against what Microsoft recommends, in the section **Search - Crawl Settings** of the *Search* area.

Two Microsoft pages describe what a healthy crawl configuration looks like: [Best practices for crawling in SharePoint Server](https://learn.microsoft.com/en-us/sharepoint/search/best-practices-for-crawling)
and [Plan crawling and federation in SharePoint Server](https://learn.microsoft.com/en-us/sharepoint/search/plan-crawling-and-federation). The check
follows the points of these pages that SPSWeather can read and judge:

- **Regular crawling**: schedule incremental crawls or enable continuous crawls so that content is crawled regularly. The preconfigured content source
  *Local SharePoint sites* has no crawl schedule by default.
- **Continuous crawl**: an option of a content source of type *SharePoint Sites*, to keep search results fresh. One continuous crawl covers all the
  sources that have it, with one interval (15 minutes by default).
- **Few content sources**: the smallest number of content sources that satisfies the other operational requirements, such as differences in crawl
  priority and crawl scheduling. A source holds one type of content only, so a SharePoint source and a file share source cannot be merged.

It only **reads**: SPSWeather never changes a content source, a schedule or a crawl. The recommendation of a row names the setting to change, nothing
else. The check is **on by default**, and a farm with **no Search service application** adds nothing to the report. A content source that passes its checks gets a **`Verified` row** (and so does each type of content source that is within `MaxContentSourcesPerType`, when the count is whole: not when the sources were read in part, or when a source of that type has no start address that could be read), so that what passed is counted; a source that has a finding, even one that an exception hides, gets none.

## What is read

One read on the farm entry point, with the install account, like the other Search collectors: for each content source of each Search service application its name, its type, the state and
the end of its last crawl, the continuous crawl flag, whether it has an incremental and a full crawl schedule, and its start addresses; and the URLs of
every zone of every web application of the farm. The schedules are only read as "there is one or not": a schedule is not judged.

All the properties of a content source are named in **one place** of the code (`Get-SPSSearchCrawlFact`), and the judgement never reads SharePoint
(`Get-SPSSearchCrawlRow`). A property that does not exist on a build is an error of the read that names it.

| What | Property | Confirmed on a farm |
|---|---|---|
| Type, state and end of the last crawl | `Type`, `CrawlState`, `CrawlCompleted` | Yes (read on the lab farm: a `DateTime`, and an empty `String` while a crawl is running, which is read as no date) |
| Continuous crawl | `EnableContinuousCrawls` (SharePoint sources only: the other types have none, and no continuous crawl) | Yes (read on the lab farm) |
| Incremental and full crawl schedules | `IncrementalCrawlSchedule`, `FullCrawlSchedule` | Yes (read on the lab farm: a schedule is an object, `$null` when there is none) |
| Start addresses | `StartAddresses` | Yes (read on the lab farm: a collection of `StartAddress` objects, whose text is the address) |

A content source is the **People source** when it has start addresses and **all** of them are `sps3://` or `sps3s://`. A content source **holds the
URLs of a web application** when one of its start addresses is on the URL of a web application of the farm (the same URL, or under it, without regard
to case), in any zone.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `NoCrawlSchedule` | Warning | A SharePoint sites source with **neither continuous crawl nor an incremental crawl schedule**: nothing refreshes its content. |
| `ContinuousCrawlOff` | Information | A SharePoint sites source **without continuous crawl but with an incremental schedule**. It is compliant, and shown for information only (no recommendation, so it does not count as a warning). |
| `StaleCrawl` | Warning, **Failure** for the source that holds the URLs of a web application | The last crawl of a source finished **more than `StaleAfterDays` days ago** (7 by default), or never, and no crawl is running. The row gives the date and the age. |
| `TooManyContentSources` | Warning | **More than `MaxContentSourcesPerType` sources of the same type** (1 by default). The row lists the sources and recalls the legitimate reasons for several. |

- **A source that is not a SharePoint sites source** (web sites, file shares, and so on) is not judged for `NoCrawlSchedule` and `ContinuousCrawlOff`:
  continuous crawl exists for SharePoint sites only. The **People source** is left out of these two checks too, and **out of the count** of
  `TooManyContentSources` (Microsoft recommends the People start address in its own source). It is still judged for `StaleCrawl`.
- **A crawl that is running is not stale.** A source is judged when its state is *Idle* or *CrawlPaused*; any other state (starting, incremental or full
  crawl, resuming, completing, pausing, stopping) means that a crawl is running or about to change. A source with no readable state is not judged.
- **A source with continuous crawl is not judged for `StaleCrawl`.** The end of its last crawl does not follow the continuous crawl: on the lab farm the
  source *Local SharePoint sites* has continuous crawl enabled and still shows the end of its last full or incremental crawl, which is old. The date says
  nothing about the continuous crawl. The content source has a `ContinuousCrawlStatus` property, but its values have not been read on a farm, so SPSWeather
  does not use it yet: a continuous crawl that has stopped is therefore **not** detected by this check.
- **Several sources are legitimate** for another type of content, another crawl schedule or priority, or a different amount of content. Continuous crawls
  need no separate source for the schedule or the priority. If the sources have the same schedule and priority, merge their start addresses.
- A content source whose **start addresses could not be read** is left out of the count of `TooManyContentSources`, cannot hold a web application URL and is
  not judged for `NoCrawlSchedule` and `ContinuousCrawlOff` (it may be the People source): SPSWeather says so in the transcript (the number of sources,
  never their names).
- **Several Search service applications** are each judged apart: the count of `TooManyContentSources` is made for each one, and the `SearchService`
  column tells two sources of the same name apart. An exception names a content source, whatever the Search service application.

### A configuration that cannot be read

A Search configuration that cannot be read (the account has no right on the search administration database, the Search service does not answer, a
property that does not exist on a build, more than 120 seconds between two reads) is **"not checked"**: one row `NotChecked` says so with the reason. It is not a finding
about the crawl, and it is never reported as "no problem" nor as a failure (it shows as a warning, to be looked at). A read that fails is an **error of
the read**, never an empty list of sources. `NotChecked` cannot be turned off: it says that the checks could not be done. At most **100** content sources
are read; when there are more, the first ones are judged and a warning in the transcript says so. The 120 seconds are checked between two reads of the
same call: they end a read that is slow. A SharePoint call that does not answer at all is stopped **60 seconds later** by an execution deadline of the remote command (the
session is removed), and that is a `NotChecked` row like any other read that fails (#167).

## What to do

- **`NoCrawlSchedule`.** Edit the content source in Search Administration and select **Enable Continuous Crawls**, or add a schedule for the
  **incremental crawl** (`Set-SPEnterpriseSearchCrawlContentSource -EnableContinuousCrawls $true`).
- **`ContinuousCrawlOff`.** Nothing is wrong. Continuous crawl keeps search results fresh between two incremental crawls; change it only if you want it.
- **`StaleCrawl`.** Look at the crawl log of the content source for the reason, then start an incremental crawl. To keep it from happening again, give the
  source continuous crawl or an incremental schedule. A full crawl is only needed for the reasons that Microsoft lists (a new source, a changed managed
  property or crawl rule, a corrupted index). SPSWeather never starts a crawl.
- **`TooManyContentSources`.** Merge the start addresses of the sources that have the same type, schedule and priority, or name the sources that are
  deliberate in `Exceptions`.

## Configuration

An optional `SearchCrawl` block. The values below are the defaults:

```powershell
SearchCrawl = @{
    Disabled                 = @()   # checks to turn off
    Exceptions               = @()   # deliberate differences
    StaleAfterDays           = 7     # age, in days, from which the last crawl is stale (1 to 365)
    MaxContentSourcesPerType = 1     # sources of one type from which TooManyContentSources is raised (1 to 100)
}
```

`SearchCrawlStatus` in `ExclusionRules` turns **the whole check** off (nothing is read).

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `NoCrawlSchedule`, `ContinuousCrawlOff`, `StaleCrawl`, `TooManyContentSources` (without regard to case). Nothing is read when all four are off. |
| `Exceptions` | A list of tables, for the differences that are deliberate. |
| `StaleAfterDays` | A whole number of days, from 1 to 365. |
| `MaxContentSourcesPerType` | A whole number, from 1 to 100. |

An exception is a table with **`Check`** and **`Source`** (the name of the content source, matched **without regard to case**) and an optional
**`Reason`** that is only for the people who read the file (it is never shown in the report or kept in the journal). For `TooManyContentSources`, the
source is **left out of the count**.

```powershell
Exceptions = @(
    @{ Check = 'StaleCrawl'; Source = 'Archive'; Reason = 'crawled by hand once a month' }
    @{ Check = 'TooManyContentSources'; Source = 'Extranet'; Reason = 'another crawl schedule' }
)
```

- An exception with **no `Source`** is refused: use `Disabled` to turn a check off.
- A value that cannot be used (a name that is not a check, a number that is not a whole number in its range, a source that is not text) is reported
  (transcript, Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

## In the report, the cockpit and the journal

- The dashboard has a section **Search - Crawl Settings** in the *Search* area, with the columns `Farm`, `SearchService`, `ContentSource`, `Check`, `Detail` and
  `Recommendation` (en-US, fr-FR). A failure counts as a failure and a warning as a warning, like the other checks. For `TooManyContentSources` the
  `ContentSource` column holds the type (`type SharePoint`) and the detail lists the sources.
- The short alert email lists the rows under **Search**, with the check, the Search service application, the source and the detail.
- The cockpit follows a row from one run to the next by its **check, its Search service application and its content source**: a date or a count that changes in the detail stays the
  same item.
- The journal of the runs records the two thresholds with their origin (`SearchCrawl.StaleAfterDays`, `SearchCrawl.MaxContentSourcesPerType`), the
  **number** of exceptions (`SearchCrawl.Exceptions`) and the checks that are off (`SearchCrawl.<Check>`), never a content source or a reason.

## What it does not check yet

- **A scheduled full crawl.** The two Microsoft pages do not recommend one: they say to run a full crawl only when it is necessary, and the reasons they
  list are events, not a calendar. A check for a missing scheduled full crawl would have no official source.
- **A continuous crawl that has stopped**, as said above.
- **The second wave**, to track in its own issue: more than 100 start addresses in a source; a start address on a zone other than the default one (the
  search result URLs then follow that zone); the People start address inside the sites source; a content access account that is also the account of an
  application pool of a crawled web application (the Microsoft page warns that unpublished content and minor versions get indexed).
