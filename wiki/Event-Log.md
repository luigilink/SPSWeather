# Event log

SPSWeather reads the **Application** event log of every server of a farm. Until 3.6.0 it reported every **Error** event of the last 24 hours,
one line for each event ID, each one a failure, with nothing to say what the event was about. It was so noisy that the sample configuration
turns it off (`EvtViewerStatus`).

Since **3.7.0** an optional `EventLog` block lets you **name the event IDs that matter**, say which of them are alerts and which are warnings,
leave out the ones you do not care about, and shows **what each event reports**. Without the block the check reads the same events as before.

## Turn it on

The sample configuration excludes the check. To use it, remove `EvtViewerStatus` from `ExclusionRules`, then add the block:

```powershell
EventLog = @{
    LookbackHours  = 24
    Alert          = @(8313)      # reported as an alert
    Warning        = @()          # reported as a warning
    Exclude        = @()          # never reported
    AlertFromCount = 3            # an ID of Alert seen fewer times than this is a warning
}
```

`Test-SPSWeatherReadiness.ps1` shows each problem of the block as a `[WARN]`, and warns when IDs are listed but `EvtViewerStatus` is still in
`ExclusionRules` (the whole check is then off and nothing is read).

## The block

| Setting | Default | Meaning |
|---|---|---|
| `LookbackHours` | 24 | The window, in hours: a whole number from 1 to 168 (a week). |
| `AlertFromCount` | 1 | The number of events of one kind (one row) from which an ID of `Alert` is an alert. Below it, it is a warning. A whole number of 1 or more. |
| `Alert` | none | The event IDs reported as an **alert** (a failure in the report). |
| `Warning` | none | The event IDs reported as a **warning**. |
| `Exclude` | none | The event IDs **never reported**. |

An entry of a list is an event ID (a whole number from 1 to 65535), or a table with `Id` and `Provider` for an ID that several providers use:
`@{ Id = 1000; Provider = 'Contoso-Provider' }`. The provider is matched without regard to case.

- **Without `Alert` and `Warning`** the check works as before: every Error event of the window, one row for each ID, minus the IDs of `Exclude`.
- **With `Alert` or `Warning`** only the listed IDs are reported, **whatever the level** of the event (you named the ID, so SPSWeather does not
  second-guess its level).
- An ID in two lists follows the order **`Exclude`, `Alert`, `Warning`**, and the run says so (Event ID 2001). An ID that is excluded for every
  provider is never read.
- A value that cannot be used is reported (transcript, Event ID 2001, readiness `[WARN]`) and ignored; a run is never stopped by it.

## What is read

Each server is asked, through the same remoting as the other collectors, only for the listed IDs in the window, with a limit of **500 events**.
When the limit is reached, a line says that the counts may be higher. The thresholds never reach the servers: the events are read first and
judged afterwards, on the machine that runs the script. Nothing is changed on a server.

A log that **cannot be read** (access denied, a log that does not exist, the Event Log service that fails) is never a quiet log: the server has one `Unreachable` row,
with or without the block. Only a log in which nothing was found is an empty result. Before 3.11.0 a log that could not be read without the block showed "No error found" (#153).

## What a row says

| Column | Content |
|---|---|
| `Server` | The server whose log holds the event. |
| `ID`, `Name` | The event ID and its provider. |
| `Severity` | `Error` for an alert, `Warning` for a warning. |
| `Count` | The number of events of that row in the window. |
| `Detail` | What the event reports (below). |
| `LastSeen` | The time of the last event, as the server wrote it (`yyyy-MM-dd HH:mm`). |

One row is the events of one provider, one ID and one finding. For most events the finding is the event itself and `Detail` is the **first line
of its message**, on one line and cut at 200 characters. The email shows the server and the ID, then the detail and how many times.

### The event 8313 (EndpointFailure)

SharePoint Foundation logs the event **8313** when it cannot call a service application at one of its endpoints. The row says which one:

```text
SRVAPP1   8313   Error   Microsoft-SharePoint Products-SharePoint Foundation   3   OWSTIMER: ProfileService.svc on srvapp2.contoso.com (active 3, failed 1)
```

That is the process that saw the failure (`OWSTIMER` is the timer service, `w3wp` a web front end), the service (the `.svc` of the endpoint), the
**server of the endpoint that failed**, and how many endpoints of that service answered (*active*) and did not (*failed*). Two services that fail
on one server, or one service on two servers, are two rows.

The values are read from the **insertion strings** of the event (`Properties`, the `EventData` of the *Details* tab), not from the text of the
message, which follows the language of the server. On a Subscription Edition farm the nine strings are:

| `Properties[n]` | Content |
|---|---|
| 0 | The failure type (`EndpointFailure`). |
| 1 | The process name. |
| 2 | The process ID. |
| 3 | The AppDomain name. |
| 4 | The AppDomain ID. |
| 5 | The service application URI. |
| 6 | The active endpoints. |
| 7 | The failed endpoints. |
| 8 | The affected endpoint, a URL of the form `http(s)://<server>:<port>/<identifier>/<Service>.svc`. |

An 8313 that does not have these strings is shown with the first line of its message, like any other event.

## What to do with an 8313

- **After a restart for an update**, a server that is restarting cannot answer for a moment, and the events that follow are probably that. Set
  `AlertFromCount` (3, for example) so that one or two events are only a warning and a failure that goes on is an alert.
- One user, whose farms show it after a SharePoint cumulative update or a Windows update, **restarts the server that hosts the service named in
  the row**. That is a practical answer, not a general fix, and I have not checked it for every case.
- Before restarting anything, check that the service instance is online on the server of the endpoint and that its endpoint answers from the
  other servers.

## In the report, the cockpit and the journal

- The dashboard shows the `Detail` and `LastSeen` columns for these rows (the rows of before have neither). What an event says is escaped, like
  every value that comes from a farm.
- The cockpit follows a finding from one run to the next by its server, its ID, its provider and, for an 8313, the server and the service of the
  endpoint: the count and the numbers of endpoints do not make it a new item. It shows the window as `EventLog.LookbackHours` (in hours) among the
  settings of the run.
- The journal of the runs records the window, the threshold and the **number** of IDs of each list (`EventLog.LookbackHours`,
  `EventLog.AlertFromCount`, `EventLog.AlertIds`, `EventLog.WarningIds`, `EventLog.ExcludedIds`), never an ID or a provider.
- The text of an event and the server it names are shown in the dashboard and the email, like the other server names. Check what your events say
  before you send an email outside your team.
