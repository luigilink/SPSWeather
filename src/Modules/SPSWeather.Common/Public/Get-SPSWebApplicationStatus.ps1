function Get-SPSWebApplicationStatus {
    <#
        .SYNOPSIS
        Checks the settings of the web applications against what Microsoft documents: the list view threshold, the object cache accounts and,
        when the configuration says what to expect, the SharePoint Designer settings.

        .DESCRIPTION
        The web applications check of the report (section WebApplicationsStatus). These settings are easy to change and hard to notice
        afterwards, and they explain problems that nothing else in the report explains. See the wiki page Web-Applications.

        It reads the web applications once (Get-SPSWebApplicationFact, read-only) and judges the facts with Get-SPSWebApplicationRow. Nothing is
        ever changed: a setting is never written. A farm with nothing to say adds nothing.

        A web application, or a part of one, that could not be read gives a NotChecked row that says so: it is never taken for a web
        application with no problem. Whatever goes wrong, the run is never stopped.

        .PARAMETER Server
        FQDN of the farm entry point.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the rows.

        .PARAMETER Setting
        The result of Get-SPSWeatherWebApplicationSetting. Without it the check works with its defaults.

        .EXAMPLE
        $tbWebApplicationsStatus += Get-SPSWebApplicationStatus -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Setting $webApplicationSetting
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

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherWebApplicationSetting -Config $null }

    # Nothing to read when every check is off, or when the only one left is the Designer check and nothing says what to expect
    $left = @($Setting.Checks | Where-Object -FilterScript { @($Setting.Disabled) -notcontains $_ })
    if ($left.Count -eq 0) { return @() }
    if ($left.Count -eq 1 -and $left[0] -eq 'DesignerPolicy' -and @($Setting.Designer.Keys).Count -eq 0) { return @() }

    $fact = $null
    try { $fact = Get-SPSWebApplicationFact -Server $Server -InstallAccount $InstallAccount -Farm $Farm }
    catch { $fact = [PSCustomObject]@{ Farm = $Farm; WebApplications = @(); Error = "$($_.Exception.Message)" } }
    if ($null -eq $fact) { $fact = [PSCustomObject]@{ Farm = $Farm; WebApplications = @(); Error = 'no answer' } }
    if (-not [string]::IsNullOrEmpty("$($fact.Error)")) {
        Write-Warning -Message "Web applications of farm '$Farm': SharePoint could not be read ($($fact.Error))."
    }

    try {
        return @(Get-SPSWebApplicationRow -Farm $Farm -Setting $Setting -Fact $fact)
    }
    catch {
        Write-Warning -Message "Web applications of farm '$Farm': the settings could not be judged ($($_.Exception.Message))."
        return @([PSCustomObject][ordered]@{
                Farm           = $Farm
                WebApplication = ''
                Check          = 'NotChecked'
                Setting        = ''
                Detail         = "The settings of the web applications could not be judged ($($_.Exception.Message)): the check was not done."
                Recommendation = 'This is not a finding about the web applications. Please report it with the log of the run (https://github.com/luigilink/SPSWeather/issues); the check is done again at the next run.'
                IsInfo         = $true
            })
    }
}
