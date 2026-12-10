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

        An entry is read apart from the others: whatever is wrong with one (a value that is not of the right type, a number that is too
        big, a line that the judge does not know) is reported and the entry is ignored, never an exception. The shape of Fixed is checked
        for its product: a line of .NET Framework is 4.8 or 4.8.1 and its build starts with 4, a Windows build is the key and the fixed
        build is <build>.<revision> (not the 10.0.<build>.<revision> of the update guide), SharePoint has the line SE and a build of 16.0.
        A custom entry that would replace a shipped one with a line that never matches is thus refused, instead of switching a check off.

        An application that SPSWeather does not know is declared in the list Products, in either file: a Key (a plain identifier), a Name (the
        text of the Product column, which an exception names) and Detect, how it is recognised among the programs installed on a server
        (Type UninstallEntry, and DisplayName, a regular expression that starts with ^). Minimums and Advisories then accept its Key as their
        Product. The Fixed table of an advisory of an application has, for each line, the major version of the installed version, or All for the
        versions whose major version is not listed. A site thus adds an application with no release of SPSWeather. A declared application never
        takes the key or the name of a product that SPSWeather already judges, and an entry that names an application that neither its own file
        nor the shipped file declares is ignored with a message. The entries of a file that cannot be used are ignored whatever the others hold.

        Returns Baseline (UpdatedOn, Lifecycle, Advisories, SharePointBuilds, Minimums, Products; $null with an Error), Error and Messages.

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
    $advisoryProducts = @('WindowsServer', 'DotNetFramework', 'SharePointServer', 'SqlServer')
    $minimumProducts = @('WorkflowManagerClient', 'SqlServer')
    $lifecycleProducts = @('WindowsServer', 'SqlServer')
    # What a declared application can not take: the key or the name of a product that SPSWeather judges by itself, and the section of the applications
    $judgedProducts = @(Get-SPSVersionBaselineProduct)
    $detectTypes = @('UninstallEntry')
    # The two servicing tracks of a SQL Server build: GDR (the security fixes on the RTM base) and CU (the cumulative updates, with their own security fixes)
    $sqlTracks = @('GDR', 'CU')
    $messages = New-Object -TypeName System.Collections.ArrayList

    # A date as a text (yyyy-MM-dd, or yyyy-MM for a month) or as a date, which PowerShell 7 may already have made of it
    function ConvertTo-BaselineDate {
        param($Raw)
        if ($null -eq $Raw) { return $null }
        # A date that has a time is not a day: Windows PowerShell 5.1 leaves such a text as a text, which is refused, and so is it here
        if ($Raw -is [System.DateTime]) { if ($Raw.TimeOfDay.Ticks -ne 0) { return $null } return $Raw.Date }
        if ($Raw -isnot [System.String]) { return $null }
        $date = [System.DateTime]::MinValue
        if ([System.DateTime]::TryParseExact($Raw.Trim(), [string[]]@('yyyy-MM-dd', 'yyyy-MM'), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$date) -and $date.Year -ge 1990 -and $date.Year -le 2200) { return $date }
        return $null
    }
    function ConvertTo-BaselineVersion {
        param($Raw)
        if ($Raw -isnot [System.String]) { return $null }
        $version = $null
        if ([System.Version]::TryParse($Raw.Trim(), [ref]$version)) { return $version.ToString() }
        return $null
    }
    function Test-WholeNumber {
        param($Raw, [long]$Minimum, [long]$Maximum)
        if ($Raw -isnot [System.Int32] -and $Raw -isnot [System.Int64]) { return $false }
        return ([long]$Raw -ge $Minimum -and [long]$Raw -le $Maximum)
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
        param([string]$Path, [string]$Label, [object[]]$KnownProducts = @())
        $parsed = $null
        try {
            $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
            # PowerShell 7 hands back the item of a list of one: the list is looked for in the text, so that both editions refuse it
            if ($text.TrimStart([char]0xFEFF, ' ', "`t", "`r", "`n").StartsWith('[')) { return [PSCustomObject]@{ Error = "$Label must hold one JSON object" } }
            $parsed = $text | ConvertFrom-Json -ErrorAction Stop
        }
        catch { return [PSCustomObject]@{ Error = "$Label cannot be read as JSON ($($_.Exception.Message))" } }
        if ($null -eq $parsed -or $parsed -is [System.Array] -or $parsed -is [System.String]) { return [PSCustomObject]@{ Error = "$Label must hold one JSON object" } }

        $schema = Get-Raw -Object $parsed -Name 'SchemaVersion'
        if (-not (Test-WholeNumber -Raw $schema -Minimum $supportedSchema -Maximum $supportedSchema)) {
            return [PSCustomObject]@{ Error = "$Label has a SchemaVersion that this version of SPSWeather does not know (it reads $supportedSchema)" }
        }

        $result = [ordered]@{ Error = ''; UpdatedOn = $null; Lifecycle = (New-Object -TypeName System.Collections.ArrayList); Advisories = (New-Object -TypeName System.Collections.ArrayList); SharePointBuilds = (New-Object -TypeName System.Collections.ArrayList); Minimums = (New-Object -TypeName System.Collections.ArrayList); Products = (New-Object -TypeName System.Collections.ArrayList) }
        # The applications that an entry can name: the ones that the files read before this one declare, then the ones that this file declares
        $declaredProducts = New-Object -TypeName System.Collections.ArrayList
        foreach ($knownProduct in $KnownProducts) { [void]$declaredProducts.Add([PSCustomObject]@{ Key = "$($knownProduct.Key)"; Name = "$($knownProduct.Name)" }) }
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

        # An entry is read apart from the others: whatever is wrong with one is a message and the entry is ignored, never an exception
        function Read-Entries {
            param([string]$List, [scriptblock]$Read)
            $position = 0
            foreach ($entry in @(Get-Entries -Name $List)) {
                $position++
                $at = "$Label.$List[$position]"
                try { & $Read $entry $at }
                catch { [void]$messages.Add("$at could not be read ($($_.Exception.Message)): it is ignored.") }
            }
        }
        # A build of SQL Server, as ProductVersion says it: major.0.build.revision (16.0.4335.5); the major version is the one of the line
        function Test-SqlBuild {
            param([string]$Text, [int]$Major)
            $version = [System.Version]$Text
            return ($version.Major -eq $Major -and $version.Minor -eq 0 -and $version.Build -ge 0 -and $version.Revision -ge 0)
        }
        # The fixed builds of SQL Server: for each line (16.0), the build of each track (GDR, CU). A line or a track that the judge never asks for
        # would switch the update off without a word, and so would a GDR build that is not under the CU build (the two swapped)
        function Get-SqlFixedTable {
            param($Raw)
            $table = ConvertTo-LineMap -Raw $Raw
            if ($null -eq $table -or $table.Count -eq 0) { return $null }
            $fixed = [ordered]@{}
            foreach ($line in $table.Keys) {
                $lineMatch = [regex]::Match("$line", '^(?<major>[1-9][0-9]?)\.0$')
                if (-not $lineMatch.Success) { return $null }
                $major = [int]$lineMatch.Groups['major'].Value
                $tracks = ConvertTo-LineMap -Raw $table[$line]
                if ($null -eq $tracks -or $tracks.Count -eq 0) { return $null }
                $byTrack = [ordered]@{}
                foreach ($track in $tracks.Keys) {
                    $name = @($sqlTracks | Where-Object -FilterScript { $_ -ieq "$track" })[0]
                    $text = ConvertTo-BaselineVersion -Raw $tracks[$track]
                    if ($null -eq $name -or $byTrack.Contains($name) -or $null -eq $text -or -not (Test-SqlBuild -Text $text -Major $major)) { return $null }
                    $byTrack[$name] = $text
                }
                if ($byTrack.Contains('GDR') -and $byTrack.Contains('CU') -and ([System.Version]$byTrack['GDR']) -ge ([System.Version]$byTrack['CU'])) { return $null }
                $fixed["$line"] = $byTrack
            }
            return $fixed
        }
        # The fixed version of an application: for each line, the major version of the installed version (20), or All for the versions whose major
        # version is not listed. A major version that is not the one of its own version would never be asked for, and so would switch the CVE off
        function Get-ApplicationFixedTable {
            param($Raw)
            $table = ConvertTo-LineMap -Raw $Raw
            if ($null -eq $table -or $table.Count -eq 0) { return $null }
            $fixed = [ordered]@{}
            foreach ($line in $table.Keys) {
                $text = ConvertTo-BaselineVersion -Raw $table[$line]
                if ($null -eq $text) { return $null }
                $version = [System.Version]$text
                if ("$line" -ieq 'All') { $name = 'All' }
                elseif ("$line" -match '^[0-9]{1,9}$' -and $version.Major -eq [int]"$line") { $name = "$([int]"$line")" }
                else { return $null }
                if ($fixed.Contains($name)) { return $null }
                $fixed[$name] = $text
            }
            return $fixed
        }
        # The product that an entry names: one that SPSWeather judges by itself, or an application that this file, or the shipped file, declares
        function Resolve-EntryProduct {
            param([string]$Text, [string[]]$Judged)
            $found = @($Judged | Where-Object -FilterScript { $_ -ieq $Text })[0]
            if ($null -ne $found) { return $found }
            return @($declaredProducts | ForEach-Object -Process { $_.Key } | Where-Object -FilterScript { $_ -ieq $Text })[0]
        }
        # The fixed build of each line, checked for the product: a line that the judge never asks for would switch the CVE off without a word
        function Get-FixedTable {
            param($Raw, [string]$Product)
            if ($Product -eq 'SqlServer') { return (Get-SqlFixedTable -Raw $Raw) }
            if (@('WindowsServer', 'DotNetFramework', 'SharePointServer') -notcontains $Product) { return (Get-ApplicationFixedTable -Raw $Raw) }
            $table = ConvertTo-LineMap -Raw $Raw
            if ($null -eq $table -or $table.Count -eq 0) { return $null }
            $fixed = [ordered]@{}
            foreach ($line in $table.Keys) {
                $text = ConvertTo-BaselineVersion -Raw $table[$line]
                if ($null -eq $text) { return $null }
                $version = [System.Version]$text
                switch ($Product) {
                    'DotNetFramework' { if (@('4.8', '4.8.1') -notcontains $line -or $version.Major -ne 4) { return $null } }
                    'WindowsServer' { if ($line -notmatch '^[1-9][0-9]{0,8}$' -or $version.Major -ne [int]$line -or $version.Minor -lt 0 -or $version.Build -ge 0) { return $null } }
                    'SharePointServer' { if ($line -ne 'SE' -or $version.Major -ne 16) { return $null } }
                }
                $fixed[$line] = $text
            }
            return $fixed
        }

        # An application that SPSWeather does not know: the key and the name are the ones of the entries and of the rows, so neither is a product that
        # SPSWeather already judges, and the pattern is compiled here, with a timeout, so that one that cannot be used is refused and never reaches a server
        Read-Entries -List 'Products' -Read {
            param($entry, $at)
            $key = Get-Text -Object $entry -Name 'Key'
            $name = Get-Text -Object $entry -Name 'Name'
            $detect = Get-Raw -Object $entry -Name 'Detect'
            $type = @($detectTypes | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $detect -Name 'Type') })[0]
            $pattern = Get-Text -Object $detect -Name 'DisplayName'
            $keyValid = ($key -match '^[A-Za-z][A-Za-z0-9]{0,63}$') -and (@($judgedProducts | Where-Object -FilterScript { $_.Key -ieq $key }).Count -eq 0)
            $nameValid = ($name.Length -gt 0 -and $name.Length -le 100 -and $name -notmatch '[\x00-\x1F]') -and (@($judgedProducts | Where-Object -FilterScript { $_.Key -ieq $name -or $_.Name -ieq $name }).Count -eq 0)
            $detectValid = ($null -ne $type) -and ($pattern.Length -le 200) -and ($pattern -match '^\^.*[A-Za-z0-9]') -and ($null -ne (ConvertTo-SPSVersionBaselineRegex -Pattern $pattern))
            if (-not ($keyValid -and $nameValid -and $detectValid)) {
                [void]$messages.Add("$at needs a Key (letters and digits, 64 at most, starting with a letter, and not the key of a product that SPSWeather already judges: $((@($judgedProducts | ForEach-Object -Process { $_.Key }) -join ', '))), a Name (the text of the Product column, 100 characters at most, and not the name of one of those products) and a Detect with a Type ($($detectTypes -join ', ')) and a DisplayName that is a regular expression starting with ^ (as ^Notepad\+\+), with a letter or a digit in it, 200 characters at most and valid: it is ignored.")
                return
            }
            # The name of a product is the one of its rows: two applications never share it. A refused application is never declared, so that no entry can name it
            $clash = @($declaredProducts | Where-Object -FilterScript { $_.Key -ine $key -and $_.Name -ieq $name })[0]
            if ($null -ne $clash) {
                [void]$messages.Add("$at the Name '$name' of '$key' is the one of '$($clash.Key)': it is ignored.")
                return
            }
            [void]$result.Products.Add([PSCustomObject][ordered]@{ Key = $key; Name = $name; Detect = [PSCustomObject][ordered]@{ Type = $type; DisplayName = $pattern } })
            foreach ($replaced in @($declaredProducts | Where-Object -FilterScript { $_.Key -ieq $key })) { $declaredProducts.Remove($replaced) }
            [void]$declaredProducts.Add([PSCustomObject]@{ Key = $key; Name = $name })
        }

        Read-Entries -List 'Lifecycle' -Read {
            param($entry, $at)
            $id = Get-Text -Object $entry -Name 'Id'
            $name = Get-Text -Object $entry -Name 'Name'
            $product = @($lifecycleProducts | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Product') })[0]
            $build = Get-Raw -Object $entry -Name 'WindowsBuild'
            $major = Get-Raw -Object $entry -Name 'SqlMajor'
            $main = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'MainstreamEnd')
            $ext = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'ExtendedEnd')
            # SQL Server: the first cumulative update, where the CU track starts, is optional and must be a build of the major version
            $cuStart = Get-Text -Object $entry -Name 'CuStart'
            $cuStartText = if ($cuStart) { ConvertTo-BaselineVersion -Raw $cuStart } else { '' }
            $keyValid = switch ($product) {
                'WindowsServer' { Test-WholeNumber -Raw $build -Minimum 1 -Maximum 999999999 }
                'SqlServer' { (Test-WholeNumber -Raw $major -Minimum 1 -Maximum 99) -and ((-not $cuStart) -or ($null -ne $cuStartText -and (Test-SqlBuild -Text $cuStartText -Major ([int]$major)))) }
                default { $false }
            }
            if (-not $id -or -not $name -or -not $keyValid -or $null -eq $main -or $null -eq $ext -or $ext -lt $main) {
                [void]$messages.Add("$at needs an Id, a Name, a Product ($($lifecycleProducts -join ', ')), a numeric WindowsBuild for Windows Server or a numeric SqlMajor for SQL Server (and, for SQL Server, a CuStart that is a build of that major version, as 16.0.4003.1, if it is given), and MainstreamEnd and ExtendedEnd as yyyy-MM-dd dates (the extended end not before the mainstream end): it is ignored.")
                return
            }
            $item = [ordered]@{ Id = $id; Product = $product; Name = $name }
            if ($product -eq 'SqlServer') {
                $item['SqlMajor'] = [int]$major
                if ($cuStartText) { $item['CuStart'] = $cuStartText }
            }
            else { $item['WindowsBuild'] = [int]$build }
            $item['MainstreamEnd'] = $main; $item['ExtendedEnd'] = $ext; $item['Source'] = (Get-Text -Object $entry -Name 'Source')
            [void]$result.Lifecycle.Add([PSCustomObject]$item)
        }

        Read-Entries -List 'Advisories' -Read {
            param($entry, $at)
            $id = Get-Text -Object $entry -Name 'Id'
            $severity = @($knownSeverities | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Severity') })[0]
            $product = Resolve-EntryProduct -Text (Get-Text -Object $entry -Name 'Product') -Judged $advisoryProducts
            $fixed = if ($null -ne $product) { Get-FixedTable -Raw (Get-Raw -Object $entry -Name 'Fixed') -Product $product } else { $null }
            # The file is read on every server by its name: it must be a plain file name, never a path
            $file = Get-Text -Object $entry -Name 'File'
            $fileValid = ($file.Length -eq 0) -or ($file -match '^[A-Za-z0-9_.\-]+\.dll$' -and $file -notmatch '\.\.')
            # Assign the property itself: a function, or an if used as a value, hands back the only item of a list of one, and an update that fixes one CVE would be refused
            $cvesRaw = $null
            $cvesProperty = $entry.PSObject.Properties['Cves']
            if ($null -ne $cvesProperty) { $cvesRaw = $cvesProperty.Value }
            $cves = @($cvesRaw | Where-Object -FilterScript { $null -ne $_ })
            $cvesValid = ($null -eq $cvesRaw) -or (($cvesRaw -is [System.Array] -or $cvesRaw -is [System.Collections.IList]) -and @($cves | Where-Object -FilterScript { $_ -isnot [System.String] -or $_.Trim() -notmatch '^CVE-[0-9]{4}-[0-9]{4,}$' }).Count -eq 0 -and $cves.Count -eq @($cvesRaw).Count)
            if (-not $id -or $null -eq $severity -or $null -eq $product -or $null -eq $fixed -or -not $fileValid -or -not $cvesValid) {
                [void]$messages.Add("$at needs an Id, a Severity ($($knownSeverities -join ', ')), a Product ($($advisoryProducts -join ', '), or the Key of an application that Products declares), Fixed, the fixed build of each line for that product (.NET Framework: the lines 4.8 and 4.8.1 and a build such as 4.8.4813.0; Windows Server: the Windows build as the key and <build>.<revision> such as 20348.5900; SharePoint: the line SE and a build such as 16.0.20326.20440; SQL Server: the line as 16.0 and, for each track, GDR and CU, a build of that major version such as 16.0.4335.5, the GDR build under the CU build; an application: the major version of the installed version, as 20, or All, and a version of that major version such as 20.2.30.0), the Cves, if they are given, as a list of CVE numbers, and a File that is the name of a DLL (System.Web.dll), not a path: it is ignored.")
                return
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
            $advisory = [ordered]@{ Id = $id; Title = (Get-Text -Object $entry -Name 'Title'); Severity = $severity; Published = (ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'Published')); Product = $product; File = $file; Fixed = $fixed; Kb = $kb; Source = (Get-Text -Object $entry -Name 'Source') }
            # The CVE that one update fixes (a SQL Server security update fixes many): they say what the update is about, the judge never asks for them
            if ($cves.Count -gt 0) { $advisory['Cves'] = @($cves | ForEach-Object -Process { $_.Trim().ToUpperInvariant() } | Select-Object -Unique) }
            [void]$result.Advisories.Add([PSCustomObject]$advisory)
        }

        Read-Entries -List 'SharePointBuilds' -Read {
            param($entry, $at)
            $text = ConvertTo-BaselineVersion -Raw (Get-Raw -Object $entry -Name 'Version')
            # A build has four components: 16.0.20326 and 16.0.20326.0 are the same build, and one entry
            $version = if ($null -ne $text) { $parsed = [System.Version]$text; if ($parsed.Major -ne 16) { $null } else { (New-Object -TypeName System.Version -ArgumentList $parsed.Major, ([System.Math]::Max($parsed.Minor, 0)), ([System.Math]::Max($parsed.Build, 0)), ([System.Math]::Max($parsed.Revision, 0))).ToString() } } else { $null }
            $released = ConvertTo-BaselineDate -Raw (Get-Raw -Object $entry -Name 'Released')
            $explicit = Get-Raw -Object $entry -Name 'SupportEnd'
            $end = if ($null -ne $explicit) { ConvertTo-BaselineDate -Raw $explicit } else { $null }
            if ($null -eq $version -or $null -eq $released -or ($null -ne $explicit -and $null -eq $end)) {
                [void]$messages.Add("$at needs a Version (a build of 16.0, as 16.0.20326.20440), Released (yyyy-MM-dd or yyyy-MM) and, if it is given, SupportEnd as a yyyy-MM-dd date: it is ignored.")
                return
            }
            if ($null -eq $end) { $end = Get-SPSSecondTuesday -Year ($released.Year + 1) -Month $released.Month }
            [void]$result.SharePointBuilds.Add([PSCustomObject][ordered]@{ Version = $version; Kb = (Get-Text -Object $entry -Name 'Kb'); Released = $released; SupportEnd = $end })
        }

        Read-Entries -List 'Minimums' -Read {
            param($entry, $at)
            $id = Get-Text -Object $entry -Name 'Id'
            $product = Resolve-EntryProduct -Text (Get-Text -Object $entry -Name 'Product') -Judged $minimumProducts
            $minimum = ConvertTo-BaselineVersion -Raw (Get-Raw -Object $entry -Name 'Minimum')
            $severity = @(@('Critical', 'Warning') | Where-Object -FilterScript { $_ -ieq (Get-Text -Object $entry -Name 'Severity') })[0]
            # SQL Server: a minimum is a build of one major version (it is only compared with the servers of that version)
            $minimumValid = ($null -ne $minimum) -and (($product -ne 'SqlServer') -or (([System.Version]$minimum).Major -ge 1 -and ([System.Version]$minimum).Major -le 99 -and ([System.Version]$minimum).Minor -eq 0 -and ([System.Version]$minimum).Build -ge 0 -and ([System.Version]$minimum).Revision -ge 0))
            if (-not $id -or $null -eq $product -or -not $minimumValid -or $null -eq $severity) {
                [void]$messages.Add("$at needs an Id, a Product ($($minimumProducts -join ', '), or the Key of an application that Products declares), a Minimum version (as 16.0.19127.20336; for SQL Server a build of four components such as 13.0.6300.2) and a Severity (Critical or Warning): it is ignored.")
                return
            }
            [void]$result.Minimums.Add([PSCustomObject][ordered]@{ Id = $id; Product = $product; Minimum = $minimum; Kb = (Get-Text -Object $entry -Name 'Kb'); Severity = $severity; Reason = (Get-Text -Object $entry -Name 'Reason'); Source = (Get-Text -Object $entry -Name 'Source') })
        }
        return [PSCustomObject]$result
    }

    $shippedPath = Join-Path -Path $ConfigFolder -ChildPath $FileName
    if (-not (Test-Path -LiteralPath $shippedPath -PathType Leaf)) {
        return [PSCustomObject]@{ Baseline = $null; Error = "The version baseline file '$shippedPath' does not exist"; Messages = @() }
    }
    $shipped = Read-BaselineFile -Path $shippedPath -Label $FileName -KnownProducts @()
    if ($shipped.Error) { return [PSCustomObject]@{ Baseline = $null; Error = "$($shipped.Error)"; Messages = @($messages) } }

    $lifecycle = New-Object -TypeName System.Collections.ArrayList
    $advisories = New-Object -TypeName System.Collections.ArrayList
    $builds = New-Object -TypeName System.Collections.ArrayList
    $minimums = New-Object -TypeName System.Collections.ArrayList
    $products = New-Object -TypeName System.Collections.ArrayList
    $updatedOn = $shipped.UpdatedOn

    # An entry of the site replaces the shipped entry that has the same key
    function Merge-Entries {
        param($Target, $Source, [string]$Key, [string[]]$AlsoKey = @())
        foreach ($entry in @($Source)) {
            # The judge looks a Windows build, or a major version of SQL Server, up by that key: an entry that has the same one replaces the shipped one whatever
            # its Id. An entry that has no such key (a SQL Server entry has no Windows build) never matches another one that has none
            foreach ($same in @($Target | Where-Object -FilterScript {
                        $candidate = $_
                        if ($candidate.$Key -ieq $entry.$Key) { return $true }
                        foreach ($other in $AlsoKey) {
                            if ($null -ne $entry.PSObject.Properties[$other] -and $null -ne $candidate.PSObject.Properties[$other] -and $candidate.$other -eq $entry.$other) { return $true }
                        }
                        return $false
                    })) { $Target.Remove($same) }
            [void]$Target.Add($entry)
        }
    }
    Merge-Entries -Target $lifecycle -Source $shipped.Lifecycle -Key 'Id' -AlsoKey @('WindowsBuild', 'SqlMajor')
    Merge-Entries -Target $advisories -Source $shipped.Advisories -Key 'Id'
    Merge-Entries -Target $builds -Source $shipped.SharePointBuilds -Key 'Version'
    Merge-Entries -Target $minimums -Source $shipped.Minimums -Key 'Id'
    Merge-Entries -Target $products -Source $shipped.Products -Key 'Key'

    $customPath = Join-Path -Path $ConfigFolder -ChildPath $CustomFileName
    if (Test-Path -LiteralPath $customPath -PathType Leaf) {
        $custom = Read-BaselineFile -Path $customPath -Label $CustomFileName -KnownProducts @($shipped.Products)
        if ($custom.Error) { [void]$messages.Add("$($custom.Error): the file is ignored.") }
        else {
            Merge-Entries -Target $lifecycle -Source $custom.Lifecycle -Key 'Id' -AlsoKey @('WindowsBuild', 'SqlMajor')
            Merge-Entries -Target $advisories -Source $custom.Advisories -Key 'Id'
            Merge-Entries -Target $builds -Source $custom.SharePointBuilds -Key 'Version'
            Merge-Entries -Target $minimums -Source $custom.Minimums -Key 'Id'
            Merge-Entries -Target $products -Source $custom.Products -Key 'Key'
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
            Products         = @($products)
        }
        Error    = ''
        Messages = @($messages)
    }
}
