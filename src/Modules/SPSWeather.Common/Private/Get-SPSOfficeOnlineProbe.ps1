function Get-SPSOfficeOnlineProbe {
    <#
        .SYNOPSIS
        Asks, from one SharePoint server, for the discovery of each Office Online Server, and says what came back.

        .DESCRIPTION
        One read-only remote call to the server (a direct session, so that there is no second hop), which makes one HTTP GET for each
        endpoint with a short timeout. It gathers facts only, never a judgement (that is Get-SPSOfficeOnlineRow). Each endpoint has
        Reached (an HTTP answer came back, whatever its status), Status, Ms, Valid (an XML document whose root is wopi-discovery), Apps (the
        number of applications it lists), Zones (the names of its net-zone elements), ProofCurrent and ProofOld (the SHA-256 of the key that
        it publishes and of the previous one: the key itself never leaves the server) and Error (what stopped the request or the reading).

        The document is read with its DTD prohibited and no resolver, so that an answer that is not a discovery cannot expand into
        something huge or read anything. The answer of an Office Online Server is not trusted: it is only counted.

        A failure to ask at all (the session) is thrown, so that the caller can tell a server that could not test from one that tested
        and got nothing.

        .PARAMETER Server
        FQDN of the SharePoint server that asks.

        .PARAMETER InstallAccount
        The account used for the remote session.

        .PARAMETER Endpoint
        The addresses of the discovery of the Office Online Servers.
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
        [AllowEmptyCollection()]
        [System.String[]]
        $Endpoint = @()
    )

    if (@($Endpoint).Count -eq 0) { return [PSCustomObject]@{ Endpoints = @(); Error = '' } }

    $result = Invoke-SPSCommand -Credential $InstallAccount `
        -Arguments @{ Endpoint = @($Endpoint) } `
        -Server $Server `
        -ScriptBlock {
        $params = $args[0]
        try {
            $ErrorActionPreference = 'Stop'
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
            function Get-KeyPrint {
                param($Key)
                if ([string]::IsNullOrEmpty("$Key")) { return '' }
                $hash = [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes("$Key"))
                return ([System.BitConverter]::ToString($hash) -replace '-', '')
            }

            $endpoints = New-Object -TypeName System.Collections.ArrayList
            foreach ($url in @($params.Endpoint)) {
                $entry = [PSCustomObject]@{ Endpoint = "$url"; Reached = $false; Status = 0; Ms = 0; Valid = $false; Apps = 0; Zones = @(); ProofCurrent = ''; ProofOld = ''; Error = '' }
                $content = ''
                $watch = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
                    $entry.Reached = $true
                    $entry.Status = [System.Int32]$response.StatusCode
                    $content = "$($response.Content)"
                }
                catch {
                    # An HTTP error is an answer: the status is what matters. Without a response nothing came back
                    $failed = $_.Exception.Response
                    if ($null -ne $failed -and $null -ne $failed.StatusCode) {
                        $entry.Reached = $true
                        $entry.Status = [System.Int32]$failed.StatusCode
                    }
                    else {
                        $text = "$($_.Exception.Message)" -split "`r?`n" | Select-Object -First 1
                        $entry.Error = "$text".Substring(0, [System.Math]::Min(200, "$text".Length))
                    }
                }
                $watch.Stop()
                $entry.Ms = [System.Int32]$watch.ElapsedMilliseconds

                if ($entry.Status -eq 200 -and -not [string]::IsNullOrWhiteSpace($content)) {
                    try {
                        $settings = New-Object -TypeName System.Xml.XmlReaderSettings
                        $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
                        $settings.XmlResolver = $null
                        $reader = [System.Xml.XmlReader]::Create((New-Object -TypeName System.IO.StringReader -ArgumentList $content), $settings)
                        try {
                            $document = New-Object -TypeName System.Xml.XmlDocument
                            $document.XmlResolver = $null
                            $document.Load($reader)
                        }
                        finally { $reader.Close() }
                        if ($document.DocumentElement.LocalName -eq 'wopi-discovery') {
                            $entry.Valid = $true
                            $entry.Apps = @($document.SelectNodes('//app')).Count
                            $entry.Zones = @($document.SelectNodes('/*/net-zone') | ForEach-Object -Process { $_.GetAttribute('name') })
                            $key = $document.SelectSingleNode('/*/proof-key')
                            if ($null -ne $key) {
                                $entry.ProofCurrent = Get-KeyPrint -Key $key.GetAttribute('value')
                                $entry.ProofOld = Get-KeyPrint -Key $key.GetAttribute('oldvalue')
                            }
                        }
                    }
                    catch { $entry.Error = 'the answer is not a valid XML document' }
                }
                [void]$endpoints.Add($entry)
            }
            return [PSCustomObject]@{ Endpoints = @($endpoints); Error = '' }
        }
        catch {
            return [PSCustomObject]@{ Endpoints = @(); Error = "$($_.Exception.Message)" }
        }
    }

    # Invoke-Command hands back the error of the remote side as an output, it does not throw: a server that could not test is not one that
    # tested fine
    $read = Get-SPSRemoteAnswer -Result $result -Property 'Endpoints'
    if (-not [string]::IsNullOrEmpty($read.Error)) { throw "the discovery could not be tested from '$Server': $($read.Error)" }
    return $read.Answer
}
