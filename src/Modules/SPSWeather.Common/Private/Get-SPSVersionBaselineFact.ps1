function Get-SPSVersionBaselineFact {
    <#
        .SYNOPSIS
        Reads, on each server of the farm, the versions that the version baseline judges.

        .DESCRIPTION
        One read-only remote call per server, directly to it (one hop, like the other per-server collectors). It gathers facts only, never
        a judgement (that is Get-SPSVersionBaselineRow): the Windows product name, build and revision (OsName, OsBuild, OsUbr), the .NET
        Framework Release key and its version text (DotNetRelease, DotNetVersion: 4.8.04161), and the file versions of the files that the CVE of the baseline name (DotNetFiles, a list of Name and Version;
        System.Web.dll by default, the file that the fix for CVE-2026-142748 changes), the file version of Microsoft.SharePoint.dll, which is the build that the server runs (SharePointBuild), and the
        version of the SharePoint Workflow Manager client when it is installed (WorkflowManagerClient, and WorkflowManagerClientState: Absent when
        it is not installed, Installed, or Unreadable when the list of the programs could not be read or an entry of the client has no version).
        With -ReadPrograms it also gives the list of the programs installed on the server (Programs: Name and Version, from the two uninstall
        keys) and ProgramsState (Read, or Unreadable when the keys could not be read), which the applications that the baseline file declares
        are looked for in. The list is read once whatever the number of applications and the file is never sent to the server: the script that
        runs on the server is fixed, and the match is done by Get-SPSVersionBaselineProgramMatch.

        A value that cannot be read is left as 0, -1 or '' and the others are still given: the judge says which one was not read. A server
        that cannot be reached gives a fact with an Error text, never an exception, and the other servers are still read. Nothing is
        changed on a server.

        .PARAMETER Server
        FQDN of the farm entry point, used to build the FQDN of the other servers.

        .PARAMETER InstallAccount
        The account used for the remote sessions.

        .PARAMETER Farm
        Farm label written in the Farm column of the result.

        .PARAMETER Servers
        The servers of the farm. Without it, only the entry point is read.

        .PARAMETER DotNetFile
        The names of the files of the .NET Framework whose version is read (System.Web.dll by default). A name that is a path is not read.

        .PARAMETER ReadPrograms
        Gives the list of the programs of each server (Programs, ProgramsState), for the applications that the baseline file declares. Without it
        the list is not given.

        .EXAMPLE
        $facts = Get-SPSVersionBaselineFact -Server $spTargetServer -InstallAccount $ADM -Farm 'CONTENT' -Servers $spServers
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

        [Parameter()]
        [System.String]
        $Farm = 'SPS',

        [Parameter()]
        [System.String[]]
        $Servers,

        [Parameter()]
        [System.String[]]
        $DotNetFile = @('System.Web.dll'),

        [Parameter()]
        [switch]
        $ReadPrograms
    )

    if (-not $Servers) { $Servers = @($Server) }
    # A plain DLL name: the files are read in the folder of the runtime, never at a path that a file of the baseline gives
    $files = @($DotNetFile | Where-Object -FilterScript { $_ -match '^[A-Za-z0-9_.\-]+\.dll$' -and $_ -notmatch '\.\.' } | Select-Object -Unique)

    $facts = New-Object -TypeName System.Collections.ArrayList
    foreach ($spServer in @($Servers | Where-Object -FilterScript { $_ })) {
        $name = "$spServer"
        try {
            $remoteServer = Get-SPSServerFqdn -Server $name -EntryPoint $Server
            $result = Invoke-SPSCommand -Credential $InstallAccount `
                -Arguments @{ Farm = $Farm; Server = $name; DotNetFile = $files; ReadPrograms = [bool]$ReadPrograms } `
                -Server $remoteServer `
                -ScriptBlock {
                $params = $args[0]
                $fact = [ordered]@{
                    Farm = "$($params.Farm)"; Server = "$($params.Server)"; Error = ''
                    OsName = ''; OsBuild = 0; OsUbr = -1
                    DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @()
                    SharePointBuild = ''; WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent'
                    ProgramsState = 'NotRead'; Programs = @()
                }
                # Each version is read apart: one that cannot be read does not hide the others
                function Get-FileBuild {
                    param([string]$Path)
                    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
                    $info = (Get-Item -LiteralPath $Path -ErrorAction Stop).VersionInfo
                    return ('{0}.{1}.{2}.{3}' -f $info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart)
                }
                try {
                    $windows = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
                    $fact.OsName = "$($windows.ProductName)"
                    $fact.OsBuild = [int]"$($windows.CurrentBuild)"
                    if ($null -ne $windows.UBR) { $fact.OsUbr = [int]$windows.UBR }
                }
                catch { Write-Verbose -Message "The Windows version could not be read: $($_.Exception.Message)" }
                try {
                    $net = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop
                    if ($null -ne $net.Release) { $fact.DotNetRelease = [int]$net.Release }
                    if ($null -ne $net.Version) { $fact.DotNetVersion = "$($net.Version)".Trim() }
                }
                catch { Write-Verbose -Message "The .NET Framework version could not be read: $($_.Exception.Message)" }
                foreach ($name in @($params.DotNetFile)) {
                    try {
                        if ("$name" -notmatch '^[A-Za-z0-9_.\-]+\.dll$' -or "$name" -match '\.\.') { continue }
                        $version = Get-FileBuild -Path ([System.IO.Path]::Combine($env:windir, 'Microsoft.NET\Framework64\v4.0.30319', "$name"))
                        $fact.DotNetFiles = @($fact.DotNetFiles) + [PSCustomObject]@{ Name = "$name"; Version = $version }
                    }
                    catch { Write-Verbose -Message "The version of $name could not be read: $($_.Exception.Message)" }
                }
                try {
                    $location = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Shared Tools\Web Server Extensions\16.0' -ErrorAction Stop).Location
                    if ($location) { $fact.SharePointBuild = Get-FileBuild -Path ([System.IO.Path]::Combine($location, 'ISAPI\Microsoft.SharePoint.dll')) }
                }
                catch { Write-Verbose -Message "The SharePoint build could not be read: $($_.Exception.Message)" }
                try {
                    # A key that cannot be read is not a client that is not installed: only a list that was read and holds no client is Absent
                    $uninstall = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
                    $programs = @($uninstall | Where-Object -FilterScript { Test-Path -Path $_ -ErrorAction Stop } | ForEach-Object -Process { Get-ItemProperty -Path $_ -ErrorAction Stop })
                    # The same list gives the applications that the baseline file declares: only the name and the version of each program leave the server
                    if ($params.ReadPrograms) {
                        $fact.Programs = @($programs | Where-Object -FilterScript { $_.DisplayName } | ForEach-Object -Process { [PSCustomObject]@{ Name = "$($_.DisplayName)"; Version = "$($_.DisplayVersion)".Trim() } })
                        $fact.ProgramsState = 'Read'
                    }
                    $clients = @($programs | Where-Object -FilterScript { $_.DisplayName -match '^(SharePoint )?Workflow Manager Client' })
                    $versions = @($clients | Where-Object -FilterScript { $_.DisplayVersion } | ForEach-Object -Process { "$($_.DisplayVersion)" } | Sort-Object -Property { try { [System.Version]$_ } catch { [System.Version]'0.0' } } -Descending)
                    if ($versions.Count -gt 0) { $fact.WorkflowManagerClient = $versions[0]; $fact.WorkflowManagerClientState = 'Installed' }
                    elseif ($clients.Count -gt 0) { $fact.WorkflowManagerClientState = 'Unreadable' }
                }
                catch {
                    $fact.WorkflowManagerClientState = 'Unreadable'
                    if ($params.ReadPrograms) { $fact.Programs = @(); $fact.ProgramsState = 'Unreadable' }
                    Write-Verbose -Message "The Workflow Manager client version could not be read: $($_.Exception.Message)"
                }
                return [PSCustomObject]$fact
            }
            # Invoke-Command hands back the error of the remote side as an output, it does not throw: only the facts count
            $read = Get-SPSRemoteAnswer -Result $result -Property 'OsBuild'
            if ($null -ne $read.Answer) { [void]$facts.Add($read.Answer) }
            else { [void]$facts.Add([PSCustomObject]@{ Farm = $Farm; Server = $name; Error = "$($read.Error)" }) }
        }
        catch {
            [void]$facts.Add([PSCustomObject]@{ Farm = $Farm; Server = $name; Error = "$($_.Exception.Message)" })
        }
    }
    return @($facts)
}
