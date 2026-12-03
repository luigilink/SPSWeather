function Get-SPSOfficeOnlineFact {
    <#
        .SYNOPSIS
        Reads, once, what SharePoint holds about Office Online Server.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSOfficeOnlineRow):
        the WOPI bindings, grouped by Office Online Server and zone (Server, Zone, Count), the WOPI zone of the farm, whether OAuth is
        allowed over HTTP, the proof keys that SharePoint keeps for each Office Online Server (Server, Endpoint and the fingerprints of
        Current and Old), the web applications (Name, Claims) and, for each server of the farm, whether the service instance of the web
        application is online on it (the MinRole rule, not the name of the role).

        The proof keys are kept by an object that is not public (SPPersistedProofKeySet, reached through SPFileUrlRedirectManager): it is
        read by reflection. A key never leaves the server: only the SHA-256 of its text does. When the type is not found or cannot be read,
        ProofKeyError says so and the rest of the facts are still given; the check of the keys is then left out. A farm with no WOPI
        binding gives no more than the bindings. A failure to read anything else is returned as an Error text, never thrown.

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
        try {
            # The cmdlets of SharePoint report many failures as non-terminating errors: every read stops on the first, so that an incomplete
            # read is an Error and never a farm that has no binding
            $ErrorActionPreference = 'Stop'
            function Get-KeyPrint {
                param($Key)
                if ([string]::IsNullOrEmpty("$Key")) { return '' }
                $hash = [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes("$Key"))
                return ([System.BitConverter]::ToString($hash) -replace '-', '')
            }

            $groups = [ordered]@{}
            foreach ($binding in @(Get-SPWOPIBinding -ErrorAction Stop)) {
                if ($null -eq $binding) { continue }
                $name = "$($binding.ServerName)".Trim().ToLowerInvariant()
                $zone = "$($binding.WopiZone)".Trim()
                $key = "$name|$($zone.ToLowerInvariant())"
                if (-not $groups.Contains($key)) { $groups[$key] = [PSCustomObject]@{ Server = $name; Zone = $zone; Count = 0 } }
                $groups[$key].Count++
            }
            $fact = [ordered]@{ Farm = "$($params.Farm)"; Bindings = @($groups.Values); Zone = ''; AllowOAuthOverHttp = $null; ProofKey = @(); ProofKeyError = ''; WebApplications = @(); Server = @(); Error = '' }
            if ($groups.Count -eq 0) { return [PSCustomObject]$fact }

            $fact.Zone = "$(Get-SPWOPIZone -ErrorAction Stop)"
            $oauth = (Get-SPSecurityTokenServiceConfig -ErrorAction Stop).AllowOAuthOverHttp
            if ($null -ne $oauth) { $fact.AllowOAuthOverHttp = [System.Boolean]$oauth }

            $apps = New-Object -TypeName System.Collections.ArrayList
            foreach ($app in @(Get-SPWebApplication -ErrorAction Stop)) {
                [void]$apps.Add([PSCustomObject]@{ Name = "$($app.DisplayName)"; Claims = [System.Boolean]$app.UseClaimsAuthentication })
            }
            $fact.WebApplications = @($apps)

            $webServiceId = $null
            try { $webServiceId = [Microsoft.SharePoint.Administration.SPWebService]::ContentService.Id } catch { $webServiceId = $null }
            $servers = New-Object -TypeName System.Collections.ArrayList
            foreach ($spServer in @(Get-SPServer -ErrorAction Stop | Where-Object -FilterScript { $_.Role -ne 'Invalid' })) {
                $web = $false
                foreach ($instance in @(Get-SPServiceInstance -Server $spServer -ErrorAction Stop | Where-Object -FilterScript { $null -ne $_ -and $_.GetType().Name -eq 'SPWebServiceInstance' -and "$($_.Status)" -eq 'Online' })) {
                    if ($null -ne $webServiceId -and $null -ne $instance.Service) { if ($instance.Service.Id -eq $webServiceId) { $web = $true } }
                    elseif ("$($instance.TypeName)" -eq 'Microsoft SharePoint Foundation Web Application') { $web = $true }
                }
                [void]$servers.Add([PSCustomObject]@{ Name = "$($spServer.Name)"; WebApplicationOnline = $web })
            }
            $fact.Server = @($servers)

            # The proof keys: an object that SharePoint does not make public, read by reflection. Only its own failure is kept apart
            try {
                $type = $null
                foreach ($assembly in [System.AppDomain]::CurrentDomain.GetAssemblies()) {
                    $type = $assembly.GetType('Microsoft.SharePoint.Administration.SPFileUrlRedirectManager', $false)
                    if ($null -ne $type) { break }
                }
                if ($null -eq $type) { throw 'the type SPFileUrlRedirectManager was not found' }
                $flags = [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static'
                $local = $type.GetMethod('get_Local', $flags).Invoke($null, @())
                $collection = $type.GetProperty('DiscoveryProofKeys', $flags).GetValue($local)
                $keys = New-Object -TypeName System.Collections.ArrayList
                foreach ($set in @($collection)) {
                    if ($null -eq $set) { continue }
                    $read = { param($name) $set.GetType().GetProperty($name, $flags).GetValue($set) }
                    [void]$keys.Add([PSCustomObject]@{
                            Server   = "$(& $read 'ServerName')".Trim().ToLowerInvariant()
                            Endpoint = "$(& $read 'DiscoveryEndpoint')".Trim()
                            Current  = (Get-KeyPrint -Key (& $read 'Current'))
                            Old      = (Get-KeyPrint -Key (& $read 'Old'))
                        })
                }
                $fact.ProofKey = @($keys)
            }
            catch {
                $inner = $_.Exception
                while ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
                $fact.ProofKey = @()
                $fact.ProofKeyError = "the proof keys of SharePoint could not be read: $($inner.Message)"
            }
            return [PSCustomObject]$fact
        }
        catch {
            return [PSCustomObject]@{
                Farm = "$($params.Farm)"; Bindings = @(); Zone = ''; AllowOAuthOverHttp = $null; ProofKey = @(); ProofKeyError = ''
                WebApplications = @(); Server = @(); Error = "$($_.Exception.Message)"
            }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Bindings'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; Bindings = @(); Zone = ''; AllowOAuthOverHttp = $null; ProofKey = @(); ProofKeyError = ''; WebApplications = @(); Server = @(); Error = "$($read.Error)" }
    }
    return $read.Answer
}
