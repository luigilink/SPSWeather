function ConvertTo-SPSVersionBaselineRegex {
    <#
        .SYNOPSIS
        Compiles the DisplayName pattern of an application that the version baseline declares, with a match timeout.

        .DESCRIPTION
        The file of the baseline is edited by a site, so a pattern is never trusted: it is compiled without regard to case, with a timeout of one
        second, so that a pattern that backtracks without end stops the match instead of the run. Returns the compiled expression, or $null when
        the pattern is empty or is not a valid expression. Used by the loader, to refuse such a pattern, and by Get-SPSVersionBaselineProgramMatch.

        The whole expression is anchored at the start of the name: every alternative of ^Notepad|Code must begin the name, so that a program whose
        name only holds a word of the pattern never takes part in the choice of the version. The pattern is compiled alone first, so that one that
        is not valid on its own (^a)|(b) is never made valid by the group that anchors it.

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
        $timeout = [System.TimeSpan]::FromSeconds(1)
        $null = [System.Text.RegularExpressions.Regex]::new($Pattern, $options, $timeout)
        return [System.Text.RegularExpressions.Regex]::new("\A(?:$Pattern)", $options, $timeout)
    }
    catch { return $null }
}
