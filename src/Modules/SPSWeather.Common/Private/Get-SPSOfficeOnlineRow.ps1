function Get-SPSOfficeOnlineRow {
    <#
        .SYNOPSIS
        Judges what SharePoint holds about Office Online Server and what the servers got from its discovery, and returns the rows of the
        Office Online Server section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSOfficeOnlineFact
        (the WOPI bindings, the WOPI zone, AllowOAuthOverHttp, the proof keys as short fingerprints, the web applications) and
        Get-SPSOfficeOnlineProbe (what each tested server got from the discovery). A farm with no WOPI binding gives no row.

        The checks (see the wiki page Office-Online):
        DiscoveryUnreachable (failure): a server tested did not get a discovery document with at least one application.
        ProofKeyMismatch (failure): the key that SharePoint holds is not the one that the Office Online Server publishes.
        ZoneMismatch (warning): the WOPI zone of SharePoint is not one that the Office Online Server answers for.
        OAuthOverHttp (warning): OAuth over HTTP is allowed while the WOPI zone is an HTTPS one.
        ClassicAuthentication (warning): a web application does not use claims authentication.

        A farm that is fine is not silent: the Verified rows (information, no recommendation, so they count as healthy and never as an alert)
        say what was judged and found fine, one for each Office Online Server (the servers that reached its discovery, the fingerprint of the key
        that matches, the zone that it answers for) and one for the settings of SharePoint (AllowOAuthOverHttp, the web applications that use
        claims). They only say what a check really judged: a check that is turned off, a finding (even one that an exception drops) and what could
        not be compared (the proof keys that SharePoint could not read, a key that one side does not have) are never said to be fine, and the
        proof key that was not compared is said so, in the Verified row when something else was verified for that Office Online Server, and else in a
        NotChecked row (a warning, which cannot be turned off) so that it is not silence. The same row says that no server reached a discovery
        when the check that would report it is turned off and the proof key or the zone is checked. A farm with no WOPI binding gives no row at all.

        The proof key and the zone are only judged from the servers that got the discovery: a discovery that could not be read says nothing
        about them. A server that could not be reached at all (Read $false) is not judged here: the collector reports it. A key is only
        ever shown as a fingerprint of its first 12 characters.

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by server and target). Every row has the same columns.
        The rows are sorted by severity, then by check, server and target.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherOfficeOnlineSetting.

        .PARAMETER Fact
        The result of Get-SPSOfficeOnlineFact.

        .PARAMETER Probe
        What each tested server got: Server, Read and Endpoints (Endpoint, Reached, Status, Valid, Apps, Zones, ProofCurrent, ProofOld, Error).

        .EXAMPLE
        Get-SPSOfficeOnlineRow -Farm 'CONTENT' -Setting $officeOnlineSetting -Fact $fact -Probe $probe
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
        [System.Object[]]
        $Probe
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherOfficeOnlineSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Get-HostName {
        param([string]$Url)
        try { $name = ([uri]$Url).Host } catch { $name = '' }
        if ([string]::IsNullOrEmpty($name)) { return $Url }
        return $name
    }
    function Format-Key { param($Key) return ("$Key".Trim().ToUpperInvariant() + '            ').Substring(0, 12).Trim() }
    function Test-SameText { param($Left, $Right) return ("$Left".Trim() -ieq "$Right".Trim()) }

    $bindings = @(Get-Value -Object $Fact -Name 'Bindings' | Where-Object -FilterScript { $null -ne $_ })
    if ($bindings.Count -eq 0 -or -not [string]::IsNullOrEmpty("$(Get-Value -Object $Fact -Name 'Error')")) { return @() }

    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$ServerName, [string]$Target, [string]$Detail, [string]$Recommendation)
        if ($disabled -contains $Check) { return }
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; Server = $ServerName; Target = $Target; Detail = $Detail; Recommendation = $Recommendation })
    }

    # What each tested server got, one entry for each server and endpoint
    $results = New-Object -TypeName System.Collections.ArrayList
    foreach ($item in @($Probe | Where-Object -FilterScript { $null -ne $_ })) {
        if (-not [bool](Get-Value -Object $item -Name 'Read')) { continue }
        foreach ($endpoint in @(Get-Value -Object $item -Name 'Endpoints' | Where-Object -FilterScript { $null -ne $_ })) {
            $url = "$(Get-Value -Object $endpoint -Name 'Endpoint')"
            $status = 0
            [void][int]::TryParse("$(Get-Value -Object $endpoint -Name 'Status')", [ref]$status)
            $apps = 0
            [void][int]::TryParse("$(Get-Value -Object $endpoint -Name 'Apps')", [ref]$apps)
            $reached = [bool](Get-Value -Object $endpoint -Name 'Reached')
            $valid = [bool](Get-Value -Object $endpoint -Name 'Valid')
            $problem = ''
            if (-not $reached) { $problem = 'no answer' }
            elseif ($status -ne 200) { $problem = "HTTP $status" }
            elseif (-not $valid) { $problem = 'the answer is not a discovery document' }
            elseif ($apps -lt 1) { $problem = 'the discovery lists no application' }
            $why = "$(Get-Value -Object $endpoint -Name 'Error')".Trim()
            if ($problem -and $why) { $problem = "${problem}: $why" }
            [void]$results.Add([PSCustomObject]@{
                    Server  = "$(Get-Value -Object $item -Name 'Server')"
                    Url     = $url
                    Name    = (Get-HostName -Url $url)
                    Problem = $problem
                    Zones   = @(Get-Value -Object $endpoint -Name 'Zones' | Where-Object -FilterScript { $_ })
                    Current = "$(Get-Value -Object $endpoint -Name 'ProofCurrent')".Trim()
                    Old     = "$(Get-Value -Object $endpoint -Name 'ProofOld')".Trim()
                })
        }
    }

    foreach ($result in @($results | Where-Object -FilterScript { $_.Problem })) {
        Add-Finding -Check 'DiscoveryUnreachable' -Severity 'fail' -ServerName $result.Server -Target $result.Name `
            -Detail "This server did not get the discovery of the Office Online Server at $($result.Url): $($result.Problem)." `
            -Recommendation 'SharePoint cannot offer Office Online from this server. Check that the address answers from it (name resolution, firewall, proxy, the certificate that the Office Online Server presents) and that the Office Online Server farm is healthy (Get-OfficeWebAppsFarm, the state of its servers). The discovery is the document that SharePoint reads to bind the file types to the applications.'
    }

    $good = @($results | Where-Object -FilterScript { -not $_.Problem })
    $zone = "$(Get-Value -Object $Fact -Name 'Zone')".Trim()
    $keyError = "$(Get-Value -Object $Fact -Name 'ProofKeyError')"

    # The proof key: what SharePoint holds against what the Office Online Server publishes
    if ([string]::IsNullOrEmpty($keyError)) {
        foreach ($stored in @(Get-Value -Object $Fact -Name 'ProofKey' | Where-Object -FilterScript { $null -ne $_ })) {
            $endpoint = "$(Get-Value -Object $stored -Name 'Endpoint')"
            $current = "$(Get-Value -Object $stored -Name 'Current')".Trim()
            $published = @($good | Where-Object -FilterScript { (Test-SameText -Left $_.Url -Right $endpoint) -and $_.Current.Length -gt 0 })
            if ($current.Length -eq 0 -or $published.Count -eq 0) { continue }
            $distinct = @($published | ForEach-Object -Process { $_.Current.ToUpperInvariant() } | Select-Object -Unique)
            if ($distinct.Count -eq 1 -and $distinct[0] -eq $current.ToUpperInvariant()) { continue }
            $name = Get-HostName -Url $endpoint
            if ($distinct.Count -gt 1) {
                $each = @($published | ForEach-Object -Process { "$(Format-Key $_.Current) on $($_.Server)" })
                $detail = "The servers tested do not get the same key from the Office Online Server at ${endpoint} ($($each -join ', ')); SharePoint holds $(Format-Key $current)."
            }
            else {
                $detail = "SharePoint holds the key $(Format-Key $current); the Office Online Server at ${endpoint} publishes $(Format-Key $published[0].Current) (its old key is $(Format-Key $published[0].Old))."
                if ($published[0].Old.Length -gt 0 -and (Test-SameText -Left $published[0].Old -Right $current)) { $detail += ' SharePoint holds the previous key of the Office Online Server.' }
            }
            Add-Finding -Check 'ProofKeyMismatch' -Severity 'fail' -ServerName '' -Target $name -Detail $detail `
                -Recommendation "SharePoint checks the signature of every request of the Office Online Server with this key: documents do not open in the browser and the ULS holds 'Invalid Proof Signature'. Run Update-SPWOPIProofKey -ServerName $name on a SharePoint server, which reads the key again. SPSWeather never runs it."
        }
    }

    # The zone of SharePoint must be one that the Office Online Server answers for, for every server that got a list of zones
    if ($zone.Length -gt 0) {
        foreach ($group in @($good | Group-Object -Property { $_.Url.ToLowerInvariant() })) {
            $listed = @($group.Group | Where-Object -FilterScript { @($_.Zones).Count -gt 0 })
            $without = @($listed | Where-Object -FilterScript { @($_.Zones | Where-Object -FilterScript { Test-SameText -Left $_ -Right $zone }).Count -eq 0 })
            if ($without.Count -eq 0) { continue }
            $zones = @($without | ForEach-Object -Process { $_.Zones } | Select-Object -Unique)
            $detail = "SharePoint uses the WOPI zone $zone; the Office Online Server at $($group.Group[0].Url) answers for $($zones -join ', ')"
            $recommendation = 'The zone of the SharePoint farm must be one of the zones that the Office Online Server answers for, or it does not find the addresses to use. Change the zone of SharePoint (Get-SPWOPIZone, Set-SPWOPIZone) or the one of the Office Online Server farm (Set-OfficeWebAppsFarm).'
            if ($without.Count -lt $listed.Count) {
                $detail += " when asked from $(@($without | ForEach-Object -Process { $_.Server } | Select-Object -Unique) -join ', '), not from every server tested."
                $recommendation += ' The other servers tested got the zone: look at what is different on the servers listed (name resolution, a proxy, the node of a load balancer that answers).'
            }
            else { $detail += '.' }
            Add-Finding -Check 'ZoneMismatch' -Severity 'warn' -ServerName '' -Target $group.Group[0].Name -Detail $detail -Recommendation $recommendation
        }
    }

    # The settings of SharePoint that Microsoft documents for Office Online
    if ((Get-Value -Object $Fact -Name 'AllowOAuthOverHttp') -eq $true -and $zone -match '(?i)https$') {
        Add-Finding -Check 'OAuthOverHttp' -Severity 'warn' -ServerName '' -Target 'AllowOAuthOverHttp' `
            -Detail "AllowOAuthOverHttp is true while the WOPI zone is $zone, which uses HTTPS." `
            -Recommendation 'OAuth tokens that travel over HTTP can be intercepted and replayed. Microsoft documents this setting for a test with HTTP only. If nothing else needs it (an add-in or a server that calls SharePoint over HTTP), set it back to false: $config = Get-SPSecurityTokenServiceConfig; $config.AllowOAuthOverHttp = $false; $config.Update().'
    }
    foreach ($app in @(Get-Value -Object $Fact -Name 'WebApplications' | Where-Object -FilterScript { $null -ne $_ })) {
        if ((Get-Value -Object $app -Name 'Claims') -eq $false) {
            Add-Finding -Check 'ClassicAuthentication' -Severity 'warn' -ServerName '' -Target "$(Get-Value -Object $app -Name 'Name')" `
                -Detail 'The web application uses classic mode authentication, and SharePoint has WOPI bindings.' `
                -Recommendation 'Office Online does not work on a web application that uses classic mode authentication (Microsoft documents it for SharePoint Server 2016). Convert the web application to claims authentication (Convert-SPWebApplication), or list it in OfficeOnline.Exceptions if it does not use Office Online.'
        }
    }

    # What was judged and found fine. A finding, even one that an exception drops below, means that the check did not find it fine
    function Test-Finding {
        param([string]$Check, [string]$Target)
        return (@($findings | Where-Object -FilterScript { $_.Check -eq $Check -and (Test-SameText -Left $_.Target -Right $Target) }).Count -gt 0)
    }
    function Get-Sentence {
        param([string[]]$Part)
        $text = $Part -join '; '
        return ($text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1) + '.')
    }
    $verified = New-Object -TypeName System.Collections.ArrayList
    $unchecked = New-Object -TypeName System.Collections.ArrayList
    $turnOffKey = "OfficeOnline.Disabled = 'ProofKeyMismatch' turns this check off."
    foreach ($name in @($results | ForEach-Object -Process { $_.Name } | Where-Object -FilterScript { $_ } | Sort-Object -Unique)) {
        $reached = @($good | Where-Object -FilterScript { Test-SameText -Left $_.Name -Right $name })
        $said = New-Object -TypeName System.Collections.ArrayList
        $notes = New-Object -TypeName System.Collections.ArrayList

        if ($disabled -notcontains 'DiscoveryUnreachable' -and -not (Test-Finding -Check 'DiscoveryUnreachable' -Target $name)) {
            $servers = @($reached | ForEach-Object -Process { $_.Server } | Where-Object -FilterScript { $_ } | Select-Object -Unique)
            if ($servers.Count -gt 0) { [void]$said.Add("the discovery was reached from $($servers.Count) $(if ($servers.Count -eq 1) { 'server' } else { 'servers' }) ($($servers -join ', '))") }
        }

        if ($disabled -notcontains 'ProofKeyMismatch' -and -not (Test-Finding -Check 'ProofKeyMismatch' -Target $name) -and $reached.Count -gt 0) {
            if (-not [string]::IsNullOrEmpty($keyError)) {
                [void]$notes.Add([PSCustomObject]@{ Text = "The proof key was not compared ($keyError)."; Advice = "SPSWeather reads the proof keys of SharePoint by reflection, on an object that SharePoint does not make public and that was verified on build 16.0.20326.20278 only: another build may have changed it. The other checks go on. $turnOffKey" })
            }
            else {
                $compared = New-Object -TypeName System.Collections.ArrayList
                $held = $false
                foreach ($stored in @(Get-Value -Object $Fact -Name 'ProofKey' | Where-Object -FilterScript { $null -ne $_ })) {
                    $endpoint = "$(Get-Value -Object $stored -Name 'Endpoint')"
                    $current = "$(Get-Value -Object $stored -Name 'Current')".Trim()
                    if ($current.Length -gt 0 -and @($reached | Where-Object -FilterScript { Test-SameText -Left $_.Url -Right $endpoint }).Count -gt 0) { $held = $true }
                    $published = @($reached | Where-Object -FilterScript { (Test-SameText -Left $_.Url -Right $endpoint) -and $_.Current.Length -gt 0 })
                    if ($current.Length -eq 0 -or $published.Count -eq 0) { continue }
                    [void]$compared.Add((Format-Key $current))
                }
                if ($compared.Count -gt 0) { [void]$said.Add("the proof key matches ($(@($compared | Select-Object -Unique) -join ', '))") }
                elseif (-not $held) {
                    [void]$notes.Add([PSCustomObject]@{ Text = 'The proof key was not compared: SharePoint holds no key for this Office Online Server.'; Advice = "Check with Get-SPWOPIBinding that SharePoint is bound to it: Update-SPWOPIProofKey -ServerName $name makes SharePoint read its key again, and SPSWeather never runs it. $turnOffKey" })
                }
                else {
                    [void]$notes.Add([PSCustomObject]@{ Text = 'The proof key was not compared: the Office Online Server published no key.'; Advice = "Check the Office Online Server farm (Get-OfficeWebAppsFarm) and open its discovery in a browser: the proof key is in it. $turnOffKey" })
                }
            }
        }

        # No server reached the discovery, and the check that would say so is turned off: what needs it cannot run, and that is not fine
        if ($reached.Count -eq 0 -and $disabled -contains 'DiscoveryUnreachable') {
            $needs = @(@(if ($disabled -notcontains 'ProofKeyMismatch') { 'its proof key' }) + @(if ($disabled -notcontains 'ZoneMismatch' -and $zone.Length -gt 0) { 'its WOPI zone' }))
            if ($needs.Count -gt 0) {
                [void]$unchecked.Add([PSCustomObject]@{ Target = $name; Detail = "No server reached the discovery of the Office Online Server $name, so $($needs -join ' and ') could not be checked."; Recommendation = 'The check that reports an unreachable discovery (DiscoveryUnreachable) is turned off, so nothing else says that no server could read it. Turn it back on, or check the address from the SharePoint servers.' })
            }
        }

        if ($disabled -notcontains 'ZoneMismatch' -and $zone.Length -gt 0 -and -not (Test-Finding -Check 'ZoneMismatch' -Target $name)) {
            if (@($reached | Where-Object -FilterScript { @($_.Zones).Count -gt 0 }).Count -gt 0) { [void]$said.Add("the WOPI zone $zone is one that the Office Online Server answers for") }
        }

        if ($said.Count -gt 0) { [void]$verified.Add([PSCustomObject]@{ Target = $name; Detail = ((@((Get-Sentence -Part $said)) + @($notes | ForEach-Object -Process { $_.Text })) -join ' ') }) }
        elseif ($notes.Count -gt 0) { [void]$unchecked.Add([PSCustomObject]@{ Target = $name; Detail = (@($notes | ForEach-Object -Process { $_.Text }) -join ' '); Recommendation = (@($notes | ForEach-Object -Process { $_.Advice }) -join ' ') }) }
    }

    $saidSettings = New-Object -TypeName System.Collections.ArrayList
    if ($disabled -notcontains 'OAuthOverHttp') {
        $oauth = Get-Value -Object $Fact -Name 'AllowOAuthOverHttp'
        if ($oauth -eq $false) { [void]$saidSettings.Add('AllowOAuthOverHttp is off') }
        elseif ($oauth -eq $true -and $zone.Length -gt 0 -and $zone -notmatch '(?i)https$') { [void]$saidSettings.Add("AllowOAuthOverHttp is on, and the WOPI zone $zone is not an HTTPS one") }
    }
    if ($disabled -notcontains 'ClassicAuthentication') {
        $claims = @(Get-Value -Object $Fact -Name 'WebApplications' | Where-Object -FilterScript { $null -ne $_ -and (Get-Value -Object $_ -Name 'Claims') -eq $true })
        if ($claims.Count -gt 0) { [void]$saidSettings.Add("$($claims.Count) web $(if ($claims.Count -eq 1) { 'application uses' } else { 'applications use' }) claims authentication") }
    }
    if ($saidSettings.Count -gt 0) { [void]$verified.Add([PSCustomObject]@{ Target = 'SharePoint'; Detail = (Get-Sentence -Part $saidSettings) }) }

    # The exceptions: by server (the SharePoint server that was tested) and by target
    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        $drop = $false
        foreach ($exception in @($exceptions | Where-Object -FilterScript { $_.Check -ieq $finding.Check })) {
            if ($exception.Server.Length -gt 0 -and -not (Test-SameText -Left $exception.Server -Right ($finding.Server -split '\.')[0])) { continue }
            if ($exception.Target.Length -gt 0 -and -not (Test-SameText -Left $exception.Target -Right $finding.Target)) { continue }
            $drop = $true
            break
        }
        if ($drop) { continue }
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = $finding.Server
                Check          = $finding.Check
                Target         = $finding.Target
                Detail         = $finding.Detail
                Recommendation = $finding.Recommendation
                IsInfo         = ($finding.Severity -ne 'fail')
            })
    }
    foreach ($item in $verified) {
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ''
                Check          = 'Verified'
                Target         = $item.Target
                Detail         = $item.Detail
                Recommendation = ''
                IsInfo         = $true
            })
    }
    # What could not be checked is a warning that nothing turns off, and no exception drops: it is never silence
    foreach ($item in $unchecked) {
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ''
                Check          = 'NotChecked'
                Target         = $item.Target
                Detail         = $item.Detail
                Recommendation = $item.Recommendation
                IsInfo         = $true
            })
    }
    # Failures, then warnings (an information row with a recommendation), then what is fine
    $rank = { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } }
    return @($rows | Sort-Object -Property @{ Expression = $rank }, @{ Expression = { $_.Check } }, @{ Expression = { $_.Server } }, @{ Expression = { $_.Target } })
}
