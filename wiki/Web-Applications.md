# Web applications

SPSWeather looks at the farm, its servers, IIS, SQL, search and the limits, and also at what an administrator changed **on a web application**. These settings
are easy to change and hard to notice afterwards, and they explain problems that nothing else in the report explains: a list view that stops working at 5,000 items,
*Access Denied* on a publishing site, a Designer workflow that should not exist.

Since **3.10.0** SPSWeather checks the settings of each web application against what Microsoft documents. It only **reads**: it **never** changes a setting, and a
recommendation never says to run a command that changes the farm without saying what it costs.

The check is **on by default**. A web application that passes a check gets a **`Verified` row** for it (`Throttling`, `ObjectCache`, and `Designer` when the configuration expects values), so that what passed is counted. A check that is turned off, that has a finding (even one that an exception hides) or that could not be read gets no `Verified` row. The area is shared with the
[Kerberos SPNs](Kerberos-Spn) check.

## What is read

| What | From where |
|---|---|
| The web applications, Central Administration included, and whether each uses **claims authentication** | SharePoint, once for the farm (`Get-SPWebApplication -IncludeCentralAdministration`) |
| The **list view threshold** and its **warning level** | The web application: `MaxItemsPerThrottledOperation` and `MaxItemsPerThrottledOperationWarningLevel` |
| The **object cache accounts** | The properties `portalsuperuseraccount` and `portalsuperreaderaccount` of the web application, and the user policy that each account has on it (`Policies`) |
| The **SharePoint Designer** settings | `Get-SPDesignerSettings -WebApplication` |

No password is read. The three parts of a web application are read **apart**: one that cannot be read never hides the others, and is a `NotChecked` row that says why.

## What is judged

**The list view threshold.** The Microsoft page *Software boundaries and limits* gives a list view threshold of **5,000**, and says that a threshold can be exceeded to meet a need but that
exceeding it might affect the performance of the farm and the effective value of other limits. A web application whose `MaxItemsPerThrottledOperation` is **above 5,000** is reported with its
value. A **warning level above the threshold** of the web application is reported too: the default is 3000 under a threshold of 5000. Both reports are warnings, since a raised threshold is often a
choice: an exception says so.

**The object cache accounts.** The Microsoft page *Configure object cache user accounts in SharePoint Server* asks for a **Portal Super User** with Full Control and a **Portal Super Reader** with Full Read on the
web application, as **separate accounts** that are **never used to log in** to the site, set in `portalsuperuseraccount` and `portalsuperreaderaccount` as the *User Name* column of the user policy shows them (so in
claims form on a claims web application). A web application is reported when:

- it uses **claims authentication** and its **Portal Super Reader is not set**: the default, `NT Authority\Local Service`, is not correctly resolved there, and a site that uses the publishing infrastructure, metadata navigation, the Content
  Query Web Part or navigation gets *Access Denied*, even for the site administrator;
- the Super User and the Super Reader are the **same account**;
- the **Super User has no Full Control user policy** on the web application, or the **Super Reader has no Full Read user policy** (a Full Control policy is enough for the reader, which can read). The policy is found by the
  **type of its role** (`FullControl`, `FullRead`), so that it does not depend on the language of the farm, and by the name of the account written exactly as the property gives it.

SPSWeather **cannot tell** whether a site of a web application uses a feature that needs the object cache, nor whether an account is used to log in. A web application that does not use publishing gets an exception.

**The SharePoint Designer settings.** No Microsoft page gives a recommended value for them: whether Designer should be allowed is a **policy of each organization**. So **no expected value is assumed**: the check reports
nothing until the configuration says what to expect (`WebApplications.Designer`, below). A setting that differs from the value that the configuration expects is reported **for information**. **Central Administration is
not judged**: nobody customizes it with Designer, and its settings are not the ones of the sites.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `ListViewThresholdRaised` | Warning | The list view threshold of a web application is **above 5,000**, or its warning level is **above its threshold**. The row gives the value and what Microsoft says. |
| `ObjectCacheAccounts` | Warning | The object cache accounts are **not set as Microsoft asks** (see above). The row says which account, and what to set. |
| `DesignerPolicy` | Information | A SharePoint Designer setting **differs from the value that the configuration expects**. It has no recommendation, and counts as healthy. |
| `NotChecked` | Warning | The web applications, or a part of one (the throttling settings, the object cache accounts, the Designer settings, or one Designer value), **could not be read**. The check was not done: it is neither a problem found nor a clean result. |

`NotChecked` cannot be turned off, and cannot be an exception: what could not be read is never hidden. `WebApplicationsStatus` in `ExclusionRules` turns the whole check off.

The row of a check has the web application, the check and the **setting** that it is about; the setting is also what an exception can name:

| Check | The setting holds |
|---|---|
| `ListViewThresholdRaised` | `MaxItemsPerThrottledOperation`, or `MaxItemsPerThrottledOperationWarningLevel` |
| `ObjectCacheAccounts` | `portalsuperuseraccount` (the missing policy of the Super User), `portalsuperreaderaccount` (the not set Super Reader, and the missing policy of the reader), or `portalsuperuseraccount and portalsuperreaderaccount` (the same account for both) |
| `DesignerPolicy` | The Designer setting (`AllowDesigner`, ...) |
| `NotChecked` | `Throttling`, `ObjectCache`, `Designer`, or a Designer setting; nothing for the farm |

## What to do

- **`ListViewThresholdRaised`.** Keep the value if the raise is deliberate and add an exception for the web application. Otherwise set the threshold back to 5,000 and the warning level under it, in Central Administration, in the
  resource throttling of the web application. SPSWeather never changes a setting.
- **`ObjectCacheAccounts`.** Create the accounts and add them to the **user policy** of the web application, for all zones: Full Control for the Super User, Full Read for the Super Reader. Then set the two properties of the web
  application, with the names written as the *User Name* column shows them, and reset IIS to apply the change: `$wa = Get-SPWebApplication -Identity '<WebApplication>'`, `$wa.Properties['portalsuperuseraccount'] = '<SuperUser>'`,
  `$wa.Properties['portalsuperreaderaccount'] = '<SuperReader>'`, `$wa.Update()`. Do it when the disruption is the smallest, as the Microsoft page says. A web application with no publishing, no metadata navigation and no Content Query Web
  Part needs nothing: add an exception.
- **`DesignerPolicy`.** Change the setting of the web application, or the value that the configuration expects.
- **`NotChecked`.** The row says what was not read. Check that the account of the run can read the web application (a farm administrator can); the check is done again at the next run.

## Configuration

An optional `WebApplications` block. The values below are the defaults:

```powershell
WebApplications = @{
    Disabled   = @()   # checks to turn off
    Exceptions = @()   # deliberate differences
    Designer   = @{}   # the values that the Designer settings are expected to have
}
```

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `ListViewThresholdRaised`, `ObjectCacheAccounts`, `DesignerPolicy` (without regard to case). Nothing is read when all three are off. `NotChecked` cannot be turned off. |
| `Exceptions` | A list of tables, for the differences that are deliberate. A table has a **`Check`** and at least one of **`WebApplication`** (its display name) and **`Setting`** (the setting of the table above), and an optional **`Reason`**, only for the people who read the file. |
| `Designer` | A table of expected values: `AllowDesigner`, `AllowRevertFromTemplate`, `AllowMasterPageEditing`, `ShowURLStructure`, `AllowCreateDeclarativeWorkflow` and `AllowSavePublishDeclarativeWorkflow` as `$true` or `$false`, and `RequiredDesignerVersion` as a version (`15.0.0.0`). |

```powershell
WebApplications = @{
    Exceptions = @(
        @{ Check = 'ObjectCacheAccounts'; WebApplication = 'Team sites'; Reason = 'no publishing' }
        @{ Check = 'ListViewThresholdRaised'; WebApplication = 'Archive'; Setting = 'MaxItemsPerThrottledOperation'; Reason = 'raised for the migration' }
    )
    Designer   = @{ AllowDesigner = $false; AllowMasterPageEditing = $false }
}
```

- Every part of an exception is matched **without regard to case**. An exception hides the row, not the read.
- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- An exception that holds a **key that is not known** (`Webapp` for `WebApplication`, for instance) is **ignored as a whole**, and the message says so: kept without that key it would apply to **every** web application.
- A `Designer` setting that is **not known**, or whose value is not of the right type (`'no'` for `$false`), is reported and **ignored**: that setting is not judged.
- A value that cannot be used (a name that is not a check, a text that is not text, `NotChecked`) is reported (transcript, Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

`WebApplicationsStatus` in `ExclusionRules` turns **the whole check** off.

## In the report, the cockpit and the journal

- The dashboard has a section **Web applications - Settings** (fr-FR: *Applications web - Paramètres*) in the **Web applications** area, after **Kerberos - SPNs of the web applications**, which moved to this area (it was the **Kerberos** area). The
  columns are `Farm`, `WebApplication`, `Check`, `Setting`, `Detail` and `Recommendation`. A warning counts as a warning, like the other checks; information counts as healthy. A `Verified` row counts as healthy. The area is absent when no web application was judged (en-US, fr-FR).
- The short alert email lists the rows under **Web applications**, with the web application, the check and the setting, and the detail.
- The cockpit follows a row from one run to the next by its **check, its web application and its setting**: a value that changes in the detail stays the same item. Moving the Kerberos section to this area changes the heading of the card, not the
  identity of an item, so no history is lost.
- The journal of the runs records the **number** of exceptions (`WebApplications.Exceptions`), the **number** of expected Designer values (`WebApplications.DesignerValues`) and the checks that are off (`WebApplications.<Check>`), never a web
  application, an account or a value.
- `Test-SPSWeatherReadiness.ps1` has a line `Key 'WebApplications'` when the block exists (a `[WARN]` for each value that cannot be used).

## What it does not check yet

The check does not look at a web application served over HTTP only, at anonymous access or basic authentication on a zone, at self-service site creation, event handlers, browser file handling, the recycle bin, the maximum upload size, nor at the
other throttling values (`MaxQueryLookupFields`, the daily unthrottled window). Each needs its Microsoft source before it becomes a rule. It does not judge the content databases and the sites (the [limits](Limits) check covers part of them), the
service applications, or IIS (see [IIS drift](IIS-Drift)).
