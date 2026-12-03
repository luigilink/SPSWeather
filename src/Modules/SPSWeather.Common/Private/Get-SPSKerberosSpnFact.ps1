function Get-SPSKerberosSpnFact {
    <#
        .SYNOPSIS
        Reads, once, what SharePoint serves over Kerberos: the web applications, the account of their application pool and the host names of
        the zones that use Kerberos.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSKerberosSpnRow). For
        each web application (Central Administration included): its display name, the account of its application pool (DOMAIN\name) and its
        zones. A zone gives its name, whether Kerberos applies to it (Kerberos is not disabled, and the zone uses Windows authentication:
        the Windows claims provider, or the classic Windows integrated authentication) and the host names that it serves, which are the
        hosts of its alternate access mappings and the host headers of its IIS bindings, in lower case and once each. An address and a
        wildcard are not host names that an SPN can be registered for and are left out. The accounts of the farm are the accounts of the
        application pools and the farm account, once each.

        A failure to read anything is returned as an Error text, never thrown, and never as a farm with no web application.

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
            # read is an Error and never a farm that has no web application
            $ErrorActionPreference = 'Stop'
            function Get-HostName {
                param($Text)
                $name = ''
                try { $name = ([System.Uri]"$Text").Host } catch { $name = '' }
                $name = "$name".Trim().ToLowerInvariant()
                $address = $null
                if ($name.Length -eq 0 -or $name.Contains('*') -or $name.StartsWith('[') -or [System.Net.IPAddress]::TryParse($name, [ref]$address)) { return '' }
                return $name
            }

            $apps = New-Object -TypeName System.Collections.ArrayList
            $accounts = New-Object -TypeName System.Collections.ArrayList
            foreach ($app in @(Get-SPWebApplication -IncludeCentralAdministration -ErrorAction Stop)) {
                if ($null -eq $app) { continue }
                $account = "$($app.ApplicationPool.ProcessAccount.Name)".Trim()
                $zones = New-Object -TypeName System.Collections.ArrayList
                foreach ($pair in @($app.IisSettings.GetEnumerator())) {
                    $zoneName = "$($pair.Key)"
                    $iis = $pair.Value
                    $names = New-Object -TypeName System.Collections.ArrayList
                    $candidates = New-Object -TypeName System.Collections.ArrayList
                    foreach ($mapping in @($app.AlternateUrls | Where-Object -FilterScript { $null -ne $_ -and "$($_.UrlZone)" -eq $zoneName })) { [void]$candidates.Add((Get-HostName -Text $mapping.IncomingUrl)) }
                    foreach ($binding in @(@($iis.ServerBindings) + @($iis.SecureBindings) | Where-Object -FilterScript { $null -ne $_ })) { [void]$candidates.Add((Get-HostName -Text "https://$($binding.HostHeader)")) }
                    foreach ($candidate in $candidates) { if ($candidate -and $names -notcontains $candidate) { [void]$names.Add($candidate) } }
                    $windows = [System.Boolean]$iis.UseWindowsClaimsAuthenticationProvider -or [System.Boolean]$iis.UseWindowsIntegratedAuthentication
                    [void]$zones.Add([PSCustomObject]@{ Zone = $zoneName; Kerberos = (-not [System.Boolean]$iis.DisableKerberos -and $windows); Names = @($names) })
                }
                [void]$apps.Add([PSCustomObject]@{ Name = "$($app.DisplayName)"; Account = $account; Zones = @($zones) })
                if ($account -and @($accounts | Where-Object -FilterScript { $_ -ieq $account }).Count -eq 0) { [void]$accounts.Add($account) }
            }
            $farmAccount = "$((Get-SPFarm -ErrorAction Stop).DefaultServiceAccount.Name)".Trim()
            if ($farmAccount -and @($accounts | Where-Object -FilterScript { $_ -ieq $farmAccount }).Count -eq 0) { [void]$accounts.Add($farmAccount) }
            return [PSCustomObject]@{ Farm = "$($params.Farm)"; WebApplications = @($apps); FarmAccounts = @($accounts); Error = '' }
        }
        catch {
            return [PSCustomObject]@{ Farm = "$($params.Farm)"; WebApplications = @(); FarmAccounts = @(); Error = "$($_.Exception.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'WebApplications'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; WebApplications = @(); FarmAccounts = @(); Error = "$($read.Error)" }
    }
    return $read.Answer
}
