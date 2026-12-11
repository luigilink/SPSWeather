# Kerberos SPNs

A web application that uses **Kerberos** needs the service principal name (SPN) `HTTP/<host name>` to be registered on the **account that runs its
application pool**, for each host name that it serves. The Microsoft page *Plan for Kerberos authentication in SharePoint Server* warns that a
Kerberos that is misconfigured can prevent successful authentication to the sites. The usual faults are:

- the SPN is **missing**: the clients fall back to NTLM, or fail when NTLM is not allowed, and nothing in the farm says that Kerberos was meant;
- the SPN is registered on **another account**: the ticket is made for that account, and the authentication fails;
- the SPN is registered on **two accounts**: Kerberos cannot work for that name.

Since **3.8.0** SPSWeather checks the SPNs of the web applications that use Kerberos. It only **reads**: it **never** registers or removes an SPN, and
the recommendation of a row names the `setspn` command to run, and nothing else.

The check is **on by default** and says nothing for a farm whose web applications do not use Kerberos.

## What is read

| What | From where |
|---|---|
| The web applications, the account of their application pool, the authentication of each zone and the host names that it serves | SharePoint, once for the farm (`Get-SPWebApplication`, with Central Administration) |
| Who holds each SPN that SharePoint serves, what the accounts of the farm hold, and who holds the SPNs that SharePoint does not serve | The **global catalog** of the whole forest (from the root of the GC namespace, so that every domain tree is covered), with LDAP, once, from the **entry point of the farm** (a SharePoint server), with the account of the run (over CredSSP, like the other checks): no `setspn.exe` and no right in the directory beyond reading |

## What is judged

**Which zones.** A zone uses Kerberos when Kerberos is not disabled for it (`DisableKerberos` is false in its IIS settings) and it uses Windows
authentication: the Windows claims provider (`UseWindowsClaimsAuthenticationProvider`), or the Windows integrated authentication of a classic mode web
application. A zone with NTLM (`DisableKerberos` is true), a form or a trusted provider is not judged.

**Which names.** The host names that the zone serves: the hosts of its alternate access mappings and the host headers of its IIS bindings, as
`HTTP/<host name>` in lower case. The port is not part of an SPN. An IP address and a wildcard cannot have an SPN and are left out. The short name
(`HTTP/<NetBIOS name>`) is not asked for: the clients only use it when they type it.

**Which account.** The account of the **application pool** of the web application (`DOMAIN\name`, an account or a group managed service account whose
name ends with `$`). It is told from the accounts that hold the SPN by its **SID**, and **only** by its SID: a name is only unique in its domain, so
a renamed account is still the same one and an account of the same name in another domain is not. When a SID cannot be read, or when an account
cannot be identified without doubt (Windows cannot translate its name and the directory has the name in several domains), nothing is guessed: the name is
not judged and a `NotChecked` row says what could not be told. A web application whose pool runs as an account that is not a domain account (such
as `NT AUTHORITY\NETWORK SERVICE`), or whose account is not in the directory, is not judged either and is said in a `NotChecked` row.

**The duplicates that SharePoint does not use.** SPSWeather does **not** scan the forest: it would be slow, and it would report what has nothing to do
with SharePoint. It looks at the SPNs that the **accounts of the farm** (the application pools and the farm account) hold, and asks who else holds
them.

## The checks

| Check | Severity | What it says |
|---|---|---|
| `SpnMissing` | Warning | A name that a web application serves is registered on **no account**. The clients can fall back to NTLM. |
| `SpnOnOtherAccount` | Failure | The name is registered, but **not on the account of the application pool**: only on another account. The row names it. |
| `SpnDuplicate` | Failure | The name is registered on the account of the application pool **and on another account**. Kerberos cannot work for it. The row names the other accounts. |
| `SpnDuplicateUnused` | Information | An SPN that an account of the farm holds, and that SharePoint **does not serve**, is also held by another account. It may have nothing to do with SharePoint, so it is **never a failure**, and it has no recommendation. |
| `NotChecked` | Warning | What could not be checked, and why: the directory could not be read, or not for every name (a query failed, or the limit of queries was reached), or the SPNs of an account of the farm could not be read, or the account of a web application is not a domain account, is not in the directory or has no SID that can be read. It is **never** taken for a farm with no problem. |

`NotChecked` cannot be turned off, and cannot be an exception: what could not be read is never hidden. `KerberosSpnStatus` in `ExclusionRules` turns the
whole check off, for a farm that must not be looked at (its accounts are in another forest, for instance).

The row of a check has the web application, the SPN and the account of the application pool. A row of the farm (`NotChecked` for the directory, or
`SpnDuplicateUnused`) has no web application.

## What to do

Run these with an account that may write SPNs (Domain Admins, or a delegation). `setspn -S` checks for a duplicate before it adds. The commands that
a row gives are quoted and name the account **with its domain** (`setspn` takes `DOMAIN\name` as well as `<DNS domain>\name`), so that they cannot reach an
account of the same name in another domain. For an account whose domain is not known the row gives no removal command: it says to find the account with
`setspn -Q <SPN>` first.

- **`SpnMissing`.** Register the name on the account of the application pool: `setspn -S HTTP/portal.contoso.com "CONTOSO\svcpool"`.
- **`SpnOnOtherAccount`.** If the other account should not serve the name, remove it there and register it on the account of the application pool:
  `setspn -D HTTP/portal.contoso.com "contoso.com\svcother"`, then `setspn -S HTTP/portal.contoso.com "CONTOSO\svcpool"`. If the other account is the right one, it is the
  application pool of the web application that has to run as that account.
- **`SpnDuplicate`.** Keep the name on the account of the application pool and remove it from the other one: `setspn -D HTTP/portal.contoso.com "contoso.com\svcother"`.
  `setspn -X` lists every duplicate of the forest.
- **`NotChecked`.** The row says why. For the directory, check that the SharePoint server finds a global catalog (`nltest /dsgetdc:<domain> /gc`),
  that CredSSP is set up (`Test-SPSWeatherReadiness.ps1`) and that the account of the run may read the directory. For the limit of queries, raise
  `MaxQueries`.

## Configuration

An optional `KerberosSpn` block. The values below are the defaults:

```powershell
KerberosSpn = @{
    Disabled   = @()       # checks to turn off
    Exceptions = @()       # deliberate differences
    MaxQueries = 200       # the most queries to the directory in one run, from 10 to 1000
}
```

| Setting | Meaning |
|---|---|
| `Disabled` | The names of the checks to turn off: `SpnMissing`, `SpnOnOtherAccount`, `SpnDuplicate`, `SpnDuplicateUnused` (without regard to case). The directory is not read at all when the four are off. `NotChecked` cannot be turned off. |
| `Exceptions` | A list of tables, for the differences that are deliberate. |
| `MaxQueries` | A whole number from 10 to 1000: the most queries to the directory that one run makes. Each account of the farm, each name that SharePoint serves and each other SPN of the accounts of the farm is one query; what is left over is said in a `NotChecked` row. |

An exception is a table with **`Check`** and at least one of **`Spn`** (`HTTP/<host name>`; the `HTTP/` prefix may be left out) and **`WebApplication`**
(its display name), and an optional **`Reason`** that is only for the people who read the file (it is never shown in the report or kept in the
journal). The names are matched **without regard to case**.

```powershell
Exceptions = @(
    @{ Check = 'SpnMissing'; Spn = 'HTTP/legacy.contoso.com'; Reason = 'NTLM only, on purpose' }
    @{ Check = 'SpnDuplicateUnused'; Spn = 'MSSQLSvc/sql1.contoso.com:1433'; Reason = 'the SQL team knows' }
)
```

- An exception with **nothing to narrow it** (a `Check` alone) is refused: use `Disabled` to turn a check off.
- An exception that holds a **key that is not known** (`WebApplicaton` for `WebApplication`, `Spnn` for `Spn`, for instance) is **ignored as a whole**, and the message says so:
  kept without that key, an exception that was meant for one SPN or one web application would apply to **every** one of them, and hide the difference everywhere. The difference
  is then reported again, which is what a misspelled exception should do.
- A value that cannot be used (a name that is not a check, an SPN that is not one, `MaxQueries` out of range, a text that is not text) is reported
  (transcript, Event ID 2001, `Test-SPSWeatherReadiness.ps1` as a `[WARN]`) and **ignored**; a run is never stopped by it.

## In the report, the cockpit and the journal

- The dashboard has a section **Kerberos - SPNs of the web applications** in the **Web applications** area (since 3.10.0, shared with the [web application settings](Web-Applications); it was the **Kerberos** area), with the columns `Farm`, `WebApplication`,
  `Spn`, `Check`, `Account`, `Detail` and `Recommendation`. A failure counts as a failure and a warning as a warning, like the other checks;
  information counts as healthy. A name registered on the account of its application pool, and on no other account, gets a `Verified` row (only when `SpnMissing`, `SpnOnOtherAccount` and `SpnDuplicate` are all on, and never for a name with a finding, even one that an exception hides, or that could not be checked). The area is absent when no web application uses Kerberos (en-US, fr-FR).
- The short alert email lists the rows under **Web applications**, with the web application, the SPN and the check, and the detail.
- The cockpit follows a row from one run to the next by its **check, its web application and its SPN**: an account that changes in the detail stays the
  same item.
- The journal of the runs records the **number** of exceptions (`KerberosSpn.Exceptions`), the number of queries (`KerberosSpn.MaxQueries`) and the
  checks that are off (`KerberosSpn.<Check>`), never an SPN, a web application or an account.

## What it does not check yet

The check does not look at the **short names**, at the constrained delegation of the accounts, at the SPNs of the service applications or of SQL Server,
nor at the whole forest for duplicates. A farm whose accounts are in a forest that the global catalog of the SharePoint server does not cover gets a
`NotChecked` row.
