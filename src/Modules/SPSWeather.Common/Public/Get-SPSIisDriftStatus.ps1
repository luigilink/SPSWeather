function Get-SPSIisDriftStatus {
    <#
        .SYNOPSIS
        Detects the manual changes made in IIS on the SharePoint servers: IIS against SharePoint, and the servers against each other.

        .DESCRIPTION
        The IIS drift check of the report (section IISDriftStatus). All the IIS settings of a web application are stored in the
        configuration database of SharePoint; a change made directly in IIS (a binding, the application pool, the name of the site) is
        not known to SharePoint, works at first, then diverges or disappears when the site is provisioned again or when a server is
        added. See the wiki page IIS-Drift.

        It reads what SharePoint expects once (Get-SPSIisDriftFact, read-only), then the sites of the IIS of each server
        (Get-SPSIisSiteFact, read-only, one direct session each), and judges them with Get-SPSIisDriftRow, which follows MinRole: a
        server is only expected to host a site when its service instance is online. Nothing is ever changed in IIS and no secret is
        read. A farm with no difference gives no row, so that the run does not change. A server that cannot be read gives an
        Unreachable row when it should host a site (a server that does not is not judged), and whatever goes wrong on the way, the run
        is never stopped: what could not be read is left out and written as a warning.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Servers
        The servers of the farm to read (the entry point when omitted).

        .PARAMETER Setting
        The result of Get-SPSWeatherIisDriftSetting. Without it the check works with its defaults.

        .EXAMPLE
        $tbIISDriftStatus += Get-SPSIisDriftStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers -Setting $iisDriftSetting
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

        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter()]
        [System.String[]]
        $Servers,

        [Parameter()]
        [AllowNull()]
        $Setting
    )

    if (-not $Servers) { $Servers = @($Server) }
    if ($null -eq $Setting) { $Setting = Get-SPSWeatherIisDriftSetting -Config $null }

    # Nothing to read when every check is off
    if (@($Setting.Disabled).Count -ge @($Setting.Checks).Count) { return @() }

    $fact = $null
    try {
        $fact = Get-SPSIisDriftFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm
        if ($null -eq $fact -or -not [string]::IsNullOrEmpty("$($fact.Error)")) {
            $reason = if ($null -ne $fact) { "$($fact.Error)" } else { 'no answer' }
            Write-Warning -Message "IIS drift of farm '$Farm': SharePoint could not be read ($reason); the check is left out."
            return @()
        }
    }
    catch {
        Write-Warning -Message "IIS drift of farm '$Farm': SharePoint could not be read ($($_.Exception.Message)); the check is left out."
        return @()
    }

    $rows = New-Object -TypeName System.Collections.ArrayList
    $serverFact = New-Object -TypeName System.Collections.ArrayList
    foreach ($spServer in @($Servers)) {
        $short = ("$spServer" -split '\.')[0]
        $role = @($fact.Server | Where-Object -FilterScript { $null -ne $_ -and (("$($_.Name)" -split '\.')[0] -ieq $short) })[0]
        if ($null -eq $role) { continue }
        $hosts = [System.Boolean]$role.WebApplicationOnline -or [System.Boolean]$role.CentralAdministrationOnline
        try {
            $remoteServer = Get-SPSServerFqdn -Server "$($role.Name)" -EntryPoint $Server
            $siteFact = Get-SPSIisSiteFact -Server $remoteServer -InstallAccount $InstallAccount
            [void]$serverFact.Add([PSCustomObject]@{
                    Name                        = "$($role.Name)"
                    Read                        = $true
                    WebApplicationOnline        = [System.Boolean]$role.WebApplicationOnline
                    CentralAdministrationOnline = [System.Boolean]$role.CentralAdministrationOnline
                    Sites                       = @($siteFact.Sites)
                })
        }
        catch {
            # A server that should not host a site is not judged: it is not an anomaly that its IIS cannot be read
            if ($hosts) {
                [void]$rows.Add([PSCustomObject][ordered]@{
                        Farm           = $Farm
                        Server         = "$($role.Name)"
                        Check          = 'Unreachable'
                        Site           = ''
                        Detail         = 'The IIS sites of this server could not be read.'
                        Recommendation = 'Check that the server answers over CredSSP and that the IIS management tools (the WebAdministration module) are installed. The other IIS checks of this run say the same when the server is down.'
                        IsInfo         = $false
                    })
            }
        }
    }

    try {
        foreach ($row in @(Get-SPSIisDriftRow -Farm $Farm -Setting $Setting -Expected @($fact.Expected) -Server @($serverFact))) { [void]$rows.Add($row) }
    }
    catch {
        Write-Warning -Message "IIS drift of farm '$Farm': the IIS settings could not be judged ($($_.Exception.Message))."
    }
    return @($rows)
}
