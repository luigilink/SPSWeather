function Get-SPSIisSiteFact {
    <#
        .SYNOPSIS
        Reads the IIS sites of one server: their state, their application pool and their HTTP and HTTPS bindings.

        .DESCRIPTION
        One read-only remote call to the server (a direct session, so that there is no second hop). It gathers facts only, never a
        judgement (that is Get-SPSIisDriftRow). Each site comes with its name, its identifier, its state, its application pool and
        its bindings (protocol, address, port, host header, the thumbprint of the certificate of a secure binding and its SSL flags).
        The other protocols of a site (net.tcp, net.pipe) are left out. The identity of an application pool is never read. A failure is
        thrown, so that the caller can tell a server that could not be read from one that has no site.

        .PARAMETER Server
        FQDN of the server to read.

        .PARAMETER InstallAccount
        The account used for the remote session.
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
        $InstallAccount
    )

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @() `
        -Server $Server `
        -ScriptBlock {
        try {
            $ErrorActionPreference = 'Stop'
            if (-not (Get-Command -Name Get-Website -ErrorAction SilentlyContinue)) {
                Import-Module -Name WebAdministration -DisableNameChecking
            }
            $sites = New-Object -TypeName System.Collections.ArrayList
            foreach ($site in @(Get-Website -ErrorAction Stop)) {
                $bindings = New-Object -TypeName System.Collections.ArrayList
                foreach ($binding in @($site.Bindings.Collection)) {
                    $protocol = "$($binding.protocol)".ToLowerInvariant()
                    if ($protocol -ne 'http' -and $protocol -ne 'https') { continue }
                    # address:port:host, where the address can be an IPv6 address in brackets and the host never has a colon
                    $match = [regex]::Match("$($binding.bindingInformation)", '^(?<ip>.*):(?<port>\d+):(?<host>[^:]*)$')
                    if (-not $match.Success) { continue }
                    $flags = 0
                    [void][int]::TryParse("$($binding.sslFlags)", [ref]$flags)
                    [void]$bindings.Add([PSCustomObject]@{
                            Protocol   = $protocol
                            Ip         = $match.Groups['ip'].Value
                            Port       = [System.Int32]$match.Groups['port'].Value
                            Host       = $match.Groups['host'].Value
                            Thumbprint = "$($binding.certificateHash)"
                            SslFlags   = $flags
                        })
                }
                [void]$sites.Add([PSCustomObject]@{
                        Name     = "$($site.Name)"
                        Id       = "$($site.Id)"
                        State    = "$($site.State)"
                        Pool     = "$($site.applicationPool)"
                        Bindings = @($bindings)
                    })
            }
            return [PSCustomObject]@{ Sites = @($sites); Error = '' }
        }
        catch {
            return [PSCustomObject]@{ Sites = @(); Error = "$($_.Exception.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw, even when the block stops on an error: a
    # server whose IIS could not be read would then have no site. Only an answer that has the sites and no Error is a read.
    $answer = @($result | Where-Object -FilterScript { $null -ne $_ -and $_ -isnot [System.Management.Automation.ErrorRecord] -and $null -ne $_.PSObject.Properties['Sites'] })[0]
    if ($null -eq $answer) {
        $remoteError = @($result | Where-Object -FilterScript { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object -Process { $_.Exception.Message })[0]
        throw $(if ($remoteError) { "the IIS sites of '$Server' could not be read: $remoteError" } else { "the IIS sites of '$Server' could not be read: no answer" })
    }
    if (-not [string]::IsNullOrEmpty("$($answer.Error)")) { throw "the IIS sites of '$Server' could not be read: $($answer.Error)" }
    return $answer
}
