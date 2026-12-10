function Get-SPSVersionBaselineStatus {
    <#
        .SYNOPSIS
        Checks the versions that the servers of a farm run against the version baseline: the end of support of Windows Server and of the
        SharePoint build, the build that fixes a critical CVE (.NET Framework, Windows, SharePoint), the end of support and the security
        updates of SQL Server, and the minimum version of the Workflow Manager client.

        .DESCRIPTION
        The version baseline check of the report (section VersionBaselineStatus). The baseline is a file (VersionBaseline.json, and the
        optional VersionBaseline.custom.json of the site), so that a new CVE or a new Public Update is a line in a file and not a release
        of SPSWeather. See the wiki page Version-Baseline.

        It reads the baseline (Get-SPSVersionBaselineData), then the versions on each server (Get-SPSVersionBaselineFact, read-only, one
        remote session per server), and judges the facts with Get-SPSVersionBaselineRow. The versions of the SQL servers are not read again:
        they are the instances that Get-SPSSqlStatus already read in the run (SqlInstance). Nothing is ever changed: an update is never
        installed.

        A baseline or a version that could not be read gives a NotChecked row that says so: it is never taken for a farm with no problem.
        Whatever goes wrong, the run is never stopped.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Servers
        The servers of the farm. Without it, only the entry point is read.

        .PARAMETER Setting
        The result of Get-SPSWeatherVersionBaselineSetting. Without it the check works with its defaults.

        .PARAMETER SqlInstance
        The instances of the SQL servers of the farm, as Get-SPSSqlStatus gives them (its Instances): the version of each is judged. Without
        them SQL Server is not judged.

        .PARAMETER ConfigFolder
        The folder that holds VersionBaseline.json (the Config folder of SPSWeather).

        .EXAMPLE
        $tbVersionBaselineStatus += Get-SPSVersionBaselineStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers -Setting $versionBaselineSetting -ConfigFolder $pathConfigFolder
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
        $Setting,

        [Parameter()]
        [AllowNull()]
        $SqlInstance,

        [Parameter(Mandatory = $true)]
        [System.String]
        $ConfigFolder
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherVersionBaselineSetting -Config $null }

    # Nothing to read when every check is off
    if (@($Setting.Disabled).Count -ge @($Setting.Checks).Count) { return @() }

    $data = $null
    try { $data = Get-SPSVersionBaselineData -ConfigFolder $ConfigFolder }
    catch { $data = [PSCustomObject]@{ Baseline = $null; Error = "$($_.Exception.Message)"; Messages = @() } }
    foreach ($message in @($data.Messages)) { Write-Warning -Message "Version baseline of farm '$Farm': $message" }
    if ($data.Error) {
        return @(Get-SPSVersionBaselineRow -Farm $Farm -Setting $Setting -Baseline $null -Fact @() -BaselineError "$($data.Error)")
    }

    # The files of the .NET Framework that a CVE of the baseline names: a new CVE that is fixed in another file needs no release of SPSWeather
    $dotNetFiles = @(@('System.Web.dll') + @($data.Baseline.Advisories | Where-Object -FilterScript { $_.Product -eq 'DotNetFramework' -and $_.File } | ForEach-Object -Process { "$($_.File)" }) | Group-Object -Property { $_.ToLowerInvariant() } | ForEach-Object -Process { $_.Group[0] })
    $facts = @()
    try { $facts = @(Get-SPSVersionBaselineFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm -Servers $Servers -DotNetFile $dotNetFiles -ReadPrograms:(@($data.Baseline.Products).Count -gt 0)) }
    catch {
        Write-Warning -Message "Version baseline of farm '$Farm': the versions could not be read ($($_.Exception.Message))."
        return @([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ''
                Product        = 'Versions'
                Check          = 'NotChecked'
                Target         = ''
                Detail         = "The versions of the servers could not be read ($($_.Exception.Message)): the check was not done."
                Recommendation = 'This is not a finding about the servers. Check that the account of the run can reach them over CredSSP; the check is done again at the next run.'
                IsInfo         = $true
            })
    }

    # One connection can give two rows: the instance that was read, and, when a later query threw, an unreachable row named by the endpoint. For each endpoint
    # (the name that SPSWeather connected to) the row with a version stands, and an unreachable row only when there is no other. The failure of the later query
    # stays in the SQL checks. The same instance reached by two aliases is judged once by the judge.
    $sqlRows = New-Object -TypeName System.Collections.ArrayList
    $sqlByEndpoint = @{}
    foreach ($row in @($SqlInstance | Where-Object -FilterScript { $null -ne $_ })) {
        # A hashtable ignores the case of its keys, as the name of a server does
        $endpoint = "$($row.SqlServer)".Trim()
        if (-not $endpoint) { $endpoint = "$($row.ServerName)".Trim() }
        $isRead = ("$($row.Edition)" -ne 'unreachable') -and ("$($row.Version)".Trim().Length -gt 0)
        if (-not $sqlByEndpoint.ContainsKey($endpoint)) { $sqlByEndpoint[$endpoint] = @{ Index = $sqlRows.Count; Read = $isRead }; [void]$sqlRows.Add($row) }
        elseif ($isRead -and -not $sqlByEndpoint[$endpoint].Read) { $sqlRows[$sqlByEndpoint[$endpoint].Index] = $row; $sqlByEndpoint[$endpoint].Read = $true }
    }
    # A SQL server that could not be reached has no version and says why
    $sqlFacts = @(@($sqlRows) | ForEach-Object -Process {
            $name = "$($_.ServerName)".Trim()
            if (-not $name) { $name = "$($_.SqlServer)".Trim() }
            $version = "$($_.Version)".Trim()
            $problem = if ("$($_.Edition)" -eq 'unreachable') { (("$($_.Recommendation)" -replace '^Query failed:\s*', '').Trim()) } else { '' }
            if ("$($_.Edition)" -eq 'unreachable' -and -not $problem) { $problem = 'the instance did not answer' }
            [PSCustomObject]@{ Farm = $Farm; Server = $name; Version = $version; ProductLevel = "$($_.ProductLevel)"; UpdateLevel = "$($_.UpdateLevel)"; Edition = "$($_.Edition)"; Error = $problem }
        })

    try {
        return @(Get-SPSVersionBaselineRow -Farm $Farm -Setting $Setting -Baseline $data.Baseline -Fact $facts -SqlFact $sqlFacts)
    }
    catch {
        Write-Warning -Message "Version baseline of farm '$Farm': the versions could not be judged ($($_.Exception.Message))."
        return @([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ''
                Product        = 'Versions'
                Check          = 'NotChecked'
                Target         = ''
                Detail         = "The versions of the servers could not be judged ($($_.Exception.Message)): the check was not done."
                Recommendation = 'This is not a finding about the servers. Please report it with the log of the run (https://github.com/luigilink/SPSWeather/issues); the check is done again at the next run.'
                IsInfo         = $true
            })
    }
}
