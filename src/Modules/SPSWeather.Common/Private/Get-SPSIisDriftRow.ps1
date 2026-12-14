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
        PoolIdentity (warning): the pool of the site runs as another account than the one SharePoint holds for the web application. The
        accounts are compared by SID, never by their names; a pool that is not a specific user (Network Service, the pool identity) is not
        the domain account that SharePoint holds.
        AuthenticationMismatch (warning; failure when SharePoint needs Windows authentication and IIS has it off): the authentication of
        the IIS site is not the one of the zone in SharePoint (Windows, anonymous, Basic, the Windows providers). A claims zone has
        anonymous authentication on in IIS: that is how SharePoint configures it, and never a finding.
        CertificateCoverage (warning; failure when the certificate of a binding is not in the store of the server, an empty store being
        My): the certificate of an https binding does not cover the host name that the binding serves (subject alternative names,
        wildcards of one label included). A binding with no host header serves the https URLs of its port that no other binding of the
        site serves by name.
        UrlNotBound (warning): a URL of the alternate access mappings of the zone is not served by any binding of the site.
        LoopbackCheck (warning, one row for the server, with no site): a host name of the farm that resolves to the server is in neither
        BackConnectionHostNames nor covered by DisableLoopbackCheck = 1.
        NotChecked (warning, information): what a collector could not read (the Unread entries of the expected site, of the site in IIS
        and of the server) is never silent: for each site (or, for the loopback, each server) one row says which checks were not done.
        It is about the read, not about IIS: it can be neither turned off nor excepted (only the components of a check that is turned off
        are left out), and a site that has one gets no Verified row.

        A site that is fine is not silent: a Verified row (information, no recommendation, so it counts as healthy and never as an alert)
        says what was judged and found fine for each site that a server read should host and that is in its IIS. It says only what an
        enabled check really judged (the site is in IIS: MissingSite; its bindings are the expected ones: MissingBinding and UnknownBinding
        both; its application pool is the one of the web application: PoolMismatch, when SharePoint gives one; and, for what could be read
        on both sides, PoolIdentity, AuthenticationMismatch, CertificateCoverage and UrlNotBound), and no row is written when no enabled
        check judged the site. A server whose host names that resolve to it are all in BackConnectionHostNames, or covered by
        DisableLoopbackCheck, has a Verified row of its own with no site. A site that any check found something about gets no Verified row, even when an exception drops
        the finding: an exception is a deliberate difference, not a pass. A server that is not expected to host the site, a site that
        SharePoint does not manage and a server that could not be read get none.

        MinRole: a server is expected to host a web application when the service instance Microsoft SharePoint Foundation Web
        Application is online on it (Central Administration: its own service instance), whatever the name of its role. A server that is
        not expected and has no site is not an anomaly, and the servers are only compared with each other when they are expected. A
        server that could not be read (Read $false) is not judged.

        The configuration turns checks off (Disabled) and excludes rows (Exceptions, by site, server and binding); a row that has
        bindings loses the excluded ones and is dropped when none is left. Every row has the same columns. The rows are sorted by
        severity (failures, warnings, then the Verified rows), then by server, then by site.

        ConfigurationHistory (a name that can be turned off, and the one that an exception can name by Site or Server): when the server
        has a history, the findings that are about something that changed in IIS (UnknownBinding, MissingBinding, PoolMismatch,
        MissingSite, UnexpectedSite and PoolIdentity) say when it changed. The dates come from the IIS configuration versions of the
        server (oldest first, the live configuration last) and are added to the Detail after the exceptions, never to another check and never
        changing a row, its severity or its recommendation: a binding is dated in its note, the others at the end of the Detail. The
        versions are copies that IIS makes some time after a change (it looks for one every 2 minutes by default) and the time of a copy is
        the last write before it: a change is therefore dated 'about' that time (it happened then, or a few minutes before), never more
        precisely, and the date of the previous copy is not an interval of it. A state that holds in every version is said to be there
        'since at least' the oldest one. A finding that the history does not confirm
        (the state is not the one of the last version, or the site is in no version) gets no date. When the history of a server could not be
        read, one NotChecked row of the server says so.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherIisDriftSetting.

        .PARAMETER Expected
        What SharePoint expects, one entry for each site: Name, Kind (WebApplication or CentralAdministration), Pool and Bindings (the
        protocol, the address, the port and the host header of each). Optional, a property that is missing or $null was not read and
        nothing is judged or verified for it: PoolAccount (the account of the pool, no password) and PoolAccountSid, Authentication
        (Windows, Anonymous, Basic, Claims and NtlmOnly), Urls (the URLs of the alternate access mappings of the zone) and Unread (what
        could not be read: Component and Reason of each).

        .PARAMETER Server
        The servers: Name, Read, WebApplicationOnline, CentralAdministrationOnline and Sites (Name, Id, State, Pool and Bindings, with
        the thumbprint and the store of the certificate of a secure binding). Optional, as above: on each site PoolIdentity (Type, User and
        Sid), Authentication (Anonymous, Windows, Basic and Providers, an empty list being read and empty) and Unread; on the server
        Certificates (Thumbprint, Store, Found, Subject and Names of the certificates of the bindings, an empty store being My),
        Loopback (DisableLoopbackCheck, BackConnectionHostNames and Hosts, each with Name and ResolvesToServer), History (Enabled and
        Versions, oldest first, each with Time, Sites with Name, Pool and Bindings as 'protocol address:port:host' text, and Pools with Name,
        IdentityType and User; never a password) and Unread.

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
            Store      = $(if ("$(Get-Fact -Object $Binding -Name 'Store')".Trim().Length -gt 0) { "$(Get-Fact -Object $Binding -Name 'Store')".Trim() } else { 'My' })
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
    # A flag that was not read is $null, never $false
    function Get-Flag {
        param($Object, [string]$Name)
        $value = Get-Fact -Object $Object -Name $Name
        if ($null -eq $value) { return $null }
        return [bool]$value
    }
    function Get-BuiltinAccount {
        param([string]$Type)
        switch ($Type.ToLowerInvariant()) {
            'networkservice' { return 'NT AUTHORITY\NETWORK SERVICE' }
            'localservice' { return 'NT AUTHORITY\LOCAL SERVICE' }
            'localsystem' { return 'NT AUTHORITY\SYSTEM' }
            default { return '' }
        }
    }
    function Get-BuiltinSid {
        param([string]$Type)
        switch ($Type.ToLowerInvariant()) {
            'networkservice' { return 'S-1-5-20' }
            'localservice' { return 'S-1-5-19' }
            'localsystem' { return 'S-1-5-18' }
            default { return '' }
        }
    }
    # What a collector could not read: the component and, when it says, why. Never an error, whatever the fact is
    function Get-UnreadList {
        param($Object)
        $list = New-Object -TypeName System.Collections.ArrayList
        foreach ($entry in @(Get-Fact -Object $Object -Name 'Unread')) {
            if ($null -eq $entry) { continue }
            $component = if ($entry -is [System.String]) { $entry.Trim() } else { "$(Get-Fact -Object $entry -Name 'Component')".Trim() }
            if ($component.Length -eq 0) { continue }
            $reason = if ($entry -is [System.String]) { '' } else { "$(Get-Fact -Object $entry -Name 'Reason')".Trim() }
            [void]$list.Add([PSCustomObject]@{ Component = $component; Reason = $reason })
        }
        return , $list
    }
    function Get-UrlFact {
        param($Url)
        $uri = $null
        if (-not [System.Uri]::TryCreate("$Url".Trim(), [System.UriKind]::Absolute, [ref]$uri)) { return $null }
        $scheme = $uri.Scheme.ToLowerInvariant()
        if ($scheme -ne 'http' -and $scheme -ne 'https') { return $null }
        $urlHost = $uri.Host.Trim('[', ']').ToLowerInvariant()
        if ($urlHost.Length -eq 0) { return $null }
        [PSCustomObject]@{ Url = "$Url".Trim(); Scheme = $scheme; Host = $urlHost; Port = [int]$uri.Port }
    }
    function Test-IpName { param([string]$Name) return ($Name -match '^\d{1,3}(\.\d{1,3}){3}$' -or $Name.Contains(':')) }
    # A name is covered by a certificate name that is the same or a wildcard '*.domain' that stands for exactly one label
    function Test-NameCovered {
        param([string]$Name, $Pattern)
        foreach ($item in @($Pattern)) {
            $certName = "$item".Trim()
            if ($certName.Length -eq 0) { continue }
            if ($certName -ieq $Name) { return $true }
            if ($certName.StartsWith('*.')) {
                $suffix = $certName.Substring(1)
                if ($Name.Length -gt $suffix.Length -and $Name.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    if ($Name.Substring(0, $Name.Length - $suffix.Length).IndexOf('.') -lt 0) { return $true }
                }
            }
        }
        return $false
    }
    function Join-NameList {
        param($Name)
        return (@($Name) -join ', ')
    }
    # A time that is a date or a text that parses; $null when it is neither
    function ConvertTo-HistoryTime {
        param($Value)
        if ($Value -is [System.DateTime]) { return $Value }
        $parsed = [System.DateTime]::MinValue
        if ($null -ne $Value -and [System.DateTime]::TryParse("$Value", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) { return $parsed }
        return $null
    }
    # 'protocol address:port:host' as the facts of IIS write it, in the text that Get-BindingFact builds (an empty address is *)
    function ConvertTo-HistoryBindingText {
        param($Text)
        $raw = "$Text".Trim()
        $split = [regex]::Match($raw, '^(?<protocol>\S+)\s+(?<info>.*)$')
        if (-not $split.Success) { return $raw.ToLowerInvariant() }
        $protocol = $split.Groups['protocol'].Value.ToLowerInvariant()
        $info = [regex]::Match($split.Groups['info'].Value.Trim(), '^(?<ip>.*):(?<port>\d{1,5}):(?<host>[^:]*)$')
        $port = 0
        if (-not $info.Success -or -not [int]::TryParse($info.Groups['port'].Value, [ref]$port)) { return "$protocol $($split.Groups['info'].Value.Trim().ToLowerInvariant())" }
        return "$protocol $(Get-SPSIisBindingKey -Ip $info.Groups['ip'].Value -Port $port -HostName $info.Groups['host'].Value)"
    }
    # The IIS configuration history of a server: $null when it was not read, is off, has no version, or has a version with no usable
    # time (nothing is then dated, never guessed)
    function Get-HistoryFact {
        param($History)
        if ($null -eq $History) { return $null }
        if ($null -ne (Get-Flag -Object $History -Name 'Enabled') -and -not (Get-Flag -Object $History -Name 'Enabled')) { return $null }
        $versions = New-Object -TypeName System.Collections.ArrayList
        foreach ($version in @(Get-Fact -Object $History -Name 'Versions')) {
            if ($null -eq $version) { continue }
            $time = ConvertTo-HistoryTime -Value (Get-Fact -Object $version -Name 'Time')
            if ($null -eq $time) { return $null }
            $sites = New-Object -TypeName System.Collections.ArrayList
            foreach ($site in @(Get-Fact -Object $version -Name 'Sites')) {
                $siteName = "$(Get-Fact -Object $site -Name 'Name')".Trim()
                if ($siteName.Length -eq 0) { continue }
                [void]$sites.Add([PSCustomObject]@{
                        Name     = $siteName
                        Pool     = "$(Get-Fact -Object $site -Name 'Pool')".Trim()
                        Bindings = @(@(Get-Fact -Object $site -Name 'Bindings') | Where-Object -FilterScript { $null -ne $_ } | ForEach-Object -Process { ConvertTo-HistoryBindingText -Text $_ })
                    })
            }
            $pools = New-Object -TypeName System.Collections.ArrayList
            foreach ($pool in @(Get-Fact -Object $version -Name 'Pools')) {
                $poolName = "$(Get-Fact -Object $pool -Name 'Name')".Trim()
                if ($poolName.Length -eq 0) { continue }
                $identityType = "$(Get-Fact -Object $pool -Name 'IdentityType')".Trim()
                $identityUser = "$(Get-Fact -Object $pool -Name 'User')".Trim()
                [void]$pools.Add([PSCustomObject]@{
                        Name     = $poolName
                        Type     = $identityType
                        User     = $identityUser
                        Identity = ("$identityType|$identityUser").ToLowerInvariant()
                        Text     = $(if ($identityUser.Length -gt 0) { $identityUser } else { $identityType })
                    })
            }
            [void]$versions.Add([PSCustomObject]@{ Time = $time; Sites = @($sites); Pools = @($pools) })
        }
        if ($versions.Count -eq 0) { return $null }
        return [PSCustomObject]@{ Versions = @($versions) }
    }

    $wants = New-Object -TypeName System.Collections.ArrayList
    foreach ($item in @($Expected)) {
        $name = "$(Get-Fact -Object $item -Name 'Name')".Trim()
        if ($name.Length -eq 0) { continue }
        [void]$wants.Add([PSCustomObject]@{
                Name     = $name
                Kind     = $(if ("$(Get-Fact -Object $item -Name 'Kind')" -eq 'CentralAdministration') { 'CentralAdministration' } else { 'WebApplication' })
                Pool     = "$(Get-Fact -Object $item -Name 'Pool')".Trim()
                Bindings = (Get-BindingList -Binding (Get-Fact -Object $item -Name 'Bindings'))
                PoolAccount    = "$(Get-Fact -Object $item -Name 'PoolAccount')".Trim()
                PoolAccountSid = "$(Get-Fact -Object $item -Name 'PoolAccountSid')".Trim()
                Unread         = (Get-UnreadList -Object $item)
                Authentication = (Get-Fact -Object $item -Name 'Authentication')
                Urls     = @(@(Get-Fact -Object $item -Name 'Urls') | ForEach-Object -Process { Get-UrlFact -Url $_ } | Where-Object -FilterScript { $null -ne $_ } | Group-Object -Property Url | ForEach-Object -Process { $_.Group[0] })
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
                    PoolIdentity   = (Get-Fact -Object $site -Name 'PoolIdentity')
                    Unread         = (Get-UnreadList -Object $site)
                    Authentication = (Get-Fact -Object $site -Name 'Authentication')
                })
        }

        # The certificates of the bindings: $null when they were not read
        $certificates = $null
        $certificateFact = Get-Fact -Object $item -Name 'Certificates'
        if ($null -ne $certificateFact) {
            $certificates = @(foreach ($certificate in @($certificateFact)) {
                    [PSCustomObject]@{
                        Thumbprint = "$(Get-Fact -Object $certificate -Name 'Thumbprint')".Trim().ToUpperInvariant()
                        Store      = $(if ("$(Get-Fact -Object $certificate -Name 'Store')".Trim().Length -gt 0) { "$(Get-Fact -Object $certificate -Name 'Store')".Trim() } else { 'My' })
                        Found      = (Get-Flag -Object $certificate -Name 'Found')
                        Subject    = "$(Get-Fact -Object $certificate -Name 'Subject')".Trim()
                        Names      = @(@(Get-Fact -Object $certificate -Name 'Names') | ForEach-Object -Process { "$_".Trim() } | Where-Object -FilterScript { $_.Length -gt 0 })
                    }
                })
        }
        # The loopback settings: $null when they were not read, and the host names that were asked about with what they resolve to
        $loopback = $null
        $loopbackFact = Get-Fact -Object $item -Name 'Loopback'
        if ($null -ne $loopbackFact) {
            $asked = New-Object -TypeName System.Collections.ArrayList
            foreach ($candidate in @(Get-Fact -Object $loopbackFact -Name 'Hosts')) {
                $candidateName = "$(Get-Fact -Object $candidate -Name 'Name')".Trim()
                if ($candidateName.Length -eq 0) { continue }
                [void]$asked.Add([PSCustomObject]@{ Name = $candidateName; Resolves = (Get-Flag -Object $candidate -Name 'ResolvesToServer') })
            }
            $loopback = [PSCustomObject]@{
                Disabled       = ("$(Get-Fact -Object $loopbackFact -Name 'DisableLoopbackCheck')".Trim() -eq '1')
                BackConnection = @(@(Get-Fact -Object $loopbackFact -Name 'BackConnectionHostNames') | ForEach-Object -Process { "$_".Trim() } | Where-Object -FilterScript { $_.Length -gt 0 })
                Hosts          = @($asked)
            }
        }
        [void]$servers.Add([PSCustomObject]@{
                Name          = $name
                WebApplication = [bool](Get-Fact -Object $item -Name 'WebApplicationOnline')
                Administration = [bool](Get-Fact -Object $item -Name 'CentralAdministrationOnline')
                Sites         = @($sites)
                Certificates  = $certificates
                Unread        = (Get-UnreadList -Object $item)
                Loopback      = $loopback
                History       = (Get-HistoryFact -History (Get-Fact -Object $item -Name 'History'))
            })
    }

    # A finding, before the exceptions: the bindings that it is about (when it has some) are kept apart from its text
    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Check, [string]$Severity, [string]$ServerName, [string]$Site, [string]$Lead, $Binding = $null, [string]$Subject = '')
        if ($disabled -contains $Check) { return }
        [void]$findings.Add([PSCustomObject]@{ Check = $Check; Severity = $Severity; Server = $ServerName; Site = $Site; Lead = $Lead; Binding = $Binding; HasBinding = ($null -ne $Binding); Subject = $Subject; Since = '' })
    }
    # What could not be read is never silent: one NotChecked row for each site (or server) says which checks were not done. It is
    # about the read, not about IIS, so it can be neither turned off nor excepted; only the components of a check that is turned off are left out
    $unreadChecks = @{
        'PoolAccount'             = @('PoolIdentity', 'the account of the pool in SharePoint')
        'PoolAccountSid'          = @('PoolIdentity', 'the SID of the account of the pool in SharePoint')
        'PoolIdentity'            = @('PoolIdentity', 'the identity of the pool in IIS')
        'PoolIdentitySid'         = @('PoolIdentity', 'the SID of the identity of the pool in IIS')
        'Authentication'          = @('AuthenticationMismatch', 'the authentication')
        'AuthenticationProviders' = @('AuthenticationMismatch', 'the Windows providers of the authentication')
        'Urls'                    = @('UrlNotBound', 'the URLs of the alternate access mappings')
        'Certificates'            = @('CertificateCoverage', 'the certificates of the bindings')
        'Loopback'                = @('LoopbackCheck', 'the loopback settings')
        'ConfigurationHistory'    = @('ConfigurationHistory', 'the IIS configuration history')
    }
    function Add-NotChecked {
        param([string]$ServerName, [string]$Site, $Unread, [string]$Scope)
        $what = New-Object -TypeName System.Collections.ArrayList
        $checks = New-Object -TypeName System.Collections.ArrayList
        foreach ($entry in @($Unread)) {
            $known = $unreadChecks["$($entry.Component)"]
            if ($null -eq $known -or $disabled -contains $known[0]) { continue }
            $text = if ($entry.Reason.Length -gt 0) { "$($known[1]) ($($entry.Reason))" } else { $known[1] }
            if ($what -contains $text) { continue }
            [void]$what.Add($text)
            if ($checks -notcontains $known[0]) { [void]$checks.Add($known[0]) }
        }
        if ($what.Count -eq 0) { return }
        $done = if ($checks.Count -eq 1) { "the check $($checks[0]) was" } else { "the checks $(@($checks)[0..($checks.Count - 2)] -join ', ') and $($checks[$checks.Count - 1]) were" }
        $tail = 'not done'
        $subject = ''
        # The history is not a check of IIS: what is missing is the dates, not a judgement
        if ($checks.Count -eq 1 -and $checks[0] -eq 'ConfigurationHistory') {
            $done = 'the dates of the changes were'
            $tail = 'not added'
            $subject = 'ConfigurationHistory'
        }
        [void]$findings.Add([PSCustomObject]@{ Check = 'NotChecked'; Severity = 'warn'; Server = $ServerName; Site = $Site; Lead = "Could not be read: $(@($what) -join ', '): $done $tail for this $Scope."; Binding = $null; HasBinding = $false; Subject = $subject; Since = '' })
    }
    function Copy-Binding {
        param($Binding, [string]$Note = '')
        [PSCustomObject]@{ Protocol = $Binding.Protocol; Key = $Binding.Key; Text = $Binding.Text; Note = $Note }
    }

    $wantNames = @($wants | ForEach-Object -Process { $_.Name })
    # What the new checks judged and found fine, for the Verified row of a site (only used when nothing was found about the site)
    $statements = @{}
    $loopbackFine = @{}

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
            $missingFull = @($want.Bindings | Where-Object -FilterScript { $have -notcontains $_.Text })
            $missing = @($missingFull | ForEach-Object -Process { Copy-Binding -Binding $_ })
            if ($missing.Count -gt 0) { Add-Finding -Check 'MissingBinding' -Severity 'fail' -ServerName $srv.Name -Site $site.Name -Lead 'Expected by SharePoint, missing in IIS' -Binding $missing }
            $unknown = @($site.Bindings | Where-Object -FilterScript { $wantedTexts -notcontains $_.Text } | ForEach-Object -Process { Copy-Binding -Binding $_ })
            if ($unknown.Count -gt 0) { Add-Finding -Check 'UnknownBinding' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'In IIS, not known to SharePoint' -Binding $unknown }
            if ($want.Pool.Length -gt 0 -and -not (Test-SameName -Left $site.Pool -Right $want.Pool)) {
                Add-Finding -Check 'PoolMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "The application pool is '$($site.Pool)' in IIS and '$($want.Pool)' in SharePoint"
            }

            $label = $srv.Name.Trim().ToLowerInvariant() + '|' + $site.Name.Trim().ToLowerInvariant()
            if (-not $statements.ContainsKey($label)) { $statements[$label] = New-Object -TypeName System.Collections.ArrayList }

            # The account of the pool: SharePoint holds it for the web application, IIS gets it from there. Two accounts are the same
            # when they have the same SID, never because their names look alike (a local svcapp is not CONTOSO\svcapp, and a UPN suffix
            # can be any name). A pool that is not a specific user (Network Service, the pool identity...) cannot be the domain account
            if ($disabled -notcontains 'PoolIdentity' -and $null -ne $site.PoolIdentity) {
                $identityType = "$(Get-Fact -Object $site.PoolIdentity -Name 'Type')".Trim()
                $identityUser = "$(Get-Fact -Object $site.PoolIdentity -Name 'User')".Trim()
                $identitySid = "$(Get-Fact -Object $site.PoolIdentity -Name 'Sid')".Trim()
                $judged = $false
                $same = $false
                $runsAs = ''
                $wantName = $want.PoolAccount
                if ($identityType.Length -gt 0 -and $identityType -ine 'SpecificUser') {
                    if ($want.PoolAccount.Length -gt 0) {
                        $judged = $true
                        $runsAs = $identityType
                        $builtin = Get-BuiltinAccount -Type $identityType
                        $builtinSid = Get-BuiltinSid -Type $identityType
                        $same = ($builtin.Length -gt 0 -and $builtin -ieq $want.PoolAccount) -or ($builtinSid.Length -gt 0 -and $builtinSid -ieq $want.PoolAccountSid)
                    }
                }
                elseif ($want.PoolAccountSid.Length -gt 0 -and $identitySid.Length -gt 0) {
                    $judged = $true
                    $runsAs = if ($identityUser.Length -gt 0) { $identityUser } else { $identitySid }
                    $wantName = if ($want.PoolAccount.Length -gt 0) { $want.PoolAccount } else { $want.PoolAccountSid }
                    $same = ($identitySid -ieq $want.PoolAccountSid)
                }
                if ($judged -and -not $same) {
                    $sidText = if ($runsAs -ieq $wantName) { ' (two different accounts: their SIDs differ)' } else { '' }
                    Add-Finding -Check 'PoolIdentity' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "The pool runs as $runsAs, not as $wantName, the account SharePoint holds for the web application$sidText"
                }
                elseif ($judged) { [void]$statements[$label].Add("its pool runs as $runsAs, the one SharePoint holds") }
            }

            # The authentication of the zone in SharePoint against the one of the IIS site. A claims zone has anonymous on in IIS even when
            # SharePoint does not allow it (it is how SharePoint configures it), so for it only anonymous off is a difference
            if ($disabled -notcontains 'AuthenticationMismatch' -and $null -ne $want.Authentication -and $null -ne $site.Authentication) {
                $wantAuth = $want.Authentication
                $haveAuth = $site.Authentication
                $wantWindows = Get-Flag -Object $wantAuth -Name 'Windows'
                $haveWindows = Get-Flag -Object $haveAuth -Name 'Windows'
                $wantBasic = Get-Flag -Object $wantAuth -Name 'Basic'
                $haveBasic = Get-Flag -Object $haveAuth -Name 'Basic'
                $wantAnonymous = Get-Flag -Object $wantAuth -Name 'Anonymous'
                $haveAnonymous = Get-Flag -Object $haveAuth -Name 'Anonymous'
                $wantClaims = Get-Flag -Object $wantAuth -Name 'Claims'
                $wantNtlmOnly = Get-Flag -Object $wantAuth -Name 'NtlmOnly'
                $haveProviders = @(@(Get-Fact -Object $haveAuth -Name 'Providers') | ForEach-Object -Process { "$_".Trim() } | Where-Object -FilterScript { $_.Length -gt 0 })
                $providersProperty = $haveAuth.PSObject.Properties['Providers']
                $providersRead = ($null -ne $providersProperty -and $null -ne $providersProperty.Value)
                $judgedAuth = 0

                if ($null -ne $wantWindows -and $null -ne $haveWindows) {
                    $judgedAuth++
                    if ($wantWindows -and -not $haveWindows) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'fail' -ServerName $srv.Name -Site $site.Name -Lead 'Windows authentication is off in IIS, and SharePoint needs it for this zone' }
                    elseif ($haveWindows -and -not $wantWindows) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Windows authentication is on in IIS, and SharePoint has none for this zone' }
                }
                if ($null -ne $wantBasic -and $null -ne $haveBasic) {
                    $judgedAuth++
                    if ($haveBasic -and -not $wantBasic) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Basic authentication is on in IIS, and SharePoint has none for this zone (the credentials are sent in clear text without SSL)' }
                    elseif ($wantBasic -and -not $haveBasic) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Basic authentication is off in IIS, and SharePoint expects it for this zone' }
                }
                if ($null -ne $haveAnonymous -and $null -ne $wantClaims) {
                    if ($wantClaims) {
                        $judgedAuth++
                        if (-not $haveAnonymous) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Anonymous authentication is off in IIS, and a claims zone of SharePoint has it on (SharePoint turns it on in IIS for a claims zone, whether it allows anonymous access or not)' }
                    }
                    elseif ($null -ne $wantAnonymous) {
                        $judgedAuth++
                        if ($haveAnonymous -and -not $wantAnonymous) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Anonymous authentication is on in IIS, and SharePoint does not allow anonymous access to this zone' }
                        elseif ($wantAnonymous -and -not $haveAnonymous) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'Anonymous authentication is off in IIS, and SharePoint allows anonymous access to this zone' }
                    }
                }
                if ($wantWindows -and $haveWindows -and $null -ne $wantNtlmOnly -and $providersRead) {
                    $judgedAuth++
                    $wantProviders = if ($wantNtlmOnly) { @('NTLM') } else { @('Negotiate', 'NTLM') }
                    $differs = (@($haveProviders | Where-Object -FilterScript { $wantProviders -notcontains $_ }).Count -gt 0) -or (@($wantProviders | Where-Object -FilterScript { $haveProviders -notcontains $_ }).Count -gt 0)
                    if ($differs) { Add-Finding -Check 'AuthenticationMismatch' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "$(if ($haveProviders.Count -gt 0) { "The Windows providers are $(Join-NameList -Name $haveProviders) in IIS" } else { 'IIS has no Windows providers' }), and SharePoint expects $(Join-NameList -Name $wantProviders) ($(if ($wantNtlmOnly) { 'NTLM only' } else { 'Kerberos allowed' }))" }
                }
                if ($judgedAuth -gt 0) {
                    $parts = New-Object -TypeName System.Collections.ArrayList
                    if ($haveWindows) { [void]$parts.Add($(if ($haveProviders.Count -gt 0) { "Windows with $(@($haveProviders) -join '/')" } else { 'Windows' })) }
                    if ($haveBasic) { [void]$parts.Add('Basic') }
                    if ($haveAnonymous) { [void]$parts.Add('anonymous') }
                    if ($parts.Count -eq 0) { [void]$parts.Add('none') }
                    [void]$statements[$label].Add("its authentication ($(@($parts) -join ', ')) is the one of the zone")
                }
            }

            # The certificate of each secure binding covers the host names that it serves (the host header, or else the https URLs of
            # the zone on the port of the binding)
            if ($disabled -notcontains 'CertificateCoverage' -and $null -ne $srv.Certificates) {
                $httpsUrls = @($want.Urls | Where-Object -FilterScript { $_.Scheme -eq 'https' })
                $coveredNames = New-Object -TypeName System.Collections.ArrayList
                $coveringCertificates = @{}
                foreach ($binding in @($site.Bindings | Where-Object -FilterScript { $_.Protocol -eq 'https' -and $_.Thumbprint.Length -gt 0 })) {
                    $certificate = @($srv.Certificates | Where-Object -FilterScript { $_.Thumbprint -eq $binding.Thumbprint -and $_.Store -ieq $binding.Store })[0]
                    if ($null -eq $certificate -or $null -eq $certificate.Found) { continue }
                    if (-not $certificate.Found) {
                        $storeText = "the store $($binding.Store)"
                        Add-Finding -Check 'CertificateCoverage' -Severity 'fail' -ServerName $srv.Name -Site $site.Name -Lead "The certificate $($binding.Thumbprint) of the binding is not in $storeText of the server" -Binding @(Copy-Binding -Binding $binding)
                        continue
                    }
                    # A binding with no host header serves the https URLs of its port, except the hosts that another binding of the site serves
                    # by name on that port (SNI sends them there, with their own certificate)
                    if ($binding.HostHeader.Length -gt 0) { $names = @($binding.HostHeader) }
                    else {
                        $named = @($site.Bindings | Where-Object -FilterScript { $_.Protocol -eq 'https' -and $_.Port -eq $binding.Port -and $_.HostHeader.Length -gt 0 } | ForEach-Object -Process { $_.HostHeader })
                        $names = @($httpsUrls | Where-Object -FilterScript { $_.Port -eq $binding.Port } | ForEach-Object -Process { $_.Host } | Select-Object -Unique | Where-Object -FilterScript { $named -notcontains $_ })
                    }
                    $names = @($names | Where-Object -FilterScript { -not (Test-IpName -Name $_) })
                    if ($names.Count -eq 0) { continue }
                    $uncovered = @($names | Where-Object -FilterScript { -not (Test-NameCovered -Name $_ -Pattern $certificate.Names) })
                    if ($uncovered.Count -gt 0) {
                        $subjectText = if ($certificate.Subject.Length -gt 0) { " ($($certificate.Subject))" } else { '' }
                        Add-Finding -Check 'CertificateCoverage' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead "The certificate$subjectText does not cover $(Join-NameList -Name $uncovered), served by the binding" -Binding @(Copy-Binding -Binding $binding)
                        continue
                    }
                    foreach ($name in $names) { if ($coveredNames -notcontains $name) { [void]$coveredNames.Add($name) } }
                    $coveringCertificates[$certificate.Thumbprint + '|' + $certificate.Store] = $true
                }
                if ($coveredNames.Count -gt 0) {
                    $verb = if ($coveringCertificates.Count -gt 1) { 'its certificates cover' } else { 'its certificate covers' }
                    $noun = if ($coveredNames.Count -gt 1) { 'the host names' } else { 'the host name' }
                    [void]$statements[$label].Add("$verb $noun $(Join-NameList -Name $coveredNames)")
                }
            }

            # A URL of the alternate access mappings of the zone that no binding of the site serves; a binding that SharePoint expects and
            # that is missing is already a MissingBinding, which is not said twice
            if ($disabled -notcontains 'UrlNotBound' -and $want.Urls.Count -gt 0) {
                $unbound = New-Object -TypeName System.Collections.ArrayList
                foreach ($url in $want.Urls) {
                    $served = @($site.Bindings | Where-Object -FilterScript { $_.Protocol -eq $url.Scheme -and $_.Port -eq $url.Port -and ($_.HostHeader.Length -eq 0 -or $_.HostHeader -ieq $url.Host) }).Count -gt 0
                    if ($served) { continue }
                    $reportedMissing = ($disabled -notcontains 'MissingBinding') -and (@($missingFull | Where-Object -FilterScript { $_.Protocol -eq $url.Scheme -and $_.Port -eq $url.Port -and ($_.HostHeader.Length -eq 0 -or $_.HostHeader -ieq $url.Host) }).Count -gt 0)
                    if ($reportedMissing) { continue }
                    $key = Get-SPSIisBindingKey -Ip '' -Port $url.Port -HostName $url.Host
                    if (@($unbound | Where-Object -FilterScript { $_.Text -eq "$($url.Scheme) $key" }).Count -gt 0) { continue }
                    [void]$unbound.Add([PSCustomObject]@{ Protocol = $url.Scheme; Key = $key; Text = "$($url.Scheme) $key"; Note = "for the URL $($url.Url)" })
                }
                if ($unbound.Count -gt 0) { Add-Finding -Check 'UrlNotBound' -Severity 'warn' -ServerName $srv.Name -Site $site.Name -Lead 'A URL of the alternate access mappings of the zone is not served by any binding of the site' -Binding @($unbound) }
                else { [void]$statements[$label].Add('every URL of the zone is served by a binding') }
            }

            # What the collectors could not read: the checks that need it were not done for this site. The certificates are those of the
            # server, and only a site with a secure binding that has one needs them
            $unreadHere = New-Object -TypeName System.Collections.ArrayList
            foreach ($entry in @($want.Unread) + @($site.Unread)) { [void]$unreadHere.Add($entry) }
            $securedSite = @($site.Bindings | Where-Object -FilterScript { $_.Protocol -eq 'https' -and $_.Thumbprint.Length -gt 0 }).Count -gt 0
            foreach ($entry in @($srv.Unread | Where-Object -FilterScript { $_.Component -ieq 'Certificates' })) { if ($securedSite) { [void]$unreadHere.Add($entry) } }
            Add-NotChecked -ServerName $srv.Name -Site $site.Name -Unread @($unreadHere) -Scope 'site'
        }

        Add-NotChecked -ServerName $srv.Name -Site '' -Unread @($srv.Unread | Where-Object -FilterScript { $_.Component -ieq 'Loopback' }) -Scope 'server'
        Add-NotChecked -ServerName $srv.Name -Site '' -Unread @($srv.Unread | Where-Object -FilterScript { $_.Component -ieq 'ConfigurationHistory' }) -Scope 'server'

        # The host names of the farm that resolve to this server: a call through one of them from the server is refused (401) unless
        # it is in BackConnectionHostNames or the loopback check is off. A name that could not be resolved is never judged
        if ($disabled -notcontains 'LoopbackCheck' -and $null -ne $srv.Loopback) {
            $local = @($srv.Loopback.Hosts | Where-Object -FilterScript { $_.Resolves -eq $true } | ForEach-Object -Process { $_.Name } | Select-Object -Unique)
            if ($local.Count -gt 0) {
                $notListed = @($local | Where-Object -FilterScript { $srv.Loopback.BackConnection -notcontains $_ })
                if ($srv.Loopback.Disabled) { $loopbackFine[$srv.Name.Trim().ToLowerInvariant()] = 'No host name of the farm that resolves to this server needs BackConnectionHostNames (DisableLoopbackCheck is 1)' }
                elseif ($notListed.Count -gt 0) {
                    $lead = if ($notListed.Count -gt 1) { "The host names $(Join-NameList -Name $notListed) resolve to this server and are not in BackConnectionHostNames" } else { "The host name $($notListed[0]) resolves to this server and is not in BackConnectionHostNames" }
                    Add-Finding -Check 'LoopbackCheck' -Severity 'warn' -ServerName $srv.Name -Site '' -Lead "$lead, and DisableLoopbackCheck is not 1: a call through it from this server that uses NTLM is refused with a 401"
                }
                else { $loopbackFine[$srv.Name.Trim().ToLowerInvariant()] = "No host name of the farm that resolves to this server needs BackConnectionHostNames (the host $(if ($local.Count -gt 1) { 'names' } else { 'name' }) $(Join-NameList -Name $local) $(if ($local.Count -gt 1) { 'are' } else { 'is' }) in BackConnectionHostNames)" }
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
    # The history that could not be read says nothing about the loopback of the server: it keeps the Verified row of the server
    foreach ($finding in $findings) {
        if ($finding.Check -eq 'NotChecked' -and $finding.Subject -eq 'ConfigurationHistory') { continue }
        $flagged["$($finding.Server)".Trim().ToLowerInvariant() + '|' + "$($finding.Site)".Trim().ToLowerInvariant()] = $true
    }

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
            if ($statements.ContainsKey($label)) { foreach ($statement in $statements[$label]) { [void]$said.Add($statement) } }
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
        # The loopback of the server is its own row with no site; a finding of the server, even one that an exception drops, takes it away
        $serverLabel = $srv.Name.Trim().ToLowerInvariant()
        if ($loopbackFine.ContainsKey($serverLabel) -and -not $flagged.ContainsKey($serverLabel + '|') -and -not $verifiedSeen.ContainsKey($serverLabel + '|')) {
            $verifiedSeen[$serverLabel + '|'] = $true
            [void]$verified.Add([PSCustomObject][ordered]@{
                    Farm           = $Farm
                    Server         = $srv.Name
                    Check          = 'Verified'
                    Site           = ''
                    Detail         = ($loopbackFine[$serverLabel] + '.')
                    Recommendation = ''
                    IsInfo         = $true
                })
        }
    }

    # The exceptions: by site, by server, and by binding (which takes the binding out of the row)
    $kept = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        # What could not be read is not a deliberate difference: no exception drops it
        if ($finding.Check -eq 'NotChecked') { [void]$kept.Add($finding); continue }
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

    # When did it change: the findings about a value of IIS that is left after the exceptions are dated from the history of the server.
    # A version is the content of applicationHost.config as it was written at its Time; the last one is the live configuration
    # The copy is made some time after the change (IIS looks for one every 2 minutes by default) and its Time is the last write before it, so
    # the date of a change is said 'about'; the lower bounds ('at least', 'kept since') are true as written
    function Format-HistoryTime {
        param([System.DateTime]$Time)
        return $Time.ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    function Get-HistorySite {
        param($Version, [string]$Name)
        return @($Version.Sites | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $Name })[0]
    }
    function Get-HistoryPool {
        param($Version, [string]$Name)
        return @($Version.Pools | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $Name })[0]
    }
    # The smallest index from which the state holds in every version up to the last; -1 when it does not hold in the last one
    function Get-HoldsSince {
        param($Versions, [scriptblock]$Holds)
        $end = @($Versions).Count - 1
        if (-not (& $Holds $Versions[$end])) { return -1 }
        $start = $end
        while ($start -gt 0 -and (& $Holds $Versions[$start - 1])) { $start-- }
        return $start
    }
    # The index of the last version in which the state holds; -1 when it holds in none
    function Get-LastHolding {
        param($Versions, [scriptblock]$Holds)
        for ($index = @($Versions).Count - 1; $index -ge 0; $index--) {
            if (& $Holds $Versions[$index]) { return $index }
        }
        return -1
    }
    function Add-HistoryDate {
        param($Finding, $Versions, $Pool, $Identity)
        $versionList = @($Versions)
        $count = $versionList.Count
        $lastIndex = $count - 1
        $siteName = $Finding.Site
        $oldest = Format-HistoryTime -Time $versionList[0].Time
        if ($null -eq (Get-HistorySite -Version $versionList[$lastIndex] -Name $siteName) -and $Finding.Check -ne 'MissingSite') { return }
        switch ($Finding.Check) {
            'UnknownBinding' {
                foreach ($binding in @($Finding.Binding)) {
                    $bindingText = $binding.Text
                    $since = Get-HoldsSince -Versions $versionList -Holds { param($version) $found = Get-HistorySite -Version $version -Name $siteName; return (($null -ne $found) -and (@($found.Bindings) -contains $bindingText)) }
                    if ($since -lt 0) { continue }
                    $note = if ($since -eq 0) { "there since at least $oldest" } else { "added about $(Format-HistoryTime -Time $versionList[$since].Time)" }
                    $binding.Note = if ($binding.Note) { "$($binding.Note); $note" } else { $note }
                }
            }
            'MissingBinding' {
                foreach ($binding in @($Finding.Binding)) {
                    $bindingText = $binding.Text
                    $last = Get-LastHolding -Versions $versionList -Holds { param($version) $found = Get-HistorySite -Version $version -Name $siteName; return (($null -ne $found) -and (@($found.Bindings) -contains $bindingText)) }
                    if ($last -eq $lastIndex) { continue }
                    $note = if ($last -lt 0) { "not in any of the $count IIS configurations kept since $oldest" } else { "removed about $(Format-HistoryTime -Time $versionList[$last + 1].Time)" }
                    $binding.Note = if ($binding.Note) { "$($binding.Note); $note" } else { $note }
                }
            }
            'PoolMismatch' {
                $poolName = $Pool
                if ($poolName.Length -eq 0) { return }
                $since = Get-HoldsSince -Versions $versionList -Holds { param($version) $found = Get-HistorySite -Version $version -Name $siteName; return (($null -ne $found) -and (Test-SameName -Left $found.Pool -Right $poolName)) }
                if ($since -lt 0) { return }
                if ($since -eq 0) { $Finding.Since = "The pool has been '$poolName' since at least $oldest." }
                else {
                    $before = Get-HistorySite -Version $versionList[$since - 1] -Name $siteName
                    $beforeText = if ($null -ne $before) { " (before: '$($before.Pool)')" } else { '' }
                    $Finding.Since = "The pool has been '$poolName' since about $(Format-HistoryTime -Time $versionList[$since].Time)$beforeText."
                }
            }
            'MissingSite' {
                if ($null -ne (Get-HistorySite -Version $versionList[$lastIndex] -Name $siteName)) { return }
                $last = Get-LastHolding -Versions $versionList -Holds { param($version) return ($null -ne (Get-HistorySite -Version $version -Name $siteName)) }
                if ($last -lt 0) { $Finding.Since = "The site is in none of the $count IIS configurations kept since $oldest." }
                else { $Finding.Since = "The site was removed about $(Format-HistoryTime -Time $versionList[$last + 1].Time) (it was there at $(Format-HistoryTime -Time $versionList[$last].Time))." }
            }
            'UnexpectedSite' {
                $since = Get-HoldsSince -Versions $versionList -Holds { param($version) return ($null -ne (Get-HistorySite -Version $version -Name $siteName)) }
                if ($since -lt 0) { return }
                $Finding.Since = if ($since -eq 0) { "The site has been in IIS since at least $oldest." } else { "The site has been in IIS since about $(Format-HistoryTime -Time $versionList[$since].Time)." }
            }
            'PoolIdentity' {
                $poolName = $Pool
                if ($poolName.Length -eq 0) { return }
                $now = Get-HistoryPool -Version $versionList[$lastIndex] -Name $poolName
                if ($null -eq $now) { return }
                # The identity that IIS has now must be the one that the live configuration holds, or the dates are about another one
                $shownType = "$(Get-Fact -Object $Identity -Name 'Type')".Trim()
                $shownUser = "$(Get-Fact -Object $Identity -Name 'User')".Trim()
                if ($shownType.Length -gt 0 -and $shownType -ine $now.Type) { return }
                if ($shownUser.Length -gt 0 -and $shownUser -ine $now.User) { return }
                $identity = $now.Identity
                $since = Get-HoldsSince -Versions $versionList -Holds { param($version) $found = Get-HistoryPool -Version $version -Name $poolName; return (($null -ne $found) -and $found.Identity -ceq $identity) }
                if ($since -lt 0) { return }
                if ($since -eq 0) { $Finding.Since = "The identity of the pool has been '$($now.Text)' since at least $oldest." }
                else {
                    $before = Get-HistoryPool -Version $versionList[$since - 1] -Name $poolName
                    $beforeText = if ($null -ne $before) { " (before: '$($before.Text)')" } else { '' }
                    $Finding.Since = "The identity of the pool has been '$($now.Text)' since about $(Format-HistoryTime -Time $versionList[$since].Time)$beforeText."
                }
            }
        }
    }
    if ($disabled -notcontains 'ConfigurationHistory') {
        $dated = @('UnknownBinding', 'MissingBinding', 'PoolMismatch', 'MissingSite', 'UnexpectedSite', 'PoolIdentity')
        $skipDates = @($exceptions | Where-Object -FilterScript { $_.Check -ieq 'ConfigurationHistory' })
        foreach ($finding in $kept) {
            if ($dated -notcontains $finding.Check) { continue }
            $owner = @($servers | Where-Object -FilterScript { $_.Name -eq $finding.Server })[0]
            if ($null -eq $owner -or $null -eq $owner.History) { continue }
            $excepted = $false
            foreach ($exception in $skipDates) {
                if ($exception.Site.Length -gt 0 -and -not (Test-SameName -Left $exception.Site -Right $finding.Site)) { continue }
                if ($exception.Server.Length -gt 0 -and -not (Test-SameName -Left $exception.Server -Right ($finding.Server -split '\.')[0])) { continue }
                $excepted = $true
                break
            }
            if ($excepted) { continue }
            $currentSite = @($owner.Sites | Where-Object -FilterScript { Test-SameName -Left $_.Name -Right $finding.Site })[0]
            $currentPool = if ($null -ne $currentSite) { $currentSite.Pool } else { '' }
            $currentIdentity = if ($null -ne $currentSite) { $currentSite.PoolIdentity } else { $null }
            Add-HistoryDate -Finding $finding -Versions $owner.History.Versions -Pool $currentPool -Identity $currentIdentity
        }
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
            'PoolIdentity' { return 'IIS gets the identity of a pool from SharePoint: one changed in IIS is reset the next time the site is provisioned. Find out who changed it, then provision the site again (run the SharePoint Products Configuration Wizard on this server) or change the account of the web application in SharePoint (Central Administration, Configure service accounts). If it is deliberate, list it in IisDrift.Exceptions. SPSWeather only compares the names of the accounts: it never changes IIS and never reads or prints a password.' }
            'AuthenticationMismatch' {
                if ($Finding.Severity -eq 'fail') { return 'SharePoint needs Windows authentication for this zone and IIS has it off: users cannot sign in. Do not repair it in IIS, which gets its settings from SharePoint: provision the site again (run the SharePoint Products Configuration Wizard on this server) or change the authentication provider of the zone in SharePoint. If it is deliberate, list it in IisDrift.Exceptions. SPSWeather never changes IIS and never prints a secret.' }
                return 'The authentication of the IIS site is not the one SharePoint holds for the zone, which usually means a manual change in IIS (Basic on in IIS is the one that matters: it exposes credentials). Restore it from SharePoint (authentication provider of the zone, then provision the site again) rather than in IIS. If it is deliberate, list it in IisDrift.Exceptions. SPSWeather never changes IIS and never prints a secret.'
            }
            'CertificateCoverage' {
                if ($Finding.Severity -eq 'fail') { return 'The binding uses a certificate that is not in the certificate store of this server, so the TLS handshake fails. Import the certificate with its private key into that store on this server, or bind a certificate that is there (the same one on every server). SPSWeather never changes IIS and never prints a key.' }
                return 'The certificate of the binding does not cover the host name that the binding serves: browsers warn, and crawls and service calls fail. Bind a certificate that has the host name in its subject alternative names (a wildcard covers one label only, and not the domain itself), the same one on every server, or change the host header or the public URL. If it is deliberate, list the binding in IisDrift.Exceptions (Check CertificateCoverage, with Binding). SPSWeather never changes IIS and never prints a key.'
            }
            'UrlNotBound' { return 'A URL of the alternate access mappings of the zone is not served by any binding of the site on this server: a request to it does not reach the site. Add the URL in the alternate access mappings of SharePoint, or change the public URL or the host header of the zone, so that SharePoint writes the binding to IIS. A load balancer that offloads SSL or maps ports makes a URL legitimately unbound: then list the binding in IisDrift.Exceptions (Check UrlNotBound, with Binding). SPSWeather never changes IIS and never prints a secret.' }
            'LoopbackCheck' { return 'Windows refuses (401) a call from a server to a name that resolves to itself when the call uses NTLM, which is the usual cause of a failed crawl or health call. Add the host names to BackConnectionHostNames (a multi-string value in HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0) on this server and restart the IISAdmin service, or, less strictly, set DisableLoopbackCheck to 1 (HKLM\SYSTEM\CurrentControlSet\Control\Lsa) and restart the server. If it is deliberate, list it in IisDrift.Exceptions. SPSWeather never changes the registry and never prints a secret.' }
            'NotChecked' {
                if ($Finding.Subject -eq 'ConfigurationHistory') { return 'This is not a finding about IIS: SPSWeather could not read the IIS configuration history of this server, so the dates of the changes were not added to the findings. Check that the account of the run can read %SystemDrive%\inetpub\history on that server (a local administrator of the server can) and that the server answers over CredSSP. The dates are added again at the next run. SPSWeather never changes IIS and never prints a secret.' }
                return 'This is not a finding about IIS: SPSWeather could not read what these checks need, so they were not done here. Check that the account of the run can read it (a farm administrator and a local administrator of the server can) and that the server answers over CredSSP. The checks are done again at the next run. SPSWeather never changes IIS and never prints a secret.'
            }
            default { return 'Changing a certificate is not a drift by itself: check that the certificate of this binding is valid, not expired and covers the public URL, then bind the same certificate on every server, or renew it everywhere.' }
        }
    }

    # What is left after the exceptions is one row for each check, server and site, which is how the cockpit tells an item from
    # another: a site that is ambiguous for two reasons keeps both in its Detail, with the highest severity that is left
    $merged = [ordered]@{}
    $sequence = 0
    foreach ($finding in $kept) {
        $detail = $finding.Lead
        if ($finding.HasBinding) {
            $shown = @($finding.Binding | ForEach-Object -Process { if ($_.Note) { "$($_.Text) ($($_.Note))" } else { $_.Text } })
            $detail = "$($finding.Lead): $($shown -join '; ')"
        }
        if ($finding.Since.Length -gt 0) { $detail = "$detail. $($finding.Since)" }
        $identity = "$($finding.Check)|$($finding.Server)|$($finding.Site)"
        if (-not $merged.Contains($identity)) { $merged[$identity] = New-Object -TypeName System.Collections.ArrayList }
        [void]$merged[$identity].Add([PSCustomObject]@{ Finding = $finding; Detail = $detail; Sequence = $sequence })
        $sequence++
    }
    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($group in $merged.Values) {
        $ordered = @($group | Sort-Object -Property @{ Expression = { if ($_.Finding.Severity -eq 'fail') { 0 } else { 1 } } }, @{ Expression = { $_.Sequence } })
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
