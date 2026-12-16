function Get-SPSSqlMaxDopRow {
    <#
        .SYNOPSIS
        Judges the MAXDOP (max degree of parallelism) of the SQL Server instances of a farm and returns the rows of the SQL MAXDOP section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSSqlStatus, which
        reads them once for each SQL server (read-only): the value of the instance, configured and in use (sys.configurations), and the
        last change that the SQL Server error log keeps (message 15457, sp_readerrorlog).

        SharePoint supports MAXDOP 1 only (Best practices for SQL Server in a SharePoint Server farm). The rows are sorted by severity,
        then by SQL server and check.

        The checks:
        Instance (failure): the value in use is not 1. The row says when it changed and from which value when the error log tells it, and
        says why when it does not: a log that could not be read, or that holds no such message (it may have been recycled), is never an
        empty result taken for "no change".
        Pending (failure when the value that waits is not 1, otherwise warning): the configured value is not the one in use, the change
        waits for RECONFIGURE.
        NotChecked (warning): the instance could not be read. What could not be read is never reported as having no problem.
        Verified (information, nothing to do): the value in use is 1.

        Who changed the value cannot come from the error log (no login in the message): it needs a SQL Server audit or an Extended Events
        session (#187 for IIS).

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Fact
        The facts of Get-SPSSqlStatus, one for each SQL server: SqlServer, Error, Configured, InUse and Log (State: Read, NotFound or
        Unreadable; When, From, To and Error).

        .EXAMPLE
        Get-SPSSqlMaxDopRow -Farm 'CONTENT' -Fact $sqlStatus.MaxDopFacts
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter()]
        [AllowEmptyString()]
        [System.String]
        $Farm = '',

        [Parameter()]
        [AllowNull()]
        $Fact
    )

    # A property of an object that may not be one (a fact that is malformed gives nothing, never an error)
    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function ConvertTo-Number {
        param($Value)
        $number = 0
        if ($null -ne $Value -and [System.Int32]::TryParse("$Value", [ref]$number)) { return $number }
        return $null
    }

    $severityOrder = @{ fail = 0; warn = 1; ok = 2 }
    $fix = "EXEC sp_configure 'max degree of parallelism', 1; RECONFIGURE;"
    # RECONFIGURE installs every pending setting of the instance, not only this one: it is never presented as an isolated reset of the MAXDOP
    $caution = "RECONFIGURE applies every other setting that waits on the instance too (sys.configurations, where value differs from value_in_use): read them first. If sp_configure does not list this option, 'show advanced options' is off: turning it on is a change to review, not part of this fix."
    $findings = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Server, [string]$Check, [string]$Severity, $Value, [string]$Changed, [string]$Detail, [string]$Recommendation)
        [void]$findings.Add([PSCustomObject]@{ SqlServer = $Server; Check = $Check; Severity = $Severity; Value = $Value; Changed = $Changed; Detail = $Detail; Recommendation = $Recommendation })
    }

    foreach ($server in @($Fact | Where-Object -FilterScript { $null -ne $_ })) {
        $name = "$(Get-Value -Object $server -Name 'SqlServer')"
        $readError = "$(Get-Value -Object $server -Name 'Error')"
        $inUse = ConvertTo-Number -Value (Get-Value -Object $server -Name 'InUse')
        $configured = ConvertTo-Number -Value (Get-Value -Object $server -Name 'Configured')

        if ($readError.Length -gt 0 -or $null -eq $inUse) {
            $why = if ($readError.Length -gt 0) { $readError } else { 'the instance returned no value' }
            Add-Finding -Server $name -Check 'NotChecked' -Severity 'warn' -Value $null -Changed '' `
                -Detail "The MAXDOP of this SQL server was not read: $why." `
                -Recommendation 'This is not a finding about the instance. Check that the account of the run can read the SQL server (VIEW SERVER STATE); the check is done again at the next run.'
            continue
        }

        if ($inUse -ne 1) {
            $log = Get-Value -Object $server -Name 'Log'
            $state = "$(Get-Value -Object $log -Name 'State')"
            $when = "$(Get-Value -Object $log -Name 'When')"
            $changed = ''
            $detail = "The MAXDOP of the instance is $inUse, SharePoint supports 1 only."
            if ($state -eq 'Read' -and $when.Length -gt 0) {
                $changed = $when
                $detail += " It was changed from $(Get-Value -Object $log -Name 'From') to $(Get-Value -Object $log -Name 'To') on $when (message 15457 of the SQL Server error log)."
            }
            elseif ($state -eq 'Unreadable') {
                $detail += " The date of the change is not known: the SQL Server error log could not be read ($(Get-Value -Object $log -Name 'Error'))."
            }
            else {
                $detail += ' The date of the change is not known: the SQL Server error log holds no message about it (the log may have been recycled). This is not a proof that it never changed.'
            }
            Add-Finding -Server $name -Check 'Instance' -Severity 'fail' -Value $inUse -Changed $changed -Detail $detail `
                -Recommendation "Set it back to 1: $fix $caution Who changed it needs a SQL Server audit or an Extended Events session: the error log does not hold it."
        }
        else {
            $detail = if ($null -ne $configured -and $configured -eq 1) { 'The MAXDOP of the instance is 1, configured and in use.' } else { 'The MAXDOP of the instance in use is 1.' }
            Add-Finding -Server $name -Check 'Verified' -Severity 'ok' -Value $inUse -Changed '' -Detail $detail -Recommendation ''
        }

        if ($null -ne $configured -and $configured -ne $inUse) {
            if ($configured -ne 1) {
                Add-Finding -Server $name -Check 'Pending' -Severity 'fail' -Value $configured -Changed '' `
                    -Detail "The MAXDOP of the instance is configured to $configured and waits for RECONFIGURE (in use: $inUse). SharePoint supports 1 only." `
                    -Recommendation "Set the configured value back to 1 before anyone runs RECONFIGURE: EXEC sp_configure 'max degree of parallelism', 1; (the value in use is already 1, so nothing else is needed). Until then, the next RECONFIGURE of the instance installs $configured. $caution"
            }
            else {
                Add-Finding -Server $name -Check 'Pending' -Severity 'warn' -Value $configured -Changed '' `
                    -Detail "The MAXDOP of the instance is configured to 1 and waits for RECONFIGURE (in use: $inUse)." `
                    -Recommendation "Run RECONFIGURE so that the value in use is the one configured. $caution"
            }
        }
    }

    $rows = @(foreach ($finding in @($findings | Sort-Object -Property @{ Expression = { $severityOrder[$_.Severity] } }, SqlServer, Check)) {
        [PSCustomObject]@{
            Farm           = $Farm
            SqlServer      = $finding.SqlServer
            Check          = $finding.Check
            Value          = $finding.Value
            Changed        = $finding.Changed
            Detail         = $finding.Detail
            Recommendation = $finding.Recommendation
            IsInfo         = ($finding.Severity -ne 'fail')
        }
    })
    return $rows
}
