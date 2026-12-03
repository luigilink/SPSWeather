function Get-SPSOfficeOnlineStatus {
    <#
        .SYNOPSIS
        Checks the link between SharePoint and Office Online Server: the discovery, the WOPI proof key, the WOPI zone and the settings that
        Microsoft documents.

        .DESCRIPTION
        The Office Online Server check of the report (section OfficeOnlineStatus). SharePoint binds the file types to the applications of
        Office Online Server with the discovery that the Office Online Server publishes, and checks the signature of its requests with the
        proof key that it published. When the discovery cannot be read, or the keys of the two sides differ, documents stop opening in the
        browser. See the wiki page Office-Online.

        It reads what SharePoint holds once (Get-SPSOfficeOnlineFact, read-only). A farm with no WOPI binding stops there and adds nothing.
        Otherwise, from each server that should host the web application (the service instance is online on it: the MinRole rule, not the
        name of the role), or from every server with AllServers, it asks for the discovery of each Office Online Server
        (Get-SPSOfficeOnlineProbe, read-only, one direct session each), and judges the facts with Get-SPSOfficeOnlineRow. No session is opened
        when the checks that need the discovery are off. Nothing is ever changed, and no key leaves a server: only a fingerprint does.

        A server that could not test gives an Unreachable row. When SharePoint cannot be read, or the facts cannot be judged, a NotChecked row
        (a warning, which cannot be turned off) says so: what could not be read is never taken for a farm that is fine. A farm that is fine gives
        Verified rows that say what was judged (see Get-SPSOfficeOnlineRow). Whatever goes wrong, the run is never stopped: what could not be read
        is also written as a warning in the transcript, and when the proof keys of SharePoint cannot be read (the object that keeps them is not
        public) their check is left out with a warning and the Verified row says that the keys were not compared.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Servers
        The servers of the farm that may be asked (the entry point when omitted).

        .PARAMETER Setting
        The result of Get-SPSWeatherOfficeOnlineSetting. Without it the check works with its defaults.

        .EXAMPLE
        $tbOfficeOnlineStatus += Get-SPSOfficeOnlineStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers -Setting $officeOnlineSetting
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
    if ($null -eq $Setting) { $Setting = Get-SPSWeatherOfficeOnlineSetting -Config $null }

    # Nothing to read when every check is off
    if (@($Setting.Disabled).Count -ge @($Setting.Checks).Count) { return @() }

    # What could not be read is a row of the report, so that it is not taken for a farm that is fine
    function Get-NotCheckedRow {
        param([string]$Detail, [string]$Recommendation)
        return [PSCustomObject][ordered]@{
            Farm           = $Farm
            Server         = ''
            Check          = 'NotChecked'
            Target         = ''
            Detail         = $Detail
            Recommendation = $Recommendation
            IsInfo         = $true
        }
    }
    $notReadAdvice = 'SPSWeather reads SharePoint from the farm entry point with the account of the run, over CredSSP, like the other checks: Test-SPSWeatherReadiness.ps1 tells what is missing, and the other checks of this run say the same when the farm cannot be read. If this farm does not use Office Online Server, turn the check off with OfficeOnlineStatus in ExclusionRules.'

    $fact = $null
    try {
        $fact = Get-SPSOfficeOnlineFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm
        if ($null -eq $fact -or -not [string]::IsNullOrEmpty("$($fact.Error)")) {
            $reason = if ($null -ne $fact) { "$($fact.Error)" } else { 'no answer' }
            Write-Warning -Message "Office Online Server of farm '$Farm': SharePoint could not be read ($reason); the check is left out."
            return @(Get-NotCheckedRow -Detail "SharePoint could not be read ($reason): the link with Office Online Server was not checked." -Recommendation $notReadAdvice)
        }
    }
    catch {
        Write-Warning -Message "Office Online Server of farm '$Farm': SharePoint could not be read ($($_.Exception.Message)); the check is left out."
        return @(Get-NotCheckedRow -Detail "SharePoint could not be read ($($_.Exception.Message)): the link with Office Online Server was not checked." -Recommendation $notReadAdvice)
    }
    # No WOPI binding: SharePoint does not use Office Online Server, and there is nothing to say
    if (@($fact.Bindings).Count -eq 0) { return @() }

    if (-not [string]::IsNullOrEmpty("$($fact.ProofKeyError)") -and $Setting.Disabled -notcontains 'ProofKeyMismatch') {
        Write-Warning -Message "Office Online Server of farm '$Farm': $($fact.ProofKeyError); the check of the proof keys is left out."
    }

    $rows = New-Object -TypeName System.Collections.ArrayList
    $probes = New-Object -TypeName System.Collections.ArrayList
    $needsDiscovery = @('DiscoveryUnreachable', 'ProofKeyMismatch', 'ZoneMismatch') | Where-Object -FilterScript { $Setting.Disabled -notcontains $_ }
    if (@($needsDiscovery).Count -gt 0) {
        # The address that SharePoint uses for each Office Online Server, else the one that its binding implies
        $endpoints = New-Object -TypeName System.Collections.ArrayList
        foreach ($stored in @($fact.ProofKey | Where-Object -FilterScript { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace("$($_.Endpoint)") })) {
            if (@($endpoints | Where-Object -FilterScript { $_ -ieq "$($stored.Endpoint)" }).Count -eq 0) { [void]$endpoints.Add("$($stored.Endpoint)") }
        }
        # Bindings created with -AllowHTTP read the discovery over HTTP: the WOPI zone tells which one SharePoint uses
        $scheme = if ("$($fact.Zone)".Trim() -match '-http$') { 'http' } else { 'https' }
        foreach ($name in @($fact.Bindings | ForEach-Object -Process { "$($_.Server)".Trim() } | Where-Object -FilterScript { $_ } | Select-Object -Unique)) {
            $known = @($fact.ProofKey | Where-Object -FilterScript { $null -ne $_ -and "$($_.Server)".Trim() -ieq $name -and -not [string]::IsNullOrWhiteSpace("$($_.Endpoint)") }).Count -gt 0
            if (-not $known) { [void]$endpoints.Add("${scheme}://$name/hosting/discovery") }
        }

        foreach ($spServer in @($Servers)) {
            $short = ("$spServer" -split '\.')[0]
            $role = @($fact.Server | Where-Object -FilterScript { $null -ne $_ -and (("$($_.Name)" -split '\.')[0] -ieq $short) })[0]
            if ($null -eq $role) { continue }
            if (-not $Setting.AllServers -and -not [System.Boolean]$role.WebApplicationOnline) { continue }
            try {
                $remoteServer = Get-SPSServerFqdn -Server "$($role.Name)" -EntryPoint $Server
                $answer = Get-SPSOfficeOnlineProbe -Server $remoteServer -InstallAccount $InstallAccount -Endpoint @($endpoints)
                [void]$probes.Add([PSCustomObject]@{ Server = "$($role.Name)"; Read = $true; Endpoints = @($answer.Endpoints) })
            }
            catch {
                [void]$rows.Add([PSCustomObject][ordered]@{
                        Farm           = $Farm
                        Server         = "$($role.Name)"
                        Check          = 'Unreachable'
                        Target         = ''
                        Detail         = 'The discovery of the Office Online Server could not be tested from this server.'
                        Recommendation = 'Check that the server answers over CredSSP, like for the other checks of the run. The other checks of this run say the same when the server is down.'
                        IsInfo         = $false
                    })
            }
        }
    }

    try {
        foreach ($row in @(Get-SPSOfficeOnlineRow -Farm $Farm -Setting $Setting -Fact $fact -Probe @($probes))) { [void]$rows.Add($row) }
    }
    catch {
        Write-Warning -Message "Office Online Server of farm '$Farm': the link with Office Online Server could not be judged ($($_.Exception.Message))."
        [void]$rows.Add((Get-NotCheckedRow -Detail "The link with Office Online Server could not be judged ($($_.Exception.Message)): it was not checked." -Recommendation 'This is not a finding about the farm: the transcript of the run has the details. Report it if it keeps happening.'))
    }
    return @($rows)
}
