function Get-SPSServerFqdn {
    <#
        .SYNOPSIS
        Gives the FQDN to use to reach a server of the farm with a direct remote session.

        .DESCRIPTION
        The name that DNS gives for the server. When DNS gives a short name, or fails, the FQDN is rebuilt from the name of the server and
        the domain of the entry point, so that the original casing of the name is kept. Without a domain, the name is returned as it is:
        the remote call then fails for a server that cannot be reached, which the caller reports.

        .PARAMETER Server
        The name of the server, as SharePoint knows it.

        .PARAMETER EntryPoint
        The FQDN of the farm entry point, which gives the domain.

        .EXAMPLE
        Get-SPSServerFqdn -Server 'WFE1' -EntryPoint 'app1.contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([System.String])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [System.String]
        $EntryPoint
    )

    [System.String]$fqdn = ''
    try { $fqdn = [System.Net.Dns]::GetHostByName($Server).HostName }
    catch { $fqdn = '' }
    if ($fqdn -notmatch '\.') {
        $suffix = if ("$EntryPoint" -match '\.') { $EntryPoint.Substring($EntryPoint.IndexOf('.') + 1) } else { '' }
        $fqdn = if ($suffix) { "$Server.$suffix" } else { $Server }
    }
    return $fqdn
}
