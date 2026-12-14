# IIS drift

All the IIS settings of a SharePoint web application are stored in the **configuration database** of SharePoint (the IIS settings of each zone,
with the alternate access mappings). A change made **directly in IIS** (a host header, an HTTPS binding, a port, the application pool, the name of
the site) is not known to SharePoint: it works at first, then it diverges, or it disappears when the web application is provisioned again or when a
server is added. It is a recurring cause of incidents that are hard to explain: a URL works and another does not, the authentication fails for one
server name, pages come without styles, the result differs from one web front end to another behind the load balancer.

Since **3.7.0** SPSWeather compares, on every server of the farm, **the IIS sites with what SharePoint expects of them**, and the servers with each
other. It only **reads**: nothing is ever changed in IIS, and no secret is read (the account of an application pool is read, never its password).

The check is **on by default**. A site that matches what SharePoint expects on a server gets a **`Verified` row**, so that what passed is counted; a site that has a finding, even one that an exception hides, gets none. The release notes announce that a first run can show new
lines on a farm that has manual changes: that is what the check is for.

## What is compared

For each IIS site of each zone of each web application, Central Administration included, SharePoint holds the **name of the site** (the *server
comment* of the IIS settings), the **application pool** of the web application and its **bindings** (the normal ones as `http`, the secure ones as
`https`). On each server SPSWeather reads the IIS sites with their state, their pool and their HTTP and HTTPS bindings, with the thumbprint of the
certificate of a secure binding. Since **3.10.0** SharePoint also holds the **account** of the application pool, the **authentication** of the zone and
its **alternate access mappings**, and SPSWeather reads from each server the **identity** of the pools (the type and the account, never the password), the
**authentication** of each site, the **subject and the names** of the certificates that the HTTPS bindings use, and the two values that decide the
**loopback check** (`DisableLoopbackCheck` and `BackConnectionHostNames`).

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

| `PoolIdentity` | Warning | The pool of the site does not run as the **account that SharePoint holds** for the web application (the account only: a password is never read). Two accounts are compared by their **SID**, which each side resolves, never by their names: `DOMAIN\user` and `user@domain.fqdn` are the same account when their SID is the same, and a local `svcapp` is not `CONTOSO\svcapp`. An account that could not be resolved is **not judged** (and said so, see `NotChecked`). A pool that runs as `NetworkService`, `ApplicationPoolIdentity` or another built-in identity while SharePoint holds a domain account is reported too. |
| `AuthenticationMismatch` | **Failure**, or Warning | The authentication of the IIS site is not the one of the zone in SharePoint. **Failure**: SharePoint needs Windows authentication and IIS has it off. **Warning**: Windows or Basic authentication on in IIS that SharePoint does not have (Basic sends the credentials in clear text without SSL), Basic expected and off, anonymous authentication that does not match, or the Windows providers that differ (`NTLM` only when SharePoint has Kerberos off, `Negotiate` and `NTLM` otherwise; **no provider at all** is a difference too: IIS lets you clear the list). A **claims** zone has anonymous authentication **on** in IIS, which is how SharePoint configures it: that is never reported, and it is reported when it is **off**. |
| `CertificateCoverage` | **Failure**, or Warning | The certificate of an HTTPS binding does not cover the host name that the binding serves: the host header of the binding, or the host of the HTTPS URLs of the zone that use its port when it has none. **Failure**: the certificate is not in the store of the server. **Warning**: its subject alternative names (its subject when it has none) do not cover the name. A wildcard covers **one** label (`*.contoso.com` covers `a.contoso.com`, not `a.b.contoso.com` nor `contoso.com`). A binding with **no host header** is judged on the URLs that no other binding of the site serves by name (a site with a default `*:443:` binding and a named SNI binding with another certificate is not mixed up), and a certificate is looked up in the **store that the binding names** (`My` when it names none). |
| `UrlNotBound` | Warning | A URL of the **alternate access mappings** of the zone (incoming or public) is served by **no binding** of the site on a server that hosts it: same protocol, same port (80 and 443 by default) and a host header that is the host of the URL, or empty. A binding that SharePoint expects and that is missing is reported as `MissingBinding`, never twice (a missing binding with no host header stands for any host on its port). |
| `LoopbackCheck` | Warning | A host name of the farm that **resolves to this server** is in neither `BackConnectionHostNames` nor covered by `DisableLoopbackCheck = 1`: a call through that name from this server is refused with a **401**, the usual cause of a crawl or a service call that fails. It is judged for a server, so its row has no site. A name that **could not be resolved** is never judged. |
| `ConfigurationHistory` | Warning, when its history cannot be read | Says **when** a change was made. It adds no row of its own: for a finding about something that **changed in IIS** (`UnknownBinding`, `MissingBinding`, `PoolMismatch`, `MissingSite`, `UnexpectedSite`, `PoolIdentity`), the `Detail` says since when it is so, read from the **configuration history that IIS keeps** on the server. Turning it off removes the dates and nothing else. A server whose history could not be read has one `NotChecked` row (no site) that says so. |

Changing a certificate is **not** a drift by itself, and adding and assigning an SSL certificate is the one manual change that SharePoint
tolerates: only a certificate that **differs between the servers** is reported here (the expiry is the job of the *IIS site certificates* check).
The certificate of the **SharePoint Web Services** site is never compared: it is not described by SharePoint, and it is not the same on each server.

A part of a site that **could not be read** (the account or the identity of a pool, the authentication, the URLs, the certificates or the loopback settings of a server) is a **`NotChecked`** row that says which part and why, and that the checks that need it were not done: it is neither a finding nor a pass. It cannot be turned off and an exception does not hide it, and a site that has one gets no `Verified` row. A check that is turned off never says that something could not be read for it.

### Since when

IIS keeps, in `%SystemDrive%\inetpub\history`, a **copy of its configuration each time it changes** (10 by default). Each copy is dated with the moment that its content was **last written**. IIS looks for a change **every 2 minutes** (`period`) and then keeps a copy, so a change is dated **about** that time: it was made then, or in the minutes just before. SPSWeather never gives a more exact time than that. For a finding about something that changed, it reads these copies on **that server only** and says since when the state is so:

| Finding | What the `Detail` says |
|---|---|
| `UnknownBinding` | `(added about 2026-12-10 14:15)` after each binding, or `(there since at least 2026-12-01 08:00)` when the oldest copy that IIS kept already has it |
| `MissingBinding` | `(removed about 2026-12-10 14:15)`, or `(not in any of the 4 IIS configurations kept since 2026-12-01 08:00)` when it was never there |
| `PoolMismatch` | `The pool has been 'PoolOther' since about 2026-12-10 14:15 (before: 'Pool80').` |
| `MissingSite` | `The site was removed about 2026-12-10 14:15 (it was there at 2026-12-05 10:30).` |
| `UnexpectedSite` | `The site has been in IIS since about 2026-12-10 14:15.` |
| `PoolIdentity` | `The identity of the pool has been 'CONTOSO\svcother' since about 2026-12-10 14:15 (before: 'CONTOSO\svcapp').` The account only, never a password. |

- **`since at least`** means that the change is **older than the history**: IIS keeps a limited number of copies (`maxHistories`), so the date of an older change is lost. The cockpit then says since when the **row** has been reported, from the snapshots of the runs.
- The dates are the **local time of the server**, written `yyyy-MM-dd HH:mm`.
- Nothing is read on a server that has **no finding to date**: a farm with no difference reads nothing more than before. The history is read with the account of the run, read-only: only the sites, their bindings and application pools, and the identity of the pools are taken from the files, never a password.
- When IIS history is **turned off**, or the server has **no copy**, no date is added and nothing is said: that is a state, not an error. When the history **could not be read**, the row says so. That includes a **single copy that cannot be read** (or a setting of the history that cannot be read): the dates of a history with a gap would claim more than is known, so none is given and the server has one `NotChecked` row that names the copy.
- **Who** made the change is not said: that needs the IIS configuration audit log, which is turned off by default ([#187](https://github.com/luigilink/SPSWeather/issues/187)).
- The certificate, the authentication, the URLs of the alternate access mappings and the loopback settings are **not dated**: the history file does not hold them.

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
- **`PoolIdentity`.** Find out who changed the identity of the pool in IIS, and put back the account of the web application. To change the account, change
  the managed account of the web application in SharePoint, which sets the pool.
- **`AuthenticationMismatch`.** Do not change the authentication in IIS: SharePoint sets it from the zone and resets it. Change the authentication
  providers of the zone in Central Administration (or `Set-SPWebApplication -Zone`), or provision the site again.
- **`CertificateCoverage`.** Bind a certificate whose subject alternative names include the host name (or a wildcard that covers it), on every server
  that serves the binding. When the certificate is **not in the store**, import it (with its private key) on that server first.
- **`UrlNotBound`.** Add the binding in SharePoint (the host header of the zone, or an alternate access mapping with a binding), or remove the URL from the
  alternate access mappings if it is not used. A URL that a **load balancer** serves on another port, or in HTTP when it offloads SSL, has no binding by design:
  list it in `IisDrift.Exceptions` with its `Binding`.
- **`LoopbackCheck`.** Add the host names to `BackConnectionHostNames` (a multi-string value of `HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0`) and restart
  the server or IIS, as Microsoft documents (KB 896861). `DisableLoopbackCheck = 1` also removes the 401, but it turns the check off for every name: it is the less safe of the two.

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
| `Disabled` | The names of the checks to turn off: `MissingSite`, `MissingBinding`, `UnknownBinding`, `PoolMismatch`, `UnexpectedSite`, `AmbiguousBinding`, `ServerDifference`, `PoolIdentity`, `AuthenticationMismatch`, `CertificateCoverage`, `UrlNotBound`, `LoopbackCheck`, `ConfigurationHistory` (without regard to case). |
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
  the checks that list bindings: `MissingBinding`, `UnknownBinding`, `AmbiguousBinding`, `ServerDifference`, `CertificateCoverage` and `UrlNotBound`. `LoopbackCheck` is about a server, so it is narrowed by `Server`.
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

The check covers the sites, the bindings, the application pool and its account, the authentication, the certificate between the servers and the name that it
covers, the URLs of the alternate access mappings and the loopback check. It dates a change that IIS still has in its history (see *Since when*), but it does not
say **who** made it ([#187](https://github.com/luigilink/SPSWeather/issues/187)). It does not judge the expiry of a certificate (the *IIS site certificates* check does), the other authentication settings of a site
(kernel mode, extended protection), nor a name that **resolves to a load balancer**: only a name that resolves to the server itself needs `BackConnectionHostNames`.
