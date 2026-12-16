function Get-SPSIisAppPoolRow {
    <#
        .SYNOPSIS
        Judges the IIS application pools of each server by what SharePoint says they are, and returns the rows of the IIS - Application
        Pools section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every case is tested without a farm. The facts come from Get-SPSIisAppPoolFact
        (the web applications and their pool, the service application pools, the servers that host the web applications and Central
        Administration) and from the read of the pools that IIS holds on each server (Read).

        A pool is judged by its Kind, which SharePoint gives:
        WebApplication and CentralAdministration: the pool of a web application (Central Administration has its own row, never
        counted with the others). A row for each pool and each server where SharePoint says the web application, or Central
        Administration, is online: Started is fine, any other state is a failure, and a pool that IIS does not have on such a server is a
        failure (Status Missing). A pool of a web application that is on a server that does not host it is not judged.
        ServiceApplication: the pools of the service applications, the Security Token Service pool included. They get no row of their
        own while they are all started: one row for each server says how many there are. A pool that is not started has a row, and that
        server has no summary row.
        IISOnly: the pool of the SharePoint Web Services root site, which no SharePoint object holds and which is stopped on purpose. It
        has no row while it is stopped, and a failure row when it is not.
        Any other pool (the default pool of IIS, the pool of another product) is not SharePoint's: it has no row, unless the server has no
        other row, and then one NotChecked row (Other application pools) says how many pools IIS holds there.

        What cannot be classified is never a pass: a server whose pools cannot be read is an Unreachable row, a farm whose SharePoint
        objects cannot be read gives a NotChecked row for each server, and a web application whose pool cannot be read gives one
        NotChecked row for the farm. Every row has the same columns. Pools is the number of pools that IIS holds on the server,
        whatever their Kind: the supported limit on the application pools of a web server counts all of them.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Fact
        The result of Get-SPSIisAppPoolFact: WebApplications (Name, Pool, Administration), ServicePools (Id, Name), Server (Name,
        WebApplicationOnline, CentralAdministrationOnline) and Error.

        .PARAMETER Read
        One item for each server read: Server, Pools (Name, State) and Error. An item with an Error has no pools.

        .EXAMPLE
        Get-SPSIisAppPoolRow -Farm 'CONTENT' -Fact $fact -Read $read
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter()]
        [AllowNull()]
        $Fact,

        [Parameter()]
        [AllowNull()]
        [AllowEmptyCollection()]
        $Read
    )

    $rootPool = 'SharePoint Web Services Root'
    $farmLabel = "$Farm"
    $rows = New-Object -TypeName System.Collections.ArrayList
    function Add-Row {
        param($Server, $Pool, $Kind, $Status, $Detail, $PoolCount, [System.Boolean]$IsInfo, $Recommendation = '')
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm = $farmLabel; Server = "$Server"; ApplicationPool = "$Pool"; Kind = "$Kind"; Status = "$Status"; Detail = "$Detail"
                Pools = [System.Int32]$PoolCount; IsInfo = $IsInfo; Recommendation = "$Recommendation"
            })
    }
    function Join-Name {
        param($Names)
        $quoted = @($Names | ForEach-Object -Process { "'$_'" })
        if ($quoted.Count -le 1) { return ($quoted -join '') }
        return (($quoted[0..($quoted.Count - 2)] -join ', ') + ' and ' + $quoted[-1])
    }

    $factError = ''
    if ($null -eq $Fact) { $factError = 'no answer' }
    elseif (-not [string]::IsNullOrEmpty("$($Fact.Error)")) { $factError = "$($Fact.Error)" }
    $webApplications = @()
    $servicePools = @()
    $roles = @()
    if ($null -ne $Fact) {
        if ($null -ne $Fact.PSObject.Properties['WebApplications']) { $webApplications = @($Fact.WebApplications | Where-Object -FilterScript { $null -ne $_ }) }
        if ($null -ne $Fact.PSObject.Properties['ServicePools']) { $servicePools = @($Fact.ServicePools | Where-Object -FilterScript { $null -ne $_ }) }
        if ($null -ne $Fact.PSObject.Properties['Server']) { $roles = @($Fact.Server | Where-Object -FilterScript { $null -ne $_ }) }
    }

    # Every pool that a web application holds, whether or not it is expected on a server: it is never taken for another kind
    $webPoolNames = @($webApplications | Where-Object -FilterScript { -not [string]::IsNullOrWhiteSpace("$($_.Pool)") } | ForEach-Object -Process { "$($_.Pool)".ToLowerInvariant() })

    foreach ($item in @($Read | Where-Object -FilterScript { $null -ne $_ })) {
        $server = "$($item.Server)"
        if (-not [string]::IsNullOrEmpty("$($item.Error)")) {
            Add-Row -Server $server -Pool 'Unreachable' -Kind '' -Status '' -Detail '' -PoolCount 0 -IsInfo $false
            continue
        }
        $iis = @($item.Pools | Where-Object -FilterScript { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace("$($_.Name)") })
        $count = $iis.Count

        if ($factError) {
            Add-Row -Server $server -Pool 'Not checked' -Kind '' -Status 'NotChecked' -PoolCount $count -IsInfo $true `
                -Detail "SharePoint could not be read ($factError): the application pools of this server cannot be told apart." `
                -Recommendation 'Run the check again. If it fails again, read what SharePoint says with the farm account (Get-SPWebApplication, Get-SPServiceApplicationPool).'
            continue
        }

        $short = ("$server" -split '\.')[0]
        $role = @($roles | Where-Object -FilterScript { ("$($_.Name)" -split '\.')[0] -ieq $short })[0]
        $webOnline = ($null -ne $role -and [System.Boolean]$role.WebApplicationOnline)
        $adminOnline = ($null -ne $role -and [System.Boolean]$role.CentralAdministrationOnline)

        $rowsBefore = $rows.Count
        # The pools that this server should hold, one entry for each pool name
        $expected = [ordered]@{}
        foreach ($app in $webApplications) {
            $poolName = "$($app.Pool)"
            if ([string]::IsNullOrWhiteSpace($poolName)) { continue }
            $administration = [System.Boolean]$app.Administration
            if (-not ($(if ($administration) { $adminOnline } else { $webOnline }))) { continue }
            $key = $poolName.ToLowerInvariant()
            if (-not $expected.Contains($key)) { $expected[$key] = [PSCustomObject]@{ Pool = $poolName; Administration = $true; Names = (New-Object -TypeName System.Collections.ArrayList) } }
            if (-not $administration) { $expected[$key].Administration = $false }
            if ($expected[$key].Names -notcontains "$($app.Name)") { [void]$expected[$key].Names.Add("$($app.Name)") }
        }
        $ordered = @($expected.Values | Sort-Object -Property @{ Expression = { $_.Administration } }, @{ Expression = { $_.Pool } })
        foreach ($want in $ordered) {
            $kind = if ($want.Administration) { 'CentralAdministration' } else { 'WebApplication' }
            $who = if ($want.Administration) { 'Central Administration' } elseif (@($want.Names).Count -gt 1) { "the web applications $(Join-Name -Names $want.Names)" } else { "the web application $(Join-Name -Names $want.Names)" }
            $quotedPool = "$($want.Pool)".Replace("'", "''")
            $found = @($iis | Where-Object -FilterScript { "$($_.Name)" -ieq $want.Pool })[0]
            if ($null -eq $found) {
                Add-Row -Server $server -Pool $want.Pool -Kind $kind -Status 'Missing' -PoolCount $count -IsInfo $false `
                    -Detail "SharePoint says that this server hosts $who, and IIS has no application pool with that name." `
                    -Recommendation "Look at the IIS drift section for the site of $who on this server. If the server should not host it, stop its service instance in SharePoint."
            }
            elseif ("$($found.State)" -eq 'Started') {
                Add-Row -Server $server -Pool $want.Pool -Kind $kind -Status 'Started' -PoolCount $count -IsInfo $true -Detail "Application pool of $who."
            }
            else {
                Add-Row -Server $server -Pool $want.Pool -Kind $kind -Status "$($found.State)" -PoolCount $count -IsInfo $false `
                    -Detail "Application pool of $who." `
                    -Recommendation "Start the pool (Start-WebAppPool -Name '$quotedPool') and read the Application event log of this server to see why it stopped."
            }
        }

        # The pools of the service applications (Id or Name, which is how IIS names them) and the one that SharePoint does not hold
        $serviceStates = New-Object -TypeName System.Collections.ArrayList
        foreach ($pool in $iis) {
            $name = "$($pool.Name)"
            if ($webPoolNames -contains $name.ToLowerInvariant()) { continue }
            $service = @($servicePools | Where-Object -FilterScript { "$($_.Id)" -ieq $name -or "$($_.Name)" -ieq $name })[0]
            if ($null -ne $service) {
                [void]$serviceStates.Add([PSCustomObject]@{ Name = $(if ([string]::IsNullOrWhiteSpace("$($service.Name)")) { $name } else { "$($service.Name)" }); IisName = $name; State = "$($pool.State)" })
            }
            elseif ($name -ieq $rootPool -and "$($pool.State)" -ne 'Stopped') {
                Add-Row -Server $server -Pool $name -Kind 'IISOnly' -Status "$($pool.State)" -PoolCount $count -IsInfo $false `
                    -Detail 'The pool of the SharePoint Web Services root site, which is stopped on purpose.' `
                    -Recommendation "Stop the pool (Stop-WebAppPool -Name '$rootPool') unless this was changed on purpose."
            }
        }
        $notStarted = @($serviceStates | Where-Object -FilterScript { $_.State -ne 'Started' })
        foreach ($pool in @($notStarted | Sort-Object -Property Name)) {
            $quotedPool = $pool.IisName.Replace("'", "''")
            Add-Row -Server $server -Pool $pool.Name -Kind 'ServiceApplication' -Status $pool.State -PoolCount $count -IsInfo $false `
                -Detail 'Application pool of service applications.' `
                -Recommendation "Start the pool (Start-WebAppPool -Name '$quotedPool'): the service applications that it hosts do not answer, and read the Application event log of this server to see why it stopped."
        }
        # A server with pools and nothing to say still carries its pool count, which the limit of pools per server reads
        if ($rows.Count -eq $rowsBefore -and $serviceStates.Count -eq 0 -and $count -gt 0) {
            Add-Row -Server $server -Pool 'Other application pools' -Kind 'IISOnly' -Status 'NotChecked' -PoolCount $count -IsInfo $true `
                -Detail "IIS holds $count application $(if ($count -eq 1) { 'pool' } else { 'pools' }) on this server, and none of them is a pool of SharePoint: they are not judged."
        }
        if ($serviceStates.Count -gt 0 -and $notStarted.Count -eq 0) {
            $noun = if ($serviceStates.Count -eq 1) { 'application pool of service applications is' } else { 'application pools of service applications are' }
            $stsNote = if (@($serviceStates | Where-Object -FilterScript { $_.Name -ieq 'SecurityTokenServiceApplicationPool' }).Count -gt 0) { ' (the Security Token Service pool included)' } else { '' }
            Add-Row -Server $server -Pool 'Service application pools' -Kind 'ServiceApplication' -Status 'Started' -PoolCount $count -IsInfo $true `
                -Detail "$($serviceStates.Count) $noun started$stsNote."
        }
    }

    # A web application whose pool cannot be read cannot be looked for on any server
    if (-not $factError) {
        $unread = @($webApplications | Where-Object -FilterScript { [string]::IsNullOrWhiteSpace("$($_.Pool)") } | ForEach-Object -Process { "$($_.Name)" })
        if ($unread.Count -gt 0) {
            Add-Row -Server '' -Pool 'Not checked' -Kind '' -Status 'NotChecked' -PoolCount 0 -IsInfo $true `
                -Detail "The application pool of $(if ($unread.Count -gt 1) { 'the web applications' } else { 'the web application' }) $(Join-Name -Names $unread) could not be read, so it is not looked for on the servers." `
                -Recommendation 'Run the check again. If it fails again, read the property ApplicationPool of the web application with the farm account.'
        }
    }
    return @($rows)
}
