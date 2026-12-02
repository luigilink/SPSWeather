function Get-SPSEventDetail {
    <#
        .SYNOPSIS
        Says what an event reports, in one line, and what makes two events the same finding.

        .DESCRIPTION
        For the event 8313 of SharePoint Foundation (a failure to reach an endpoint of a service application), read from the insertion
        strings of the event, not from its message, which follows the language of the server: the process that reported it, the service
        (the .svc of the endpoint) and the server of the endpoint that failed, with the numbers of active and of failed endpoints. Two
        events of the same service on the same server are the same finding (Key). For any other event, or an 8313 that does not have
        the expected strings, the first line of the message, on one line, cut at 200 characters.

        Returns Kind (EndpointFailure or Message), Key ('' for a message), Process, Service, EndpointHost, Active, Failed and Text.

        .PARAMETER EventFact
        The event, as the collector hands it over: Id, Provider, Strings and Message.

        .EXAMPLE
        Get-SPSEventDetail -EventFact $fact
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $EventFact
    )

    $strings = @()
    if ($null -ne $EventFact -and $null -ne $EventFact.Strings) { $strings = @($EventFact.Strings) }

    if ($null -ne $EventFact -and "$($EventFact.Id)" -eq '8313' -and "$($EventFact.Provider)" -like '*SharePoint Foundation*' -and $strings.Count -ge 9) {
        $url = "$($strings[8])".Trim().TrimEnd('.')
        $match = [regex]::Match($url, '^https?://([^/:\s]+)(?::\d+)?/(?:[^/\s]+/)*([^/\s]+)$')
        if ($match.Success) {
            $process = "$($strings[1])".Trim()
            $service = $match.Groups[2].Value
            $endpointHost = $match.Groups[1].Value.ToLowerInvariant()
            $active = $null; $failed = $null
            $number = 0
            if ([int]::TryParse("$($strings[6])".Trim(), [ref]$number)) { $active = $number }
            if ([int]::TryParse("$($strings[7])".Trim(), [ref]$number)) { $failed = $number }
            $text = "$service on $endpointHost"
            if ($process) { $text = "${process}: $text" }
            if ($null -ne $active -and $null -ne $failed) { $text += " (active $active, failed $failed)" }
            return [PSCustomObject]@{
                Kind = 'EndpointFailure'; Key = "$endpointHost|$service"; Process = $process; Service = $service
                EndpointHost = $endpointHost; Active = $active; Failed = $failed; Text = $text
            }
        }
    }

    $line = ''
    if ($null -ne $EventFact -and $null -ne $EventFact.Message) {
        foreach ($candidate in ("$($EventFact.Message)" -split '[\r\n]+')) {
            $clean = ([regex]::Replace($candidate, '[\x00-\x1F\x7F]', ' ') -replace '\s+', ' ').Trim()
            if ($clean) { $line = $clean; break }
        }
    }
    if ($line.Length -gt 200) { $line = $line.Substring(0, 197) + '...' }
    return [PSCustomObject]@{ Kind = 'Message'; Key = ''; Process = ''; Service = ''; EndpointHost = ''; Active = $null; Failed = $null; Text = $line }
}
