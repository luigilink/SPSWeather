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

        Nothing about the identity of a pool is read. A failure to read anything is returned as an Error text, never thrown.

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
                    [void]$expected.Add([PSCustomObject]@{
                            Name     = $siteName
                            Kind     = $(if ($isAdministration) { 'CentralAdministration' } else { 'WebApplication' })
                            Pool     = $pool
                            Bindings = @($bindings)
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
    $answer = @($result | Where-Object -FilterScript { $null -ne $_ -and $_ -isnot [System.Management.Automation.ErrorRecord] -and $null -ne $_.PSObject.Properties['Expected'] })[0]
    if ($null -eq $answer) {
        $remoteError = @($result | Where-Object -FilterScript { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object -Process { $_.Exception.Message })[0]
        if (-not $remoteError) { $remoteError = 'no answer from the farm' }
        return [PSCustomObject]@{ Farm = "$Farm"; Expected = @(); Server = @(); Error = "$remoteError" }
    }
    return $answer
}
