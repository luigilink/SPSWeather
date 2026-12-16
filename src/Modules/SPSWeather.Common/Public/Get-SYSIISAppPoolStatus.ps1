function Get-SYSIISAppPoolStatus {
    <#
        .SYNOPSIS
        Reads the IIS application pools of each server of a farm and returns the rows of the IIS - Application Pools section.

        .DESCRIPTION
        SharePoint is read once for the farm (Get-SPSIisAppPoolFact: the web applications and their pool, the service application pools,
        the servers that host the web applications and Central Administration), then the pools that IIS holds are read on each server
        and judged by what SharePoint says they are (Get-SPSIisAppPoolRow). The pools of the web applications and of Central
        Administration have a row for each server that should host them. The pools of the service applications have one row for each
        server while they are all started. A pool that is not SharePoint's has no row. Read-only.

        A server that cannot be reached gives an Unreachable row and never stops the run; SharePoint that cannot be read gives a
        NotChecked row for each server.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Servers
        The servers to read (the entry point when omitted).

        .EXAMPLE
        $tbIISApplicationPoolStatus += Get-SYSIISAppPoolStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers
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
        [System.String]
        $Farm = 'SPS',

        [Parameter()]
        [System.String[]]
        $Servers
    )

    if (-not $Servers) { $Servers = @($Server) }

    $fact = $null
    try {
        $fact = Get-SPSIisAppPoolFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm
    }
    catch {
        $fact = [PSCustomObject]@{ Farm = $Farm; WebApplications = @(); ServicePools = @(); Server = @(); Error = "$($_.Exception.Message)" }
    }
    if ($null -eq $fact -or -not [string]::IsNullOrEmpty("$($fact.Error)")) {
        $reason = if ($null -ne $fact) { "$($fact.Error)" } else { 'no answer' }
        Write-Warning -Message "IIS application pools of farm '$Farm': SharePoint could not be read ($reason); the pools of each server are not told apart."
    }

    # One direct CredSSP session per server (single hop) so each node is reached
    # without a second hop from the entry server.
    $read = New-Object -TypeName System.Collections.ArrayList
    foreach ($spServer in $Servers) {
        $item = [PSCustomObject]@{ Server = "$spServer"; Pools = @(); Error = '' }
        try {
            $remoteServer = Get-SPSServerFqdn -Server $spServer -EntryPoint $Server
            $result = Invoke-SPSCommand -Credential $InstallAccount `
                -Server $remoteServer `
                -ScriptBlock {
                try {
                    $ErrorActionPreference = 'Stop'
                    if (-not (Get-Command -Name Get-WebAppPoolState -ErrorAction SilentlyContinue)) { Import-Module -Name WebAdministration -ErrorAction Stop }
                    # A server that has one pool gives one object and not an array: read it as a list
                    $pools = New-Object -TypeName System.Collections.ArrayList
                    foreach ($state in @(Get-WebAppPoolState)) {
                        $name = ''
                        try { $name = "$($state.ItemXPath)".Split("'")[1] } catch { $name = '' }
                        if ([string]::IsNullOrWhiteSpace($name)) { throw 'the name of an application pool could not be read' }
                        [void]$pools.Add([PSCustomObject]@{ Name = $name; State = "$($state.Value)" })
                    }
                    return [PSCustomObject]@{ Pools = @($pools); Error = '' }
                }
                catch {
                    return [PSCustomObject]@{ Pools = @(); Error = "$($_.Exception.Message)" }
                }
            }
            # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the answer counts
            $answer = Get-SPSRemoteAnswer -Result $result -Property 'Pools'
            if ($null -eq $answer.Answer -or -not [string]::IsNullOrEmpty("$($answer.Error)")) {
                $item.Error = if ([string]::IsNullOrEmpty("$($answer.Error)")) { 'no answer' } else { "$($answer.Error)" }
            }
            else { $item.Pools = @($answer.Answer.Pools) }
        }
        catch {
            $item.Error = "$($_.Exception.Message)"
        }
        [void]$read.Add($item)
    }
    return @(Get-SPSIisAppPoolRow -Farm $Farm -Fact $fact -Read @($read))
}
