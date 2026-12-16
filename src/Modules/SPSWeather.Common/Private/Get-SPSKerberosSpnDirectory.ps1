function Get-SPSKerberosSpnDirectory {
    <#
        .SYNOPSIS
        Asks the global catalog who holds the SPNs that SharePoint serves, and what the accounts of the farm hold.

        .DESCRIPTION
        One read-only remote call, run on the farm entry point with the account of the run (LDAP on the global catalog of the whole forest,
        from GC://<DNS name of the forest root domain>, which has no distinguished name and so is the root of the GC namespace and not one
        domain, from a SharePoint server: no setspn.exe and no right on the directory beyond reading). It gathers facts only, never a judgement (that is
        Get-SPSKerberosSpnRow). In this order, so that a limit leaves out the least useful:
        1. each account of the farm (DOMAIN\name): found by its SID when Windows can translate the name, else by its name in its own domain
           (the domain of the account asked for, so that an account of the same name in another domain is never taken for it); it gives
           Found, the SID and the SPNs that it holds, and an Error when the account could not be identified without doubt;
        2. each name that SharePoint serves (HTTP/<host>): the accounts that hold it (Sam, Domain, Sid, Class);
        3. each SPN that an account of the farm holds and that SharePoint does not serve, once each: its Owners (the accounts of the farm
           that hold it) and every account that holds it. NoOthers leaves this step out.

        The queries are capped (MaxQueries) and so is the time (TimeBudgetSeconds): what was not asked is left out and Truncated is true.
        A query that fails keeps its reason on its own entry (Error) and the others go on; three queries in a row that fail mean that the
        directory does not answer, and the read stops with an Error. A directory that cannot be reached is an Error, never an empty
        answer: nothing there would mean that no SPN is registered.

        .PARAMETER Server
        FQDN of the server where the read runs (the farm entry point).

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Name
        The SPNs that SharePoint serves (HTTP/<host name>).

        .PARAMETER Account
        The accounts of the farm (DOMAIN\name).

        .PARAMETER MaxQueries
        The most queries that one run makes.

        .PARAMETER TimeBudgetSeconds
        The time after which no new query is made. A call that does not answer is stopped 60 seconds later (an execution deadline of the remote
        command, which gives an Error).

        .PARAMETER NoOthers
        Does not ask who holds the SPNs of the accounts of the farm that SharePoint does not serve.
    #>
    [CmdletBinding()]
    [OutputType([System.Object])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter()]
        [AllowEmptyCollection()]
        [System.String[]]
        $Name = @(),

        [Parameter()]
        [AllowEmptyCollection()]
        [System.String[]]
        $Account = @(),

        [Parameter()]
        [System.Int32]
        $MaxQueries = 200,

        [Parameter()]
        [System.Int32]
        $TimeBudgetSeconds = 120,

        [Parameter()]
        [System.Management.Automation.SwitchParameter]
        $NoOthers
    )

    $empty = { param($message) [PSCustomObject]@{ Spn = @(); Accounts = @(); Others = @(); Queries = 0; Truncated = $false; Error = "$message" } }
    if (@($Name).Count -eq 0 -and @($Account).Count -eq 0) { return (& $empty '') }

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ Names = @($Name); Accounts = @($Account); MaxQueries = $MaxQueries; Seconds = $TimeBudgetSeconds; Others = (-not $NoOthers) } `
        -Server $Server `
        -TimeoutSeconds ($TimeBudgetSeconds + 60) `
        -ScriptBlock {
        $params = $args[0]
        try {
            $ErrorActionPreference = 'Stop'
            $limit = [System.Int32]$params.MaxQueries
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            $state = @{ Queries = 0; Truncated = $false; Failures = 0; Down = $false; LastError = '' }

            function Format-LdapValue {
                param([string]$Text)
                return $Text.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29').Replace([string][char]0, '\00')
            }
            function Convert-Result {
                param($Result)
                $found = $Result.Properties
                $sid = ''
                if (@($found['objectsid']).Count -gt 0) { $sid = (New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList ([System.Byte[]]$found['objectsid'][0]), 0).Value }
                $classes = @($found['objectclass'])
                $distinguishedName = "$($found['distinguishedname'][0])"
                $domain = @($distinguishedName -split '(?<!\\),' | Where-Object -FilterScript { $_ -like 'DC=*' } | ForEach-Object -Process { $_.Substring(3) }) -join '.'
                return [PSCustomObject]@{
                    Sam    = "$($found['samaccountname'][0])"
                    Domain = $domain
                    Sid    = $sid
                    Class  = $(if ($classes.Count -gt 0) { "$($classes[$classes.Count - 1])" } else { '' })
                    Spns   = @($found['serviceprincipalname'] | ForEach-Object -Process { "$_" })
                }
            }
            # $null when the query was not made (the limit or the time is reached); else the objects, or the reason that it failed
            function Search-Directory {
                param([string]$Filter)
                if ($state.Down) { return $null }
                if ($state.Queries -ge $limit -or $watch.Elapsed.TotalSeconds -ge $params.Seconds) { $state.Truncated = $true; return $null }
                $state.Queries++
                $searcher = $null
                $hits = $null
                try {
                    $searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher -ArgumentList $catalog
                    $searcher.Filter = $Filter
                    $searcher.ServerTimeLimit = [System.TimeSpan]::FromSeconds(10)
                    $searcher.ClientTimeout = [System.TimeSpan]::FromSeconds(15)
                    $searcher.SizeLimit = 50
                    $searcher.PropertiesToLoad.AddRange(@('sAMAccountName', 'distinguishedName', 'objectClass', 'objectSid', 'servicePrincipalName'))
                    $hits = $searcher.FindAll()
                    $objects = New-Object -TypeName System.Collections.ArrayList
                    foreach ($hit in $hits) { [void]$objects.Add((Convert-Result -Result $hit)) }
                    $state.Failures = 0
                    return [PSCustomObject]@{ Error = ''; Objects = @($objects) }
                }
                catch {
                    $state.Failures++
                    $text = "$($_.Exception.Message)" -split "`r?`n" | Select-Object -First 1
                    $state.LastError = "$text".Substring(0, [System.Math]::Min(200, "$text".Length))
                    if ($state.Failures -ge 3) { $state.Down = $true }
                    return [PSCustomObject]@{ Error = $state.LastError; Objects = @() }
                }
                finally {
                    if ($null -ne $hits) { $hits.Dispose() }
                    if ($null -ne $searcher) { $searcher.Dispose() }
                }
            }
            function Convert-Holder {
                param($Object)
                return [PSCustomObject]@{ Sam = $Object.Sam; Domain = $Object.Domain; Sid = $Object.Sid; Class = $Object.Class }
            }

            # GC://<DNS name of the forest root domain>, with no distinguished name, is the root of the GC namespace: it covers every domain of
            # the forest, other trees included, where GC://<distinguished name of a domain> would only cover that domain and its children
            $rootDse = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList 'LDAP://RootDSE'
            $rootName = "$($rootDse.Properties['rootDomainNamingContext'][0])"
            $rootDns = @($rootName -split '(?<!\\),' | Where-Object -FilterScript { $_ -like 'DC=*' } | ForEach-Object -Process { $_.Substring(3) }) -join '.'
            if ([string]::IsNullOrEmpty($rootDns)) { throw 'the root of the forest was not found' }
            $catalog = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "GC://$rootDns"

            $accounts = New-Object -TypeName System.Collections.ArrayList
            foreach ($name in @($params.Accounts | Where-Object -FilterScript { -not [System.String]::IsNullOrWhiteSpace("$_") })) {
                $sid = ''
                try { $sid = (New-Object -TypeName System.Security.Principal.NTAccount -ArgumentList $name).Translate([System.Security.Principal.SecurityIdentifier]).Value } catch { $sid = '' }
                $sam = if ($name.Contains('\')) { $name.Substring($name.IndexOf('\') + 1) } else { $name }
                $domainName = if ($name.Contains('\')) { $name.Substring(0, $name.IndexOf('\')) } else { '' }
                $answer = if ($sid) { Search-Directory -Filter "(objectSid=$sid)" } else { Search-Directory -Filter "(sAMAccountName=$(Format-LdapValue -Text $sam))" }
                if ($null -eq $answer) { continue }
                $object = @($answer.Objects)[0]
                $identityError = ''
                if (-not $sid -and $answer.Error -eq '' -and @($answer.Objects).Count -gt 0) {
                    # A name is only unique in its domain: the account is the one whose domain starts with the domain asked for, if there is only one
                    $inDomain = @($answer.Objects | Where-Object -FilterScript { $domainName -eq '' -or (($_.Domain -split '\.')[0] -ieq $domainName) })
                    if ($inDomain.Count -eq 1) { $object = $inDomain[0] }
                    else {
                        $object = $null
                        $identityError = "the account $name could not be identified: Windows could not translate it and the directory has $(@($answer.Objects).Count) account(s) named $sam, $($inDomain.Count) of them in the domain $domainName"
                    }
                }
                $accountSpns = @()
                if ($null -ne $object) { $accountSpns = @($object.Spns | Where-Object -FilterScript { $_ }) }
                [void]$accounts.Add([PSCustomObject]@{
                        Account = "$name"
                        Sid     = $(if ($null -ne $object) { $object.Sid } else { '' })
                        Found   = ($null -ne $object)
                        Spns    = @($accountSpns)
                        Error   = $(if ($answer.Error) { $answer.Error } else { $identityError })
                    })
            }

            $spns = New-Object -TypeName System.Collections.ArrayList
            $served = @{}
            foreach ($name in @($params.Names | Where-Object -FilterScript { -not [System.String]::IsNullOrWhiteSpace("$_") })) {
                $served[$name.ToLowerInvariant()] = $true
                $answer = Search-Directory -Filter "(servicePrincipalName=$(Format-LdapValue -Text $name))"
                if ($null -eq $answer) { continue }
                [void]$spns.Add([PSCustomObject]@{ Spn = "$name"; Holders = @($answer.Objects | ForEach-Object -Process { Convert-Holder -Object $_ }); Error = $answer.Error })
            }

            $owners = [ordered]@{}
            foreach ($entry in @($accounts | Where-Object -FilterScript { $params.Others })) {
                foreach ($spn in @($entry.Spns)) {
                    $key = "$spn".ToLowerInvariant()
                    if ($served.ContainsKey($key)) { continue }
                    if (-not $owners.Contains($key)) { $owners[$key] = [PSCustomObject]@{ Spn = "$spn"; Owners = (New-Object -TypeName System.Collections.ArrayList) } }
                    if ($owners[$key].Owners -notcontains $entry.Account) { [void]$owners[$key].Owners.Add($entry.Account) }
                }
            }
            $others = New-Object -TypeName System.Collections.ArrayList
            foreach ($item in $owners.Values) {
                $answer = Search-Directory -Filter "(servicePrincipalName=$(Format-LdapValue -Text $item.Spn))"
                if ($null -eq $answer) { continue }
                [void]$others.Add([PSCustomObject]@{ Spn = $item.Spn; Owners = @($item.Owners); Holders = @($answer.Objects | ForEach-Object -Process { Convert-Holder -Object $_ }); Error = $answer.Error })
            }

            if ($state.Down) {
                return [PSCustomObject]@{ Spn = @(); Accounts = @(); Others = @(); Queries = $state.Queries; Truncated = $false; Error = "the directory does not answer ($($state.LastError))" }
            }
            return [PSCustomObject]@{ Spn = @($spns); Accounts = @($accounts); Others = @($others); Queries = $state.Queries; Truncated = $state.Truncated; Error = '' }
        }
        catch {
            $inner = $_.Exception
            while ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
            return [PSCustomObject]@{ Spn = @(); Accounts = @(); Others = @(); Queries = 0; Truncated = $false; Error = "$($inner.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the answer counts
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Spn'
    if ($null -eq $read.Answer) { return (& $empty $read.Error) }
    return $read.Answer
}
