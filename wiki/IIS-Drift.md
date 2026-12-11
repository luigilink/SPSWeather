# IIS drift

All the IIS settings of a SharePoint web application are stored in the **configuration database** of SharePoint (the IIS settings of each zone,
with the alternate access mappings). A change made **directly in IIS** (a host header, an HTTPS binding, a port, the application pool, the name of
the site) is not known to SharePoint: it works at first, then it diverges, or it disappears when the web application is provisioned again or when a
server is added. It is a recurring cause of incidents that are hard to explain: a URL works and another does not, the authentication fails for one
server name, pages come without styles, the result differs from one web front end to another behind the load balancer.

Since **3.7.0** SPSWeather compares, on every server of the farm, **the IIS sites with what SharePoint expects of them**, and the servers with each
other. It only **reads**: nothing is ever changed in IIS, and no secret is read (the identity of an application pool is not read at all).

The check is **on by default**. A site that matches what SharePoint expects on a server gets a **`Verified` row**, so that what passed is counted; a site that has a finding, even one that an exception hides, gets none. The release notes announce that a first run can show new
lines on a farm that has manual changes: that is what the check is for.

## What is compared

For each IIS site of each zone of each web application, Central Administration included, SharePoint holds the **name of the site** (the *server
comment* of the IIS settings), the **application pool** of the web application and its **bindings** (the normal ones as `http`, the secure ones as
`https`). On each server SPSWeather reads the IIS sites with their state, their pool and their HTTP and HTTPS bindings, with the thumbprint of the
certificate of a secure binding.

A binding is written as IIS writes it, **`address:port:host`**, and compared as text: an empty address and `*` are the same address, and a host name
has no case. A host-named secure site has an empty address (`:443:intranet.contoso.com`). The other protocols of a site (`net.tcp`, `net.pipe`) are
not looked at, and neither is the state of a site, except for the ambiguity (a stopped site answers nothing).

## MinRole: which server should have the site

A server that is not a web front end (Application, Search, Distributed Cache) may have nothing in IIS for the web applications: a missing site there
is **not** an anomaly. A server is **expected** to host a web application when the service instance **Microsoft SharePoint Foundation Web
Application** is **online** on it, and to host Central Administration when the service instance **Central Administration** is online on it. SPSWeather
does not look at the **name of the role**: the *Custom* role can host anything, and a server may have changed role.

| The server is expected to host the site | IIS has the site | Result |
|---|---|---|
| yes | no | **Failure** (`MissingSite`) |
| yes | yes | its bindings, its pool and its certificate are compared |
| no | no | nothing to report |
| no | yes | **Warning** (`UnexpectedSite`): a leftover of an old topology, or a manual addition |

The servers are compared **with each other** only when they are expected to host the site. A server whose IIS cannot be read (an error of the read counts as much as a server that does not answer) is shown as
`Unreachable` (a failure) when it is expected to host a site, and is not judged otherwise.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `MissingSite` | Failure | The server should host the site, and IIS has none. |
| `MissingBinding` | Failure | SharePoint expects a binding that the site of IIS does not have. The row lists them. |
| `UnknownBinding` | Warning | The site of IIS has a binding that SharePoint does not know: a manual addition. The row lists them. |
| `PoolMismatch` | Warning | The site does not use the application pool of its web application (compared without regard to case). |
| `UnexpectedSite` | Warning | The server should not host the site, and IIS has it. |
| `AmbiguousBinding` | **Failure**, or Warning | Two **started** sites of a server have the same binding (failure, one row for each site, the SharePoint Web Services site included). Or a site that SharePoint does not manage has **no host header** on a port that a SharePoint site uses with one (warning; the address `*` overlaps any other address, and an IPv6 address is read whole): IIS picks the site, and therefore the `w3wp.exe` process, **before** SharePoint applies the alternate access mappings, so a request for a name that SharePoint does not bind can reach the wrong site. |
| `ServerDifference` | Warning | A binding of a SharePoint site has a **different certificate** on a server than on the others. The row names the thumbprint of the server and the one that the others use. When no certificate is the most used, every server is reported, since none can be told to be right. |

Changing a certificate is **not** a drift by itself, and adding and assigning an SSL certificate is the one manual change that SharePoint
tolerates: only a certificate that **differs between the servers** is reported here (the expiry is the job of the *IIS site certificates* check).
The certificate of the **SharePoint Web Services** site is never compared: it is not described by SharePoint, and it is not the same on each server.

One row is one **check, server and site**, whatever the number of bindings, and its `Detail` lists them. A site that is ambiguous for two reasons (a binding that another started site also has, and no host header on a port that a SharePoint site uses with one) is **one** row, with both in its `Detail` and the highest severity that is left once the exceptions are applied.

## What to do

- **`MissingSite`, `MissingBinding`.** Do not repair it in IIS: IIS gets its settings from SharePoint. Check that the service instance should be
  online on that server (Central Administration, *Manage services on server*), then provision the site again by running the **SharePoint Products
  Configuration Wizard** on the server, or change the binding in SharePoint (public URL, host header of the zone, SSL binding).
- **`UnknownBinding`.** It is a manual change that will disappear. If it is deliberate (monitoring, warm-up, a crawl address), list it in
  `IisDrift.Exceptions` (below). Otherwise remove it from IIS, or add it in SharePoint.
- **`PoolMismatch`.** Find out who changed the pool. Restore the pool of the web application, or change it in SharePoint.
- **`UnexpectedSite`.** Remove the site, or bring the service instance online if the server should host it.
- **`AmbiguousBinding`.** Give each site its own host header or port, or stop the site that is not needed. The classic case is the *Default Web
  Site* of IIS, with no host header on port 443 or 80.
- **`ServerDifference`.** Check that the certificate is valid, not expired and that it covers the public URL, then bind the same certificate on every
  server.

## Configuration

An optional `IisDrift` block. The values below are the defaults:

```powershell
IisDrift = @{
    Disabled   = @()    # checks to turn off
    Exceptions = @()    # deliberate differences
}
```

`IISDriftStatus` in `ExclusionRules` turns **the whole check** off (nothing is read).

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `MissingSite`, `MissingBinding`, `UnknownBinding`, `PoolMismatch`, `UnexpectedSite`, `AmbiguousBinding`, `ServerDifference` (without regard to case). |
| `Exceptions` | A list of tables, for the differences that are deliberate. |

An exception is a table with **`Check`** and at least one of **`Site`**, **`Server`** and **`Binding`**, and an optional **`Reason`** that is only for
the people who read the file (it is never shown in the report or kept in the journal). The names are matched **without regard to case**, and a
server is matched by its short name.

```powershell
Exceptions = @(
    # A monitoring binding that only IIS has
    @{ Check = 'UnknownBinding'; Site = 'SharePoint'; Binding = '*:8081:probe.contoso.com'; Reason = 'monitoring' }
    # A server that is being rebuilt
    @{ Check = 'MissingSite'; Server = 'SRVWFE3'; Reason = 'rebuild in progress' }
)
```

- A **`Binding`** is written `address:port:host`, as IIS writes it, with `*` or nothing for all the addresses (`*:8081:` and `:8081:` are the same).
  The protocol is not part of it. A `Binding` takes **only that binding** out of a row, and the row is dropped when none is left. It only applies to
  the checks that list bindings: `MissingBinding`, `UnknownBinding`, `AmbiguousBinding` and `ServerDifference`.
- An exception with only a `Site` or a `Server` drops the rows of that check for that site, or that server. A `Server` is its short name: `srv1` and `srv1.contoso.com` are the same, and a value with nothing before the first dot (`.contoso.com`) is refused.
- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- An exception that holds a **key that is not known** (`Sevrer` for `Server`, `Sitee` for `Site`, for instance) is **ignored as a whole**, and the message says so: kept without
  that key, an exception that was meant for one server, one site or one binding would apply to **every** one of them, and hide the difference everywhere. The difference is then
  reported again, which is what a misspelled exception should do.
- A value that cannot be used (a name that is not a check, a binding that is not `address:port:host`, a text that is not text) is reported
  (transcript, Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

## In the report, the cockpit and the journal

- The dashboard has a section **IIS - Drift from SharePoint** in the IIS area, with the columns `Farm`, `Server`, `Check`, `Site`, `Detail` and
  `Recommendation`. A failure counts as a failure and a warning as a warning, like the other checks. A `Verified` row counts as healthy and only says what the enabled checks judged. The section is absent when
  no site was judged (en-US, fr-FR).
- The short alert email lists the rows under **IIS**, with the server, the site and the detail.
- The cockpit follows a row from one run to the next by its **server, its check and its site**: a binding that changes in the detail stays the same
  item.
- The journal of the runs records the **number** of exceptions (`IisDrift.Exceptions`) and the checks that are off (`IisDrift.<Check>`), never a
  site, a server or a binding.

## What it does not check yet

The first version covers the sites, the bindings, the application pool and the certificate between the servers. It does not yet look at the
identity of the pool, the authentication providers, whether a certificate covers the public URL, whether each URL of the alternate access mappings
has a binding, `BackConnectionHostNames` and `DisableLoopbackCheck`, nor at **when** a binding changed (the history of the snapshots could tell).
