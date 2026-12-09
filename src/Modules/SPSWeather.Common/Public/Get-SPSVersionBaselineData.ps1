function Get-SPSVersionBaselineData {
    <#
        .SYNOPSIS
        Reads the version baseline: the shipped file, and the optional file of the site, merged.

        .DESCRIPTION
        The baseline is the data that decides that a version is too old: the end of support of Windows Server, the build that fixes a
        critical CVE, every Public Update of SharePoint Server Subscription Edition, and the minimum version of a component. It is a file,
        so that a new CVE or a new Public Update is a line in a file and not a release of SPSWeather. Nothing is downloaded: the servers
        often have no Internet access, and a remote file that raises red alerts is a trust risk.

        VersionBaseline.json is shipped with SPSWeather and replaced by an update. VersionBaseline.custom.json, in the same folder, is the
        file of the site, never replaced: its entries are added to the shipped ones, and replace an entry that has the same Id (the same
        Version for a SharePoint build).

        The shipped file that is missing, that is not JSON or that has a schema this version does not know is an Error: nothing can be
        judged. An entry that is not valid, and a custom file that cannot be used, are reported in Messages and ignored, so that one typo
        does not stop the check. The dates of the SharePoint builds are completed here: the end of support of a Public Update is the second
        Tuesday of the month of its release in the following year, unless the entry gives SupportEnd.

        Returns Baseline (UpdatedOn, Lifecycle, Advisories, SharePointBuilds, Minimums; $null with an Error), Error and Messages.

        .PARAMETER ConfigFolder
        The folder that holds the baseline files (the Config folder of SPSWeather).

        .PARAMETER FileName
        The name of the shipped file.

        .PARAMETER CustomFileName
        The name of the file of the site.

        .EXAMPLE
        $data = Get-SPSVersionBaselineData -ConfigFolder $pathConfigFolder
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCustomObject])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $ConfigFolder,

        [Parameter()]
        [System.String]
        $FileName = 'VersionBaseline.json',

        [Parameter()]
        [System.String]
        $CustomFileName = 'VersionBaseline.custom.json'
    )

    $supportedSchema = 1
    $knownSeverities = @('Critical', 'Important', 'Moderate', 'Low')
    $advisoryProducts = @('WindowsServer', 'DotNetFramework', 'SharePointServer')
    $minimumProducts = @('WorkflowManagerClient')
    $messages = New-Object -TypeName System.Collections.ArrayList

    # A date as a text (yyyy-MM-dd, or yyyy-MM for a month) or as a date, which PowerShell 7 may already have made of it
    function ConvertTo-BaselineDate {
        param($Raw)
        if ($null -eq $Raw) { return $null }
        if ($Raw -is [System.DateTime]) { return $Raw.Date }
        if ($Raw -isnot [System.String]) { return $null }
        $date = [System.DateTime]::MinValue
        if ([System.DateTime]::TryParseExact($Raw.Trim(), [string[]]@('yyyy-MM-dd', 'yyyy-MM'), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$date)) { return $date }
        return $null
    }
    function ConvertTo-BaselineVersion {
        param($Raw)
        if ($Raw -isnot [System.String]) { return $null }
        $version = $null
        if ([System.Version]::TryParse($Raw.Trim(), [ref]$version)) { return $version.ToString() }
        return $null
    }
    function Get-Raw {
        param($Object, [string]$Name)
        if ($null -eq $Object -or $null -eq $Object.PSObject) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    # A text; a KB number that JSON gives as a number is taken as its text, so that it is never dropped without a word
    function Get-Text {
        param($Object, [string]$Name)
        $value = Get-Raw -Object $Object -Name $Name
        if ($value -is [System.Int32] -or $value -is [System.Int64]) { return "$value" }
        if ($value -isnot [System.String]) { return '' }
        return $value.Trim()
    }
    function ConvertTo-LineMap {
        param($Raw)
        $map = [ordered]@{}
        if ($null -eq $Raw -or $Raw -is [System.String] -or $null -eq $Raw.PSObject) { return $null }
        foreach ($property in $Raw.PSObject.Properties) { $map["$($property.Name)"] = $property.Value }
        return $map
    }

    # One file, parsed and checked: the entries that are valid, and what is wrong with the others
    function Read-BaselineFile {
        param([string]$Path, [string]$Label)
        $parsed = $null
        try {
            $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
            $parsed = $text | ConvertFrom-Json -ErrorAction Stop
        }
        catch { return [PSCustomObject]@{ Error = "$Label cannot be read as JSON ($($_.Exception.Message))" } }
        if ($null -eq $parsed -or $parsed -is [System.Array] -or $parsed -is [System.String]) { return [PSCustomObject]@{ Error = "$Label must hold one JSON object" } }

        $schema = Get-Raw -Object $parsed -Name 'SchemaVersion'
        if ($null -eq $schema -or ($schema -isnot [System.Int32] -and $schema -isnot [System.Int64]) -or [int]$schema -ne $supportedSchema) {
            return [PSCustomObject]@{ Error = "$Label has a SchemaVersion that this version of SPSWeather does not know (it reads $supportedSchema)" }
        }

        $result = [ordered]@{ Error = ''; UpdatedOn = $null; Lifecycle = (New-Object -TypeName System.Collections.ArrayList); Advisories = (New-Object -TypeName System.Collections.ArrayList); SharePointBuilds = (New-Object -TypeName System.Collections.ArrayList); Minimums = (New-Object -TypeName System.Collections.ArrayList) }
        $result.UpdatedOn = ConvertTo-BaselineDate -Raw (Get-Raw -Object $parsed -Name 'UpdatedOn')
        if ($null -eq $result.UpdatedOn) { [void]$messages.Add("$Label has no valid UpdatedOn (yyyy-MM-dd): it is read as not updated.") }

        function Get-Entries {
            param([string]$Name)
            # Read the property itself: a function that returns a list of one hands back its only item
            $property = $parsed.PSObject.Properties[$Name]
            if ($null -eq $property -or $null -eq $property.Value) { return @() }
            $value = $property.Value
            if ($value -is [System.Array] -or $value -is [System.Collections.IList]) { return @($value) }
            [void]$messages.Add("$Label.$Name must be a list: it is ignored.")
            return @()
        }

        $position = 0
        foreach ($entry in @(Get-Entries -Name 'Lifecycle')) {
            $position++
            $at = "$Label.Lifecycle[$position]"
            $id = Get-Text -Object $entry -Name 'Id'
            $name = Get-Text -Object $entry -Name 'Name'
            $build = Get-Raw -Object $entry -Name 'WindowsBuild'
            $main = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'MainstreamEnd')
            $ext = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'ExtendedEnd')
            if (-not $id -or -not $name -or (Get-Text -Object $entry -Name 'Product') -ne 'WindowsServer' -or $null -eq $build -or ($build -isnot [System.Int32] -and $build -isnot [System.Int64]) -or $null -eq $main -or $null -eq $ext -or $ext -lt $main) {
                [void]$messages.Add("$at needs an Id, a Name, Product WindowsServer, a numeric WindowsBuild, and MainstreamEnd and ExtendedEnd as yyyy-MM-dd dates (the extended end not before the mainstream end): it is ignored.")
                continue
            }
            [void]$result.Lifecycle.Add([PSCustomObject][ordered]@{ Id = $id; Product = 'WindowsServer'; Name = $name; WindowsBuild = [int]$build; MainstreamEnd = $main; ExtendedEnd = $ext; Source = (Get-Text -Object $entry -Name 'Source') })
        }

        $position = 0
        foreach ($entry in @(Get-Entries -Name 'Advisories')) {
            $position++
            $at = "$Label.Advisories[$position]"
            $id = Get-Text -Object $entry -Name 'Id'
            $severity = @($knownSeverities | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Severity') })[0]
            $product = @($advisoryProducts | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Product') })[0]
            $fixedRaw = ConvertTo-LineMap -Raw (Get-Raw -Object $entry -Name 'Fixed')
            $fixed = [ordered]@{}
            $fixedValid = ($null -ne $fixedRaw -and $fixedRaw.Count -gt 0)
            if ($fixedValid) {
                foreach ($line in $fixedRaw.Keys) {
                    $version = ConvertTo-BaselineVersion -Raw $fixedRaw[$line]
                    if ($null -eq $version) { $fixedValid = $false; break }
                    $fixed[$line] = $version
                }
            }
            # The file is read on every server by its name: it must be a plain file name, never a path
            $file = Get-Text -Object $entry -Name 'File'
            $fileValid = ($file.Length -eq 0) -or ($file -match '^[A-Za-z0-9_.\-]+\.dll$' -and $file -notmatch '\.\.')
            if (-not $id -or $null -eq $severity -or $null -eq $product -or -not $fixedValid -or -not $fileValid) {
                [void]$messages.Add("$at needs an Id, a Severity ($($knownSeverities -join ', ')), a Product ($($advisoryProducts -join ', ')), Fixed, a table of the fixed build of each line (as 4.8.4813.0), and a File that is the name of a DLL (System.Web.dll), not a path: it is ignored.")
                continue
            }
            $kb = [ordered]@{}
            $kbRaw = ConvertTo-LineMap -Raw (Get-Raw -Object $entry -Name 'Kb')
            if ($null -ne $kbRaw) {
                foreach ($build in $kbRaw.Keys) {
                    # .NET Framework: the KB of each line, for each Windows build. Windows and SharePoint: the KB itself, under the key of Fixed
                    if ($kbRaw[$build] -is [System.String]) { $kb["$build"] = $kbRaw[$build].Trim(); continue }
                    if ($kbRaw[$build] -is [System.Int32] -or $kbRaw[$build] -is [System.Int64]) { $kb["$build"] = "$($kbRaw[$build])"; continue }
                    $lines = ConvertTo-LineMap -Raw $kbRaw[$build]
                    if ($null -eq $lines) { continue }
                    $byLine = [ordered]@{}
                    foreach ($line in $lines.Keys) { $byLine["$line"] = "$($lines[$line])" }
                    $kb["$build"] = $byLine
                }
            }
            [void]$result.Advisories.Add([PSCustomObject][ordered]@{ Id = $id; Title = (Get-Text -Object $entry -Name 'Title'); Severity = $severity; Published = (ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'Published')); Product = $product; File = $file; Fixed = $fixed; Kb = $kb; Source = (Get-Text -Object $entry -Name 'Source') })
        }

        $position = 0
        foreach ($entry in @(Get-Entries -Name 'SharePointBuilds')) {
            $position++
            $at = "$Label.SharePointBuilds[$position]"
            $version = ConvertTo-BaselineVersion -Raw (Get-Raw -Object $entry -Name 'Version')
            $released = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'Released')
            $explicit = Get-Raw -Object $entry -Name 'SupportEnd'
            $end = if ($null -ne $explicit) { ConvertTo-BaselineDate -Raw $explicit } else { $null }
            if ($null -eq $version -or $null -eq $released -or ($null -ne $explicit -and $null -eq $end)) {
                [void]$messages.Add("$at needs a Version (as 16.0.20326.20440), Released (yyyy-MM-dd or yyyy-MM) and, if it is given, SupportEnd as a yyyy-MM-dd date: it is ignored.")
                continue
            }
            if ($null -eq $end) { $end = Get-SPSSecondTuesday -Year ($released.Year + 1) -Month $released.Month }
            [void]$result.SharePointBuilds.Add([PSCustomObject][ordered]@{ Version = $version; Kb = (Get-Text -Object $entry -Name 'Kb'); Released = $released; SupportEnd = $end })
        }

        $position = 0
        foreach ($entry in @(Get-Entries -Name 'Minimums')) {
            $position++
            $at = "$Label.Minimums[$position]"
            $id = Get-Text -Object $entry -Name 'Id'
            $product = @($minimumProducts | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Product') })[0]
            $minimum = ConvertTo-BaselineVersion -Raw (Get-Raw -Object $entry -Name 'Minimum')
            $severity = @(@('Critical', 'Warning') | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Severity') })[0]
            if (-not $id -or $null -eq $product -or $null -eq $minimum -or $null -eq $severity) {
                [void]$messages.Add("$at needs an Id, a Product ($($minimumProducts -join ', ')), a Minimum version (as 16.0.19127.20336) and a Severity (Critical or Warning): it is ignored.")
                continue
            }
            [void]$result.Minimums.Add([PSCustomObject][ordered]@{ Id = $id; Product = $product; Minimum = $minimum; Kb = (Get-Text -Object $entry -Name 'Kb'); Severity = $severity; Reason = (Get-Text -Object $entry -Name 'Reason'); Source = (Get-Text -Object $entry -Name 'Source') })
        }
        return [PSCustomObject]$result
    }

    $shippedPath = Join-Path -Path $ConfigFolder -ChildPath $FileName
    if (-not (Test-Path -LiteralPath $shippedPath -PathType Leaf)) {
        return [PSCustomObject]@{ Baseline = $null; Error = "The version baseline file '$shippedPath' does not exist"; Messages = @() }
    }
    $shipped = Read-BaselineFile -Path $shippedPath -Label $FileName
    if ($shipped.Error) { return [PSCustomObject]@{ Baseline = $null; Error = "$($shipped.Error)"; Messages = @($messages) } }

    $lifecycle = New-Object -TypeName System.Collections.ArrayList
    $advisories = New-Object -TypeName System.Collections.ArrayList
    $builds = New-Object -TypeName System.Collections.ArrayList
    $minimums = New-Object -TypeName System.Collections.ArrayList
    $updatedOn = $shipped.UpdatedOn

    # An entry of the site replaces the shipped entry that has the same key
    function Merge-Entries {
        param($Target, $Source, [string]$Key)
        foreach ($entry in @($Source)) {
            foreach ($same in @($Target | Where-Object -FilterScript { $_.$Key -ieq $entry.$Key })) { $Target.Remove($same) }
            [void]$Target.Add($entry)
        }
    }
    Merge-Entries -Target $lifecycle -Source $shipped.Lifecycle -Key 'Id'
    Merge-Entries -Target $advisories -Source $shipped.Advisories -Key 'Id'
    Merge-Entries -Target $builds -Source $shipped.SharePointBuilds -Key 'Version'
    Merge-Entries -Target $minimums -Source $shipped.Minimums -Key 'Id'

    $customPath = Join-Path -Path $ConfigFolder -ChildPath $CustomFileName
    if (Test-Path -LiteralPath $customPath -PathType Leaf) {
        $custom = Read-BaselineFile -Path $customPath -Label $CustomFileName
        if ($custom.Error) { [void]$messages.Add("$($custom.Error): the file is ignored.") }
        else {
            Merge-Entries -Target $lifecycle -Source $custom.Lifecycle -Key 'Id'
            Merge-Entries -Target $advisories -Source $custom.Advisories -Key 'Id'
            Merge-Entries -Target $builds -Source $custom.SharePointBuilds -Key 'Version'
            Merge-Entries -Target $minimums -Source $custom.Minimums -Key 'Id'
            if ($null -ne $custom.UpdatedOn -and $custom.UpdatedOn -gt (Get-Date).Date) {
                # A date in the future would hide a baseline that is old: it is not used
                [void]$messages.Add("$CustomFileName has an UpdatedOn in the future ($($custom.UpdatedOn.ToString('yyyy-MM-dd'))): the date is not used.")
            }
            elseif ($null -ne $custom.UpdatedOn -and ($null -eq $updatedOn -or $custom.UpdatedOn -gt $updatedOn)) { $updatedOn = $custom.UpdatedOn }
        }
    }

    return [PSCustomObject]@{
        Baseline = [PSCustomObject][ordered]@{
            UpdatedOn        = $updatedOn
            Lifecycle        = @($lifecycle)
            Advisories       = @($advisories)
            SharePointBuilds = @($builds | Sort-Object -Property { [System.Version]$_.Version })
            Minimums         = @($minimums)
        }
        Error    = ''
        Messages = @($messages)
    }
}
