function Get-SPSIisConfigHistory {
    <#
        .SYNOPSIS
        Reads the versions of the IIS configuration that IIS keeps (the configuration history) and the live configuration of one server, to date the changes made in IIS.

        .DESCRIPTION
        One read-only remote call to the server (a direct session, so that there is no second hop). It gathers facts only, never a
        judgement (that is Get-SPSIisDriftRow). IIS keeps a copy of applicationHost.config, in a folder CFGHISTORY_nnnnnnnnnn, each
        time the configuration changes. The time of a version is the LastWriteTime of the copy of the file (the moment that content was
        written, that is when the change happened), not the time of its folder. A change made less than two minutes ago is only in the
        live file: the live configuration is read as the last version, and the version of the history that has the same time as the live
        one is left out.

        Only what is needed is taken from each version: the sites (name, identifier, application pool of the root application, and the
        HTTP and HTTPS bindings as 'protocol bindingInformation' with the protocol in lower case) and the application pools (name,
        identity type, and the user name of a pool that runs under a specific account). The password of a pool is never read. The files are parsed
        without any DTD or external entity.

        Returns Enabled (false when the history is turned off or its folder does not exist: that is a state, not an error), Versions
        (oldest first, the live configuration last, named 'live'; none when the history is not enabled, since the live
        configuration alone dates nothing; the same when the folder has no copy) and Error ('' when the read worked). A failure to read
        the whole thing is thrown, so that the caller can tell it from an empty history: the settings of the history that cannot be read
        (a value that is not set is the default of IIS), the live file, and any copy of the history that cannot be read or parsed (a gap
        would let a change be dated across the missing copy); the names of the copies are in the message.

        .PARAMETER Server
        FQDN of the server to read.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER HistoryPath
        The folder of the history. Read from IIS (system.applicationHost/configHistory) when omitted. For tests.

        .PARAMETER ConfigPath
        The live applicationHost.config. The one of the Windows folder when omitted. For tests.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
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
        $HistoryPath = '',

        [Parameter()]
        [System.String]
        $ConfigPath = ''
    )

    # The block runs on the remote server, where nothing of this module exists: the paths go through the arguments
    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ HistoryPath = "$HistoryPath"; ConfigPath = "$ConfigPath" } `
        -Server $Server `
        -ScriptBlock {
        $params = $args[0]
        try {
            $ErrorActionPreference = 'Stop'
            $section = 'system.applicationHost/configHistory'
            $apphost = 'MACHINE/WEBROOT/APPHOST'
            $identityTypes = @('LocalSystem', 'LocalService', 'NetworkService', 'SpecificUser', 'ApplicationPoolIdentity')

            # An attribute of the configuration comes as its value, or as an object that holds it. A read that fails is not
            # answered with a default: the error is the one of the whole read. Only a value that is not set means the default of IIS.
            $readSetting = {
                param([string]$Name)
                if (-not (Get-Command -Name Get-WebConfigurationProperty -ErrorAction SilentlyContinue)) {
                    Import-Module -Name WebAdministration -DisableNameChecking
                }
                $value = Get-WebConfigurationProperty -PSPath $apphost -Filter $section -Name $Name -ErrorAction Stop
                if ($null -ne $value -and $value -isnot [System.ValueType] -and $value -isnot [System.String] -and $null -ne $value.PSObject.Properties['Value']) { $value = $value.Value }
                return $value
            }

            $historyPath = "$($params.HistoryPath)"
            if ([string]::IsNullOrWhiteSpace($historyPath)) {
                $configured = & $readSetting 'path'
                if (-not [string]::IsNullOrWhiteSpace("$configured")) { $historyPath = [System.Environment]::ExpandEnvironmentVariables("$configured") }
            }
            if ([string]::IsNullOrWhiteSpace($historyPath)) { $historyPath = Join-Path -Path "$($env:SystemDrive)" -ChildPath 'inetpub\history' }

            $configPath = "$($params.ConfigPath)"
            if ([string]::IsNullOrWhiteSpace($configPath)) { $configPath = Join-Path -Path "$($env:windir)" -ChildPath 'System32\inetsrv\config\applicationHost.config' }

            $setting = & $readSetting 'enabled'
            $enabled = $true
            if ($null -ne $setting -and "$setting" -ne '') {
                if ($setting -is [System.Boolean]) { $enabled = $setting }
                elseif ("$setting" -ieq 'true') { $enabled = $true }
                elseif ("$setting" -ieq 'false') { $enabled = $false }
                else { throw "the value '$setting' of the history setting 'enabled' is not a boolean" }
            }
            if (-not $enabled -or -not (Test-Path -LiteralPath $historyPath -PathType Container)) {
                return [PSCustomObject]@{ Enabled = $false; Versions = @(); Error = '' }
            }

            # No DTD and no external entity: a file that has a DOCTYPE is refused
            $readSettings = [System.Xml.XmlReaderSettings]::new()
            $readSettings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
            $readSettings.XmlResolver = $null
            $readVersion = {
                param([string]$Name, [string]$File)
                $time = [System.IO.File]::GetLastWriteTime($File)
                $document = [System.Xml.XmlDocument]::new()
                $document.XmlResolver = $null
                $reader = [System.Xml.XmlReader]::Create($File, $readSettings)
                try { $document.Load($reader) }
                finally { $reader.Dispose() }

                $defaultType = "$($document.SelectSingleNode('/configuration/system.applicationHost/applicationPools/applicationPoolDefaults/processModel/@identityType').Value)"
                if ([string]::IsNullOrEmpty($defaultType)) { $defaultType = 'ApplicationPoolIdentity' }
                $defaultUser = "$($document.SelectSingleNode('/configuration/system.applicationHost/applicationPools/applicationPoolDefaults/processModel/@userName').Value)"
                $defaultPool = "$($document.SelectSingleNode('/configuration/system.applicationHost/sites/applicationDefaults/@applicationPool').Value)"
                if ([string]::IsNullOrEmpty($defaultPool)) { $defaultPool = 'DefaultAppPool' }

                $sites = New-Object -TypeName System.Collections.ArrayList
                foreach ($node in @($document.SelectNodes('/configuration/system.applicationHost/sites/site'))) {
                    # The pool of the root application, else the default of the site, else the default of all the sites
                    $pool = "$($node.SelectSingleNode("application[@path='/']/@applicationPool").Value)"
                    if ([string]::IsNullOrEmpty($pool)) { $pool = "$($node.SelectSingleNode('applicationDefaults/@applicationPool').Value)" }
                    if ([string]::IsNullOrEmpty($pool)) { $pool = $defaultPool }
                    $bindings = New-Object -TypeName System.Collections.ArrayList
                    foreach ($binding in @($node.SelectNodes('bindings/binding'))) {
                        $protocol = "$($binding.GetAttribute('protocol'))".ToLowerInvariant()
                        if ($protocol -ne 'http' -and $protocol -ne 'https') { continue }
                        [void]$bindings.Add("$protocol $($binding.GetAttribute('bindingInformation'))")
                    }
                    [void]$sites.Add([PSCustomObject]@{
                            Name     = "$($node.GetAttribute('name'))"
                            Id       = "$($node.GetAttribute('id'))"
                            Pool     = $pool
                            Bindings = [System.String[]]@($bindings)
                        })
                }

                $pools = New-Object -TypeName System.Collections.ArrayList
                foreach ($node in @($document.SelectNodes('/configuration/system.applicationHost/applicationPools/add'))) {
                    $model = $node.SelectSingleNode('processModel')
                    $type = ''
                    $user = ''
                    $ownUser = $null
                    if ($null -ne $model) {
                        $type = "$($model.GetAttribute('identityType'))"
                        if ($model.HasAttribute('userName')) { $ownUser = "$($model.GetAttribute('userName'))" }
                    }
                    if ([string]::IsNullOrEmpty($type)) { $type = $defaultType }
                    $number = 0
                    if ([int]::TryParse($type, [ref]$number) -and $number -ge 0 -and $number -lt $identityTypes.Count) { $type = $identityTypes[$number] }
                    # Only the user name is read (the one of the pool, else the one of the defaults), never the password
                    if ($type -eq 'SpecificUser') { $user = $(if ($null -ne $ownUser) { $ownUser } else { $defaultUser }) }
                    [void]$pools.Add([PSCustomObject]@{ Name = "$($node.GetAttribute('name'))"; IdentityType = $type; User = $user })
                }
                [PSCustomObject]@{ Name = $Name; Time = $time; Sites = @($sites); Pools = @($pools) }
            }

            $folders = @(Get-ChildItem -LiteralPath $historyPath -Directory -ErrorAction Stop | Where-Object -FilterScript { $_.Name -match '^CFGHISTORY_(\d+)$' })
            # The order is the one of the number of the version, whatever the number of digits: fewer digits (leading zeros left out) is a smaller number
            $ordered = @($folders | Sort-Object -Property @{ Expression = { ($_.Name -replace '^CFGHISTORY_0*', '').Length } }, @{ Expression = { $_.Name -replace '^CFGHISTORY_0*', '' } }, @{ Expression = { $_.Name } })

            # A history with no copy dates nothing, and the live configuration alone does not either
            if ($ordered.Count -eq 0) { return [PSCustomObject]@{ Enabled = $true; Versions = @(); Error = '' } }

            $live = & $readVersion 'live' $configPath
            $versions = New-Object -TypeName System.Collections.ArrayList
            $failed = New-Object -TypeName System.Collections.ArrayList
            foreach ($folder in $ordered) {
                $file = [System.IO.Path]::Combine($folder.FullName, 'applicationHost.config')
                # The copy that has the time of the live file is the live file: it is not read
                if ([System.IO.File]::GetLastWriteTime($file).Ticks -eq $live.Time.Ticks) { continue }
                try { [void]$versions.Add((& $readVersion $folder.Name $file)) }
                catch { [void]$failed.Add("$($folder.Name) ($($_.Exception.Message))") }
            }
            # A copy that is missing would let a change be dated across the gap: the read fails
            if ($failed.Count -gt 0) { throw "$($failed -join '; ')" }
            [void]$versions.Add($live)

            return [PSCustomObject]@{ Enabled = $true; Versions = @($versions); Error = '' }
        }
        catch {
            return [PSCustomObject]@{ Enabled = $false; Versions = @(); Error = "$($_.Exception.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: only an answer that has the versions and no Error is a read
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Versions'
    if (-not [string]::IsNullOrEmpty($read.Error)) { throw "the IIS configuration history of '$Server' could not be read: $($read.Error)" }
    return $read.Answer
}
