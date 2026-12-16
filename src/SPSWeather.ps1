<#
    .SYNOPSIS
    SPSWeather script for SharePoint Server

    .DESCRIPTION
    SPSWeather is a PowerShell script tool to get farm information and send it by mail

    .PARAMETER ConfigFile
    Need parameter ConfigFile, example:
    PS D:\> E:\SCRIPT\SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1'

    .PARAMETER EnableSmtp
    DEPRECATED (removed in 4.0.0): set SMTPEnabled = $true in the environment configuration file
    instead. While SMTPEnabled is not defined, the switch still enables the email notification
    (so scheduled tasks created by earlier versions keep working); when SMTPEnabled is defined,
    the configuration file takes precedence and the switch is ignored.
    PS D:\> E:\SCRIPT\SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1' -EnableSmtp

    .PARAMETER Action
    Use the Action parameter to manage the scheduled task. Accepted values:
    Install (add the SPSWeather task, InstallAccount required), Uninstall (remove
    the task and stored secret), or Default (run the health check). Defaults to Default.
    PS D:\> E:\SCRIPT\SPSWeather.ps1 -Action Install -InstallAccount (Get-Credential) -ConfigFile 'contoso-PROD.psd1'

    .PARAMETER InstallAccount
    Need parameter InstallAccount when you use -Action Install
    PS D:\> E:\SCRIPT\SPSWeather.ps1 -Action Install -InstallAccount (Get-Credential) -ConfigFile 'contoso-PROD.psd1'

    .EXAMPLE
    SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1'
    SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1' -Action Install -InstallAccount (Get-Credential)
    SPSWeather.ps1 -ConfigFile 'contoso-PROD.psd1' -Action Uninstall

    .NOTES
    FileName:	SPSWeather.ps1
    Author:		luigilink (Jean-Cyril DROUHIN)
    Date:		Ocotober 15, 2024
    Version:	Defined by the SPSWeather.Common module manifest (ModuleVersion)

    .LINK
    https://spjc.fr/
    https://github.com/luigilink/SPSWeather
#>
param
(
    [Parameter(Position = 1, Mandatory = $true)]
    [System.String]
    $ConfigFile,

    [Parameter(Position = 2)]
    [switch]
    $EnableSmtp,

    [Parameter(Position = 3)]
    [ValidateSet('Install', 'Uninstall', 'Default', IgnoreCase = $true)]
    [System.String]
    $Action = 'Default',

    [Parameter(Position = 4)]
    [System.Management.Automation.PSCredential]
    $InstallAccount
)

#region Main
# ===================================================================================
#
# SPSWeather Script - MAIN Region
#
# ===================================================================================
Clear-Host
$Host.UI.RawUI.WindowTitle = "SPSWeather script running on $env:COMPUTERNAME"
$script:HelperModulePath = Join-Path -Path $PSScriptRoot -ChildPath 'Modules'
Import-Module -Name (Join-Path -Path $script:HelperModulePath -ChildPath 'SPSWeather.Common\SPSWeather.Common.psd1') -Force

if (Test-Path $ConfigFile) {
    $envCfg = Import-PowerShellDataFile -Path $ConfigFile
    $Application = $envCfg.ApplicationName
    $Environment = $envCfg.ConfigurationName
    $ExclusionRules = $envCfg.ExclusionRules
}
else {
    Throw "Missing $ConfigFile"
}

# Define variable
$spsWeatherVersion = (Get-Module -Name 'SPSWeather.Common').Version.ToString()
$getDateFormatted = Get-Date -Format yyyy-MM-dd
$spWeatherFileName = "$($Application)-$($Environment)-$($getDateFormatted)"
$spWeatherTaskName = Get-SPSWeatherTaskName -Application $Application -Environment $Environment
$currentUser = ([Security.Principal.WindowsIdentity]::GetCurrent()).Name
$scriptRootPath = Split-Path -parent $MyInvocation.MyCommand.Definition
$pathLogsFolder = Join-Path -Path $scriptRootPath -ChildPath 'Logs'
$pathResultsFolder = Join-Path -Path $scriptRootPath -ChildPath 'Results'
$pathConfigFolder = Join-Path -Path $scriptRootPath -ChildPath 'Config'

$pathLogFile = Join-Path -Path $pathLogsFolder -ChildPath ($spWeatherFileName + '.log')
$DateStarted = Get-date
$psVersion = ($host).Version.ToString()

# The Logs folder must exist before Start-Transcript (it is not created by the
# Results/Config init below, which runs later).
if (-Not (Test-Path -Path $pathLogsFolder)) {
    $null = New-Item -ItemType Directory -Path $pathLogsFolder -Force
}

Start-Transcript -Path $pathLogFile -IncludeInvocationHeader
Write-Output '-------------------------------------'
Write-Output "| Automated Script - SPSWeather v$spsWeatherVersion"
Write-Output "| Started on : $DateStarted by $currentUser"
Write-Output "| PowerShell Version: $psVersion"
Write-Output '-------------------------------------'

# Email behavior (after Start-Transcript, so the warnings are kept in the log of an unattended run)
$smtpSetting = Resolve-SPSSmtpSetting -Config $envCfg -EnableSmtp:$EnableSmtp
foreach ($smtpMessage in $smtpSetting.Messages) { Write-Warning -Message $smtpMessage }

# Display language of the dashboard and the email (Language in the configuration, en-US by
# default). An unavailable language falls back to English with a warning.
$languageSetting = Resolve-SPSWeatherLanguage -Language $envCfg.Language
foreach ($languageMessage in $languageSetting.Messages) { Write-Warning -Message $languageMessage }

# Check UserName and Password if Install action is used
if ($Action -eq 'Install') {
    if ($null -eq $InstallAccount) {
        Write-Warning -Message ('SPSWeather: -Action Install is set. Please set also InstallAccount ' + `
                "parameter. `nSee https://github.com/luigilink/SPSWeather/wiki for details.")
        Break
    }
    else {
        $UserName = $InstallAccount.UserName
        $Password = $InstallAccount.GetNetworkCredential().Password
        $currentDomain = 'LDAP://' + ([ADSI]'').distinguishedName
        Write-Output "Checking Account `"$UserName`" ..."
        $dom = New-Object System.DirectoryServices.DirectoryEntry($currentDomain, $UserName, $Password)
        if ($null -eq $dom.Path) {
            Write-Warning -Message "Password Invalid for user:`"$UserName`""
            Break
        }
    }
}

# Initialize required folders
# Check if the path exists
if (-Not (Test-Path -Path $pathResultsFolder)) {
    # If the path does not exist, create the directory
    New-Item -ItemType Directory -Path $pathResultsFolder
}
if (-Not (Test-Path -Path $pathConfigFolder)) {
    # If the path does not exist, create the directory
    New-Item -ItemType Directory -Path $pathConfigFolder
}

$tbUpgradeListItems = @()
$tbhealthListItems = @()
$tbSPAPIHttpStatus = @()
$tbSPSSitesHttpStatus = @()
$tbSPTimerService = @()
$tbSPSfailedJobs = @()
$tbSPSolutions = @()
$tbSPSSearchEntCrawlStatus = @()
$tbSPSSearchEntCrawlLogs = @()
$tbSPSSearchEntTopology = @()
$tbSearchCrawlStatus = @()
$tbAppFabricStatus = @()
$tbUSPAudienceStatus = @()
$tbIISApplicationPoolStatus = @()
$tbIISWorkerProcessStatus = @()
$tbIISSiteCertStatus = @()
$tbIISDriftStatus = @()
$tbOfficeOnlineStatus = @()
$tbKerberosSpnStatus = @()
$tbWebApplicationsStatus = @()
$tbVersionBaselineStatus = @()
$tbSYSEventViewerAppErrors = @()
$tbSYSLastRebootStatus = @()
$tbSYSDOTNETVersion = @()
$tbSYSDiskUsageStatus = @()
$tbSPWeatherListInfo = @()
$tbSPSContentDBStatus = @()
$tbSQLInstanceStatus = @()
$tbSQLDatabaseStatus = @()
$tbSPSLimitStatus = @()
$tbSQLDiskStatus = @()
$tbSQLAvailabilityStatus = @()
$tbSQLAliasStatus = @()
$tbSQLMaxDopStatus = @()

# Check Permission Level
if (-NOT ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {
    Write-Warning -Message 'You do not have Administrator rights to run this script!`nPlease re-run this script as an Administrator!'
    Break
}
else {
    Write-Output "Setting power management plan to `"High Performance`"..."
    Start-Process -FilePath "$env:SystemRoot\system32\powercfg.exe" `
        -ArgumentList '/s 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' `
        -NoNewWindow

    if ($Action -eq 'Uninstall') {
        # Remove SPSWeather script from scheduled Task
        Remove-SPSSheduledTask -TaskName $spWeatherTaskName

        # Remove the stored secret from secrets.psd1 (if present)
        Set-SPSSecret -CredentialKey $envCfg.CredentialKey -ConfigPath $pathConfigFolder -Remove

        Add-SPSWeatherEvent -Message "SPSWeather scheduled task '$spWeatherTaskName' removed on $env:COMPUTERNAME." -EntryType 'Information' -EventID 1002
        Write-Output "SPSWeather uninstalled: task '$spWeatherTaskName' and secret '$($envCfg.CredentialKey)' removed."
    }
    elseif ($Action -eq 'Install') {
        # Persist the service credential as a DPAPI-encrypted SecureString in
        # secrets.psd1. Run -Action Install AS the service account so the value can be
        # decrypted at run time by the scheduled task.
        Set-SPSSecret -CredentialKey $envCfg.CredentialKey -Credential $InstallAccount -ConfigPath $pathConfigFolder

        # Add SPSWeather script in a new scheduled Task. The task has no working directory, so
        # -ConfigFile is written as a full path (Convert-Path also stops here when it does not
        # exist). The deprecated -EnableSMTP switch is only dropped when the configuration
        # defines SMTPEnabled: removing it blindly would silently stop the emails of
        # configurations that still rely on the switch.
        $keepEnableSmtp = -not $smtpSetting.ConfigDefinesEnabled
        $taskArguments = Get-SPSWeatherTaskArgument -ScriptRoot $scriptRootPath -ConfigFile (Convert-Path -LiteralPath $ConfigFile) -KeepEnableSmtp:$keepEnableSmtp
        if ($keepEnableSmtp) {
            Write-Warning -Message "SMTPEnabled is not defined in ${ConfigFile}: the scheduled task keeps the deprecated -EnableSMTP switch. Add SMTPEnabled = `$true to the configuration file and run -Action Install again to drop it."
        }
        Add-SPSSheduledTask -ExecuteAsCredential $InstallAccount -TaskName $spWeatherTaskName -ActionArguments $taskArguments

        # Configure the CredSSP client role so this host (which may not be a SharePoint
        # server) can reach the farms. The server side stays owned by DSC on the farms.
        # Delegate to the farm entry points first, then enumerate each farm's member
        # servers remotely through that entry point (the health check reaches every
        # member, not just the entry point) and delegate to all of them. If enumeration
        # fails, degrade gracefully and keep the entry-point delegation.
        $domainSuffix = $envCfg.Domain
        $entryPoints = @($envCfg.Farms | ForEach-Object { "$($_.Server).$($domainSuffix)" } | Where-Object { $_ -and $_ -ne '.' })
        if ($entryPoints.Count -gt 0) {
            [void](Set-SPSCredSSPClient -DelegateComputer $entryPoints)
            Write-Output "CredSSP client configured for farm entry points: $($entryPoints -join ', ')"

            $allTargets = [System.Collections.Generic.List[string]]::new()
            foreach ($ep in $entryPoints) { $allTargets.Add($ep) }
            foreach ($spFarm in $envCfg.Farms) {
                $epFqdn = "$($spFarm.Server).$($domainSuffix)"
                try {
                    $members = Get-SPSServer -Server $epFqdn -InstallAccount $InstallAccount
                    foreach ($m in @($members)) {
                        if ([string]::IsNullOrWhiteSpace($m)) { continue }
                        $mFqdn = if ($m -like '*.*') { $m } else { "$m.$domainSuffix" }
                        if ($allTargets -notcontains $mFqdn) { $allTargets.Add($mFqdn) }
                    }
                }
                catch {
                    Write-Warning "Could not enumerate members of farm '$($spFarm.Name)' via '$epFqdn' to extend CredSSP delegation: $($_.Exception.Message). Delegated to the entry point only; re-run -Action Install once the farm is reachable, or add the member servers manually."
                }
            }
            if ($allTargets.Count -gt $entryPoints.Count) {
                [void](Set-SPSCredSSPClient -DelegateComputer $allTargets.ToArray())
                Write-Output "CredSSP client delegation extended to all farm servers: $($allTargets -join ', ')"
            }
        }

        Add-SPSWeatherEvent -Message "SPSWeather scheduled task '$spWeatherTaskName' installed/updated for $Application/$Environment on $env:COMPUTERNAME." -EntryType 'Information' -EventID 1003
        Write-Output "SPSWeather installed: task '$spWeatherTaskName' created/updated and secret '$($envCfg.CredentialKey)' stored."
    }
    else {
        # Initialize Security
        $scriptFQDN = $envCfg.Domain
        $credential = Get-SPSSecret -CredentialKey $envCfg.CredentialKey -ConfigPath $pathConfigFolder
        if ($null -ne $credential) {
            New-Variable -Name 'ADM' -Value $credential -Force
        }
        else {
            Throw "Credential '$($envCfg.CredentialKey)' was not found in Config\secrets.psd1. Run SPSWeather.ps1 -Action Install as the service account, or populate secrets.psd1 manually. See the wiki for details."
        }
        $spFarms = $envCfg.Farms
        # Thresholds: the values used here are the ones recorded in the run journal
        $limitSetting = Get-SPSWeatherLimitSetting -Config $envCfg
        $eventLogSetting = Get-SPSWeatherEventLogSetting -Config $envCfg
        $iisDriftSetting = Get-SPSWeatherIisDriftSetting -Config $envCfg
        $officeOnlineSetting = Get-SPSWeatherOfficeOnlineSetting -Config $envCfg
        $searchCrawlSetting = Get-SPSWeatherSearchCrawlSetting -Config $envCfg
        $kerberosSpnSetting = Get-SPSWeatherKerberosSpnSetting -Config $envCfg
        $webApplicationSetting = Get-SPSWeatherWebApplicationSetting -Config $envCfg
        $versionBaselineSetting = Get-SPSWeatherVersionBaselineSetting -Config $envCfg -ConfigFolder $pathConfigFolder
        $runSetting = Get-SPSWeatherRunSetting -Config $envCfg -ConfigFile $ConfigFile -LimitSetting $limitSetting -EventLogSetting $eventLogSetting -IisDriftSetting $iisDriftSetting -OfficeOnlineSetting $officeOnlineSetting -KerberosSpnSetting $kerberosSpnSetting -SearchCrawlSetting $searchCrawlSetting -VersionBaselineSetting $versionBaselineSetting -WebApplicationSetting $webApplicationSetting
        foreach ($settingMessage in $runSetting.Messages) { Write-Warning -Message $settingMessage }
        foreach ($limitMessage in $limitSetting.Messages) { Write-Warning -Message $limitMessage }
        foreach ($eventLogMessage in $eventLogSetting.Messages) { Write-Warning -Message $eventLogMessage }
        foreach ($iisDriftMessage in $iisDriftSetting.Messages) { Write-Warning -Message $iisDriftMessage }
        foreach ($officeOnlineMessage in $officeOnlineSetting.Messages) { Write-Warning -Message $officeOnlineMessage }
        foreach ($searchCrawlMessage in $searchCrawlSetting.Messages) { Write-Warning -Message $searchCrawlMessage }
        foreach ($kerberosSpnMessage in $kerberosSpnSetting.Messages) { Write-Warning -Message $kerberosSpnMessage }
        foreach ($webApplicationMessage in $webApplicationSetting.Messages) { Write-Warning -Message $webApplicationMessage }
        foreach ($versionBaselineMessage in $versionBaselineSetting.Messages) { Write-Warning -Message $versionBaselineMessage }
        $cockpitSetting = Resolve-SPSCockpitSetting -Config $envCfg -Application $Application -Environment $Environment -ResultsFolder $pathResultsFolder
        foreach ($cockpitMessage in $cockpitSetting.Messages) { Write-Warning -Message $cockpitMessage }
        $sqlDiskThreshold = $runSetting.Value.SQLDiskFreeThresholdPercent
        $sqlBackupMaxAge = $runSetting.Value.SQLBackupMaxAgeDays
        $jsonHistoryRetentionDays = $runSetting.Value.JsonHistoryRetentionDays
        $emailMaxItemsPerArea = $runSetting.Value.EmailMaxItemsPerArea
        $logRetentionDays = $runSetting.Value.LogRetentionDays
        $pathHistoryFolder = Join-Path -Path $pathResultsFolder -ChildPath 'history'
        # Track only the farms actually reached: an unreachable farm (skipped below)
        # must not be published/emailed as healthy.
        $probedFarms = New-Object System.Collections.ArrayList
        # EmailMode = 'Consolidated': one entry per farm, used to build a single email at the end.
        # A farm that cannot be reached still gets one (a grey card), so it is never left out.
        $consolidatedEntries = @{}
        # Emails actually sent, to tell at the end of the run whether every expected email went out.
        $mailsSent = 0
        Add-SPSWeatherEvent -Message "SPSWeather $spsWeatherVersion started for $Application/$Environment on $env:COMPUTERNAME." -EntryType 'Information' -EventID 1000
        # An unattended run has nobody watching the console: also record the email configuration
        # warnings in the Event Log, so a mail that stops being sent leaves a trace.
        foreach ($smtpMessage in $smtpSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather email configuration: $smtpMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($languageMessage in $languageSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather language configuration: $languageMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($settingMessage in $runSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather configuration: $settingMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($limitMessage in $limitSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather limits configuration: $limitMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($eventLogMessage in $eventLogSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather event log configuration: $eventLogMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($iisDriftMessage in $iisDriftSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather IIS drift configuration: $iisDriftMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($officeOnlineMessage in $officeOnlineSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather Office Online Server configuration: $officeOnlineMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($searchCrawlMessage in $searchCrawlSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather Search crawl settings configuration: $searchCrawlMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($kerberosSpnMessage in $kerberosSpnSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather Kerberos SPN configuration: $kerberosSpnMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($webApplicationMessage in $webApplicationSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather web applications configuration: $webApplicationMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($versionBaselineMessage in $versionBaselineSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather version baseline configuration: $versionBaselineMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($cockpitMessage in $cockpitSetting.Messages) {
            Add-SPSWeatherEvent -Message "SPSWeather cockpit configuration: $cockpitMessage" -EntryType 'Warning' -EventID 2001
        }
        foreach ($spFarm in $spFarms) {
            $spTargetServer = "$($spFarm.Server).$($scriptFQDN)"
            Write-Output '--------------------------------------------------------------'
            Write-Output "Farm: $($spFarm.Name) - Targeted Server: $spTargetServer"
            # Per-farm resilience: probe the target with the first remote call. If the
            # server cannot be reached over CredSSP, log it and move on to the next farm
            # instead of aborting the whole run (or, before 2.0.1, running locally).
            try {
                $spsVersion = Get-SPSVersion -Server $spTargetServer `
                    -InstallAccount $ADM
            }
            catch {
                Write-Warning -Message "Skipping farm '$($spFarm.Name)': '$spTargetServer' is unreachable. $($_.Exception.Message)"
                Add-SPSWeatherEvent -Message "SPSWeather skipped farm '$($spFarm.Name)' ($spTargetServer) which was unreachable: $($_.Exception.Message)" -EntryType 'Error' -EventID 3001
                $consolidatedEntries["$($spFarm.Name)"] = [PSCustomObject]@{ Name = "$($spFarm.Name)"; Server = "$($spFarm.Server)"; Reachable = $false }
                continue
            }

            Write-Output "SharePoint Version: $spsVersion"
            [void]$probedFarms.Add("$($spFarm.Name)")

            # Get list of SharePoint Servers
            Write-Output "Getting list of SharePoint Servers of farm $($spFarm.Name)"
            $spServers = Get-SPSServer -Server $spTargetServer `
                -InstallAccount $ADM

            foreach ($spServer in $spServers) { Write-Output "* $($spServer)" }

            # Get Health Analyzer list on Central Admin site
            if (-not($ExclusionRules.Contains('HealthStatus'))) {
                Write-Output 'Getting Health Status from SharePoint Central Administration'
                $tbhealthListItems += Get-SPSHealthStatusFromCA -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }

            # Get SharePoint Upgrade Status
            Write-Output 'Getting SharePoint Upgrade Status'
            $tbUpgradeListItems += Get-SPSUpgradeStatus -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            # Get SharePoint API Status
            if (-not($ExclusionRules.Contains('APIHttpStatus'))) {
                Write-Output 'Getting SharePoint Trust Farm Status'
                $tbSPAPIHttpStatus += Get-SPSAPIHttpStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }
            # Get SharePoint All SPSIte HTTP Status
            if (-not($ExclusionRules.Contains('SPSiteHttpStatus'))) {
                Write-Output 'Getting SharePoint SPSite HTTP Status'
                $tbSPSSitesHttpStatus += Get-SPSSiteHttpStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }
            # Get SharePoint Timer Service Instances Status (each one must be Online)
            if (-not($ExclusionRules.Contains('TimerServiceStatus'))) {
                Write-Output 'Getting SharePoint Timer Service Instances Status'
                $tbSPTimerService += Get-SPSTimerServiceStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }
            # Get SharePoint Failed TimerJob Status
            if (-not($ExclusionRules.Contains('FailedTimerJob'))) {
                Write-Output 'Getting SharePoint Failed TimerJob Status'
                $tbSPSfailedJobs += Get-SPSFailedTimerJob -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }
            # Get SharePoint Solution Deployment Status
            if (-not($ExclusionRules.Contains('WSPStatus'))) {
                Write-Output 'Getting SharePoint Solution Deployment Status'
                $tbSPSolutions += Get-SPSSolutionStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)"
            }

            # Get Search Enterprise Service Information
            Write-Output 'Getting Search Enterprise Service Content Last Crawl'
            $tbSPSSearchEntCrawlStatus += Get-SPSSearchEntCrawlStatus -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            Write-Output 'Getting Search Enterprise Service Content Crawl Logs'
            $tbSPSSearchEntCrawlLogs += Get-SPSSearchEntCrawlLogs -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            Write-Output 'Getting Search Enterprise Service Topology Status'
            $tbSPSSearchEntTopology += Get-SPSSearchEntTopology -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            # The crawl settings of the content sources against the Microsoft best practices (read-only)
            if (-not($ExclusionRules.Contains('SearchCrawlStatus'))) {
                Write-Output 'Checking the Search crawl settings'
                $tbSearchCrawlStatus += Get-SPSSearchCrawlStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Setting $searchCrawlSetting
            }

            # Get Distributed Cache Service
            Write-Output 'Getting SharePoint Distributed Cache Status'
            $tbAppFabricStatus += Get-AppFabricStatus -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            # Get User Profile Audience Compilation Status
            Write-Output 'Getting SharePoint User Profile Audience Compilation Status'
            $tbUSPAudienceStatus += Get-USPAudienceStatus -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            # Get Content Database Status
            Write-Output 'Getting SharePoint Content Database Status'
            $tbSPSContentDBStatus += Get-SPSContentDBStatus -Server $spTargetServer `
                -InstallAccount $ADM `
                -Farm "$($spFarm.Name)"

            if ($null -ne $spServers) {
                # Get IIS status for each SPServer
                Write-Output 'Getting Application Pool Status for Each SharePoint Server'
                $tbIISApplicationPoolStatus += Get-SYSIISAppPoolStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Servers $spServers

                # Get IIS Worker Process (W3WP.exe) Status for each SPServer
                if (-not($ExclusionRules.Contains('IISW3WPStatus'))) {
                    Write-Output 'Getting Worker Process Status for Each SharePoint Server'
                    $tbIISWorkerProcessStatus += Get-SYSIISW3WPEXEStatus -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Servers $spServers
                }

                # Get IIS Certificat for each SPServer
                Write-Output 'Getting WebSite SSL Certificate Status for Each SharePoint Server'
                $tbIISSiteCertStatus += Get-SYSIISSiteCertStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Servers $spServers `
                    -Expiration 90

                # Manual changes made in IIS: IIS against SharePoint, and the servers against each other (read-only, MinRole aware)
                if (-not($ExclusionRules.Contains('IISDriftStatus'))) {
                    Write-Output 'Checking the IIS settings against SharePoint for Each SharePoint Server'
                    $tbIISDriftStatus += Get-SPSIisDriftStatus -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Servers $spServers `
                        -Setting $iisDriftSetting
                }

                # The link between SharePoint and each Office Online Server: discovery, proof key, zone, authentication (read-only)
                if (-not($ExclusionRules.Contains('OfficeOnlineStatus'))) {
                    Write-Output 'Checking the link with the Office Online Server'
                    $tbOfficeOnlineStatus += Get-SPSOfficeOnlineStatus -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Servers $spServers `
                        -Setting $officeOnlineSetting
                }

                # The SPNs of the web applications that use Kerberos: registered on the account of the application pool, and on no other (read-only)
                if (-not($ExclusionRules.Contains('KerberosSpnStatus'))) {
                    Write-Output 'Checking the SPNs of the Kerberos web applications'
                    $tbKerberosSpnStatus += Get-SPSKerberosSpnStatus -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Setting $kerberosSpnSetting
                }

                # Get Last Reboot Status
                Write-Output 'Getting Last Reboot Status for Each SharePoint Server'
                $tbSYSLastRebootStatus += Get-SYSLastRebootStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Servers $spServers

                # Get .net framework version. The version baseline says the version in the rows of its .NET Framework section, but not for a server that
                # it says nothing about (the check excluded or its CVE check turned off, an exception, nothing to judge): this table is kept for those servers
                Write-Output 'Getting .Net Framework Version for Each SharePoint Server'
                $tbSYSDOTNETVersion += Get-SYSDOTNETVersion -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Servers $spServers

                # Get Errors from Event Viewer Application
                if (-not($ExclusionRules.Contains('EvtViewerStatus'))) {
                    Write-Output 'Getting Event Viewer Application Errors for Each SharePoint Server'
                    $tbSYSEventViewerAppErrors += Get-SYSEvtAppErrors -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Servers $spServers `
                        -Setting $eventLogSetting
                }

                # Get Disk Usage for each SPServer
                Write-Output 'Getting Disk Usage for Each SharePoint Server'
                $tbSYSDiskUsageStatus += Get-SYSDiskUsageStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Servers $spServers `
                    -WarningPercentage 20
            }
            elseif (-not($ExclusionRules.Contains('VersionBaselineStatus'))) {
                # Without the list of the servers nothing can be said about their versions: that is told, never left out
                $tbVersionBaselineStatus += [PSCustomObject][ordered]@{
                    Farm           = "$($spFarm.Name)"
                    Server         = ''
                    Product        = 'Versions'
                    Check          = 'NotChecked'
                    Target         = ''
                    Detail         = 'The list of the servers of the farm could not be read: the versions of the servers were not checked.'
                    Recommendation = 'This is not a finding about the servers. Check that the account of the run can read the servers of the farm (Get-SPServer); the check is done again at the next run.'
                    IsInfo         = $true
                }
            }

            $sqlStatus = $null
            # Get SQL Server health for the farm (Tier 1+2+3), unless every SQL
            # check is excluded. Get-SPSSqlStatus discovers the SQL servers from
            # Get-SPDatabase and queries them with dependency-free ADO.NET.
            $sqlExclusions = @('SQLInstanceStatus', 'SQLDatabaseStatus', 'SQLDiskStatus', 'SQLAvailabilityStatus', 'SQLAliasStatus', 'SQLMaxDopStatus')
            if (@($sqlExclusions | Where-Object { -not $ExclusionRules.Contains($_) }).Count -gt 0) {
                Write-Output "Getting SQL Server health for farm $($spFarm.Name)"
                $sqlStatus = Get-SPSSqlStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -DiskFreeThresholdPercent $sqlDiskThreshold `
                    -BackupMaxAgeDays $sqlBackupMaxAge `
                    -DeclaredSqlServers $spFarm.SqlServers
                if (-not $ExclusionRules.Contains('SQLInstanceStatus')) { $tbSQLInstanceStatus += $sqlStatus.Instances }
                if (-not $ExclusionRules.Contains('SQLDatabaseStatus')) { $tbSQLDatabaseStatus += $sqlStatus.Databases }
                if (-not $ExclusionRules.Contains('SQLDiskStatus')) { $tbSQLDiskStatus += $sqlStatus.Disks }
                if (-not $ExclusionRules.Contains('SQLAvailabilityStatus')) { $tbSQLAvailabilityStatus += $sqlStatus.Availability }
                if (-not $ExclusionRules.Contains('SQLAliasStatus')) { $tbSQLAliasStatus += $sqlStatus.Aliases }
                if (-not $ExclusionRules.Contains('SQLMaxDopStatus')) { $tbSQLMaxDopStatus += $sqlStatus.MaxDop }
            }

            # The versions the servers run against the version baseline file: the end of support, the CVE and the security updates that a build does not
            # fix, a minimum version (read-only). It comes after the SQL checks: the versions of the SQL servers are the instances that they read.
            if ($null -ne $spServers) {
                if (-not($ExclusionRules.Contains('VersionBaselineStatus'))) {
                    Write-Output 'Checking the versions of the servers against the version baseline'
                    if ($null -eq $sqlStatus) { Write-Output 'SQL Server is not judged against the version baseline: every SQL check is in ExclusionRules, so the SQL servers were not read' }
                    $tbVersionBaselineStatus += Get-SPSVersionBaselineStatus -Server $spTargetServer `
                        -InstallAccount $ADM `
                        -Farm "$($spFarm.Name)" `
                        -Servers $spServers `
                        -Setting $versionBaselineSetting `
                        -SqlInstance @($(if ($null -ne $sqlStatus) { $sqlStatus.Instances })) `
                        -ConfigFolder $pathConfigFolder
                }
            }

            # The settings of the web applications against what Microsoft documents: the list view threshold, the object cache accounts and the Designer values that the
            # configuration expects (read-only). It reads the entry point only, so it does not wait for the list of the servers of the farm.
            if (-not($ExclusionRules.Contains('WebApplicationsStatus'))) {
                Write-Output 'Checking the settings of the web applications'
                $tbWebApplicationsStatus += Get-SPSWebApplicationStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm "$($spFarm.Name)" `
                    -Setting $webApplicationSetting
            }

            # Supported limits of SharePoint (content database size, sites per database, web applications, ...). A farm below every
            # threshold gives no row. It judges the sections collected above, so it comes after them; it never stops the run.
            if (-not $ExclusionRules.Contains('LimitStatus')) {
                Write-Output "Checking the supported limits of farm $($spFarm.Name)"
                $limitFarm = "$($spFarm.Name)"
                $tbSPSLimitStatus += Get-SPSLimitStatus -Server $spTargetServer `
                    -InstallAccount $ADM `
                    -Farm $limitFarm `
                    -Setting $limitSetting `
                    -SqlDatabase @($(if ($null -ne $sqlStatus) { $sqlStatus.Databases }) | Where-Object { $_ -and "$($_.Farm)" -eq $limitFarm }) `
                    -ContentDatabaseStatus @($tbSPSContentDBStatus | Where-Object { $_ -and "$($_.Farm)" -eq $limitFarm }) `
                    -DistributedCache @($tbAppFabricStatus | Where-Object { $_ -and "$($_.Farm)" -eq $limitFarm }) `
                    -ApplicationPool @($tbIISApplicationPoolStatus | Where-Object { $_ -and "$($_.Farm)" -eq $limitFarm }) `
                    -SearchTopology @($tbSPSSearchEntTopology | Where-Object { $_ -and "$($_.Farm)" -eq $limitFarm })
            }
        }

        $tbSPWeatherListInfo = Get-SPWeatherListInfo -Version $spsWeatherVersion `
            -PSVersion $psVersion `
            -UserAccount $currentUser `
            -DateStarted $DateStarted `
            -DateEnded (Get-Date) `
            -Environment $Environment `
            -Application $Application

        # One section for each product of the version baseline: a card line with its own table for each
        $versionSections = Get-SPSVersionBaselineSection -Row $tbVersionBaselineStatus -DotNetVersion $tbSYSDOTNETVersion

        Write-Output 'Assembling the SPSWeather report object:'
        $reportSections = [ordered]@{
            SPHealthAnalyzer         = $tbhealthListItems
            SPUpgradeStatus          = $tbUpgradeListItems
            SPAPIHttpStatus          = $tbSPAPIHttpStatus
            SPSSitesHttpStatus       = $tbSPSSitesHttpStatus
            SPTimerServiceStatus     = $tbSPTimerService
            SPFailedTimerJobs        = $tbSPSfailedJobs
            SPSolutionDeployment     = $tbSPSolutions
            SPSearchLastCrawlStatus  = $tbSPSSearchEntCrawlStatus
            SPSearchCrawlLogs        = $tbSPSSearchEntCrawlLogs
            SPSSearchEntTopology     = $tbSPSSearchEntTopology
            SearchCrawlStatus        = $tbSearchCrawlStatus
            AppFabricStatus          = $tbAppFabricStatus
            USPAudienceStatus        = $tbUSPAudienceStatus
            IISApplicationPoolStatus = $tbIISApplicationPoolStatus
            IISWorkerProcessStatus   = $tbIISWorkerProcessStatus
            IISWebSiteCertStatus     = $tbIISSiteCertStatus
            IISDriftStatus           = $tbIISDriftStatus
            OfficeOnlineStatus       = $tbOfficeOnlineStatus
            KerberosSpnStatus        = $tbKerberosSpnStatus
            WebApplicationsStatus    = $tbWebApplicationsStatus
            VersionWindowsServerStatus    = $versionSections['VersionWindowsServerStatus']
            VersionSharePointServerStatus = $versionSections['VersionSharePointServerStatus']
            VersionDotNetFrameworkStatus  = $versionSections['VersionDotNetFrameworkStatus']
            VersionWorkflowManagerStatus  = $versionSections['VersionWorkflowManagerStatus']
            VersionSqlServerStatus        = $versionSections['VersionSqlServerStatus']
            VersionApplicationStatus      = $versionSections['VersionApplicationStatus']
            VersionBaselineStatus         = $versionSections['VersionBaselineStatus']
            SYSEventViewerAppErrors  = $tbSYSEventViewerAppErrors
            SYSDiskUsageStatus       = $tbSYSDiskUsageStatus
            SYSLastRebootStatus      = $tbSYSLastRebootStatus
            SYSDOTNETVersion         = $versionSections['SYSDOTNETVersion']
            SPWeatherListInfo        = $tbSPWeatherListInfo
            SPSContentDBStatus       = $tbSPSContentDBStatus
            SQLInstanceStatus        = $tbSQLInstanceStatus
            SQLDatabaseStatus        = $tbSQLDatabaseStatus
            SQLDiskStatus            = $tbSQLDiskStatus
            SQLAvailabilityStatus    = $tbSQLAvailabilityStatus
            SQLAliasStatus           = $tbSQLAliasStatus
            SQLMaxDopStatus          = $tbSQLMaxDopStatus
            SPSLimitStatus           = $tbSPSLimitStatus
        }
        # --- Per-farm reporting (Opt.1: one dashboard + one short email per farm) ---
        # The aggregate $reportSections span every farm; slice them per farm, then render
        # a hosted dashboard and send a short alert email for each one. Only farms that
        # were actually reached ($probedFarms) are rendered - an unreachable farm has
        # empty sections and must not be published/emailed as healthy.
        $dashboardCfg = $envCfg.Dashboard
        $dashOutputPath = if ($null -ne $dashboardCfg -and -not [string]::IsNullOrWhiteSpace($dashboardCfg.OutputPath)) { $dashboardCfg.OutputPath } else { $pathResultsFolder }
        $dashBaseUrl = if ($null -ne $dashboardCfg) { "$($dashboardCfg.Url)".TrimEnd('/') } else { '' }
        if (-not (Test-Path -Path $dashOutputPath)) { $null = New-Item -ItemType Directory -Path $dashOutputPath -Force }

        # The chart shows 30 bars: up to 29 past runs plus the current one (appended by
        # the renderer). This is a run count, independent of the day-based history retention.
        $historyBars = 29

        # The dashboards link to the cockpit only when this run produces it (same folder, so the file name is enough)
        $dashboardCockpitLink = if ($cockpitSetting.Enabled) { @{ CockpitFile = $cockpitSetting.FileName } } else { @{} }

        foreach ($farmName in @($probedFarms)) {
            # Property access is case-insensitive, so $_.Farm matches both 'Farm' and 'farm'.
            $farmSections = [ordered]@{}
            foreach ($entry in $reportSections.GetEnumerator()) {
                $farmSections[$entry.Key] = @($entry.Value | Where-Object { $_ -and ("$($_.Farm)" -eq $farmName) })
            }
            $farmResult = ConvertTo-SPSWeatherReport -Section $farmSections

            $farmJson = [PSCustomObject]@{}
            foreach ($section in $farmResult.Report.PSObject.Properties) {
                $farmJson | Add-Member -MemberType NoteProperty -Name $section.Name -Value $section.Value
            }

            # Stable per-farm names (no date: the hosted dashboard URL and json snapshot are
            # overwritten each run; the time dimension lives in the history folder).
            $safeFarm = ($farmName -replace '[^A-Za-z0-9_-]', '_')
            $farmStem = "$($Application)-$($Environment)-$($safeFarm)"
            $farmJsonFile = Join-Path -Path $pathResultsFolder -ChildPath ($farmStem + '.json')
            $farmHistFolder = Join-Path -Path $pathHistoryFolder -ChildPath $safeFarm
            $dashFile = Join-Path -Path $dashOutputPath -ChildPath ($farmStem + '-dashboard.html')
            $dashUrl = if ($dashBaseUrl) { "$dashBaseUrl/$($farmStem)-dashboard.html" } else { '' }
            $farmServer = "$((@($spFarms | Where-Object { "$($_.Name)" -eq $farmName }) | Select-Object -First 1).Server)"
            $consolidatedEntries[$farmName] = [PSCustomObject]@{ Name = $farmName; Server = $farmServer; Reachable = $true; Report = $farmJson; Summary = $farmResult.Summary; DashboardUrl = $dashUrl }

            # Per-farm resilience: a failure rendering or mailing one farm must not abort
            # the others. Log it and move on (no silent broad Trap).
            try {
                # History: archive the previous snapshot, build the past-runs series, write the new one.
                [void](Backup-SPSWeatherJsonFile -Path $farmJsonFile -HistoryFolder $farmHistFolder -RetentionDays $jsonHistoryRetentionDays -ErrorAction SilentlyContinue)
                $farmHistory = Get-SPSWeatherHistory -HistoryFolder $farmHistFolder -NamePrefix "$farmStem-" -Max $historyBars -ErrorAction SilentlyContinue
                $farmJson | ConvertTo-Json -Depth 6 | Set-Content -Path $farmJsonFile -Force

                $runDuration = '{0:hh\:mm\:ss}' -f ((Get-Date) - $DateStarted)
                [void](Export-SPSWeatherReport -InputObject $farmJson `
                        -OutputFile $dashFile `
                        -Farm $farmName `
                        -Application $Application `
                        -Environment $Environment `
                        -Version $spsWeatherVersion `
                        -ExecutedBy $currentUser `
                        -Duration $runDuration `
                        -History $farmHistory `
                        -Language $languageSetting.Culture `
                        -Setting $runSetting.Record `
                        @dashboardCockpitLink)
                Write-Output " * Dashboard: $dashFile"

                if ($smtpSetting.Mode -eq 'PerFarm') {
                    $mailHTMLBody = ConvertTo-SPSWeatherEmailBody -InputObject $farmJson `
                        -Summary $farmResult.Summary `
                        -Farm $farmName `
                        -Application $Application `
                        -Environment $Environment `
                        -Version $spsWeatherVersion `
                        -ExecutedBy $currentUser `
                        -Duration $runDuration `
                        -DashboardUrl $dashUrl `
                        -MaxItemsPerArea $emailMaxItemsPerArea `
                        -Language $languageSetting.Culture
                }

                # Outcome from the shared severity counts: failures -> ALERT/High,
                # warnings only -> WARN/Normal, otherwise OK.
                $failCount = [int]$farmResult.Summary.Fail
                $warnCount = [int]$farmResult.Summary.Warn
                if ($failCount -gt 0) { $farmAlert = 'ALERT'; $farmPriority = 'High' }
                elseif ($warnCount -gt 0) { $farmAlert = 'WARN'; $farmPriority = 'Normal' }
                else { $farmAlert = 'OK'; $farmPriority = 'Normal' }
                $mailSubject = "[$farmAlert] $Application/$Environment/$farmName - SPSWeather"

                if ($farmResult.IsAlert) {
                    Add-SPSWeatherEvent -Message "SPSWeather outcome $farmAlert for $Application/$Environment farm '$farmName' ($failCount failing and $warnCount warning kind(s) of check; $([int]$farmResult.Summary.RowFail) failure(s) and $([int]$farmResult.Summary.RowWarn) warning(s) in all). Dashboard: $dashFile." -EntryType 'Warning' -EventID 2000
                }
                else {
                    Add-SPSWeatherEvent -Message "SPSWeather completed with no alert for $Application/$Environment farm '$farmName'." -EntryType 'Information' -EventID 1001
                }

                # Preview: keep the email body next to the JSON snapshot (overwritten at each run),
                # before any send attempt, so it can be reviewed without an SMTP relay.
                if ($smtpSetting.Preview -and $smtpSetting.Mode -eq 'PerFarm') {
                    $mailPreviewFile = Join-Path -Path $pathResultsFolder -ChildPath ($farmStem + '-mail.html')
                    Set-Content -Path $mailPreviewFile -Value $mailHTMLBody -Encoding UTF8 -Force
                    Write-Output " * Email preview ($mailSubject): $mailPreviewFile"
                }

                if ($smtpSetting.Send -and $smtpSetting.Mode -eq 'PerFarm') {
                    $SmtpToAddress = $envCfg.SMTPToAddress
                    $SmtpFromAddress = $envCfg.SMTPFromAddress
                    $SmtpServerAddress = $envCfg.SMTPServer
                    Write-Output '--------------------------------------------------------------'
                    Write-Output "Sending Email for farm '$farmName'"
                    Write-Output " * To: $SmtpToAddress"
                    Write-Output " * From: $SmtpFromAddress"
                    Write-Output " * SmtpServer: $SmtpServerAddress"
                    Send-MailMessage -To $SmtpToAddress `
                        -From $SmtpFromAddress `
                        -Subject $mailSubject `
                        -Body $mailHTMLBody `
                        -BodyAsHtml `
                        -Encoding 'UTF8' `
                        -SmtpServer $SmtpServerAddress `
                        -Priority $farmPriority `
                        -ea stop
                    $mailsSent++
                    Write-Output "Email sent successfully to $SmtpToAddress"
                }
            }
            catch {
                Write-Output $_
                Add-SPSWeatherEvent -Message "SPSWeather failed to produce the dashboard/email for $Application/$Environment farm '$farmName'. Exception: $($_.Exception.Message)" -EntryType 'Error' -EventID 3000
            }
        }

        # EmailMode = 'Consolidated': one email for all the farms of the environment, built from the
        # entries collected above (configuration order; unreachable farms included).
        if ($smtpSetting.Mode -eq 'Consolidated' -and ($smtpSetting.Preview -or $smtpSetting.Send)) {
            try {
                $consolidatedInput = @($spFarms | ForEach-Object -Process { $consolidatedEntries["$($_.Name)"] } | Where-Object -FilterScript { $_ })
                if ($consolidatedInput.Count -gt 0) {
                    $consolidatedDuration = '{0:hh\:mm\:ss}' -f ((Get-Date) - $DateStarted)
                    $consolidatedMail = ConvertTo-SPSWeatherConsolidatedEmail -FarmResult $consolidatedInput `
                        -Application $Application `
                        -Environment $Environment `
                        -Version $spsWeatherVersion `
                        -ExecutedBy $currentUser `
                        -Duration $consolidatedDuration `
                        -Language $languageSetting.Culture `
                        -CockpitUrl $(if ($cockpitSetting.Enabled) { $cockpitSetting.Url } else { '' })

                    if ($smtpSetting.Preview) {
                        $mailPreviewFile = Join-Path -Path $pathResultsFolder -ChildPath ("$($Application)-$($Environment)-mail.html")
                        Set-Content -Path $mailPreviewFile -Value $consolidatedMail.Body -Encoding UTF8 -Force
                        Write-Output " * Email preview ($($consolidatedMail.Subject)): $mailPreviewFile"
                    }

                    if ($smtpSetting.Send) {
                        $SmtpToAddress = $envCfg.SMTPToAddress
                        $SmtpFromAddress = $envCfg.SMTPFromAddress
                        $SmtpServerAddress = $envCfg.SMTPServer
                        Write-Output '--------------------------------------------------------------'
                        Write-Output "Sending the consolidated Email ($($consolidatedInput.Count) farm(s))"
                        Write-Output " * To: $SmtpToAddress"
                        Write-Output " * From: $SmtpFromAddress"
                        Write-Output " * SmtpServer: $SmtpServerAddress"
                        Send-MailMessage -To $SmtpToAddress `
                            -From $SmtpFromAddress `
                            -Subject $consolidatedMail.Subject `
                            -Body $consolidatedMail.Body `
                            -BodyAsHtml `
                            -Encoding 'UTF8' `
                            -SmtpServer $SmtpServerAddress `
                            -Priority $consolidatedMail.Priority `
                            -ea stop
                        $mailsSent++
                        Write-Output "Email sent successfully to $SmtpToAddress"
                    }
                }
            }
            catch {
                Write-Output $_
                Add-SPSWeatherEvent -Message "SPSWeather failed to produce the consolidated email for $Application/$Environment. Exception: $($_.Exception.Message)" -EntryType 'Error' -EventID 3000
            }
        }

        # Run journal: one record per run
        $mailExpected = if ($smtpSetting.Mode -eq 'Consolidated') { [int]($consolidatedEntries.Count -gt 0) } else { $probedFarms.Count }
        # Sending was requested but a missing relay setting turned it off: failed
        $mailOutcome = if ($smtpSetting.SendRequested -and -not $smtpSetting.Send) { 'failed' }
        elseif (-not ($smtpSetting.Send -or $smtpSetting.Preview)) { 'disabled' }
        elseif (-not $smtpSetting.Send) { 'preview' }
        elseif ($mailExpected -eq 0) { 'none' }
        elseif ($mailsSent -ge $mailExpected) { 'sent' }
        else { 'failed' }
        $journalFarms = @($spFarms | ForEach-Object -Process { $consolidatedEntries["$($_.Name)"] } | Where-Object -FilterScript { $_ } | ForEach-Object -Process {
                if ($_.Reachable) {
                    [PSCustomObject]@{ Name = $_.Name; Outcome = 'ok'; Ok = $_.Summary.Ok; Warn = $_.Summary.Warn; Fail = $_.Summary.Fail }
                }
                else {
                    [PSCustomObject]@{ Name = $_.Name; Outcome = 'unreachable' }
                }
            })
        [void](Add-SPSWeatherRunJournalEntry -Path (Join-Path -Path $pathResultsFolder -ChildPath "$($Application)-$($Environment).runs.json") `
                -Started $DateStarted `
                -Duration ((Get-Date) - $DateStarted) `
                -Version $spsWeatherVersion `
                -Language $languageSetting.Culture `
                -EmailMode $smtpSetting.Mode `
                -Mail $mailOutcome `
                -Farm $journalFarms `
                -Setting $runSetting.Record `
                -RetentionDays ([uint32][math]::Max(0, $jsonHistoryRetentionDays)))

        # Cockpit page (opt-in): after the emails and the journal, so it never delays an alert and shows this run.
        if ($cockpitSetting.Enabled) {
            try {
                $cockpitFile = Export-SPSWeatherCockpit -OutputFile $cockpitSetting.Path `
                    -ResultsFolder $pathResultsFolder `
                    -Application $Application `
                    -Environment $Environment `
                    -FarmName @($spFarms | ForEach-Object -Process { "$($_.Name)" }) `
                    -RetentionDays ([uint32][math]::Max(0, $jsonHistoryRetentionDays)) `
                    -Language $languageSetting.Culture `
                    -Version $spsWeatherVersion
                Write-Output " * Cockpit: $cockpitFile"
            }
            catch {
                Write-Output $_
                Add-SPSWeatherEvent -Message "SPSWeather failed to produce the cockpit page for $Application/$Environment. Exception: $($_.Exception.Message)" -EntryType 'Error' -EventID 3002
            }
        }

        # Clean the folder of log files (once per run).
        Clear-SPSLog -path $pathLogsFolder -Retention $logRetentionDays
    }

    Trap { Continue }

    $DateEnded = Get-date
    Write-Output '-----------------------------------------------'
    Write-Output '| Automated Script - SPSWeather'
    Write-Output "| Started on       - $DateStarted |"
    Write-Output "| Completed on     - $DateEnded |"
    Write-Output '-----------------------------------------------'
    Stop-Transcript
    Remove-Variable * -ErrorAction SilentlyContinue;
    Remove-Module *;
    $error.Clear();
    Exit
}
#endregion
