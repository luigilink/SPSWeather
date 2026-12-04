# SPSWeather - Release Notes

## [3.8.0] - 2026-12-03

SPSWeather now checks **three more things** that go wrong without a word: the link with **Office Online Server**, the **SPNs of the Kerberos web
applications** and the **crawl settings of the Search service**. All three are **read-only**, **on by default**, and add **nothing** to a farm that does
not use the feature. The package also carries an **offline copy of the wiki**, for the servers without Internet access. **A farm that has a problem in
one of these places shows new lines at its first run**: it is the check doing its job, and each has an optional block to adapt it.

### Added

- **Office Online Server** (area *Office Online Server*). Reads the discovery that each Office Online Server publishes, from the web servers, and
  compares the proof key that SharePoint holds with the published one, the WOPI zone, `AllowOAuthOverHttp` and the web applications in classic mode.
  A farm with no WOPI binding adds nothing; a farm that has them **always shows the area**, with what was verified, so that "fine" is not "not
  checked". Block `OfficeOnline`; `OfficeOnlineStatus` in `ExclusionRules`. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Office-Online) (#155, #165).
- **Kerberos SPNs** (area *Kerberos*). For each web application that uses Kerberos, reads from the global catalog who holds `HTTP/<host>` and reports a
  name that is missing (warning), on another account or on two accounts (failures). Accounts are told apart by their SID; what could not be read is a
  `NotChecked` row, never "no problem". A farm in NTLM adds nothing. Block `KerberosSpn`; `KerberosSpnStatus` in `ExclusionRules`.
  [Wiki](https://github.com/luigilink/SPSWeather/wiki/Kerberos-Spn) (#156).
- **Search crawl settings** (section *Search - Crawl Settings*). Reports a SharePoint source with neither continuous nor incremental crawl, a last crawl
  older than 7 days (a failure for the source that holds the URLs of a web application), more than one source of the same type, and, for information, an
  incremental source with no continuous crawl. A farm with no Search service application adds nothing. Block `SearchCrawl`; `SearchCrawlStatus` in
  `ExclusionRules`. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Search-Crawl) (#161).
- **Offline documentation** in the package, for the servers without Internet access: `README.html` next to `SPSWeather.ps1` opens `docs\index.html`, an
  HTML copy of the wiki for this version, with no network resource. It is generated from the wiki at release time. [Wiki](https://github.com/luigilink/SPSWeather/wiki/Release-Process) (#157).

### Upgrade notes

- **No change is required.** The `OfficeOnline`, `KerberosSpn` and `SearchCrawl` blocks are optional. See `Config\CONTOSO-PROD.example.psd1`.
- **Expect new lines at the first run if something is wrong**: a Kerberos name with no SPN or on two accounts, a content source that is never crawled or
  has not been for a week, a proof key that SharePoint no longer holds. To accept a deliberate one, use the `Exceptions` of the block; to turn a check
  off, use its `Disabled`, or its value in `ExclusionRules` for the whole check.
- A farm that uses **Office Online Server** now has an *Office Online Server* area at every run, healthy or not.
- Replace the `Modules` folder and the scripts with the new ones, and **extract the whole archive** to get `README.html` and `docs\` (keep `Config\` and
  `Results\`).
- The new checks open one more remote session each (the Kerberos one also reads the global catalog: 12 to 13 LDAP queries in about 0.8 second on the lab).
  The run time has not been measured on a larger farm.
- This line is for **SharePoint Server Subscription Edition**. For SharePoint Server 2016 and 2019 (out of support on 14 July 2026), stay on
  [v2.4.1](https://github.com/luigilink/SPSWeather/releases/tag/v2.4.1).

### What has been tested

- About 2,600 automated tests pass on PowerShell 7 and on Windows PowerShell 5.1 (continuous integration), and the code analysis is clean. The new
  code is also checked by mutation: each change that was tried is caught by a test, except a few that no test can tell apart (listed in the pull requests).
- **Office Online Server, on a four-server Subscription Edition lab farm with an Office Online Server farm**: the real reads give no finding and a
  *verified* row for the Office Online Server and one for the settings; a different proof key and zone, **simulated** between the probe and the judge, give
  `ProofKeyMismatch` and `ZoneMismatch`. **A real renewal of the proof key on the Office Online Server side has not been tried**; only build
  16.0.20326.20278 is verified.
- **Kerberos SPNs**: on the lab, a web application was put in Kerberos for real (SPN on the pool account, `klist` shows the ticket): the run shows no
  row. With the SPN removed, the run gives `SpnMissing` with the command to register it, and no row again once it is back. The directory read is real
  (global catalog, by SID), and with test accounts in the lab directory the cases that can be created (name registered on the pool account, on another
  account, nowhere) give the expected result. **A duplicate cannot be created on the lab** (the domain controller refuses it), so `SpnDuplicate` and
  `SpnDuplicateUnused` are tested with fake directory results; **a second domain tree has not been tried**.
- **Search crawl settings**: the properties of a content source were read on the lab farm and match the code, and the check was run on the farm, once
  with a content source that was crawling (its end date is then an empty text: found by this test and fixed before this release). The lab gives no row,
  as expected. **The cases of a source with neither schedule, a farm with no Search service application, and a continuous crawl that has stopped (not
  detected) have not been tried on a farm.**
- **The scheduled task path** (CredSSP with the account of the run) **of the new checks has not been tried**; a report of what worked and what did not is
  welcome (https://github.com/luigilink/SPSWeather/issues).
- **Offline documentation**: built and checked on the continuous integration (every page present, links and anchors, no resource loaded from the network).

### Known issues

- **A remote read that never answers blocks the whole run**, for every collector: `Invoke-SPSCommand` has no execution deadline (#167).
- **Without the `EventLog` block, a log that cannot be read shows "No error found"** instead of making the server `Unreachable` (#153, planned for 4.0.0).
- **The note about Remote BLOB Storage does not show** (#149). Nothing else depends on it.

### Not in this release

- The rest of the IIS drift check (the identity of the pool, the authentication providers, certificate coverage, the alternate access mappings, loopback,
  then the drift over time; #158, #168) and the checks of the settings of the web applications (list view threshold, object cache accounts, Designer
  policy; #166) are planned for 3.9.0. Kerberos still shows only what is wrong, not that it is fine.
- The offline documentation is in English only. The nightly activity indicators of the cockpit, editing the settings from the page, the removal of
  `-EnableSmtp` and securing the access to the hosted pages are planned for later versions (#112, #119, #140, #85).

The full list of changes, with the details of each check, is in the [change log](https://github.com/luigilink/SPSWeather/blob/v3.8.0/CHANGELOG.md).
