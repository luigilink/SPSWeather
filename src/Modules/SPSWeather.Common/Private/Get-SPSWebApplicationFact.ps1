function Get-SPSWebApplicationFact {
    <#
        .SYNOPSIS
        Reads, once, the settings of each web application that the web application check judges.

        .DESCRIPTION
        One read-only remote call to the farm entry point. It gathers facts only, never a judgement (that is Get-SPSWebApplicationRow). For
        each web application (Central Administration included): its display name, whether it is Central Administration, whether it uses
        claims authentication, and three parts that are read apart, so that one that cannot be read never hides the others and says why:
        Throttle (MaxItemsPerThrottledOperation, MaxItemsPerThrottledOperationWarningLevel), ObjectCache (the Portal Super User and the Portal
        Super Reader accounts that the properties portalsuperuseraccount and portalsuperreaderaccount give, as text, '' when the property is
        absent, with the types of the user policy that each account has on the web application: FullControl, FullRead and so on) and Designer
        (the settings that Get-SPDesignerSettings gives for the web application). A password is never read, and the policies are only used
        for the two accounts.

        A failure to read the web applications is returned as an Error text, never thrown, and never as a farm with no web application. A
        part that cannot be read is an error text of that part (ThrottleError, ObjectCacheError, DesignerError) and its values are left empty.

        .PARAMETER Server
        FQDN of the farm entry point, where the read runs once.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Farm
        Farm label written in the Farm column of the result.
    #>
    [CmdletBinding()]
    [OutputType([System.Object])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Server,

        [Parameter()]
        [System.Management.Automation.PSCredential]
        $InstallAccount,

        [Parameter()]
        [System.String]
        $Farm = 'SPS'
    )

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ Farm = $Farm } `
        -Server $Server `
        -ScriptBlock {
        $params = $args[0]
        try {
            # The cmdlets of SharePoint report many failures as non-terminating errors: every read stops on the first, so that an incomplete
            # read is an Error and never a farm that has no web application
            $ErrorActionPreference = 'Stop'
            function Get-PolicyType {
                param($Application, [string]$Account)
                $types = New-Object -TypeName System.Collections.ArrayList
                if ([string]::IsNullOrWhiteSpace($Account)) { return @() }
                foreach ($policy in @($Application.Policies | Where-Object -FilterScript { $null -ne $_ -and "$($_.UserName)".Trim() -ieq $Account.Trim() })) {
                    foreach ($binding in @($policy.PolicyRoleBindings | Where-Object -FilterScript { $null -ne $_ })) {
                        $type = "$($binding.Type)".Trim()
                        if ($type -and $types -notcontains $type) { [void]$types.Add($type) }
                    }
                }
                return @($types)
            }

            $apps = New-Object -TypeName System.Collections.ArrayList
            foreach ($app in @(Get-SPWebApplication -IncludeCentralAdministration -ErrorAction Stop)) {
                if ($null -eq $app) { continue }
                $entry = [ordered]@{
                    Name                    = "$($app.DisplayName)"
                    IsCentralAdministration = [System.Boolean]$app.IsAdministrationWebApplication
                    Claims                  = [System.Boolean]$app.UseClaimsAuthentication
                    Throttle                = $null
                    ThrottleError           = ''
                    ObjectCache             = $null
                    ObjectCacheError        = ''
                    Designer                = $null
                    DesignerError           = ''
                }
                try {
                    $entry.Throttle = [PSCustomObject]@{
                        Threshold    = $app.MaxItemsPerThrottledOperation
                        WarningLevel = $app.MaxItemsPerThrottledOperationWarningLevel
                    }
                }
                catch { $entry.ThrottleError = "$($_.Exception.Message)" }
                try {
                    $user = ''
                    $reader = ''
                    if ($app.Properties.ContainsKey('portalsuperuseraccount')) { $user = "$($app.Properties['portalsuperuseraccount'])".Trim() }
                    if ($app.Properties.ContainsKey('portalsuperreaderaccount')) { $reader = "$($app.Properties['portalsuperreaderaccount'])".Trim() }
                    $entry.ObjectCache = [PSCustomObject]@{
                        SuperUser        = $user
                        SuperReader      = $reader
                        SuperUserPolicy  = @(Get-PolicyType -Application $app -Account $user)
                        SuperReaderPolicy = @(Get-PolicyType -Application $app -Account $reader)
                    }
                }
                catch { $entry.ObjectCacheError = "$($_.Exception.Message)" }
                try {
                    $designer = Get-SPDesignerSettings -WebApplication $app -ErrorAction Stop
                    $entry.Designer = [PSCustomObject]@{
                        AllowDesigner                       = $designer.AllowDesigner
                        AllowRevertFromTemplate             = $designer.AllowRevertFromTemplate
                        AllowMasterPageEditing              = $designer.AllowMasterPageEditing
                        ShowURLStructure                    = $designer.ShowURLStructure
                        AllowCreateDeclarativeWorkflow      = $designer.AllowCreateDeclarativeWorkflow
                        AllowSavePublishDeclarativeWorkflow = $designer.AllowSavePublishDeclarativeWorkflow
                        RequiredDesignerVersion             = "$($designer.RequiredDesignerVersion)".Trim()
                    }
                }
                catch { $entry.DesignerError = "$($_.Exception.Message)" }
                [void]$apps.Add([PSCustomObject]$entry)
            }
            return [PSCustomObject]@{ Farm = "$($params.Farm)"; WebApplications = @($apps); Error = '' }
        }
        catch {
            return [PSCustomObject]@{ Farm = "$($params.Farm)"; WebApplications = @(); Error = "$($_.Exception.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
    $read = Get-SPSRemoteAnswer -Result $result -Property 'WebApplications'
    if ($null -eq $read.Answer) {
        return [PSCustomObject]@{ Farm = "$Farm"; WebApplications = @(); Error = "$($read.Error)" }
    }
    return $read.Answer
}
