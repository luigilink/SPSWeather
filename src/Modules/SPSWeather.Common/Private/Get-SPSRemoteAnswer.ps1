function Get-SPSRemoteAnswer {
    <#
        .SYNOPSIS
        Picks the answer of a remote read among what Invoke-SPSCommand returned, and says what went wrong when there is none.

        .DESCRIPTION
        Invoke-Command does not throw for an error of the remote side: it hands the error record back as an output, even when the remote
        block sets ErrorActionPreference to Stop (read on Windows PowerShell 5.1). A reader that takes whatever comes back would take a
        failure for an empty read: a server whose IIS cannot be read would have no site. An answer is an object that has the property the
        reader expects; when it also has an Error text that is not empty, the remote block failed and said so.

        Returns Answer (the object, $null when there is none) and Error ('' when the read worked, else what the remote side reported, or
        'no answer').

        .PARAMETER Result
        What Invoke-SPSCommand returned.

        .PARAMETER Property
        The property that the answer of the reader has.

        .EXAMPLE
        $read = Get-SPSRemoteAnswer -Result $result -Property 'Sites'
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter()]
        [AllowNull()]
        $Result,

        [Parameter(Mandatory = $true)]
        [System.String]
        $Property
    )

    $items = @($Result | Where-Object -FilterScript { $null -ne $_ })
    $answer = @($items | Where-Object -FilterScript { $_ -isnot [System.Management.Automation.ErrorRecord] -and $null -ne $_.PSObject.Properties[$Property] })[0]
    if ($null -eq $answer) {
        $reported = @($items | Where-Object -FilterScript { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object -Process { $_.Exception.Message })[0]
        return [PSCustomObject]@{ Answer = $null; Error = $(if ($reported) { "$reported" } else { 'no answer' }) }
    }
    $written = if ($null -ne $answer.PSObject.Properties['Error']) { "$($answer.Error)" } else { '' }
    return [PSCustomObject]@{ Answer = $answer; Error = $written }
}
