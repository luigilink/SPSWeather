function Get-SPSIisDriftRow {
    <#
        .SYNOPSIS
        Judges what SharePoint expects of its IIS sites against what IIS holds on each server, and returns the rows of the IIS drift
        section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSIisDriftFact
        (what SharePoint expects of each site, and which servers should host it) and Get-SPSIisSiteFact (the sites of the IIS of each
        server). Nothing that differs gives no finding; what was judged and found fine is not silent (see Verified below).

        The checks (see the wiki page IIS-Drift):
        MissingSite (failure): the server should host the site and IIS has none.
        MissingBinding (failure): a binding that SharePoint expects is not in the site.
        UnknownBinding (warning): a binding of the site that SharePoint does not know (a manual addition).
        PoolMismatch (warning): the site does not use the application pool of its web application.
        UnexpectedSite (warning): the server should not host the site and IIS has it.
        AmbiguousBinding (failure): two started sites of a server have the same address, port and host header. Warning: a site that
        SharePoint does not manage answers any host header on a port that a SharePoint site uses with one.
        ServerDifference (warning): a binding has another certificate on a server than on the others.

        A site that is fine is not silent: a Verified row (information, no recommendation, so it counts as healthy and never as an alert)
        says what was judged and found fine for each site that a server read should host and that is in its IIS. It says only what an
        enabled check really judged (the site is in IIS: MissingSite; its bindings are the expected ones: MissingBinding and UnknownBinding
        both; its application pool is the one of the web application: PoolMismatch, when SharePoint gives one), and no row is written when
        no enabled check judged the site. A site that any check found something about gets no Verified row, even when an exception drops
        the finding: an exception is a deliberate difference, not a pass. A server that is not expected to host the site, a site that
        SharePoint does not manage and a server that could not be read get none.

        MinRole: a server is expected to host a web application when the service instance Microsoft SharePoint Foundation Web
        Application is online on it (Central Administration: its own service instance), whatever the name of its role. A server that is
        not expected and has no site is not an anomaly, and the servers are only compared with each other when they are expected. A
        server that could not be read (Read $false) is not judged.

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by site, server and binding); a row that has
        bindings loses the excluded ones and is dropped when none is left. Every row has the same columns. The rows are sorted by
        severity (failures, warnings, then the Verified rows), then by server, then by site.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherIisDriftSetting.

        .PARAMETER Expected
        What SharePoint expects, one entry for each site: Name, Kind (WebApplication or CentralAdministration), Pool and Bindings (the
        protocol, the address, the port and the host header of each).

        .PARAMETER Server
        The servers: Name, Read, WebApplicationOnline, CentralAdministrationOnline and Sites (Name, Id, State, Pool and Bindings, with
        the thumbprint of the certificate of a secure binding).

        .EXAMPLE
        Get-SPSIisDriftRow -Farm 'CONTENT' -Setting $iisDriftSetting -Expected $expected -Server $servers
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
        [System.Object[]]
        $Expected,

        [Parameter()]
        [AllowNull()]
        [System.Object[]]
        $Server
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherIisDriftSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Fact {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Get-BindingFact {
        param($Binding)
        $protocol = "$(Get-Fact -Object $Binding -Name 'Protocol')".Trim().ToLowerInvariant()
        if ($protocol -ne 'http' -and $protocol -ne 'https') { return $null }
        $port = 0
        if (-not [int]::TryParse("$(Get-Fact -Object $Binding -Name 'Port')", [ref]$port) -or $port -lt 1) { return $null }
        $key = Get-SPSIisBindingKey -Ip "$(Get-Fact -Object $Binding -Name 'Ip')" -Port $port -HostName "$(Get-Fact -Object $Binding -Name 'Host')"
        # Read from the right: an IPv6 address has colons, a port is digits and a host header never has a colon
        $parts = [regex]::Match($key, '^(?<ip>.*):(?<port>\d+):(?<host>[^:]*)$')
        [PSCustomObject]@{
            Protocol   = $protocol
            Key        = $key
            Text       = "$protocol $key"
            Address    = $parts.Groups['ip'].Value
            Port       = $port
            HostHeader = $parts.Groups['host'].Value
            Thumbprint = "$(Get-Fact -Object $Binding -Name 'Thumbprint')".Trim().ToUpperInvariant()
            Note       = ''
        }
    }
    function Get-BindingList {
        param($Binding)
        $list = New-Object -TypeName System.Collections.ArrayList
        $seen = @{}
        foreach ($item in @($Binding)) {
            $fact = Get-BindingFact -Binding $item
            if ($null -eq $fact -or $seen.ContainsKey($fact.Text)) { continue }
            $seen[$fact.Text] = $true
            [void]$list.Add($fact)
        }
        return , $list
    }
    function Test-SameName { param($Left, $Right) return ("$Left".Trim() -ieq "$Right".Trim()) }
    # * answers every address: it overlaps any other address
    function Test-AddressOverlap { param($Left, $Right) return ($Left -eq '*' -or $Right -eq '*' -or $Left -eq $Right) }

    $wants = New-Object -TypeName System.Collections.ArrayList
    foreach ($item in @($Expected)) {
        $name = "$(Get-Fact -Object $item -Name 'Name')".Trim()
        if ($name.Length -eq 0) { continue }
        [void]$wants.Add([PSCustomObject]@{
                Name     = $name
                Kind     = $(if ("$(Get-Fact -Object $item -Name 'Kind')" -eq 'CentralAdministration') { 'CentralAdministration' } else { 'WebApplication' })
                Pool     = "$(Get-Fact -Object $item -Name 'Pool')".Trim()
                Bindings = (Get-BindingList -Binding (Get-Fact -Object $item -Name 'Bindings'))
            })
    }
    $servers = New-Object -TypeName System.Collections.ArrayList
    foreach ($item in @($Server)) {
        $name = "$(Get-Fact -Object $item -Name 'Name')".Trim()
        if ($name.Length -eq 0) { continue }
        $read = Get-Fact -Object $item -Name 'Read'
        if ($null -ne $read -and -not [bool]$read) { continue }
        $sites = New-Object -TypeName System.Collections.ArrayList
        foreach ($site in @(Get-Fact -Object $item -Name 'Sites')) {
            $siteName = "$(Get-Fact -Object $site -Name 'Name')".Trim()
            if ($siteName.Length -eq 0) { continue }
            [void]$sites.Add([PSCustomObject]@{
                    Name     = $siteName
                    Id       = "$(Get-Fact -Object $site -Name 'Id')"
                    Started  = ("$(Get-Fact -Object $site -Name 'State')" -ieq 'Started')
                    Pool     = "$(Get-Fact -Object $site -Name 'Pool')".Trim()
                    Bindings = (Get-BindingList -Binding (Get-Fact -Object $site -Name 'Bindings'))
                })
        }
        [void]$servers.Add([PSCustomObject]@{
                Name          = $name
                WebApplication = [bool](Get-Fact -Object $item -Name 'WebApplicationOnline')
                Administration = [bool](Get-Fact -Object $item -Name 'CentralAdministrationOnline')
                Sites         = @($sites)
            })
    }

    # A finding, before the exceptions: the bindings that it is about (when it has some) are kept apart from its text
    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$ServerName, [string]$Site, [string]$Lead, $Binding = $null, [string]$Subject = '')
        if ($disabled -contains $Check) { return }
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; Server = $ServerName; Site = $Site; Lead = $Lead; Binding = $Binding; HasBinding = ($null -ne $Binding); Subject = $Subject })
    }
    function Copy-Binding {
        param($Binding, [string]$Note = '')
        [PSCustomObject]@{ Protocol = $Binding.Protocol; Key = $Binding.Key; Text = $Binding.Text; Note = $Note }
    }

    $wantNames = @($wants | ForEach-Object -Process { $_.Name })

    foreach ($srv in $servers) {
        foreach ($want in $wants) {
            $expected = if ($want.Kind -eq 'CentralAdministration') { $srv.Administration } else { $srv.WebApplication }
            $site = @($srv.Sites | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $want.Name })[0]
            $subject = if ($want.Kind -eq 'CentralAdministration') { 'Central Administration' } else { 'Microsoft SharePoint Foundation Web Application' }

            if (-not $expected) {
                if ($null -ne $site) { Add-Finding -Check 'UnexpectedSite' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "The site is in IIS (state $(if ($site.Started) { 'Started' } else { 'Stopped' })), but this server does not host it" -Subject $subject }
                continue
            }
            if ($null -eq $site) {
                Add-Finding -Check 'MissingSite' -Severity 'fail' -ServerName $srv.Name -Site $want.Name -Lead 'The site is not in IIS on this server, which should host it' -Subject $subject
                continue
            }

            $have = @($site.Bindings | ForEach-Object -Process { $_.Text })
            $wantedTexts = @($want.Bindings | ForEach-Object -Process { $_.Text })
            $missing = @($want.Bindings | Where-Object -FilterScript { $have -notcontains $_.Text } | ForEach-Object -Process { Copy-Binding -Binding $_ })
            if ($missing.Count -gt 0) { Add-Finding -Check 'MissingBinding' -Severity 'fail' -ServerName $srv.Name -Site $site.Name -Lead 'Expected by SharePoint, missing in IIS' -Binding $missing }
            $unknown = @($site.Bindings | Where-Object -FilterScript { $wantedTexts -notcontains $_.Text } | ForEach-Object -Process { Copy-Binding -Binding $_ })
            if ($unknown.Count -gt 0) { Add-Finding -Check 'UnknownBinding' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'In IIS, not known to SharePoint' -Binding $unknown }
            if ($want.Pool.Length -gt 0 -and -not (Test-SameName -Left $site.Pool -Right $want.Pool)) {
                Add-Finding -Check 'PoolMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "The application pool is '$($site.Pool)' in IIS and '$($want.Pool)' in SharePoint"
            }
        }

        # Two started sites that answer the same binding; the sites of SharePoint and the others alike, the Web Services site included
        $started = @($srv.Sites | Where-Object -FilterScript { $_.Started })
        $users = @{}
        foreach ($site in $started) {
            foreach ($binding in $site.Bindings) {
                if (-not $users.ContainsKey($binding.Text)) { $users[$binding.Text] = New-Object -TypeName System.Collections.ArrayList }
                [void]$users[$binding.Text].Add($site)
            }
        }
        foreach ($site in $started) {
            $shared = New-Object -TypeName System.Collections.ArrayList
            foreach ($binding in $site.Bindings) {
                $others = @($users[$binding.Text] | Where-Object -FilterScript { $_.Name -ne $site.Name -or $_.Id -ne $site.Id } | ForEach-Object -Process { "'$($_.Name)'" } | Select-Object -Unique)
                if ($others.Count -gt 0) { [void]$shared.Add((Copy-Binding -Binding $binding -Note "also on $($others -join ', ')")) }
            }
            if ($shared.Count -gt 0) { Add-Finding -Check 'AmbiguousBinding' -Severity 'fail' -ServerName $srv.Name -Site $site.Name -Lead 'Two started sites answer the same binding' -Binding @($shared) }
        }

        # A site that SharePoint does not manage with no host header, on a port that a SharePoint site uses with one
        $managed = @($started | Where-Object -FilterScript { $wantNames -contains $_.Name })
        foreach ($site in @($started | Where-Object -FilterScript { $wantNames -notcontains $_.Name })) {
            $wild = New-Object -TypeName System.Collections.ArrayList
            foreach ($binding in @($site.Bindings | Where-Object -FilterScript { $_.HostHeader.Length -eq 0 })) {
                $owner = $null
                foreach ($candidate in $managed) {
                    if (@($candidate.Bindings | Where-Object -FilterScript { $_.HostHeader.Length -gt 0 -and $_.Protocol -eq $binding.Protocol -and $_.Port -eq $binding.Port -and (Test-AddressOverlap -Left $_.Address -Right $binding.Address) }).Count -gt 0) { $owner = $candidate; break }
                }
                if ($null -ne $owner) { [void]$wild.Add((Copy-Binding -Binding $binding -Note "the SharePoint site '$($owner.Name)' uses this port with a host header")) }
            }
            if ($wild.Count -gt 0) { Add-Finding -Check 'AmbiguousBinding' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'A site that SharePoint does not manage answers any host header' -Binding @($wild) }
        }
    }

    # The certificate of a binding between the servers that should host the site: the one that most of them use is right, and when
    # no certificate is the most used none can be told to be right, so every server is reported
    foreach ($want in $wants) {
        $hosting = @($servers | Where-Object -FilterScript { if ($want.Kind -eq 'CentralAdministration') { $_.Administration } else { $_.WebApplication } })
        $byBinding = @{}
        foreach ($srv in $hosting) {
            $site = @($srv.Sites | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $want.Name })[0]
            if ($null -eq $site) { continue }
            foreach ($binding in @($site.Bindings | Where-Object -FilterScript { $_.Thumbprint.Length -gt 0 })) {
                if (-not $byBinding.ContainsKey($binding.Text)) { $byBinding[$binding.Text] = New-Object -TypeName System.Collections.ArrayList }
                [void]$byBinding[$binding.Text].Add([PSCustomObject]@{ Server = $srv.Name; Site = $site.Name; Thumbprint = $binding.Thumbprint; Binding = $binding })
            }
        }
        $differing = @{}
        foreach ($text in @($byBinding.Keys)) {
            $entries = @($byBinding[$text])
            $groups = @($entries | Group-Object -Property Thumbprint | Sort-Object -Property Count -Descending)
            if ($groups.Count -lt 2) { continue }
            $majority = $groups[0].Count -gt $groups[1].Count
            $reported = if ($majority) { @($groups | Select-Object -Skip 1 | ForEach-Object -Process { $_.Group }) } else { $entries }
            foreach ($entry in $reported) {
                $label = "$($entry.Server)|$($entry.Site)"
                if (-not $differing.ContainsKey($label)) { $differing[$label] = [PSCustomObject]@{ Server = $entry.Server; Site = $entry.Site; Binding = (New-Object -TypeName System.Collections.ArrayList) } }
                $note = if ($majority) { "certificate $($entry.Thumbprint), the other servers use $($groups[0].Name)" } else { "certificate $($entry.Thumbprint), none is the most used" }
                [void]$differing[$label].Binding.Add((Copy-Binding -Binding $entry.Binding -Note $note))
            }
        }
        foreach ($label in @($differing.Keys)) {
            $one = $differing[$label]
            Add-Finding -Check 'ServerDifference' -Severity 'warn' -ServerName $one.Server -Site $one.Site -Lead 'The certificate of the binding is not the one of the other servers' -Binding @($one.Binding)
        }
    }

    # The sites that a check raised something about, before the exceptions: a finding that an exception drops is a deliberate
    # difference, not a pass, so it never lets a site be said to be fine
    $flagged = @{}
    foreach ($finding in $findings) { $flagged["$($finding.Server)".Trim().ToLowerInvariant() + '|' + "$($finding.Site)".Trim().ToLowerInvariant()] = $true }

    # What was judged and found fine: a statement is only made by the checks that are turned on, and a site with no statement has no row
    $verified = New-Object -TypeName System.Collections.ArrayList
    $verifiedSeen = @{}
    $judgesSite = ($disabled -notcontains 'MissingSite')
    $judgesBinding = ($disabled -notcontains 'MissingBinding' -and $disabled -notcontains 'UnknownBinding')
    $judgesPool = ($disabled -notcontains 'PoolMismatch')
    foreach ($srv in $servers) {
        foreach ($want in $wants) {
            $hosts = if ($want.Kind -eq 'CentralAdministration') { $srv.Administration } else { $srv.WebApplication }
            if (-not $hosts) { continue }
            $site = @($srv.Sites | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $want.Name })[0]
            if ($null -eq $site) { continue }
            $label = $srv.Name.Trim().ToLowerInvariant() + '|' + $site.Name.Trim().ToLowerInvariant()
            if ($flagged.ContainsKey($label) -or $verifiedSeen.ContainsKey($label)) { continue }

            $said = New-Object -TypeName System.Collections.ArrayList
            if ($judgesSite) { [void]$said.Add('the site is in IIS') }
            if ($judgesBinding) {
                $texts = @($site.Bindings | ForEach-Object -Process { $_.Text })
                if ($texts.Count -eq 0) { [void]$said.Add('it has no binding, which is what SharePoint expects') }
                elseif ($texts.Count -eq 1) { [void]$said.Add("its binding is the one SharePoint expects ($($texts -join '; '))") }
                else { [void]$said.Add("its $($texts.Count) bindings are the ones SharePoint expects ($($texts -join '; '))") }
            }
            if ($judgesPool -and $want.Pool.Length -gt 0) { [void]$said.Add("its application pool is '$($site.Pool)', the one of the web application") }
            if ($said.Count -eq 0) { continue }

            $text = if ($said.Count -eq 1) { $said[0] } elseif ($said.Count -eq 2) { "$($said[0]) and $($said[1])" } else { "$(@($said)[0..($said.Count - 2)] -join ', '), and $($said[$said.Count - 1])" }
            $verifiedSeen[$label] = $true
            [void]$verified.Add([PSCustomObject][ordered]@{
                    Farm           = $Farm
                    Server         = $srv.Name
                    Check          = 'Verified'
                    Site           = $site.Name
                    Detail         = ($text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1) + '.')
                    Recommendation = ''
                    IsInfo         = $true
                })
        }
    }

    # The exceptions: by site, by server, and by binding (which takes the binding out of the row)
    $kept = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        $drop = $false
        foreach ($exception in @($exceptions | Where-Object -FilterScript { $_.Check -ieq $finding.Check })) {
            if ($exception.Site.Length -gt 0 -and -not (Test-SameName -Left $exception.Site -Right $finding.Site)) { continue }
            if ($exception.Server.Length -gt 0 -and -not (Test-SameName -Left $exception.Server -Right ($finding.Server -split '\.')[0])) { continue }
            if ($exception.Binding.Length -gt 0) {
                if (-not $finding.HasBinding) { continue }
                $left = @($finding.Binding | Where-Object -FilterScript { $_.Key -ne $exception.Binding })
                if ($left.Count -eq @($finding.Binding).Count) { continue }
                $finding.Binding = $left
                if ($left.Count -eq 0) { $drop = $true; break }
                continue
            }
            $drop = $true
            break
        }
        if (-not $drop) { [void]$kept.Add($finding) }
    }

    function Get-Recommendation {
        param($Finding)
        switch ($Finding.Check) {
            'MissingSite' { return "The site is not provisioned on this server. Check that the service instance $($Finding.Subject) should be online here (Central Administration, Manage services on server), then run the SharePoint Products Configuration Wizard on the server. If the server should not host it, stop that service instance." }
            'MissingBinding' { return 'Do not repair it in IIS: IIS gets its settings from SharePoint. Provision the site again so that SharePoint writes its bindings back (run the SharePoint Products Configuration Wizard on this server), or change the binding in SharePoint (public URL, host header of the zone, SSL binding).' }
            'UnknownBinding' { return 'A binding that only IIS has is a manual change: it disappears when the web application is provisioned again or when a server is added. If it is deliberate (monitoring, warm-up, a crawl address), list it in IisDrift.Exceptions; otherwise remove it from IIS, or add it in SharePoint.' }
            'PoolMismatch' { return 'A pool changed in IIS is reset the next time the site is provisioned. Find out who changed it. Restore the pool of the web application, or change it in SharePoint; if it is deliberate, list it in IisDrift.Exceptions.' }
            'UnexpectedSite' { return "This server does not host the site (its service instance $($Finding.Subject) is not online here): it is a leftover of an old topology or a manual addition. Remove the site, or bring the service instance online if the server should host it." }
            'AmbiguousBinding' {
                if ($Finding.Severity -eq 'fail') { return 'IIS picks the site, and therefore the w3wp.exe process, before SharePoint applies the alternate access mappings: requests can reach the wrong site. Give each site its own host header or port, or stop the site that is not needed. If it is deliberate, list it in IisDrift.Exceptions.' }
                return 'This site answers every host name that no other site claims on that port, so requests for a name that SharePoint does not bind can reach it instead of SharePoint. Give it a host header or another port, or stop it. If it is deliberate, list it in IisDrift.Exceptions.'
            }
            default { return 'Changing a certificate is not a drift by itself: check that the certificate of this binding is valid, not expired and covers the public URL, then bind the same certificate on every server, or renew it everywhere.' }
        }
    }

    # What is left after the exceptions is one row for each check, server and site, which is how the cockpit tells an item from
    # another: a site that is ambiguous for two reasons keeps both in its Detail, with the highest severity that is left
    $merged = [ordered]@{}
    foreach ($finding in $kept) {
        $detail = $finding.Lead
        if ($finding.HasBinding) {
            $shown = @($finding.Binding | ForEach-Object -Process { if ($_.Note) { "$($_.Text) ($($_.Note))" } else { $_.Text } })
            $detail = "$($finding.Lead): $($shown -join '; ')"
        }
        $identity = "$($finding.Check)|$($finding.Server)|$($finding.Site)"
        if (-not $merged.Contains($identity)) { $merged[$identity] = New-Object -TypeName System.Collections.ArrayList }
        [void]$merged[$identity].Add([PSCustomObject]@{ Finding = $finding; Detail = $detail })
    }
    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($group in $merged.Values) {
        $ordered = @($group | Sort-Object -Property @{ Expression = { if ($_.Finding.Severity -eq 'fail') { 0 } else { 1 } } })
        $lead = $ordered[0].Finding
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = $lead.Server
                Check          = $lead.Check
                Site           = $lead.Site
                Detail         = (@($ordered | ForEach-Object -Process { $_.Detail }) -join ' | ')
                Recommendation = (Get-Recommendation -Finding $lead)
                IsInfo         = ($lead.Severity -ne 'fail')
            })
    }
    foreach ($row in $verified) { [void]$rows.Add($row) }
    # Failures first, then the warnings, then what is fine
    return @($rows | Sort-Object -Property @{ Expression = { if (-not $_.IsInfo) { 0 } elseif ($_.Check -eq 'Verified') { 2 } else { 1 } } }, @{ Expression = { $_.Server } }, @{ Expression = { $_.Site } }, @{ Expression = { $_.Check } })
}
