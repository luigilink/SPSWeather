function Get-SPSIisBindingKey {
    <#
        .SYNOPSIS
        Gives the text that names an IIS binding ('address:port:host'), the same for the two ways to write the same binding.

        .DESCRIPTION
        An empty address and '*' are the same address, and a host name has no case, so that a binding read from IIS, one that SharePoint
        expects and one typed in the configuration compare as text. The protocol is not part of the text: the caller adds it.

        .PARAMETER Ip
        The address of the binding ('' or '*' for all the unassigned addresses).

        .PARAMETER Port
        The port of the binding.

        .PARAMETER HostName
        The host header of the binding ('' for none).

        .EXAMPLE
        Get-SPSIisBindingKey -Ip '' -Port 443 -HostName 'Intranet.Contoso.com'
    #>
    [CmdletBinding()]
    [OutputType([System.String])]
    param
    (
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [System.String]
        $Ip,

        [Parameter(Mandatory = $true)]
        [System.Int32]
        $Port,

        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [System.String]
        $HostName
    )

    $address = "$Ip".Trim().ToLowerInvariant()
    if ($address.Length -eq 0) { $address = '*' }
    return ('{0}:{1}:{2}' -f $address, $Port, "$HostName".Trim().ToLowerInvariant())
}
