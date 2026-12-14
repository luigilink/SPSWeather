function Get-SPSIisDriftFact {
    <#
        .SYNOPSIS
        Reads, once, what SharePoint expects of its IIS sites and which servers should host them.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSIisDriftRow).
        Expected has one entry for each IIS site of each zone of each web application, Central Administration included: the name of
        the site (the ServerComment of its IIS settings), its kind (WebApplication or CentralAdministration), the application pool of
        the web application and the bindings that SharePoint holds (the normal ones as http, the secure ones as https; an empty address,
        because SharePoint binds the site to all of them). Server has, for each server of the farm, whether the service instance
        Microsoft SharePoint Foundation Web Application is online on it and whether the one of Central Administration is: the MinRole
        rule does not look at the name of the role, which the Custom role makes meaningless. The instances are told apart by their
        service, not by their name, which a language pack translates.

        Each entry also has the zone, the account that SharePoint holds for the application pool of the web application (its name only,
        never its password), the authentication of the zone and the URLs of the alternate access mappings of that zone. Each of these is
        read on its own: one that cannot be read is '' (the account) or $null (the authentication and the URLs), which the judge takes as
        not read, and never stops the others. The SID of the account is resolved here (PoolAccountSid, '' when it cannot be). Unread
        is an array, empty when everything was read, that says which component could not be read (PoolAccount, PoolAccountSid,
        Authentication, Urls) and why when there is a message. A failure to read anything is returned as an Error text, never thrown.

        .PARAMETER Server
        FQDN of the farm entry point, where the read runs once.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the result.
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
        [System.String]
        $Farm = 'SPS'
    )

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ Farm = $Farm } `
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
        try {
            # The cmdlets of SharePoint report many failures as non-terminating errors: every read stops on the first, so that an incomplete read
            # is an Error and never a farm with no server that hosts a site
            $ErrorActionPreference = 'Stop'
            $webServiceId = $null
            $adminServiceId = $null
            try {
                $webServiceId = [Microsoft.SharePoint.Administration.SPWebService]::ContentService.Id
                $adminServiceId = [Microsoft.SharePoint.Administration.SPWebService]::AdministrationService.Id
            }
            catch { $webServiceId = $null; $adminServiceId = $null }

            $servers = New-Object -TypeName System.Collections.ArrayList
            foreach ($spServer in @(Get-SPServer -ErrorAction Stop | Where-Object -FilterScript { $_.Role -ne 'Invalid' })) {
                $web = $false
                $admin = $false
                foreach ($instance in @(Get-SPServiceInstance -Server $spServer -ErrorAction Stop | Where-Object -FilterScript { $null -ne $_ -and $_.GetType().Name -eq 'SPWebServiceInstance' -and "$($_.Status)" -eq 'Online' })) {
                    $isAdmin = $false
                    $isWeb = $false
                    if ($null -ne $adminServiceId -and $null -ne $instance.Service) {
                        $isAdmin = ($instance.Service.Id -eq $adminServiceId)
                        $isWeb = ($instance.Service.Id -eq $webServiceId)
                    }
                    else {
                        $isAdmin = ("$($instance.TypeName)" -eq 'Central Administration')
                        $isWeb = ("$($instance.TypeName)" -eq 'Microsoft SharePoint Foundation Web Application')
                    }
                    if ($isAdmin) { $admin = $true }
                    if ($isWeb) { $web = $true }
                }
                [void]$servers.Add([PSCustomObject]@{
                        Name                        = "$($spServer.Name)"
                        WebApplicationOnline        = $web
                        CentralAdministrationOnline = $admin
                    })
            }

            $expected = New-Object -TypeName System.Collections.ArrayList
            foreach ($webApplication in @(Get-SPWebApplication -IncludeCentralAdministration -ErrorAction Stop)) {
                $isAdministration = [System.Boolean]$webApplication.IsAdministrationWebApplication
                $pool = ''
                try { $pool = "$($webApplication.ApplicationPool.Name)" } catch { $pool = '' }
                # What could not be read is said in Unread, with the message of the error when there is one (PowerShell hands back $null for
                # a getter that throws: the reason is then empty)
                $poolAccount = ''
                $poolAccountReason = ''
                try { $poolAccount = "$($webApplication.ApplicationPool.Username)" } catch { $poolAccount = ''; $poolAccountReason = "$($_.Exception.Message)" }
                $poolAccountSid = ''
                $poolAccountSidReason = ''
                if ($poolAccount) {
                    try {
                        $poolAccountSid = "$(Get-SPSAccountSid -Account $poolAccount)"
                        if (-not $poolAccountSid) { throw 'no SID' }
                    }
                    catch { $poolAccountSid = ''; $poolAccountSidReason = "the account could not be resolved to a SID: $($_.Exception.Message)" }
                }
                foreach ($zone in @($webApplication.IisSettings.Keys)) {
                    $settings = $webApplication.IisSettings[$zone]
                    $siteName = "$($settings.ServerComment)"
                    if ([string]::IsNullOrWhiteSpace($siteName)) { continue }
                    $bindings = New-Object -TypeName System.Collections.ArrayList
                    foreach ($binding in @($settings.ServerBindings)) {
                        if ($null -eq $binding) { continue }
                        [void]$bindings.Add([PSCustomObject]@{ Protocol = 'http'; Ip = ''; Port = [System.Int32]$binding.Port; Host = "$($binding.HostHeader)"; Thumbprint = ''; SslFlags = 0 })
                    }
                    foreach ($binding in @($settings.SecureBindings)) {
                        if ($null -eq $binding) { continue }
                        [void]$bindings.Add([PSCustomObject]@{ Protocol = 'https'; Ip = ''; Port = [System.Int32]$binding.Port; Host = "$($binding.HostHeader)"; Thumbprint = ''; SslFlags = 0 })
                    }
                    # PowerShell hands back $null for a property that does not exist and for a getter that throws: for a setting that is
                    # always a boolean, that is a read that failed, never a false
                    $unread = New-Object -TypeName System.Collections.ArrayList
                    if (-not $poolAccount) { [void]$unread.Add([PSCustomObject]@{ Component = 'PoolAccount'; Reason = $poolAccountReason }) }
                    elseif (-not $poolAccountSid) { [void]$unread.Add([PSCustomObject]@{ Component = 'PoolAccountSid'; Reason = $poolAccountSidReason }) }
                    $authentication = $null
                    try {
                        $flag = {
                            param($Name)
                            $value = $settings.$Name
                            if ($null -eq $value) { throw [System.InvalidOperationException]::new('') }
                            [System.Boolean]$value
                        }
                        $windows = (& $flag 'UseWindowsIntegratedAuthentication')
                        if ($null -ne $settings.PSObject.Properties['UseWindowsClaimsAuthenticationProvider']) {
                            $claimsWindows = (& $flag 'UseWindowsClaimsAuthenticationProvider')
                            $windows = ($windows -or $claimsWindows)
                        }
                        $authentication = [PSCustomObject]@{
                            Windows   = [System.Boolean]$windows
                            Anonymous = (& $flag 'AllowAnonymous')
                            Basic     = (& $flag 'UseBasicAuthentication')
                            Claims    = (& $flag 'UseClaimsAuthentication')
                            NtlmOnly  = (& $flag 'DisableKerberos')
                        }
                    }
                    catch { $authentication = $null; [void]$unread.Add([PSCustomObject]@{ Component = 'Authentication'; Reason = "$($_.Exception.Message)" }) }
                    $urls = $null
                    try {
                        $mappings = $webApplication.AlternateUrls
                        if ($null -eq $mappings) { throw [System.InvalidOperationException]::new('') }
                        $list = New-Object -TypeName System.Collections.ArrayList
                        foreach ($mapping in @($mappings | Where-Object -FilterScript { $null -ne $_ -and "$($_.UrlZone)" -eq "$zone" })) {
                            if ($null -eq $mapping.IncomingUrl -or $null -eq $mapping.PublicUrl) { throw [System.InvalidOperationException]::new('') }
                            foreach ($url in @("$($mapping.IncomingUrl)", "$($mapping.PublicUrl)")) {
                                $clean = $url.Trim().TrimEnd('/')
                                if ($clean -and -not (@($list | Where-Object -FilterScript { $_ -ieq $clean }).Count)) { [void]$list.Add($clean) }
                            }
                        }
                        $urls = [System.String[]]@($list)
                    }
                    catch { $urls = $null; [void]$unread.Add([PSCustomObject]@{ Component = 'Urls'; Reason = "$($_.Exception.Message)" }) }
                    [void]$expected.Add([PSCustomObject]@{
                            Name           = $siteName
                            Kind           = $(if ($isAdministration) { 'CentralAdministration' } else { 'WebApplication' })
                            Pool           = $pool
                            Bindings       = @($bindings)
                            Zone           = "$zone"
                            PoolAccount    = $poolAccount
                            PoolAccountSid = $poolAccountSid
                            Authentication = $authentication
                            Urls           = $urls
                            Unread         = @($unread)
                        })
                }
            }

            return [PSCustomObject]@{
                Farm     = "$($params.Farm)"
                Expected = @($expected)
                Server   = @($servers)
                Error    = ''
            }
        }
        catch {
            return [PSCustomObject]@{
                Farm     = "$($params.Farm)"
                Expected = @()
                Server   = @()
                Error    = "$($_.Exception.Message)"
            }
        }
    }
    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Expected'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; Expected = @(); Server = @(); Error = "$($read.Error)" }
    }
    return $read.Answer
}
