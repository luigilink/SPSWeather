# Office Online Server

SharePoint opens Word, Excel, PowerPoint and OneNote documents in the browser through an **Office Online Server** (OOS) farm. Two things tie the
two farms together, and both are stored in SharePoint when `New-SPWOPIBinding` is run:

- the **discovery**, an XML document that the Office Online Server publishes at `https://<server>/hosting/discovery`. SharePoint reads it to bind
  the file types to the applications of the Office Online Server (`Get-SPWOPIBinding` lists the bindings) and to find the addresses to call;
- the **proof key**, the public key with which the Office Online Server signs its requests. SharePoint keeps it, with the previous one, and checks the
  signature of every request.

When one of them goes wrong the symptom is always the same: documents stop opening in the browser, or open with an error, and nothing in the farm
tells why. The causes are not rare: the discovery that no longer answers from one server (name resolution, firewall, proxy, a certificate that is
not trusted), a proof key that the Office Online Server has renewed (after a change of certificate, a rebuild or an update) and that SharePoint does not
know (`Invalid Proof Signature` in the ULS logs), a WOPI zone that is not the one the Office Online Server answers for.

Since **3.8.0** SPSWeather checks this link from the SharePoint servers. It only **reads**: nothing is ever changed, in SharePoint or in the Office
Online Server, and **no key leaves a server**: only a fingerprint (a hash) of each key is read and compared.

The check is **on by default** and says nothing for a farm that has no WOPI binding, which is a farm that does not use Office Online Server. On a farm
that uses it, the area is **always there**: a healthy farm shows what was verified (see *What a healthy farm shows*), so that "everything is fine" is not
the same as "not checked".

## What is read

| What | From where |
|---|---|
| The WOPI bindings, the WOPI zone and the `AllowOAuthOverHttp` setting | SharePoint, once for the farm (`Get-SPWOPIBinding`, `Get-SPWOPIZone`, `Get-SPSecurityTokenServiceConfig`) |
| The proof keys that SharePoint holds, and the address of the discovery that it uses for each Office Online Server | SharePoint, once for the farm (see *The proof keys of SharePoint* below) |
| The authentication mode of each web application | SharePoint, once for the farm (Central Administration is left out) |
| The discovery of each Office Online Server | Each SharePoint server that has to be tested, with an HTTPS request of 15 seconds at most, as the server itself sees the Office Online Server |

The address of the discovery is the one that SharePoint itself stores for the Office Online Server. When SharePoint has none (the proof keys
could not be read, or the key has no address), it is the one of its binding: `https://<name>/hosting/discovery`, or `http://<name>/hosting/discovery`
when the WOPI zone is an HTTP one (`internal-http`, `external-http`), as for the bindings made with `-AllowHTTP`. The discovery is read as a document: its **zones**, its **applications** and its
**proof key** are taken from it, and its content is not kept.

## Which servers test

A server is tested when it is **expected to host the web applications**: the service instance **Microsoft SharePoint Foundation Web Application** is
**online** on it. It is the same rule as for the [IIS drift](IIS-Drift) check: SPSWeather does not look at the **name of the role** (the *Custom* role
can host anything, and a server may have changed role). It is the servers that serve the requests of the users that have to reach the Office Online
Server.

`AllServers = $true` in the `OfficeOnline` block tests from **every** server of the farm.

A server that cannot be asked at all is shown as `Unreachable` (a failure). A farm where no server has to be tested has no `Verified` row for the discovery.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `DiscoveryUnreachable` | Failure | A server did not get the discovery of an Office Online Server: no answer, an HTTP status other than 200, an answer that is not a discovery document, or a discovery with no application. One row for each server and each Office Online Server, with the reason. |
| `ProofKeyMismatch` | Failure | The proof key that SharePoint holds is not the one that the Office Online Server publishes. The row shows the fingerprints of the two, and says when SharePoint holds the **previous** key of the Office Online Server. It also says when the servers tested do not get the same key from the Office Online Server (a load balancer in front of two farms, or a farm that is being rebuilt). |
| `ZoneMismatch` | Warning | The WOPI zone of SharePoint (`Get-SPWOPIZone`) is not one of the zones that the discovery lists. Every server that got a list of zones is judged: one server that gets the zone does not hide another that does not, and the row names the servers that get a list without it. |
| `OAuthOverHttp` | Warning | `AllowOAuthOverHttp` is true while the WOPI zone uses HTTPS. Microsoft documents this setting for a test with HTTP only: the tokens of OAuth can be intercepted and replayed. |
| `ClassicAuthentication` | Warning | A web application uses classic mode authentication, and SharePoint has WOPI bindings. Office Online needs claims authentication. |

`Unreachable` (a failure) is not a check that can be turned off: it says that the others could not be judged from that server.

Two rows are not findings. They cannot be turned off and are not an exception:

| Row | Severity | What it says |
|---|---|---|
| `Verified` | Information | What was judged and found fine (see below). It has no recommendation, so it counts as healthy and never raises an alert. |
| `NotChecked` | Warning | What **could not be checked**, with the reason and what to look at. Three cases: SharePoint **could not be read**, or the facts could not be judged (the whole link; a farm that does not use Office Online Server and cannot be read at all gets it too: turn the check off with `OfficeOnlineStatus` in `ExclusionRules`); the **proof key could not be compared** of an Office Online Server for which nothing else was verified (SharePoint could not read its keys, or one side has none: its target is that Office Online Server); and **no server reached the discovery** of an Office Online Server while `DiscoveryUnreachable` is turned off and the proof key or the zone is checked, so that what needs the discovery could not run. |

### What a healthy farm shows

On a farm that has WOPI bindings, a `Verified` row says what was judged and found fine:

- **One row for each Office Online Server** (target: its host name): the servers that reached its discovery (`The discovery was reached from 2 servers (WFE1,
  WFE2)`), the **fingerprint** of the proof key that matches, and the WOPI zone that it answers for.
- **One row for the settings of SharePoint** (target: `SharePoint`): `AllowOAuthOverHttp` when it is off (or on with an HTTP zone, which needs it), and the
  number of web applications that use claims authentication.

A row only says what a check **really judged**. A check that is turned off (`Disabled`), a check that has a finding (even one that an exception drops, since the
finding was there), and what could not be compared are **never** said to be fine: the row of an Office Online Server whose three checks all have a finding
is not there, and the key that could not be compared is said so: in its `Verified` row when something else was verified for that Office Online Server
(`The proof key was not compared (the proof keys of SharePoint could not be read: ...)`, `SharePoint holds no key for this Office Online Server` or `the Office
Online Server published no key`), and in a `NotChecked` row when nothing else was, for instance because the other checks are turned off, so that it is never
silence.

The row of a check of the farm (`ProofKeyMismatch`, `ZoneMismatch`, `OAuthOverHttp`, `ClassicAuthentication`) has no server. One row is one
**check, server and target**: the target is the Office Online Server, the web application, or the setting.

### The proof keys of SharePoint

SharePoint keeps the proof keys in an object that its API does **not** expose (`SPPersistedProofKeySet`, reached through the file URL redirect
manager of the farm), and SPSWeather reads it by reflection. This is why:

- only the **fingerprint** of each key is computed, on the server, and kept: the key itself never leaves it;
- the check was verified on the **SharePoint Server Subscription Edition build 16.0.20326.20278**; when a build changes the object, the check of the
  proof keys **turns itself off** for the run, with a warning in the transcript that says what could not be read, and the other checks go on. It is
  never a row of the report;
- a SharePoint that holds **no key** for an Office Online Server, or an Office Online Server that publishes none, gives no row: a key that is absent is
  not a key that differs.

## What to do

- **`DiscoveryUnreachable`.** Open the address of the row in a browser on that SharePoint server: the name must resolve, the port be open, the
  certificate of the Office Online Server be trusted by the server (and not only by your workstation), and no proxy get in the way. Then check the farm
  of the Office Online Server itself (`Get-OfficeWebAppsFarm`, the state of its servers).
- **`ProofKeyMismatch`.** On a SharePoint server, run `Update-SPWOPIProofKey -ServerName <the Office Online Server>`: SharePoint reads the key
  again. SPSWeather **never** runs it.
- **`ZoneMismatch`.** The zone of SharePoint must be one that the Office Online Server answers for. Change the zone of SharePoint
  (`Set-SPWOPIZone`) or the one of the Office Online Server farm (`Set-OfficeWebAppsFarm`).
- **`OAuthOverHttp`.** If nothing else needs it, set it back to `false` (`Get-SPSecurityTokenServiceConfig`, `AllowOAuthOverHttp`, `Update()`).
- **`ClassicAuthentication`.** Convert the web application to claims authentication (`Convert-SPWebApplication`), or list it in `Exceptions` if it does
  not use Office Online.

## Configuration

An optional `OfficeOnline` block. The values below are the defaults:

```powershell
OfficeOnline = @{
    Disabled   = @()       # checks to turn off
    Exceptions = @()       # deliberate differences
    AllServers = $false    # $true tests the discovery from every server of the farm
}
```

`OfficeOnlineStatus` in `ExclusionRules` turns **the whole check** off (nothing is read).

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `DiscoveryUnreachable`, `ProofKeyMismatch`, `ZoneMismatch`, `OAuthOverHttp`, `ClassicAuthentication` (without regard to case). The discovery is not read at all when the three checks that need it are off. |
| `Exceptions` | A list of tables, for the differences that are deliberate. |
| `AllServers` | `$true` or `$false`: the discovery is tested from every server and not only from those that host the web applications. |

An exception is a table with **`Check`** and at least one of **`Server`** (the SharePoint server where the row was seen) and **`Target`** (the
Office Online Server, or the web application, that the row is about), and an optional **`Reason`** that is only for the people who read the file (it is
never shown in the report or kept in the journal). The names are matched **without regard to case**, and a server is matched by its short name.

```powershell
Exceptions = @(
    @{ Check = 'ClassicAuthentication'; Target = 'SharePoint - legacy.contoso.com80'; Reason = 'does not use Office Online' }
    @{ Check = 'DiscoveryUnreachable'; Server = 'SRVAPP1'; Reason = 'this server is in a network zone with no access' }
)
```

- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- An exception that holds a **key that is not known** (`Sevrer` for `Server`, `Targt` for `Target`, for instance) is **ignored as a whole**, and the message says so: kept without
  that key, an exception that was meant for one server or one target would apply to **every** one of them, and hide the difference everywhere. The difference is then reported
  again, which is what a misspelled exception should do.
- A value that cannot be used (a name that is not a check, a server with no name, `AllServers` that is not `$true` or `$false`, a text that is not text)
  is reported (transcript, Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

## In the report, the cockpit and the journal

- The dashboard has a section **Office Online Server - Link with SharePoint** in its own **Office Online Server** area, with the columns `Farm`,
  `Server`, `Check`, `Target`, `Detail` and `Recommendation`. A failure counts as a failure and a warning as a warning, like the other checks; the
  `Verified` rows count as healthy. The area is absent for a farm with no WOPI binding, or when every check is turned off (en-US, fr-FR).
- The short alert email lists the rows under **Office Online Server**, with the server and the target, and the detail. A `Verified` row is not listed:
  nothing is wrong. A `NotChecked` row is a warning and is.
- The cockpit follows a row from one run to the next by its **server, its check and its target**: a status or a key that changes in the detail stays
  the same item. A `Verified` row is not an item to watch.
- The journal of the runs records the **number** of exceptions (`OfficeOnline.Exceptions`) and the checks that are off (`OfficeOnline.<Check>`),
  never a server, a target or a reason.

## What it does not check yet

The check does not read the Office Online Server farm itself (its health, its certificate, its servers), nor how old a proof key is. The renewal of a key on the Office Online Server side has not been exercised on a farm: the
comparison of the two keys is what the check does, and a SharePoint that still holds the previous key says so in the row.
