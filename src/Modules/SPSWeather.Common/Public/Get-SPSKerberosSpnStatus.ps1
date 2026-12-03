function Get-SPSKerberosSpnStatus {
    <#
        .SYNOPSIS
        Checks the SPNs of the web applications that use Kerberos: that each name they serve is registered on the account of their
        application pool, and on no other.

        .DESCRIPTION
        The Kerberos SPN check of the report (section KerberosSpnStatus). A web application that uses Kerberos needs the SPN
        HTTP/<host name> on the account that runs its application pool: without it the clients fall back to NTLM, on another account Kerberos
        fails, and on two accounts it cannot work. See the wiki page Kerberos-Spn.

        It reads what SharePoint serves once (Get-SPSKerberosSpnFact, read-only): a farm with no Kerberos zone stops there and adds nothing.
        Otherwise it asks the global catalog, once, from the entry point, who holds each name and what the accounts of the farm hold
        (Get-SPSKerberosSpnDirectory, read-only, capped), and judges the facts with Get-SPSKerberosSpnRow. Nothing is ever changed: an SPN is
        never registered or removed.

        A directory that could not be read, or not for every name, gives a NotChecked row that says so: it is never taken for a farm with no
        problem. Whatever goes wrong, the run is never stopped: what could not be read is left out and written as a warning.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Setting
        The result of Get-SPSWeatherKerberosSpnSetting. Without it the check works with its defaults.

        .EXAMPLE
        $tbKerberosSpnStatus += Get-SPSKerberosSpnStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Setting $kerberosSpnSetting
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
        [AllowNull()]
        $Setting
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherKerberosSpnSetting -Config $null }

    # Nothing to read when every check is off
    if (@($Setting.Disabled).Count -ge @($Setting.Checks).Count) { return @() }

    $fact = $null
    try {
        $fact = Get-SPSKerberosSpnFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm
        if ($null -eq $fact -or -not [string]::IsNullOrEmpty("$($fact.Error)")) {
            $reason = if ($null -ne $fact) { "$($fact.Error)" } else { 'no answer' }
            Write-Warning -Message "Kerberos SPNs of farm '$Farm': SharePoint could not be read ($reason); the check is left out."
            return @()
        }
    }
    catch {
        Write-Warning -Message "Kerberos SPNs of farm '$Farm': SharePoint could not be read ($($_.Exception.Message)); the check is left out."
        return @()
    }

    # The names that the Kerberos zones serve, and the accounts to look up: the pools of those web applications first, then the others
    $names = New-Object -TypeName System.Collections.ArrayList
    $accounts = New-Object -TypeName System.Collections.ArrayList
    $others = New-Object -TypeName System.Collections.ArrayList
    foreach ($app in @($fact.WebApplications | Where-Object -FilterScript { $null -ne $_ })) {
        $served = @($app.Zones | Where-Object -FilterScript { $null -ne $_ -and $_.Kerberos -eq $true } | ForEach-Object -Process { $_.Names } | Where-Object -FilterScript { $_ })
        if ($served.Count -eq 0) { continue }
        foreach ($name in $served) {
            $spn = "HTTP/$("$name".Trim().ToLowerInvariant())"
            if ($names -notcontains $spn) { [void]$names.Add($spn) }
        }
        if ("$($app.Account)" -and $accounts -notcontains "$($app.Account)") { [void]$accounts.Add("$($app.Account)") }
    }
    # A farm with no Kerberos zone adds nothing to the report, and the directory is not read
    if ($names.Count -eq 0) { return @() }
    foreach ($account in @($fact.FarmAccounts | Where-Object -FilterScript { $_ })) {
        if (@($accounts | Where-Object -FilterScript { $_ -ieq "$account" }).Count -eq 0) { [void]$accounts.Add("$account") }
    }
    # An account that is not DOMAIN\name has no SPN to look up: the judgement says so for the web application that runs as it
    $lookups = @($accounts | Where-Object -FilterScript { "$_" -match '^[^\\\s][^\\]*\\[^\\\s][^\\]*$' -and ("$_" -split '\\')[0].Trim() -notmatch '^(?i)(NT AUTHORITY|NT SERVICE|IIS APPPOOL|BUILTIN|NT VIRTUAL MACHINE|\.)$' })

    $directory = $null
    try {
        $directory = Get-SPSKerberosSpnDirectory -Server $Server -InstallAccount $InstallAccount -Name @($names) -Account @($lookups) `
            -MaxQueries $Setting.MaxQueries -NoOthers:($Setting.Disabled -contains 'SpnDuplicateUnused')
    }
    catch {
        Write-Warning -Message "Kerberos SPNs of farm '$Farm': the directory could not be read ($($_.Exception.Message))."
        $directory = [PSCustomObject]@{ Spn = @(); Accounts = @(); Others = @(); Queries = 0; Truncated = $false; Error = "$($_.Exception.Message)" }
    }

    try {
        return @(Get-SPSKerberosSpnRow -Farm $Farm -Setting $Setting -Fact $fact -Directory $directory)
    }
    catch {
        Write-Warning -Message "Kerberos SPNs of farm '$Farm': the SPNs could not be judged ($($_.Exception.Message))."
        return @()
    }
}
