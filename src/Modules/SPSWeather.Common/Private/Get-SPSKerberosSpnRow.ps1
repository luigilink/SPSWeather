function Get-SPSKerberosSpnRow {
    <#
        .SYNOPSIS
        Judges what SharePoint serves over Kerberos and what the directory says about the SPNs, and returns the rows of the Kerberos SPN
        section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm or a directory. The facts come from
        Get-SPSKerberosSpnFact (the web applications with the account of their application pool and, for each zone, whether Kerberos
        applies and the host names it serves; the accounts of the farm) and Get-SPSKerberosSpnDirectory (who holds each SPN that SharePoint
        serves, the SPNs of the accounts of the farm, who holds the ones that SharePoint does not serve). A farm with no Kerberos zone gives
        no row.

        Verified (information, nothing to do): a name that a web application serves and that was judged cleanly, that is registered on the
        account of the application pool and on no other account. It is only said when SpnMissing, SpnOnOtherAccount and SpnDuplicate are all
        turned on (a check that is turned off never says that its subject is fine), never for a name that has a finding of those checks
        (even when an exception drops it: an exception is a deliberate difference, not a pass) and never for a name that was not checked.
        There is one per web application and name.

        The checks (see the wiki page Kerberos-Spn):
        SpnMissing (warning): a name that a web application serves is registered on no account; the clients can fall back to NTLM.
        SpnOnOtherAccount (failure): the name is registered, but not on the account of the application pool.
        SpnDuplicate (failure): the name is registered on the account of the application pool and on another one; Kerberos cannot work.
        SpnDuplicateUnused (information): an SPN of an account of the farm, which SharePoint does not serve, is also held by another
        account. Never a failure: it may have nothing to do with SharePoint.
        NotChecked (warning): the directory could not be read, or not for every name, or the account of a web application cannot be looked
        up. It says what was not checked and cannot be turned off: what could not be read is never reported as having no problem.

        An account is the same one by its SID, and only by its SID: a name is only unique in its domain, so when a side has no SID the
        judgement does not guess, and says in a NotChecked row what it could not tell. A name is HTTP/<host name> in lower case. The
        commands that a recommendation gives are quoted and name the account with its domain (setspn accepts DOMAIN\name and
        <DNS domain>\name); for an account whose domain is not known the recommendation says how to find it (setspn -Q) and gives no
        removal command.

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by SPN and web application). Every row has the same
        columns. The rows are sorted by severity, then by check, web application and SPN.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherKerberosSpnSetting.

        .PARAMETER Fact
        The result of Get-SPSKerberosSpnFact.

        .PARAMETER Directory
        The result of Get-SPSKerberosSpnDirectory: Spn (Spn, Holders, Error), Accounts (Account, Sid, Found, Spns, Error), Others (Spn,
        Owners, Holders, Error), Queries, Truncated and Error. A holder is Sam, Domain, Sid and Class.

        .EXAMPLE
        Get-SPSKerberosSpnRow -Farm 'CONTENT' -Setting $kerberosSpnSetting -Fact $fact -Directory $directory
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter(Mandatory = $true)]
        $Setting,

        [Parameter()]
        [AllowNull()]
        $Fact,

        [Parameter()]
        [AllowNull()]
        $Directory
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherKerberosSpnSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })
    $maxQueries = if ($null -ne $Setting.PSObject.Properties['MaxQueries']) { [System.Int32]$Setting.MaxQueries } else { 200 }

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Test-SameText { param($Left, $Right) return ("$Left".Trim() -ieq "$Right".Trim()) }
    # A domain account is DOMAIN\name; the accounts that Windows gives to a service, or none, have no SPN of their own
    function Test-DomainAccount {
        param([string]$Account)
        if ($Account -notmatch '^[^\\\s][^\\]*\\[^\\\s][^\\]*$') { return $false }
        return (($Account -split '\\')[0].Trim() -notmatch '^(?i)(NT AUTHORITY|NT SERVICE|IIS APPPOOL|BUILTIN|NT VIRTUAL MACHINE|\.)$')
    }
    function Get-HolderLabel {
        param($Holder)
        $sam = "$(Get-Value -Object $Holder -Name 'Sam')"
        $domain = "$(Get-Value -Object $Holder -Name 'Domain')"
        if ($domain.Length -gt 0) { return "$sam ($domain)" }
        return $sam
    }
    function Get-HolderKey {
        param($Holder)
        $sid = "$(Get-Value -Object $Holder -Name 'Sid')".Trim()
        if ($sid.Length -gt 0) { return $sid.ToUpperInvariant() }
        return ("$(Get-Value -Object $Holder -Name 'Sam')@$(Get-Value -Object $Holder -Name 'Domain')").ToLowerInvariant()
    }
    function Get-Holders {
        param($Raw)
        $seen = @{}
        $list = New-Object -TypeName System.Collections.ArrayList
        foreach ($holder in @($Raw | Where-Object -FilterScript { $null -ne $_ })) {
            $key = Get-HolderKey -Holder $holder
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            [void]$list.Add($holder)
        }
        return , $list
    }
    function Test-SameAccount {
        param($Holder, [string]$AccountSid)
        $holderSid = "$(Get-Value -Object $Holder -Name 'Sid')".Trim()
        return ($holderSid -ieq $AccountSid)
    }

    $findings = New-Object -TypeName System.Collections.ArrayList
    $verified = New-Object -TypeName System.Collections.ArrayList
    $judgeable = (@('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate' | Where-Object -FilterScript { $disabled -contains $_ }).Count -eq 0)
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$WebApplication, [string]$Spn, [string]$Account, [string]$Detail, [string]$Recommendation)
        # What could not be checked is never hidden, whatever the configuration says
        if ($Check -ne 'NotChecked' -and $disabled -contains $Check) { return }
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; WebApplication = $WebApplication; Spn = $Spn; Account = $Account; Detail = $Detail; Recommendation = $Recommendation })
    }

    if ($null -eq $Fact -or -not [string]::IsNullOrEmpty("$(Get-Value -Object $Fact -Name 'Error')")) { return @() }

    # What SharePoint serves over Kerberos: one entry for a web application and a name, with the zones that serve it
    $served = New-Object -TypeName System.Collections.ArrayList
    $applications = New-Object -TypeName System.Collections.ArrayList
    foreach ($app in @(Get-Value -Object $Fact -Name 'WebApplications' | Where-Object -FilterScript { $null -ne $_ })) {
        $appName = "$(Get-Value -Object $app -Name 'Name')"
        $account = "$(Get-Value -Object $app -Name 'Account')".Trim()
        $names = [ordered]@{}
        foreach ($zone in @(Get-Value -Object $app -Name 'Zones' | Where-Object -FilterScript { $null -ne $_ })) {
            if ((Get-Value -Object $zone -Name 'Kerberos') -ne $true) { continue }
            foreach ($name in @(Get-Value -Object $zone -Name 'Names' | Where-Object -FilterScript { $_ })) {
                $key = "$name".Trim().ToLowerInvariant()
                if ($key.Length -eq 0) { continue }
                if (-not $names.Contains($key)) { $names[$key] = New-Object -TypeName System.Collections.ArrayList }
                $zoneName = "$(Get-Value -Object $zone -Name 'Zone')"
                if ($names[$key] -notcontains $zoneName) { [void]$names[$key].Add($zoneName) }
            }
        }
        if ($names.Count -eq 0) { continue }
        [void]$applications.Add([PSCustomObject]@{ Name = $appName; Account = $account })
        foreach ($key in $names.Keys) {
            [void]$served.Add([PSCustomObject]@{ WebApplication = $appName; Account = $account; Spn = "HTTP/$key"; Zones = @($names[$key]) })
        }
    }
    if ($served.Count -eq 0) { return @() }

    $servedKeys = @{}
    foreach ($item in $served) { $servedKeys[$item.Spn.ToLowerInvariant()] = $true }

    $directoryError = ''
    if ($null -eq $Directory) { $directoryError = 'no answer' }
    else { $directoryError = "$(Get-Value -Object $Directory -Name 'Error')" }

    if ($directoryError.Length -gt 0) {
        Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication '' -Spn '' -Account '' `
            -Detail "The directory could not be read ($directoryError): the SPNs of the Kerberos web applications were not checked." `
            -Recommendation 'Kerberos needs the SPNs to be right, and this run could not tell. SPSWeather reads the global catalog from a SharePoint server with the account of the run, over CredSSP: check that the server finds a global catalog (nltest /dsgetdc:<domain> /gc), that CredSSP is set up (Test-SPSWeatherReadiness.ps1) and that the account may read the directory. A farm in another forest than its accounts may turn the check off with KerberosSpnStatus in ExclusionRules.'
    }
    else {
        $byName = @{}
        foreach ($entry in @(Get-Value -Object $Directory -Name 'Spn' | Where-Object -FilterScript { $null -ne $_ })) {
            $key = "$(Get-Value -Object $entry -Name 'Spn')".Trim().ToLowerInvariant()
            if ($key.Length -gt 0) { $byName[$key] = $entry }
        }
        $byAccount = @{}
        foreach ($entry in @(Get-Value -Object $Directory -Name 'Accounts' | Where-Object -FilterScript { $null -ne $_ })) {
            $key = "$(Get-Value -Object $entry -Name 'Account')".Trim().ToLowerInvariant()
            if ($key.Length -gt 0) { $byAccount[$key] = $entry }
        }

        # The web applications whose account cannot be looked up are said once, and their names are not judged
        $skipped = @{}
        $skippedAccounts = @{}
        foreach ($app in $applications) {
            if (-not (Test-DomainAccount -Account $app.Account)) {
                $shown = if ($app.Account.Length -gt 0) { $app.Account } else { 'no account' }
                Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication $app.Name -Spn '' -Account $app.Account `
                    -Detail "The application pool of the web application runs as $shown, which is not a domain account: its SPNs were not checked." `
                    -Recommendation 'Kerberos for a web application is set on the domain account that runs its application pool. Run the pool as a domain account (a managed account), or turn the check off for this web application with an exception.'
                $skipped[$app.Name] = $true
                $skippedAccounts[$app.Account.ToLowerInvariant()] = $true
                continue
            }
            $known = $byAccount[$app.Account.ToLowerInvariant()]
            $knownWhy = "$(Get-Value -Object $known -Name 'Error')"
            if ($null -ne $known -and (Get-Value -Object $known -Name 'Found') -eq $false) {
                $detail = if ($knownWhy.Length -gt 0) { "The account $($app.Account) of the application pool could not be looked up in the directory ($knownWhy): the SPNs of the web application were not checked." }
                else { "The account $($app.Account) of the application pool was not found in the directory: the SPNs of the web application were not checked." }
                Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication $app.Name -Spn '' -Account $app.Account -Detail $detail `
                    -Recommendation 'Check that the account exists and that the domain it belongs to is reachable from the SharePoint servers (a trusted domain without a global catalog, or a local account).'
                $skipped[$app.Name] = $true
                $skippedAccounts[$app.Account.ToLowerInvariant()] = $true
            }
            elseif ($null -ne $known -and "$(Get-Value -Object $known -Name 'Sid')".Trim().Length -eq 0) {
                Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication $app.Name -Spn '' -Account $app.Account `
                    -Detail "The SID of the account $($app.Account) of the application pool could not be read from the directory: the SPNs of the web application were not checked, since an account is only told from another by its SID." `
                    -Recommendation 'Check that the account can be read in the global catalog from the SharePoint server that reads it.'
                $skipped[$app.Name] = $true
                $skippedAccounts[$app.Account.ToLowerInvariant()] = $true
            }
        }

        $unchecked = New-Object -TypeName System.Collections.ArrayList
        $reasons = New-Object -TypeName System.Collections.ArrayList
        foreach ($item in $served) {
            if ($skipped.ContainsKey($item.WebApplication)) { continue }
            $entry = $byName[$item.Spn.ToLowerInvariant()]
            if ($null -eq $entry) { if ($unchecked -notcontains $item.Spn) { [void]$unchecked.Add($item.Spn) }; continue }
            $why = "$(Get-Value -Object $entry -Name 'Error')"
            if ($why.Length -gt 0) {
                if ($unchecked -notcontains $item.Spn) { [void]$unchecked.Add($item.Spn) }
                if ($reasons -notcontains $why) { [void]$reasons.Add($why) }
                continue
            }

            $accountEntry = $byAccount[$item.Account.ToLowerInvariant()]
            $accountSid = "$(Get-Value -Object $accountEntry -Name 'Sid')".Trim()
            $holders = Get-Holders -Raw (Get-Value -Object $entry -Name 'Holders')
            # Without the SID of a holder, or of the account of the pool, nobody can tell whether they are the same account
            $noSid = @($holders | Where-Object -FilterScript { "$(Get-Value -Object $_ -Name 'Sid')".Trim().Length -eq 0 })
            if ($accountSid.Length -eq 0 -or $noSid.Count -gt 0) {
                if ($unchecked -notcontains $item.Spn) { [void]$unchecked.Add($item.Spn) }
                $missing = if ($noSid.Count -gt 0) { "the directory gave no SID for $(Get-HolderLabel -Holder $noSid[0])" } else { "no SID is known for the account $($item.Account)" }
                if ($reasons -notcontains $missing) { [void]$reasons.Add($missing) }
                continue
            }
            $mine = @($holders | Where-Object -FilterScript { Test-SameAccount -Holder $_ -AccountSid $accountSid })
            $others = @($holders | Where-Object -FilterScript { -not (Test-SameAccount -Holder $_ -AccountSid $accountSid) })
            $where = "the web application '$($item.WebApplication)' (zone $($item.Zones -join ', '))"
            $otherLabels = @($others | ForEach-Object -Process { Get-HolderLabel -Holder $_ }) -join ', '
            $removeCommands = New-Object -TypeName System.Collections.ArrayList
            $unknownHolder = $false
            foreach ($holder in $others) {
                $holderDomain = "$(Get-Value -Object $holder -Name 'Domain')".Trim()
                $holderSam = "$(Get-Value -Object $holder -Name 'Sam')".Trim()
                if ($holderDomain.Length -gt 0 -and $holderSam.Length -gt 0) { [void]$removeCommands.Add("setspn -D $($item.Spn) `"$holderDomain\$holderSam`"") }
                else { $unknownHolder = $true }
            }
            $removals = $removeCommands -join '; '
            $findIt = if ($unknownHolder) { "Find the account that holds the name with setspn -Q $($item.Spn) before removing it." } else { '' }
            $registerCommand = "setspn -S $($item.Spn) `"$($item.Account)`""

            if ($holders.Count -eq 0) {
                Add-Finding -Check 'SpnMissing' -Severity 'warn' -WebApplication $item.WebApplication -Spn $item.Spn -Account $item.Account `
                    -Detail "$($item.Spn) is registered on no account, and $where serves it with the application pool account $($item.Account)." `
                    -Recommendation "Without it the clients fall back to NTLM, or fail when NTLM is not allowed. Register the name on the account of the application pool, with an account that may write SPNs: $registerCommand. setspn -S checks for a duplicate first. SPSWeather never registers an SPN."
            }
            elseif ($mine.Count -eq 0) {
                Add-Finding -Check 'SpnOnOtherAccount' -Severity 'fail' -WebApplication $item.WebApplication -Spn $item.Spn -Account $item.Account `
                    -Detail "$($item.Spn) is registered on $otherLabels and not on $($item.Account), the application pool account of $where." `
                    -Recommendation "Kerberos for this name cannot work: the ticket is made for the other account. If $otherLabels should not serve the name, remove it there and register it on the account of the application pool: $(@($removals, $registerCommand | Where-Object -FilterScript { $_ }) -join '; '). $findIt If it should, the application pool of the web application must run as that account. SPSWeather never changes an SPN."
            }
            elseif ($others.Count -gt 0) {
                Add-Finding -Check 'SpnDuplicate' -Severity 'fail' -WebApplication $item.WebApplication -Spn $item.Spn -Account $item.Account `
                    -Detail "$($item.Spn) is registered on $($item.Account), the application pool account of $where, and also on $otherLabels." `
                    -Recommendation "Kerberos cannot work for a name that is registered on two accounts. Keep it on the account of the application pool and remove it from the other: $removals. $findIt setspn -X lists every duplicate of the forest. SPSWeather never changes an SPN."
            }
            elseif ($judgeable) {
                [void]$verified.Add([PSCustomObject]@{ WebApplication = $item.WebApplication; Spn = $item.Spn; Account = $item.Account; Detail = "$($item.Spn) is registered on $($item.Account), the application pool account of $where, and on no other account." })
            }
        }

        # The SPNs of the accounts of the farm that SharePoint does not serve, when another account holds them too
        foreach ($other in @(Get-Value -Object $Directory -Name 'Others' | Where-Object -FilterScript { $null -ne $_ })) {
            $spn = "$(Get-Value -Object $other -Name 'Spn')".Trim()
            if ($spn.Length -eq 0 -or $servedKeys.ContainsKey($spn.ToLowerInvariant())) { continue }
            $why = "$(Get-Value -Object $other -Name 'Error')"
            if ($why.Length -gt 0) {
                if ($unchecked -notcontains $spn) { [void]$unchecked.Add($spn) }
                if ($reasons -notcontains $why) { [void]$reasons.Add($why) }
                continue
            }
            $holders = Get-Holders -Raw (Get-Value -Object $other -Name 'Holders')
            if ($holders.Count -lt 2) { continue }
            $owners = @(Get-Value -Object $other -Name 'Owners' | Where-Object -FilterScript { $_ } | ForEach-Object -Process { "$_" })
            # An account of the farm is told from another by its SID, which the lookup of that account gave
            $ownerSids = New-Object -TypeName System.Collections.ArrayList
            foreach ($owner in $owners) {
                $ownerSid = "$(Get-Value -Object $byAccount[$owner.ToLowerInvariant()] -Name 'Sid')".Trim()
                if ($ownerSid.Length -gt 0) { [void]$ownerSids.Add($ownerSid) }
            }
            $foreign = New-Object -TypeName System.Collections.ArrayList
            foreach ($holder in $holders) {
                $holderSid = "$(Get-Value -Object $holder -Name 'Sid')".Trim()
                if ($holderSid.Length -eq 0 -or @($ownerSids | Where-Object -FilterScript { $_ -ieq $holderSid }).Count -eq 0) { [void]$foreign.Add($holder) }
            }
            $ownerText = $owners -join ', '
            if ($foreign.Count -gt 0) { $detail = "$spn, which $ownerText holds (an account of the farm), is also registered on $(@($foreign | ForEach-Object -Process { Get-HolderLabel -Holder $_ }) -join ', '). SharePoint does not serve this name, so it is reported for information only." }
            else { $detail = "$spn is registered on $(@($holders | ForEach-Object -Process { Get-HolderLabel -Holder $_ }) -join ', '), accounts of the farm. SharePoint does not serve this name, so it is reported for information only." }
            Add-Finding -Check 'SpnDuplicateUnused' -Severity 'info' -WebApplication '' -Spn $spn -Account $ownerText -Detail $detail -Recommendation ''
        }

        # An account of the farm that could not be read: its SPNs were not looked at for duplicates. The accounts that are said already are left out
        $unread = New-Object -TypeName System.Collections.ArrayList
        foreach ($entry in @(Get-Value -Object $Directory -Name 'Accounts' | Where-Object -FilterScript { $null -ne $_ })) {
            $accountName = "$(Get-Value -Object $entry -Name 'Account')".Trim()
            if ($accountName.Length -eq 0 -or $skippedAccounts.ContainsKey($accountName.ToLowerInvariant())) { continue }
            $accountWhy = "$(Get-Value -Object $entry -Name 'Error')"
            if ($accountWhy.Length -gt 0) { [void]$unread.Add("$accountName ($accountWhy)") }
            elseif ((Get-Value -Object $entry -Name 'Found') -eq $false) { [void]$unread.Add("$accountName (not found in the directory)") }
        }

        if ($unchecked.Count -gt 0 -or $unread.Count -gt 0 -or [System.Boolean](Get-Value -Object $Directory -Name 'Truncated')) {
            $shown = @($unchecked | Select-Object -First 5) -join ', '
            if ($unchecked.Count -gt 5) { $shown += " and $($unchecked.Count - 5) more" }
            $detail = if ($unchecked.Count -gt 0) { "$($unchecked.Count) SPN(s) were not checked: $shown." } elseif ($unread.Count -eq 0) { 'Some SPNs were not checked.' } else { '' }
            if ($unread.Count -gt 0) {
                $unreadShown = @($unread | Select-Object -First 5) -join ', '
                if ($unread.Count -gt 5) { $unreadShown += " and $($unread.Count - 5) more" }
                $detail = (@($detail, "The SPNs of $($unread.Count) account(s) of the farm were not read, so their duplicates were not looked for: $unreadShown.") | Where-Object -FilterScript { $_ }) -join ' '
            }
            $advice = @()
            if ($unread.Count -gt 0) { $advice += 'Check that those accounts exist and that the global catalog answers for their domain.' }
            if ([System.Boolean](Get-Value -Object $Directory -Name 'Truncated')) {
                $detail += " The queries to the directory stopped at the limit of $maxQueries queries."
                $advice += "Raise KerberosSpn.MaxQueries (from 10 to 1000, it is $maxQueries) so that the run can ask for all of them."
            }
            if ($reasons.Count -gt 0) {
                $detail += " Reason: $(@($reasons | Select-Object -First 2) -join '; ')."
                $advice += 'Check that the global catalog answers from the SharePoint server that reads it.'
            }
            if ($advice.Count -eq 0) { $advice += 'Check that the global catalog answers from the SharePoint server that reads it.' }
            Add-Finding -Check 'NotChecked' -Severity 'warn' -WebApplication '' -Spn '' -Account '' -Detail $detail -Recommendation ($advice -join ' ')
        }
    }

    # The exceptions: by SPN and by web application
    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        $drop = $false
        if ($finding.Check -ne 'NotChecked') {
            foreach ($exception in @($exceptions | Where-Object -FilterScript { $_.Check -ieq $finding.Check })) {
                if ($exception.Spn.Length -gt 0 -and -not (Test-SameText -Left $exception.Spn -Right $finding.Spn)) { continue }
                if ($exception.WebApplication.Length -gt 0 -and -not (Test-SameText -Left $exception.WebApplication -Right $finding.WebApplication)) { continue }
                $drop = $true
                break
            }
        }
        if ($drop) { continue }
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                WebApplication = $finding.WebApplication
                Spn            = $finding.Spn
                Check          = $finding.Check
                Account        = $finding.Account
                Detail         = $finding.Detail
                Recommendation = $finding.Recommendation
                IsInfo         = ($finding.Severity -ne 'fail')
            })
    }
    # A name that has a finding, even one that an exception dropped, is not verified
    $verifiedKeys = @{}
    foreach ($row in $verified) {
        $key = "$($row.WebApplication)|$($row.Spn)".ToLowerInvariant()
        if ($verifiedKeys.ContainsKey($key)) { continue }
        if (@($findings | Where-Object -FilterScript { $_.Spn -ieq $row.Spn -and $_.WebApplication -ieq $row.WebApplication }).Count -gt 0) { continue }
        $verifiedKeys[$key] = $true
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                WebApplication = $row.WebApplication
                Spn            = $row.Spn
                Check          = 'Verified'
                Account        = $row.Account
                Detail         = $row.Detail
                Recommendation = ''
                IsInfo         = $true
            })
    }
    $rank = { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } }
    return @($rows | Sort-Object -Property @{ Expression = $rank }, @{ Expression = { $_.Check } }, @{ Expression = { $_.WebApplication } }, @{ Expression = { $_.Spn } })
}
