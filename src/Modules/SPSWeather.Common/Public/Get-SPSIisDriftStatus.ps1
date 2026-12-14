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
        server is only expected to host a site when its service instance is online. For each server it also asks for the host names of the Windows-authenticated sites that the server hosts, to read
        whether they resolve to the server (the loopback check). When a finding is about something that changed in IIS (a binding, a pool, a site, the identity of a pool), the IIS configuration history of that server
        (Get-SPSIisConfigHistory) is read as well, so that the finding says when the change was made; a farm with no such finding reads nothing more, and
        the check ConfigurationHistory turns it off. Nothing is ever changed in IIS and no secret is read. A farm with no difference gives no row, so that the run does not change. A server that cannot be read gives an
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

    # Nothing to read when every check is off. ConfigurationHistory gives no finding of its own, it only dates the others: it does not count.
    $judging = @($Setting.Checks | Where-Object -FilterScript { "$_" -ine 'ConfigurationHistory' })
    $judgingOff = @($Setting.Disabled | Where-Object -FilterScript { "$_" -ine 'ConfigurationHistory' })
    if ($judgingOff.Count -ge $judging.Count) { return @() }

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
            # The host names whose loopback check is read: the Windows-authenticated sites that this server hosts, without its own names
            $ownNames = @("$($role.Name)", "$remoteServer", $short, ("$remoteServer" -split '\.')[0]) | ForEach-Object -Process { "$_".ToLowerInvariant() }
            $names = New-Object -TypeName System.Collections.ArrayList
            foreach ($want in @($fact.Expected | Where-Object -FilterScript { $null -ne $_ })) {
                $wanted = if ("$($want.Kind)" -eq 'CentralAdministration') { [System.Boolean]$role.CentralAdministrationOnline } else { [System.Boolean]$role.WebApplicationOnline }
                $authentication = if ($null -ne $want.PSObject.Properties['Authentication']) { $want.Authentication } else { $null }
                if (-not $wanted -or $null -eq $authentication -or -not [System.Boolean]$authentication.Windows) { continue }
                $candidates = New-Object -TypeName System.Collections.ArrayList
                foreach ($url in @(if ($null -ne $want.PSObject.Properties['Urls']) { $want.Urls })) {
                    $uri = $null
                    if ([System.Uri]::TryCreate("$url".Trim(), [System.UriKind]::Absolute, [ref]$uri)) { [void]$candidates.Add($uri.Host) }
                }
                foreach ($binding in @($want.Bindings)) {
                    if ($null -ne $binding -and "$($binding.Protocol)" -in @('http', 'https')) { [void]$candidates.Add("$($binding.Host)") }
                }
                foreach ($candidate in $candidates) {
                    $name = "$candidate".Trim().ToLowerInvariant()
                    if ($name -and $name -ne '*' -and $ownNames -notcontains $name -and $names -notcontains $name) { [void]$names.Add($name) }
                }
            }
            $siteFact = Get-SPSIisSiteFact -Server $remoteServer -InstallAccount $InstallAccount -HostName @($names)
            [void]$serverFact.Add([PSCustomObject]@{
                    Name                        = "$($role.Name)"
                    Read                        = $true
                    WebApplicationOnline        = [System.Boolean]$role.WebApplicationOnline
                    CentralAdministrationOnline = [System.Boolean]$role.CentralAdministrationOnline
                    Sites                       = @($siteFact.Sites)
                    Certificates                = $siteFact.Certificates
                    Loopback                    = $siteFact.Loopback
                    Unread                      = @($siteFact.Unread | Where-Object -FilterScript { $null -ne $_ })
                    History                     = $null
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

    $judged = @()
    try {
        $judged = @(Get-SPSIisDriftRow -Farm $Farm -Setting $Setting -Expected @($fact.Expected) -Server @($serverFact))
    }
    catch {
        Write-Warning -Message "IIS drift of farm '$Farm': the IIS settings could not be judged ($($_.Exception.Message))."
        $judged = $null
    }

    # The dates of the changes come from the IIS configuration history, read only for the servers that have a finding about something
    # that changed in IIS: a farm with nothing of the kind reads nothing more and keeps its first judgement
    if ($null -ne $judged -and @($Setting.Disabled) -notcontains 'ConfigurationHistory') {
        $datable = @('UnknownBinding', 'MissingBinding', 'PoolMismatch', 'MissingSite', 'UnexpectedSite', 'PoolIdentity')
        $withHistory = @($serverFact | Where-Object -FilterScript {
                $name = ("$($_.Name)" -split '\.')[0]
                @($judged | Where-Object -FilterScript { $null -ne $_ -and $datable -contains "$($_.Check)" -and (("$($_.Server)" -split '\.')[0] -ieq $name) }).Count -gt 0
            })
        if ($withHistory.Count -gt 0) {
            foreach ($item in $withHistory) {
                try {
                    $remoteServer = Get-SPSServerFqdn -Server "$($item.Name)" -EntryPoint $Server
                    $item.History = Get-SPSIisConfigHistory -Server $remoteServer -InstallAccount $InstallAccount
                }
                catch {
                    $item.History = $null
                    $item.Unread = @($item.Unread) + @([PSCustomObject]@{ Component = 'ConfigurationHistory'; Reason = "$($_.Exception.Message)" })
                }
            }
            try {
                $judged = @(Get-SPSIisDriftRow -Farm $Farm -Setting $Setting -Expected @($fact.Expected) -Server @($serverFact))
            }
            catch {
                Write-Warning -Message "IIS drift of farm '$Farm': the dates of the changes could not be added ($($_.Exception.Message))."
            }
        }
    }
    if ($null -ne $judged) { foreach ($row in @($judged)) { [void]$rows.Add($row) } }
    return @($rows)
}
