function Get-SPSIisSiteFact {
    <#
        .SYNOPSIS
        Reads the IIS sites of one server: their state, their application pool and its identity, their authentication and their HTTP and HTTPS bindings, with the certificates they use and the loopback check of the server.

        .DESCRIPTION
        One read-only remote call to the server (a direct session, so that there is no second hop). It gathers facts only, never a
        judgement (that is Get-SPSIisDriftRow). Each site comes with its name, its identifier, its state, its application pool and
        its bindings (protocol, address, port, host header, the thumbprint and the store of the certificate of a secure binding and its SSL
        flags). The other protocols of a site (net.tcp, net.pipe) are left out.

        What is read on top of the sites, each on its own and read-only, is $null when it cannot be read (never an error and never an
        empty value that would look fine): for each site the identity of its pool (the type and the user name, never the password) and its
        authentication (anonymous, Windows with its providers, basic; the providers are read even when Windows authentication is off, an
        empty collection is an empty array and one that cannot be read is $null); the SID of the user of a pool, resolved on the server; for the server the certificates that the secure bindings use (the
        subject and the DNS names of the subject alternative name, or the CN when there is none; Found is false when a certificate is not
        in its store) and the loopback check (DisableLoopbackCheck, BackConnectionHostNames and, for each host name asked, whether it
        resolves to this server). Unread, on each site and on the answer, is an array that is empty when everything was read and that says
        which part could not be read (Component) and why when there is a message (Reason). A failure to read the sites is thrown, so that the caller can tell a server that could not be read from
        one that has no site.

        .PARAMETER Server
        FQDN of the server to read.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER HostName
        The host names for which the loopback check is read: whether each of them resolves to the server. None when omitted.
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter()]
        [AllowNull()]
        [System.String[]]
        $HostName
    )

    # The block runs on the remote server, where nothing of this module exists: the host names go through the arguments
    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ HostName = @($HostName | Where-Object -FilterScript { -not [string]::IsNullOrWhiteSpace($_) }) } `
        -Server $Server `
        -ScriptBlock {
        $params = $args[0]
        # Resolving an account is a function that a test can replace: nothing of this module exists here
        if (-not (Get-Command -Name Get-SPSAccountSid -CommandType Function -ErrorAction SilentlyContinue)) {
            function Get-SPSAccountSid {
                param([System.String]$Account)
                [System.Security.Principal.NTAccount]::new($Account).Translate([System.Security.Principal.SecurityIdentifier]).Value
            }
        }
        $unreadServer = New-Object -TypeName System.Collections.ArrayList
        try {
            $ErrorActionPreference = 'Stop'
            if (-not (Get-Command -Name Get-Website -ErrorAction SilentlyContinue)) {
                Import-Module -Name WebAdministration -DisableNameChecking
            }
            # A value of the configuration is a boolean, or an attribute that holds it
            $toBoolean = {
                param($Value)
                if ($null -ne $Value -and $null -ne $Value.PSObject.Properties['Value'] -and $Value -isnot [System.ValueType] -and $Value -isnot [System.String]) { $Value = $Value.Value }
                if ($Value -is [System.Boolean]) { return $Value }
                if ("$Value" -ieq 'true') { return $true }
                if ("$Value" -ieq 'false') { return $false }
                throw "the value '$Value' is not a boolean"
            }
            $identityTypes = @('LocalSystem', 'LocalService', 'NetworkService', 'SpecificUser', 'ApplicationPoolIdentity')
            $sites = New-Object -TypeName System.Collections.ArrayList
            foreach ($site in @(Get-Website -ErrorAction Stop)) {
                $unread = New-Object -TypeName System.Collections.ArrayList
                $bindings = New-Object -TypeName System.Collections.ArrayList
                foreach ($binding in @($site.Bindings.Collection)) {
                    $protocol = "$($binding.protocol)".ToLowerInvariant()
                    if ($protocol -ne 'http' -and $protocol -ne 'https') { continue }
                    # address:port:host, where the address can be an IPv6 address in brackets and the host never has a colon
                    $match = [regex]::Match("$($binding.bindingInformation)", '^(?<ip>.*):(?<port>\d+):(?<host>[^:]*)$')
                    if (-not $match.Success) { continue }
                    $flags = 0
                    [void][int]::TryParse("$($binding.sslFlags)", [ref]$flags)
                    [void]$bindings.Add([PSCustomObject]@{
                            Protocol   = $protocol
                            Ip         = $match.Groups['ip'].Value
                            Port       = [System.Int32]$match.Groups['port'].Value
                            Host       = $match.Groups['host'].Value
                            Thumbprint = "$($binding.certificateHash)"
                            SslFlags   = $flags
                            Store      = $(if ($protocol -eq 'https') { "$($binding.certificateStoreName)" } else { '' })
                        })
                }

                # Only the type and the user name of the identity are read, never the password
                $poolIdentity = $null
                try {
                    $model = Get-ItemProperty -Path "IIS:\AppPools\$($site.applicationPool)" -Name processModel -ErrorAction Stop
                    if ($null -ne $model -and $null -ne $model.PSObject.Properties['processModel']) { $model = $model.processModel }
                    $type = "$($model.identityType)"
                    $number = 0
                    if ([int]::TryParse($type, [ref]$number) -and $number -ge 0 -and $number -lt $identityTypes.Count) { $type = $identityTypes[$number] }
                    if ([string]::IsNullOrEmpty($type)) { throw 'the identity type of the pool is empty' }
                    $user = ''
                    if ($type -eq 'SpecificUser') { $user = "$($model.userName)" }
                    $sid = ''
                    if ($user) {
                        try {
                            $sid = "$(Get-SPSAccountSid -Account $user)"
                            if (-not $sid) { throw 'no SID' }
                        }
                        catch { $sid = ''; [void]$unread.Add([PSCustomObject]@{ Component = 'PoolIdentitySid'; Reason = "the account could not be resolved to a SID: $($_.Exception.Message)" }) }
                    }
                    $poolIdentity = [PSCustomObject]@{ Type = $type; User = $user; Sid = $sid }
                }
                catch { $poolIdentity = $null; [void]$unread.Add([PSCustomObject]@{ Component = 'PoolIdentity'; Reason = "$($_.Exception.Message)" }) }

                $authentication = $null
                try {
                    $path = "IIS:\Sites\$($site.Name)"
                    $filter = 'system.webServer/security/authentication/'
                    $anonymous = [System.Boolean](& $toBoolean (Get-WebConfigurationProperty -PSPath $path -Filter "$($filter)anonymousAuthentication" -Name enabled -ErrorAction Stop))
                    $windows = [System.Boolean](& $toBoolean (Get-WebConfigurationProperty -PSPath $path -Filter "$($filter)windowsAuthentication" -Name enabled -ErrorAction Stop))
                    $basic = [System.Boolean](& $toBoolean (Get-WebConfigurationProperty -PSPath $path -Filter "$($filter)basicAuthentication" -Name enabled -ErrorAction Stop))
                    # The providers are read whatever the state of Windows authentication: a collection that is read and empty is data
                    # (IIS lets it be cleared), one that cannot be read is $null
                    $providers = $null
                    try {
                        $list = New-Object -TypeName System.Collections.ArrayList
                        $collection = Get-WebConfigurationProperty -PSPath $path -Filter "$($filter)windowsAuthentication/providers" -Name Collection -ErrorAction Stop
                        foreach ($provider in @($collection)) {
                            if ($null -eq $provider) { continue }
                            $value = if ($null -ne $provider.PSObject.Properties['Value']) { "$($provider.Value)" } else { "$provider" }
                            if (-not [string]::IsNullOrWhiteSpace($value)) { [void]$list.Add($value.Trim()) }
                        }
                        $providers = [System.String[]]@($list)
                    }
                    catch { $providers = $null; [void]$unread.Add([PSCustomObject]@{ Component = 'AuthenticationProviders'; Reason = "$($_.Exception.Message)" }) }
                    $authentication = [PSCustomObject]@{ Anonymous = $anonymous; Windows = $windows; Basic = $basic; Providers = $providers }
                }
                catch { $authentication = $null; [void]$unread.Add([PSCustomObject]@{ Component = 'Authentication'; Reason = "$($_.Exception.Message)" }) }

                [void]$sites.Add([PSCustomObject]@{
                        Name           = "$($site.Name)"
                        Id             = "$($site.Id)"
                        State          = "$($site.State)"
                        Pool           = "$($site.applicationPool)"
                        Bindings       = @($bindings)
                        PoolIdentity   = $poolIdentity
                        Authentication = $authentication
                        Unread         = @($unread)
                    })
            }

            # The certificates of the secure bindings, looked up in the store that the binding names. A store that cannot be read
            # makes the whole list $null: a certificate is never said missing because a store could not be read.
            $certificates = $null
            try {
                $wanted = New-Object -TypeName System.Collections.ArrayList
                foreach ($site in $sites) {
                    foreach ($binding in @($site.Bindings)) {
                        if ($binding.Protocol -ne 'https' -or [string]::IsNullOrWhiteSpace($binding.Thumbprint)) { continue }
                        $thumbprint = $binding.Thumbprint.Trim().ToUpperInvariant()
                        $store = "$($binding.Store)"
                        if (-not (@($wanted | Where-Object -FilterScript { $_.Thumbprint -eq $thumbprint -and $_.Store -ieq $store }).Count)) {
                            [void]$wanted.Add([PSCustomObject]@{ Thumbprint = $thumbprint; Store = $store })
                        }
                    }
                }
                $stores = @{}
                $found = New-Object -TypeName System.Collections.ArrayList
                foreach ($item in $wanted) {
                    $storeName = if ([string]::IsNullOrWhiteSpace($item.Store)) { 'My' } else { $item.Store }
                    if (-not $stores.ContainsKey($storeName.ToLowerInvariant())) {
                        $content = @()
                        try { $content = @(Get-ChildItem -Path "Cert:\LocalMachine\$storeName" -ErrorAction Stop) }
                        catch {
                            # A store that does not exist holds no certificate
                            if ($_.Exception -isnot [System.Management.Automation.ItemNotFoundException]) { throw }
                        }
                        $stores[$storeName.ToLowerInvariant()] = $content
                    }
                    $certificate = @($stores[$storeName.ToLowerInvariant()] | Where-Object -FilterScript { $null -ne $_ -and "$($_.Thumbprint)" -ieq $item.Thumbprint })[0]
                    $subject = ''
                    $names = @()
                    if ($null -ne $certificate) {
                        $subject = "$($certificate.Subject)"
                        $names = @()
                        $hasSan = $false
                        foreach ($extension in @($certificate.Extensions | Where-Object -FilterScript { $null -ne $_ -and "$($_.Oid.Value)" -eq '2.5.29.17' })) {
                            $hasSan = $true
                            $dns = New-Object -TypeName System.Collections.ArrayList
                            $parsed = $false
                            # The DNS names (context tag 2) of the GeneralNames of the extension: the same on every version of .NET, whatever the language
                            try {
                                $raw = [System.Byte[]]$extension.RawData
                                $position = 0
                                if ($raw.Length -lt 2 -or $raw[0] -ne 0x30) { throw 'not a sequence' }
                                $length = [int]$raw[1]
                                $position = 2
                                if ($length -gt 0x80) {
                                    $count = $length - 0x80
                                    $length = 0
                                    for ($i = 0; $i -lt $count; $i++) { $length = ($length * 256) + [int]$raw[$position]; $position++ }
                                }
                                $end = [System.Math]::Min($position + $length, $raw.Length)
                                while ($position -lt $end) {
                                    $tag = [int]$raw[$position]
                                    $position++
                                    $size = [int]$raw[$position]
                                    $position++
                                    if ($size -gt 0x80) {
                                        $count = $size - 0x80
                                        $size = 0
                                        for ($i = 0; $i -lt $count; $i++) { $size = ($size * 256) + [int]$raw[$position]; $position++ }
                                    }
                                    if ($tag -eq 0x82) { [void]$dns.Add([System.Text.Encoding]::ASCII.GetString($raw, $position, $size)) }
                                    $position += $size
                                }
                                $parsed = $true
                            }
                            catch { $dns.Clear() }
                            if (-not $parsed) {
                                foreach ($line in @("$($extension.Format($true))" -split '\r?\n')) {
                                    if ($line -match '^\s*DNS[ -]Name=(?<name>.+?)\s*$') { [void]$dns.Add($Matches['name']) }
                                }
                            }
                            $names = @($names) + @($dns)
                        }
                        if (-not $hasSan -and "$subject" -match '(?:^|,\s*)CN=(?<cn>[^,]+)') { $names = @($Matches['cn'].Trim()) }
                    }
                    [void]$found.Add([PSCustomObject]@{
                            Thumbprint = $item.Thumbprint
                            Store      = $item.Store
                            Found      = ($null -ne $certificate)
                            Subject    = $subject
                            Names      = [System.String[]]@($names | Where-Object -FilterScript { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object -Process { "$_".Trim() })
                        })
                }
                $certificates = @($found)
            }
            catch { $certificates = $null; [void]$unreadServer.Add([PSCustomObject]@{ Component = 'Certificates'; Reason = "$($_.Exception.Message)" }) }

            # The loopback check: a value that is missing is a value that is not set, a key that cannot be read is a read that failed
            $loopback = $null
            try {
                $lsa = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction Stop
                $msv = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' -ErrorAction Stop
                $disable = $null
                if ($null -ne $lsa.PSObject.Properties['DisableLoopbackCheck'] -and $null -ne $lsa.DisableLoopbackCheck) { $disable = [System.Int32]$lsa.DisableLoopbackCheck }
                $backConnection = @()
                if ($null -ne $msv.PSObject.Properties['BackConnectionHostNames'] -and $null -ne $msv.BackConnectionHostNames) {
                    $backConnection = @(@($msv.BackConnectionHostNames) | Where-Object -FilterScript { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object -Process { "$_".Trim() })
                }

                $asked = New-Object -TypeName System.Collections.ArrayList
                foreach ($name in @($params.HostName)) {
                    $clean = "$name".Trim()
                    if ($clean -and -not (@($asked | Where-Object -FilterScript { $_ -ieq $clean }).Count)) { [void]$asked.Add($clean) }
                }
                $own = $null
                if ($asked.Count -gt 0) {
                    # The addresses of the server, loopback ones left aside: a name that resolves to a loopback address counts anyway
                    try {
                        $own = @(Get-NetIPAddress -ErrorAction Stop | ForEach-Object -Process { "$($_.IPAddress)" -replace '%.*$', '' })
                    }
                    catch {
                        try {
                            $own = @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | ForEach-Object -Process { $_.GetIPProperties().UnicastAddresses } | ForEach-Object -Process { "$($_.Address)" -replace '%.*$', '' })
                        }
                        catch { $own = $null }
                    }
                    # Resolving is a function that a test can replace: nothing of this module exists here
                    if (-not (Get-Command -Name Get-SPSHostAddress -CommandType Function -ErrorAction SilentlyContinue)) {
                        function Get-SPSHostAddress {
                            param([System.String]$Name)
                            @([System.Net.Dns]::GetHostAddresses($Name) | ForEach-Object -Process { $_.IPAddressToString })
                        }
                    }
                }
                $hostFact = New-Object -TypeName System.Collections.ArrayList
                foreach ($name in $asked) {
                    $resolves = $null
                    try {
                        $addresses = @(Get-SPSHostAddress -Name $name | ForEach-Object -Process { "$_" -replace '%.*$', '' } | Where-Object -FilterScript { $_ })
                        $resolves = $false
                        foreach ($address in $addresses) {
                            $parsed = $null
                            if ([System.Net.IPAddress]::TryParse($address, [ref]$parsed) -and [System.Net.IPAddress]::IsLoopback($parsed)) { $resolves = $true; continue }
                            if ($null -eq $own) { continue }
                            foreach ($mine in $own) {
                                $mineParsed = $null
                                if ([System.Net.IPAddress]::TryParse($mine, [ref]$mineParsed) -and $null -ne $parsed -and $mineParsed.Equals($parsed)) { $resolves = $true }
                            }
                        }
                        # Without the addresses of the server, an answer that is not a loopback one proves nothing
                        if ($null -eq $own -and -not $resolves) { $resolves = $null }
                    }
                    catch { $resolves = $null }
                    [void]$hostFact.Add([PSCustomObject]@{ Name = $name; ResolvesToServer = $resolves })
                }
                $loopback = [PSCustomObject]@{
                    DisableLoopbackCheck    = $disable
                    BackConnectionHostNames = [System.String[]]@($backConnection)
                    Hosts                   = @($hostFact)
                }
            }
            catch { $loopback = $null; [void]$unreadServer.Add([PSCustomObject]@{ Component = 'Loopback'; Reason = "$($_.Exception.Message)" }) }

            return [PSCustomObject]@{ Sites = @($sites); Error = ''; Certificates = $certificates; Loopback = $loopback; Unread = @($unreadServer) }
        }
        catch {
            return [PSCustomObject]@{ Sites = @(); Error = "$($_.Exception.Message)"; Certificates = $null; Loopback = $null; Unread = @() }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw, even when the block stops on an error: a
    # server whose IIS could not be read would then have no site. Only an answer that has the sites and no Error is a read.
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Sites'
    if (-not [string]::IsNullOrEmpty($read.Error)) { throw "the IIS sites of '$Server' could not be read: $($read.Error)" }
    return $read.Answer
}
