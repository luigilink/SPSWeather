function ConvertTo-SPSVersionBaselineRegex {
    <#
        .SYNOPSIS
        Compiles the DisplayName pattern of an application that the version baseline declares, with a match timeout.

        .DESCRIPTION
        The file of the baseline is edited by a site, so a pattern is never trusted: it is compiled without regard to case, with a timeout of one
        second, so that a pattern that backtracks without end stops the match instead of the run. Returns the compiled expression, or $null when
        the pattern is empty or is not a valid expression. Used by the loader, to refuse such a pattern, and by Get-SPSVersionBaselineProgramMatch.

        .PARAMETER Pattern
        The regular expression.

        .EXAMPLE
        ConvertTo-SPSVersionBaselineRegex -Pattern '^Notepad\+\+'
    #>
    [CmdletBinding()]
    [OutputType([System.Text.RegularExpressions.Regex])]
    param
    (
        [Parameter()]
        [AllowNull()]
        [System.String]
        $Pattern
    )

    if ([string]::IsNullOrEmpty($Pattern)) { return $null }
    try {
        $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        return [System.Text.RegularExpressions.Regex]::new($Pattern, $options, [System.TimeSpan]::FromSeconds(1))
    }
    catch { return $null }
}
