function Get-SPSIisAppPoolFact {
    <#
        .SYNOPSIS
        Reads, once, what SharePoint says its IIS application pools are and which servers should host them.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSIisAppPoolRow).
        WebApplications has one entry for each web application, Central Administration included: its display name, the name of its
        application pool ('' when it cannot be read) and whether it is Central Administration. ServicePools has one entry for each
        service application pool of the farm (the Security Token Service pool is one), with its Id and its Name: IIS names such a
        pool by its Id or by its Name. Server has, for each server of the farm, whether the service instance Microsoft SharePoint
        Foundation Web Application is online on it and whether the one of Central Administration is. The instances are told apart by
        their service, not by their name, which a language pack translates. A failure to read anything is returned as an Error text,
        never thrown.

        .PARAMETER Server
        FQDN of the farm entry point, where the read runs once.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the result.

        .EXAMPLE
        Get-SPSIisAppPoolFact -Server 'app1.contoso.com' -InstallAccount $ADM -Farm 'CONTENT'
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
            # read is an Error and never a farm with no pool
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

            $webApplications = New-Object -TypeName System.Collections.ArrayList
            foreach ($webApplication in @(Get-SPWebApplication -IncludeCentralAdministration -ErrorAction Stop)) {
                # A pool that cannot be read is '': the judge says so, and never takes it for a pool that has no name
                $pool = ''
                try { $pool = "$($webApplication.ApplicationPool.Name)" } catch { $pool = '' }
                $name = "$($webApplication.DisplayName)"
                if ([string]::IsNullOrWhiteSpace($name)) { $name = "$($webApplication.Name)" }
                [void]$webApplications.Add([PSCustomObject]@{
                        Name           = $name
                        Pool           = $pool
                        Administration = [System.Boolean]$webApplication.IsAdministrationWebApplication
                    })
            }

            $servicePools = New-Object -TypeName System.Collections.ArrayList
            foreach ($servicePool in @(Get-SPServiceApplicationPool -ErrorAction Stop)) {
                [void]$servicePools.Add([PSCustomObject]@{ Id = "$($servicePool.Id)"; Name = "$($servicePool.Name)" })
            }

            return [PSCustomObject]@{
                Farm            = "$($params.Farm)"
                WebApplications = @($webApplications)
                ServicePools    = @($servicePools)
                Server          = @($servers)
                Error           = ''
            }
        }
        catch {
            return [PSCustomObject]@{
                Farm            = "$($params.Farm)"
                WebApplications = @()
                ServicePools    = @()
                Server          = @()
                Error           = "$($_.Exception.Message)"
            }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'WebApplications'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; WebApplications = @(); ServicePools = @(); Server = @(); Error = "$($read.Error)" }
    }
    return $read.Answer
}
