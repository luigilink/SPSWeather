function Get-SPSVersionBaselineRow {
    <#
        .SYNOPSIS
        Judges the versions that the servers of a farm run against the version baseline, and returns the rows of the version baseline section.

        .DESCRIPTION
        Pure: it reads nothing and changes nothing, so every check is tested without a farm. The facts come from Get-SPSVersionBaselineFact
        and the baseline from Get-SPSVersionBaselineData. A farm with no server gives no row.

        The checks (see the wiki page Version-Baseline):
        LifecycleEnded (failure): Windows Server is past the end of its extended support.
        LifecycleEnding (warning): the end of the extended support is within WarnBeforeEndDays days.
        AdvisoryNotFixed (failure for a Critical CVE, warning below): the build is under the build that fixes a CVE of the baseline. The
        build is compared with the fixed build of its own line (.NET Framework 4.8 or 4.8.1), never as a raw number across the lines.
        BuildOutOfSupport (failure): the SharePoint Server Subscription Edition build is past the end of support of its Public Update.
        BuildSupportEnding (warning): that end is within WarnBeforeEndDays days.
        BelowMinimum (the severity of the entry): a component is under the minimum version of the baseline.
        SQL Server (Fact of the SQL servers, SqlFact): the same checks. Its lifecycle is found by the major version (16 for SQL Server 2022). A
        security update has two fixed builds for each major version, one for each servicing track (GDR, the security fixes on the RTM base, and CU,
        the cumulative updates with their own security fixes), and the build of a server is compared with the fixed build of its own track, never
        as a raw number across the tracks. The track comes from the build: under the first cumulative update of the major version (CuStart of its
        lifecycle entry) the build is on the GDR track, from it on the CU track.
        Applications (Products of the baseline file, read from the list of the programs that Fact gives): a minimum version (BelowMinimum) and the CVE
        that a version fixes (AdvisoryNotFixed), as for the Workflow Manager client. The version of an application on a server is the highest version
        of its entries in the list of the programs. An application that is not installed has nothing to say; one whose version cannot be read is a
        NotChecked row. The Fixed table of a CVE gives the fixed version for the major version of the installed version, or All for the others: a
        version whose major version is not listed, with no All, is a NotInBaseline row and is not judged for that CVE. No check is added.
        NotInBaseline (warning): the baseline has no entry for the Windows build of a server.
        BaselineStale (warning): the baseline file is older than StaleAfterDays days, has no date, or is dated in the future.
        NotChecked (warning): a version could not be read, or the baseline could not be read. The check was not done: that is neither a
        problem found nor a clean result, and it cannot be turned off.

        What is fine is said, and only what was judged: a Verified row says that the servers listed are in line with the baseline of its
        date. A check that is turned off, a finding that an exception hides and a version that was not read are never said to be fine.
        The servers that have the same statement share one Verified row.

        Every row has the same columns (Farm, Server, Product, Check, Target, Detail, Recommendation, IsInfo). The rows are sorted by
        severity, then by check, server, product and target.

        .PARAMETER Farm
        Farm label written in the Farm column.

        .PARAMETER Setting
        The result of Get-SPSWeatherVersionBaselineSetting.

        .PARAMETER Baseline
        The Baseline of Get-SPSVersionBaselineData.

        .PARAMETER Fact
        The result of Get-SPSVersionBaselineFact: one fact per server.

        .PARAMETER SqlFact
        The SQL servers of the farm: one fact for each (Server, Version, ProductLevel, UpdateLevel, Edition, and Error when the instance could not be
        read). The same instance reached by two names is judged once.

        .PARAMETER BaselineError
        What went wrong when the baseline could not be read: one NotChecked row, nothing else.

        .PARAMETER Now
        The date used to age a version.

        .EXAMPLE
        Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $setting -Baseline $data.Baseline -Fact $facts
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]
        $Farm,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Setting,

        [Parameter()]
        [AllowNull()]
        $Baseline,

        [Parameter()]
        [AllowNull()]
        $Fact,

        [Parameter()]
        [AllowNull()]
        $SqlFact,

        [Parameter()]
        [System.String]
        $BaselineError = '',

        [Parameter()]
        [System.DateTime]
        $Now = (Get-Date)
    )

    if ($null -eq $Setting) { $Setting = Get-SPSWeatherVersionBaselineSetting -Config $null }
    $disabled = @($Setting.Disabled)
    $exceptions = @($Setting.Exceptions | Where-Object -FilterScript { $null -ne $_ })
    $warnDays = [int]$Setting.WarnBeforeEndDays
    $staleDays = [int]$Setting.StaleAfterDays
    $ranks = @{ Critical = 4; Important = 3; Moderate = 2; Low = 1 }
    $minRank = $ranks["$($Setting.MinSeverity)"]
    if (-not $minRank) { $minRank = 4 }
    $today = $Now.Date
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    $names = @{}
    foreach ($product in @(Get-SPSVersionBaselineProduct)) { $names[$product.Key] = $product.Name }
    $unreadAdvice = 'This is not a finding about the server. Check that the account of the run can read it (remote session, registry and files); the check is done again at the next run.'

    function Get-Value {
        param($Object, [string]$Name)
        if ($null -eq $Object -or $null -eq $Object.PSObject) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    function Format-Day { param([System.DateTime]$Date) return $Date.ToString('yyyy-MM-dd', $invariant) }
    function Format-Month { param([System.DateTime]$Date) return $Date.ToString('MMMM yyyy', $invariant) }
    function Format-DaysLeft {
        param([System.DateTime]$End)
        $left = [int]($End.Date - $today).TotalDays
        return "$left day$(if ($left -ne 1) { 's' }) from now"
    }
    # Versions are compared on four components: 20348.5870 and 20348.5870.0.0 are the same build
    function ConvertTo-Comparable {
        param($Raw)
        $version = $null
        if ($Raw -isnot [System.String] -or -not [System.Version]::TryParse($Raw.Trim(), [ref]$version)) { return $null }
        return New-Object -TypeName System.Version -ArgumentList $version.Major, ([System.Math]::Max($version.Minor, 0)), ([System.Math]::Max($version.Build, 0)), ([System.Math]::Max($version.Revision, 0))
    }
    function Test-Enabled { param([string]$Check) return ($disabled -notcontains $Check) }
    # A SQL Server instance is named HOST\INSTANCE: the instance names must be the same (none is the default instance), and only the host follows the rule below.
    # A short name matches the host of a name that has a domain; two names that have a domain (an address has dots too) must be the same name
    function Test-SameServer {
        param([string]$Left, [string]$Right)
        $leftParts = $Left.Trim() -split '\\', 2
        $rightParts = $Right.Trim() -split '\\', 2
        $leftInstance = if ($leftParts.Count -gt 1) { $leftParts[1].Trim() } else { '' }
        $rightInstance = if ($rightParts.Count -gt 1) { $rightParts[1].Trim() } else { '' }
        if ($leftInstance -ine $rightInstance) { return $false }
        $Left = $leftParts[0].Trim(); $Right = $rightParts[0].Trim()
        if ($Left -ieq $Right) { return $true }
        if ($Left.Contains('.') -and $Right.Contains('.')) { return $false }
        return ((($Left -split '\.')[0]) -ieq (($Right -split '\.')[0]))
    }
    function Test-Excepted {
        param([string]$Check, [string]$Target, [string]$Product, [string]$Server)
        foreach ($exception in $exceptions) {
            if ($exception.Check -ine $Check) { continue }
            if ($exception.Target.Length -gt 0 -and $exception.Target -ine $Target) { continue }
            if ($exception.Product.Length -gt 0 -and $exception.Product -ine $Product) { continue }
            if ($exception.Server.Length -gt 0 -and -not (Test-SameServer -Left $exception.Server -Right $Server)) { continue }
            return $true
        }
        return $false
    }

    $findings = New-Object -TypeName System.Collections.ArrayList
    $claims = New-Object -TypeName System.Collections.ArrayList
    function Add-Finding {
        param([string]$Server, [string]$Product, [string]$Check, [string]$Target, [string]$Severity, [string]$Detail, [string]$Recommendation)
        if (-not (Test-Enabled -Check $Check)) { return }
        if (Test-Excepted -Check $Check -Target $Target -Product $names[$Product] -Server $Server) { return }
        [void]$findings.Add([PSCustomObject]@{ Server = $Server; Product = $Product; Check = $Check; Target = $Target; Severity = $Severity; Detail = $Detail; Recommendation = $Recommendation })
    }
    function Add-NotChecked {
        param([string]$Server, [string]$Product, [string]$Detail, [string]$Target = '', [string]$Advice = '')
        [void]$findings.Add([PSCustomObject]@{ Server = $Server; Product = $Product; Check = 'NotChecked'; Target = $Target; Severity = 'warn'; Detail = "$Detail`: the check was not done."; Recommendation = $(if ($Advice) { $Advice } else { $unreadAdvice }) })
    }
    function Get-AdvisorySeverity { param($Advisory) if ("$($Advisory.Severity)" -ieq 'Critical') { return 'fail' } return 'warn' }
    function Get-AdvisoryText {
        param($Advisory)
        $title = if ($Advisory.Title) { ": $($Advisory.Title)" } else { '' }
        return "$($Advisory.Id) ($($Advisory.Severity))$title"
    }
    # The KB of an advisory: under the Windows build for Windows and for .NET Framework (then under the line), under SE for SharePoint
    function Get-AdvisoryAdvice {
        param($Advisory, [string]$KbKey, [string]$Line)
        $kb = ''
        $found = if ($null -ne $Advisory.Kb -and $Advisory.Kb.Contains($KbKey)) { $Advisory.Kb[$KbKey] } else { $null }
        if ($found -is [System.String]) { $kb = $found.Trim() }
        elseif ($null -ne $found -and $Line -and $found -is [System.Collections.IDictionary] -and $found.Contains($Line)) { $kb = "$($found[$Line])" }
        $what = if ($kb) { "the update KB$kb" } else { "the update that fixes $($Advisory.Id) for this version" }
        $source = if ($Advisory.Source) { " See $($Advisory.Source)." } else { '' }
        return "Install $what, then restart the server (or at least recycle the IIS application pools if the restart is not needed).$source SPSWeather never installs an update."
    }
    function Get-FixedFor {
        param($Advisory, [string]$Line)
        if ($null -eq $Advisory.Fixed -or -not $Advisory.Fixed.Contains($Line)) { return $null }
        return (ConvertTo-Comparable -Raw "$($Advisory.Fixed[$Line])")
    }
    function Test-Included { param($Advisory) $rank = $ranks["$($Advisory.Severity)"]; return ($rank -ge $minRank) }

    $baselineDate = if ($null -ne $Baseline) { Get-Value -Object $Baseline -Name 'UpdatedOn' } else { $null }
    $suffix = if ($baselineDate -is [System.DateTime]) { " (baseline of $(Format-Day -Date $baselineDate))" } else { '' }

    if ($BaselineError) {
        return @([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ''
                Product        = $names['Versions']
                Check          = 'NotChecked'
                Target         = ''
                Detail         = "The version baseline could not be read ($BaselineError): the check was not done."
                Recommendation = 'This is not a finding about the servers. The baseline is the file VersionBaseline.json of the Config folder, shipped with SPSWeather: restore it from the package, or check the file VersionBaseline.custom.json that you added.'
                IsInfo         = $true
            })
    }
    if ($null -eq $Baseline) { return @() }

    $facts = @($Fact | Where-Object -FilterScript { $null -ne $_ })
    $sqlFacts = @($SqlFact | Where-Object -FilterScript { $null -ne $_ })
    if ($facts.Count -eq 0 -and $sqlFacts.Count -eq 0) { return @() }

    $lifecycle = @(Get-Value -Object $Baseline -Name 'Lifecycle')
    $advisories = @(Get-Value -Object $Baseline -Name 'Advisories' | Where-Object -FilterScript { $null -ne $_ })
    $builds = @(Get-Value -Object $Baseline -Name 'SharePointBuilds' | Where-Object -FilterScript { $null -ne $_ } | Sort-Object -Property { ConvertTo-Comparable -Raw "$($_.Version)" })
    $minimums = @(Get-Value -Object $Baseline -Name 'Minimums' | Where-Object -FilterScript { $null -ne $_ })
    # The applications that the baseline file declares have their name in the Product column, as a product that SPSWeather judges by itself
    $applications = @(Get-Value -Object $Baseline -Name 'Products' | Where-Object -FilterScript { $null -ne $_ })
    foreach ($application in $applications) { $names["$($application.Key)"] = "$($application.Name)" }

    # What is fine, for the server being judged: the sentences of each product, which the server then claims
    $parts = @{}
    function Add-Part {
        param([string]$Product, [string]$Sentence)
        if (-not $parts.ContainsKey($Product)) { $parts[$Product] = New-Object -TypeName System.Collections.ArrayList }
        [void]$parts[$Product].Add($Sentence)
    }

    foreach ($serverFact in $facts) {
        $server = "$(Get-Value -Object $serverFact -Name 'Server')".Trim()
        $readError = "$(Get-Value -Object $serverFact -Name 'Error')".Trim()
        if ($readError) {
            Add-NotChecked -Server $server -Product 'Versions' -Detail "The versions of this server could not be read ($readError)"
            continue
        }
        $parts = @{}

        # Windows Server: the end of support, and the CVE that the build of Windows fixes or not
        $osBuild = 0
        [void][int]::TryParse("$(Get-Value -Object $serverFact -Name 'OsBuild')", [ref]$osBuild)
        $ubr = -1
        $parsedUbr = 0
        if ([int]::TryParse("$(Get-Value -Object $serverFact -Name 'OsUbr')", [ref]$parsedUbr)) { $ubr = $parsedUbr }
        $osName = "$(Get-Value -Object $serverFact -Name 'OsName')".Trim()
        if ($osBuild -le 0) { Add-NotChecked -Server $server -Product 'WindowsServer' -Detail 'The Windows version of this server could not be read' }
        elseif (-not $osName -or $osName -match '^Windows Server') {
            $entry = @($lifecycle | Where-Object -FilterScript { $_.Product -eq 'WindowsServer' -and $_.WindowsBuild -eq $osBuild })[0]
            if ($null -eq $entry) {
                Add-Finding -Server $server -Product 'WindowsServer' -Check 'NotInBaseline' -Target "build $osBuild" -Severity 'warn' `
                    -Detail "The baseline has no lifecycle entry for Windows build $osBuild ($osName): its end of support is not judged." `
                    -Recommendation 'Add an entry for it to VersionBaseline.custom.json, or update SPSWeather (a new version of Windows Server needs an entry in the baseline).'
            }
            else {
                $end = ([System.DateTime]$entry.ExtendedEnd).Date
                $source = if ($entry.Source) { " See $($entry.Source)." } else { '' }
                if ($today -gt $end) {
                    Add-Finding -Server $server -Product 'WindowsServer' -Check 'LifecycleEnded' -Target $entry.Id -Severity 'fail' `
                        -Detail "$($entry.Name) reached the end of its extended support on $(Format-Day -Date $end): Microsoft no longer releases security updates for it." `
                        -Recommendation "Move this server to a supported version of Windows Server. If an Extended Security Update subscription covers it, add an exception for it in VersionBaseline.Exceptions.$source SPSWeather never changes a server."
                }
                elseif (($end - $today).TotalDays -le $warnDays) {
                    Add-Finding -Server $server -Product 'WindowsServer' -Check 'LifecycleEnding' -Target $entry.Id -Severity 'warn' `
                        -Detail "$($entry.Name) reaches the end of its extended support on $(Format-Day -Date $end) ($(Format-DaysLeft -End $end))." `
                        -Recommendation "Plan the move of this server to a supported version of Windows Server before that date.$source"
                }
                elseif ((Test-Enabled -Check 'LifecycleEnded') -and (Test-Enabled -Check 'LifecycleEnding') -and -not (Test-Excepted -Check 'LifecycleEnded' -Target $entry.Id -Product $names['WindowsServer'] -Server $server) -and -not (Test-Excepted -Check 'LifecycleEnding' -Target $entry.Id -Product $names['WindowsServer'] -Server $server)) {
                    $mainstream = if ($today -gt ([System.DateTime]$entry.MainstreamEnd).Date) { "; mainstream support ended on $(Format-Day -Date $entry.MainstreamEnd)" } else { '' }
                    Add-Part -Product 'WindowsServer' -Sentence "$($entry.Name) is supported until $(Format-Day -Date $end)$mainstream"
                }
            }

            foreach ($advisory in @($advisories | Where-Object -FilterScript { $_.Product -eq 'WindowsServer' -and (Test-Included -Advisory $_) })) {
                if (-not (Test-Enabled -Check 'AdvisoryNotFixed')) { break }
                $fixed = Get-FixedFor -Advisory $advisory -Line "$osBuild"
                if ($null -eq $fixed) { continue }
                if ($ubr -lt 0) { Add-NotChecked -Server $server -Product 'WindowsServer' -Detail 'The revision of the Windows build of this server could not be read'; break }
                $installed = ConvertTo-Comparable -Raw "$osBuild.$ubr"
                if ($installed -lt $fixed) {
                    Add-Finding -Server $server -Product 'WindowsServer' -Check 'AdvisoryNotFixed' -Target $advisory.Id -Severity (Get-AdvisorySeverity -Advisory $advisory) `
                        -Detail "$(Get-AdvisoryText -Advisory $advisory). Windows build $osBuild.$ubr is under the build that fixes it, $($advisory.Fixed["$osBuild"])." `
                        -Recommendation (Get-AdvisoryAdvice -Advisory $advisory -KbKey "$osBuild" -Line '')
                }
                elseif (-not (Test-Excepted -Check 'AdvisoryNotFixed' -Target $advisory.Id -Product $names['WindowsServer'] -Server $server)) {
                    Add-Part -Product 'WindowsServer' -Sentence "build $osBuild.$ubr has the fix for $($advisory.Id)"
                }
            }
        }

        # .NET Framework: the CVE, on the line of the installed version (4.8 or 4.8.1) and on the file that the fix changes
        $release = 0
        [void][int]::TryParse("$(Get-Value -Object $serverFact -Name 'DotNetRelease')", [ref]$release)
        $dotNetFiles = @(Get-Value -Object $serverFact -Name 'DotNetFiles' | Where-Object -FilterScript { $null -ne $_ })
        $dotNetText = "$(Get-Value -Object $serverFact -Name 'DotNetVersion')".Trim()
        $dotNetShown = if ($dotNetText) { " ($dotNetText)" } else { '' }
        if ($release -le 0) { Add-NotChecked -Server $server -Product 'DotNetFramework' -Detail 'The .NET Framework version of this server could not be read' }
        else {
            $line = if ($release -ge 533320) { '4.8.1' } elseif ($release -ge 528040) { '4.8' } else { '' }
            $dotNetAdvisories = @($advisories | Where-Object -FilterScript { $_.Product -eq 'DotNetFramework' -and (Test-Included -Advisory $_) })
            if (-not $line -and $dotNetAdvisories.Count -gt 0 -and (Test-Enabled -Check 'AdvisoryNotFixed')) {
                # SharePoint Server Subscription Edition needs 4.8: an older version is rare, and the baseline holds no fixed build for it
                Add-Finding -Server $server -Product 'DotNetFramework' -Check 'NotInBaseline' -Target '.NET Framework older than 4.8' -Severity 'warn' `
                    -Detail ".NET Framework Release $release is older than 4.8: the baseline holds no fixed build for it, so its CVE are not judged." `
                    -Recommendation 'SharePoint Server Subscription Edition needs .NET Framework 4.8 or later: update it, then the CVE of the baseline are judged.'
            }
            $unreadFiles = @{}
            foreach ($advisory in $dotNetAdvisories) {
                if (-not (Test-Enabled -Check 'AdvisoryNotFixed') -or -not $line) { break }
                $fixed = Get-FixedFor -Advisory $advisory -Line $line
                if ($null -eq $fixed) { continue }
                $file = if ($advisory.File) { $advisory.File } else { 'System.Web.dll' }
                $fileFact = @($dotNetFiles | Where-Object -FilterScript { "$(Get-Value -Object $_ -Name 'Name')" -ieq $file })[0]
                $systemWeb = "$(Get-Value -Object $fileFact -Name 'Version')".Trim()
                $installed = ConvertTo-Comparable -Raw $systemWeb
                if ($null -eq $installed) {
                    if (-not $unreadFiles.ContainsKey($file.ToLowerInvariant())) { $unreadFiles[$file.ToLowerInvariant()] = $true; Add-NotChecked -Server $server -Product 'DotNetFramework' -Target $file -Detail "The version of $file on this server could not be read" }
                    continue
                }
                if ($installed -lt $fixed) {
                    Add-Finding -Server $server -Product 'DotNetFramework' -Check 'AdvisoryNotFixed' -Target $advisory.Id -Severity (Get-AdvisorySeverity -Advisory $advisory) `
                        -Detail "$(Get-AdvisoryText -Advisory $advisory). On .NET Framework $line$dotNetShown, $file is $systemWeb, under the build that fixes it, $($advisory.Fixed[$line])." `
                        -Recommendation (Get-AdvisoryAdvice -Advisory $advisory -KbKey "$osBuild" -Line $line)
                }
                elseif (-not (Test-Excepted -Check 'AdvisoryNotFixed' -Target $advisory.Id -Product $names['DotNetFramework'] -Server $server)) {
                    Add-Part -Product 'DotNetFramework' -Sentence ".NET Framework $line$dotNetShown`: $file $systemWeb has the fix for $($advisory.Id)"
                }
            }
        }

        # SharePoint Server Subscription Edition: a Public Update is supported for one year, and a farm must run a supported build
        $spText = "$(Get-Value -Object $serverFact -Name 'SharePointBuild')".Trim()
        if (-not $spText) { Add-NotChecked -Server $server -Product 'SharePointServer' -Detail 'The SharePoint build of this server could not be read' }
        else {
            $spBuild = ConvertTo-Comparable -Raw $spText
            if ($null -eq $spBuild) { Add-NotChecked -Server $server -Product 'SharePointServer' -Detail "The SharePoint build of this server ('$spText') is not a version" }
            elseif ($builds.Count -eq 0) {
                Add-Finding -Server $server -Product 'SharePointServer' -Check 'NotInBaseline' -Target 'SharePointBuilds' -Severity 'warn' `
                    -Detail 'The baseline holds no Public Update of SharePoint Server Subscription Edition: the end of support of the build is not judged.' `
                    -Recommendation 'Update SPSWeather (each release ships the Public Updates), or add them to VersionBaseline.custom.json: the wiki page Version baseline says how.'
            }
            else {
                $known = @($builds | Where-Object -FilterScript { (ConvertTo-Comparable -Raw "$($_.Version)") -le $spBuild })
                $recommendation = 'Install the latest Public Update of SharePoint Server Subscription Edition, then run the SharePoint Products Configuration Wizard on every server. Microsoft may ask for a supported build before it helps. SPSWeather never installs an update.'
                if ($known.Count -eq 0) {
                    $oldest = $builds[0]
                    Add-Finding -Server $server -Product 'SharePointServer' -Check 'BuildOutOfSupport' -Target $spText -Severity 'fail' `
                        -Detail "SharePoint build $spText is older than the oldest Public Update of the baseline ($($oldest.Version), $(Format-Month -Date $oldest.Released)), whose support ended on $(Format-Day -Date $oldest.SupportEnd): it is no longer supported." `
                        -Recommendation $recommendation
                }
                else {
                    $entry = $known[$known.Count - 1]
                    $isLast = ($entry.Version -eq $builds[$builds.Count - 1].Version)
                    $exact = ((ConvertTo-Comparable -Raw "$($entry.Version)") -eq $spBuild)
                    $label = if ($exact) { "the $(Format-Month -Date $entry.Released) Public Update$(if ($entry.Kb) { ", KB$($entry.Kb)" })" } else { "above the $(Format-Month -Date $entry.Released) Public Update" }
                    if ($isLast -and -not $exact) {
                        # Its support ends after the one of the last update that the baseline knows: it is supported until then, and not known to be after
                        $lastEnd = ([System.DateTime]$entry.SupportEnd).Date
                        if ($today -gt $lastEnd) {
                            Add-Finding -Server $server -Product 'SharePointServer' -Check 'NotInBaseline' -Target $spText -Severity 'warn' `
                                -Detail "SharePoint build $spText is newer than the last Public Update of the baseline ($($entry.Version), $(Format-Month -Date $entry.Released)), whose own support ended on $(Format-Day -Date $lastEnd): the baseline is too old to tell until when this build is supported." `
                                -Recommendation 'Update SPSWeather (each release ships the Public Updates), or add the Public Updates that were published since to VersionBaseline.custom.json: the wiki page Version baseline says how.'
                        }
                        elseif ((Test-Enabled -Check 'BuildOutOfSupport') -and (Test-Enabled -Check 'BuildSupportEnding') -and -not (Test-Excepted -Check 'BuildOutOfSupport' -Target $spText -Product $names['SharePointServer'] -Server $server) -and -not (Test-Excepted -Check 'BuildSupportEnding' -Target $spText -Product $names['SharePointServer'] -Server $server)) {
                            Add-Part -Product 'SharePointServer' -Sentence "build $spText is newer than the last Public Update of the baseline ($($entry.Version), $(Format-Month -Date $entry.Released)), supported at least until $(Format-Day -Date $lastEnd)"
                        }
                    }
                    else {
                        $end = ([System.DateTime]$entry.SupportEnd).Date
                        if ($today -gt $end) {
                            Add-Finding -Server $server -Product 'SharePointServer' -Check 'BuildOutOfSupport' -Target $spText -Severity 'fail' `
                                -Detail "SharePoint build $spText ($label) is no longer supported: the support of a Public Update ends on the second Tuesday of the month of its release, one year later, here $(Format-Day -Date $end)." `
                                -Recommendation $recommendation
                        }
                        elseif (($end - $today).TotalDays -le $warnDays) {
                            Add-Finding -Server $server -Product 'SharePointServer' -Check 'BuildSupportEnding' -Target $spText -Severity 'warn' `
                                -Detail "The support of SharePoint build $spText ($label) ends on $(Format-Day -Date $end) ($(Format-DaysLeft -End $end))." `
                                -Recommendation "Install a more recent Public Update of SharePoint Server Subscription Edition before that date, then run the SharePoint Products Configuration Wizard on every server."
                        }
                        elseif ((Test-Enabled -Check 'BuildOutOfSupport') -and (Test-Enabled -Check 'BuildSupportEnding') -and -not (Test-Excepted -Check 'BuildOutOfSupport' -Target $spText -Product $names['SharePointServer'] -Server $server) -and -not (Test-Excepted -Check 'BuildSupportEnding' -Target $spText -Product $names['SharePointServer'] -Server $server)) {
                            Add-Part -Product 'SharePointServer' -Sentence "build $spText ($label) is supported until $(Format-Day -Date $end)"
                        }
                    }
                }
            }

            foreach ($advisory in @($advisories | Where-Object -FilterScript { $_.Product -eq 'SharePointServer' -and (Test-Included -Advisory $_) })) {
                if (-not (Test-Enabled -Check 'AdvisoryNotFixed') -or $null -eq $spBuild) { break }
                $fixed = Get-FixedFor -Advisory $advisory -Line 'SE'
                if ($null -eq $fixed) { continue }
                if ($spBuild -lt $fixed) {
                    Add-Finding -Server $server -Product 'SharePointServer' -Check 'AdvisoryNotFixed' -Target $advisory.Id -Severity (Get-AdvisorySeverity -Advisory $advisory) `
                        -Detail "$(Get-AdvisoryText -Advisory $advisory). SharePoint build $spText is under the build that fixes it, $($advisory.Fixed['SE'])." `
                        -Recommendation (Get-AdvisoryAdvice -Advisory $advisory -KbKey 'SE' -Line '')
                }
                elseif (-not (Test-Excepted -Check 'AdvisoryNotFixed' -Target $advisory.Id -Product $names['SharePointServer'] -Server $server)) {
                    Add-Part -Product 'SharePointServer' -Sentence "build $spText has the fix for $($advisory.Id)"
                }
            }
        }

        # Workflow Manager client: a minimum version; a server without the client has nothing to say
        $wfmText = "$(Get-Value -Object $serverFact -Name 'WorkflowManagerClient')".Trim()
        if (-not $wfmText -and "$(Get-Value -Object $serverFact -Name 'WorkflowManagerClientState')" -eq 'Unreadable' -and (Test-Enabled -Check 'BelowMinimum') -and @($minimums | Where-Object -FilterScript { $_.Product -eq 'WorkflowManagerClient' }).Count -gt 0) {
            Add-NotChecked -Server $server -Product 'WorkflowManagerClient' -Detail 'The Workflow Manager client of this server could not be read (the list of the programs, or an entry of the client that has no version)'
        }
        if ($wfmText) {
            $wfm = ConvertTo-Comparable -Raw $wfmText
            foreach ($minimum in $minimums | Where-Object -FilterScript { $_.Product -eq 'WorkflowManagerClient' }) {
                if (-not (Test-Enabled -Check 'BelowMinimum')) { break }
                if ($null -eq $wfm) { Add-NotChecked -Server $server -Product 'WorkflowManagerClient' -Detail "The Workflow Manager client version of this server ('$wfmText') is not a version"; break }
                $required = ConvertTo-Comparable -Raw "$($minimum.Minimum)"
                $kb = if ($minimum.Kb) { " (KB$($minimum.Kb))" } else { '' }
                if ($wfm -lt $required) {
                    $reason = if ($minimum.Reason) { " $($minimum.Reason)" } else { '' }
                    $source = if ($minimum.Source) { " See $($minimum.Source)." } else { '' }
                    Add-Finding -Server $server -Product 'WorkflowManagerClient' -Check 'BelowMinimum' -Target $minimum.Id -Severity $(if ("$($minimum.Severity)" -ieq 'Critical') { 'fail' } else { 'warn' }) `
                        -Detail "The Workflow Manager client is $wfmText, under the minimum $($minimum.Minimum)$kb.$reason" `
                        -Recommendation "Install the update$kb on this server: uninstall the old Workflow Manager client, install the new one, then the update.$source SPSWeather never installs an update."
                }
                elseif (-not (Test-Excepted -Check 'BelowMinimum' -Target $minimum.Id -Product $names['WorkflowManagerClient'] -Server $server)) {
                    Add-Part -Product 'WorkflowManagerClient' -Sentence "version $wfmText is at least the minimum $($minimum.Minimum)$kb"
                }
            }
        }

        # The applications that the baseline file declares: a minimum version and the CVE that a version fixes. Only what the baseline has a word for is
        # looked for, an application that is not installed has nothing to say, and one that cannot be read is never taken for one that is fine
        foreach ($application in $applications) {
            $applicationKey = "$($application.Key)"
            $applicationMinimums = @($minimums | Where-Object -FilterScript { $_.Product -eq $applicationKey })
            $applicationAdvisories = @($advisories | Where-Object -FilterScript { $_.Product -eq $applicationKey -and (Test-Included -Advisory $_) })
            $judgeMinimums = (Test-Enabled -Check 'BelowMinimum') -and $applicationMinimums.Count -gt 0
            $judgeAdvisories = (Test-Enabled -Check 'AdvisoryNotFixed') -and $applicationAdvisories.Count -gt 0
            if (-not $judgeMinimums -and -not $judgeAdvisories) { continue }
            $found = Get-SPSVersionBaselineProgramMatch -Product $application -Fact $serverFact
            if ($found.State -eq 'Absent') { continue }
            if ($found.State -eq 'Unreadable') {
                Add-NotChecked -Server $server -Product $applicationKey -Detail "$($application.Name) on this server could not be read ($($found.Reason))"
                continue
            }
            $installed = ConvertTo-Comparable -Raw $found.Version
            foreach ($minimum in $applicationMinimums) {
                if (-not $judgeMinimums) { break }
                $required = ConvertTo-Comparable -Raw "$($minimum.Minimum)"
                $kb = if ($minimum.Kb) { " (KB$($minimum.Kb))" } else { '' }
                if ($installed -lt $required) {
                    $reason = if ($minimum.Reason) { " $($minimum.Reason)" } else { '' }
                    $source = if ($minimum.Source) { " See $($minimum.Source)." } else { '' }
                    Add-Finding -Server $server -Product $applicationKey -Check 'BelowMinimum' -Target $minimum.Id -Severity $(if ("$($minimum.Severity)" -ieq 'Critical') { 'fail' } else { 'warn' }) `
                        -Detail "$($application.Name) is $($found.Version), under the minimum $($minimum.Minimum)$kb.$reason" `
                        -Recommendation "Update $($application.Name) on this server to $($minimum.Minimum) or later$kb.$source SPSWeather never installs an update."
                }
                elseif (-not (Test-Excepted -Check 'BelowMinimum' -Target $minimum.Id -Product $names[$applicationKey] -Server $server)) {
                    Add-Part -Product $applicationKey -Sentence "version $($found.Version) is at least the minimum $($minimum.Minimum)$kb"
                }
            }
            foreach ($advisory in $applicationAdvisories) {
                if (-not $judgeAdvisories) { break }
                $line = "$($installed.Major)"
                $fixedKey = if ($null -ne $advisory.Fixed -and $advisory.Fixed.Contains($line)) { $line } elseif ($null -ne $advisory.Fixed -and $advisory.Fixed.Contains('All')) { 'All' } else { $null }
                if ($null -eq $fixedKey) {
                    Add-Finding -Server $server -Product $applicationKey -Check 'NotInBaseline' -Target $advisory.Id -Severity 'warn' `
                        -Detail "$(Get-AdvisoryText -Advisory $advisory). The baseline gives no fixed version for the line $line of $($application.Name) (version $($found.Version)), so this update is not judged for it." `
                        -Recommendation "Add the line $line, or All, to Fixed of the entry $($advisory.Id) in VersionBaseline.custom.json, or remove the entry if $($application.Name) is not concerned."
                    continue
                }
                $fixed = Get-FixedFor -Advisory $advisory -Line $fixedKey
                if ($null -eq $fixed) { continue }
                if ($installed -lt $fixed) {
                    $source = if ($advisory.Source) { " See $($advisory.Source)." } else { '' }
                    Add-Finding -Server $server -Product $applicationKey -Check 'AdvisoryNotFixed' -Target $advisory.Id -Severity (Get-AdvisorySeverity -Advisory $advisory) `
                        -Detail "$(Get-AdvisoryText -Advisory $advisory). $($application.Name) $($found.Version) is under the version that fixes it, $($advisory.Fixed[$fixedKey])." `
                        -Recommendation "Update $($application.Name) on this server to $($advisory.Fixed[$fixedKey]) or later.$source SPSWeather never installs an update."
                }
                elseif (-not (Test-Excepted -Check 'AdvisoryNotFixed' -Target $advisory.Id -Product $names[$applicationKey] -Server $server)) {
                    Add-Part -Product $applicationKey -Sentence "version $($found.Version) has the fix for $($advisory.Id)"
                }
            }
        }

        foreach ($product in $parts.Keys) {
            [void]$claims.Add([PSCustomObject]@{ Server = $server; Product = $product; Sentence = (@($parts[$product]) -join '; ') })
        }
    }

    # SQL Server: its end of support, the security updates and a minimum build. One instance is judged once, whatever the name it was reached by, from the first
    # fact of that name that was read and has a version (a fact that failed, or whose version is not a version, only stands when there is no other)
    $sqlChosen = [ordered]@{}
    foreach ($candidate in $sqlFacts) {
        $candidateName = "$(Get-Value -Object $candidate -Name 'Server')".Trim()
        if (-not $candidateName) { continue }
        $usable = (-not "$(Get-Value -Object $candidate -Name 'Error')".Trim()) -and ($null -ne (ConvertTo-Comparable -Raw "$(Get-Value -Object $candidate -Name 'Version')"))
        $key = $candidateName.ToLowerInvariant()
        if (-not $sqlChosen.Contains($key)) { $sqlChosen[$key] = [PSCustomObject]@{ Fact = $candidate; Usable = $usable } }
        elseif ($usable -and -not $sqlChosen[$key].Usable) { $sqlChosen[$key] = [PSCustomObject]@{ Fact = $candidate; Usable = $true } }
    }
    foreach ($chosen in @($sqlChosen.Values)) {
        $sqlItem = $chosen.Fact
        $server = "$(Get-Value -Object $sqlItem -Name 'Server')".Trim()
        $parts = @{}
        $sqlAdvice = 'This is not a finding about the database server. Check that the account of the run can connect to the instance (Windows authentication, the same access as the SQL checks); the check is done again at the next run.'
        $readError = "$(Get-Value -Object $sqlItem -Name 'Error')".Trim()
        if ($readError) {
            Add-NotChecked -Server $server -Product 'SqlServer' -Detail "The version of this SQL Server could not be read ($readError)" -Advice $sqlAdvice
            continue
        }
        $versionText = "$(Get-Value -Object $sqlItem -Name 'Version')".Trim()
        if (-not $versionText) {
            Add-NotChecked -Server $server -Product 'SqlServer' -Detail 'The version of this SQL Server could not be read' -Advice $sqlAdvice
            continue
        }
        $sqlBuild = ConvertTo-Comparable -Raw $versionText
        if ($null -eq $sqlBuild) {
            Add-NotChecked -Server $server -Product 'SqlServer' -Detail "The SQL Server version of this server ('$versionText') is not a version" -Advice $sqlAdvice
            continue
        }
        $sqlLine = "$($sqlBuild.Major).$($sqlBuild.Minor)"
        $levelText = (@("$(Get-Value -Object $sqlItem -Name 'ProductLevel')".Trim(), "$(Get-Value -Object $sqlItem -Name 'UpdateLevel')".Trim()) | Where-Object -FilterScript { $_ }) -join ', '
        $sqlShown = if ($levelText) { "$versionText ($levelText)" } else { $versionText }

        $sqlEntry = @($lifecycle | Where-Object -FilterScript { $_.Product -eq 'SqlServer' -and $_.SqlMajor -eq $sqlBuild.Major })[0]
        if ($null -eq $sqlEntry) {
            Add-Finding -Server $server -Product 'SqlServer' -Check 'NotInBaseline' -Target "SQL Server $sqlLine" -Severity 'warn' `
                -Detail "The baseline has no lifecycle entry for SQL Server $sqlLine (build $versionText): its end of support and its security updates are not judged." `
                -Recommendation 'Add an entry for it to VersionBaseline.custom.json, or update SPSWeather (a new version of SQL Server needs an entry in the baseline).'
        }
        else {
            $end = ([System.DateTime]$sqlEntry.ExtendedEnd).Date
            $source = if ($sqlEntry.Source) { " See $($sqlEntry.Source)." } else { '' }
            if ($today -gt $end) {
                Add-Finding -Server $server -Product 'SqlServer' -Check 'LifecycleEnded' -Target $sqlEntry.Id -Severity 'fail' `
                    -Detail "$($sqlEntry.Name) reached the end of its extended support on $(Format-Day -Date $end): Microsoft no longer releases security updates for it." `
                    -Recommendation "Move the databases of the farm to a supported version of SQL Server. If an Extended Security Update subscription covers it, add an exception for it in VersionBaseline.Exceptions.$source SPSWeather never changes a server."
            }
            elseif (($end - $today).TotalDays -le $warnDays) {
                Add-Finding -Server $server -Product 'SqlServer' -Check 'LifecycleEnding' -Target $sqlEntry.Id -Severity 'warn' `
                    -Detail "$($sqlEntry.Name) reaches the end of its extended support on $(Format-Day -Date $end) ($(Format-DaysLeft -End $end))." `
                    -Recommendation "Plan the move of the databases of the farm to a supported version of SQL Server before that date.$source"
            }
            elseif ((Test-Enabled -Check 'LifecycleEnded') -and (Test-Enabled -Check 'LifecycleEnding') -and -not (Test-Excepted -Check 'LifecycleEnded' -Target $sqlEntry.Id -Product $names['SqlServer'] -Server $server) -and -not (Test-Excepted -Check 'LifecycleEnding' -Target $sqlEntry.Id -Product $names['SqlServer'] -Server $server)) {
                $mainstream = if ($today -gt ([System.DateTime]$sqlEntry.MainstreamEnd).Date) { "; mainstream support ended on $(Format-Day -Date $sqlEntry.MainstreamEnd)" } else { '' }
                Add-Part -Product 'SqlServer' -Sentence "$($sqlEntry.Name) is supported until $(Format-Day -Date $end)$mainstream"
            }

            # The security updates: the build is compared with the fixed build of its own track (GDR or CU), told by the first cumulative update of the version
            $cuText = if ($null -ne $sqlEntry.PSObject.Properties['CuStart']) { "$($sqlEntry.CuStart)".Trim() } else { '' }
            $cuStart = if ($cuText) { ConvertTo-Comparable -Raw $cuText } else { $null }
            $sqlAdvisories = @($advisories | Where-Object -FilterScript { $_.Product -eq 'SqlServer' -and (Test-Included -Advisory $_) -and $null -ne $_.Fixed -and $_.Fixed.Contains($sqlLine) })
            if ($sqlAdvisories.Count -gt 0 -and (Test-Enabled -Check 'AdvisoryNotFixed')) {
                if ($null -eq $cuStart) {
                    Add-Finding -Server $server -Product 'SqlServer' -Check 'NotInBaseline' -Target "SQL Server $sqlLine" -Severity 'warn' `
                        -Detail "The baseline does not say where the cumulative updates of SQL Server $sqlLine start (CuStart), so the track of build $versionText is not known and its security updates are not judged." `
                        -Recommendation 'Add the CuStart (the build of the first cumulative update, as 16.0.4003.1) to the lifecycle entry of SQL Server in VersionBaseline.custom.json, or update SPSWeather.'
                }
                else {
                    $track = if ($sqlBuild -lt $cuStart) { 'GDR' } else { 'CU' }
                    foreach ($advisory in $sqlAdvisories) {
                        $byTrack = $advisory.Fixed[$sqlLine]
                        if ($null -eq $byTrack -or -not $byTrack.Contains($track)) { continue }
                        $fixed = ConvertTo-Comparable -Raw "$($byTrack[$track])"
                        if ($null -eq $fixed) { continue }
                        if (($track -eq 'GDR' -and $fixed -ge $cuStart) -or ($track -eq 'CU' -and $fixed -lt $cuStart)) {
                            Add-Finding -Server $server -Product 'SqlServer' -Check 'NotInBaseline' -Target $advisory.Id -Severity 'warn' `
                                -Detail "The baseline gives, for $($advisory.Id), the build $($byTrack[$track]) as the fix of the $track track of SQL Server $sqlLine, which is not a build of that track (the first cumulative update is $cuText): this update is not judged." `
                                -Recommendation 'Correct the fixed builds of the entry in VersionBaseline.custom.json (GDR builds are under the first cumulative update, CU builds start at it), or update SPSWeather.'
                            continue
                        }
                        $cveCount = if ($null -ne $advisory.PSObject.Properties['Cves']) { @($advisory.Cves).Count } else { 0 }
                        $cveText = if ($cveCount -gt 0) { " The update fixes $cveCount CVE." } else { '' }
                        if ($sqlBuild -lt $fixed) {
                            $kbFound = if ($null -ne $advisory.Kb -and $advisory.Kb.Contains($sqlLine) -and $advisory.Kb[$sqlLine] -is [System.Collections.IDictionary] -and $advisory.Kb[$sqlLine].Contains($track)) { "$($advisory.Kb[$sqlLine][$track])".Trim() } else { '' }
                            $what = if ($kbFound) { "the update KB$kbFound" } else { "the update that fixes $($advisory.Id) for the $track track of SQL Server $sqlLine" }
                            $advisorySource = if ($advisory.Source) { " See $($advisory.Source)." } else { '' }
                            $trackHint = if ($track -eq 'GDR') { 'the GDR track keeps the instance on the security fixes only' } else { 'the CU track follows the cumulative updates' }
                            Add-Finding -Server $server -Product 'SqlServer' -Check 'AdvisoryNotFixed' -Target $advisory.Id -Severity (Get-AdvisorySeverity -Advisory $advisory) `
                                -Detail "$(Get-AdvisoryText -Advisory $advisory). SQL Server build $sqlShown is on the $track track and is under the build that fixes it on that track, $($byTrack[$track]).$cveText" `
                                -Recommendation "Install $what on this SQL Server instance ($trackHint). Plan a restart of the SQL Server service, test the update first and back up the databases, as for any update of the database server.$advisorySource SPSWeather never installs an update."
                        }
                        elseif (-not (Test-Excepted -Check 'AdvisoryNotFixed' -Target $advisory.Id -Product $names['SqlServer'] -Server $server)) {
                            Add-Part -Product 'SqlServer' -Sentence "build $versionText is on the $track track and has the fix for $($advisory.Id)"
                        }
                    }
                }
            }
        }

        # A minimum build, for the SQL Server of its major version only: a build of another version is not comparable with it
        foreach ($minimum in $minimums | Where-Object -FilterScript { $_.Product -eq 'SqlServer' }) {
            if (-not (Test-Enabled -Check 'BelowMinimum')) { break }
            $required = ConvertTo-Comparable -Raw "$($minimum.Minimum)"
            if ($null -eq $required -or $required.Major -ne $sqlBuild.Major) { continue }
            $kb = if ($minimum.Kb) { " (KB$($minimum.Kb))" } else { '' }
            if ($sqlBuild -lt $required) {
                $reason = if ($minimum.Reason) { " $($minimum.Reason)" } else { '' }
                $source = if ($minimum.Source) { " See $($minimum.Source)." } else { '' }
                Add-Finding -Server $server -Product 'SqlServer' -Check 'BelowMinimum' -Target $minimum.Id -Severity $(if ("$($minimum.Severity)" -ieq 'Critical') { 'fail' } else { 'warn' }) `
                    -Detail "SQL Server build $sqlShown is under the minimum $($minimum.Minimum)$kb.$reason" `
                    -Recommendation "Install the update$kb on this SQL Server instance. Plan a restart of the SQL Server service, test the update first and back up the databases.$source SPSWeather never installs an update."
            }
            elseif (-not (Test-Excepted -Check 'BelowMinimum' -Target $minimum.Id -Product $names['SqlServer'] -Server $server)) {
                Add-Part -Product 'SqlServer' -Sentence "build $versionText is at least the minimum $($minimum.Minimum)$kb"
            }
        }

        foreach ($product in $parts.Keys) {
            [void]$claims.Add([PSCustomObject]@{ Server = $server; Product = $product; Sentence = (@($parts[$product]) -join '; ') })
        }
    }

    if ($null -eq $baselineDate) {
        Add-Finding -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json' -Severity 'warn' `
            -Detail 'The version baseline has no valid UpdatedOn date: nobody can say how recent it is, and what is said to be fine is only in line with a date that is not known.' `
            -Recommendation 'Restore VersionBaseline.json from the package of SPSWeather, or give it the UpdatedOn date (yyyy-MM-dd) that you checked the sources on.'
    }
    elseif ($baselineDate.Date -gt $today) {
        Add-Finding -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json' -Severity 'warn' `
            -Detail "The version baseline is dated $(Format-Day -Date $baselineDate), which is in the future: nobody can say how recent it is, and what is said to be fine is only in line with a date that cannot be right." `
            -Recommendation 'Check the UpdatedOn date of VersionBaseline.json and of VersionBaseline.custom.json (yyyy-MM-dd): restore the file from the package of SPSWeather if it is not yours.'
    }
    elseif (($today - $baselineDate.Date).TotalDays -gt $staleDays) {
        Add-Finding -Server '' -Product 'Versions' -Check 'BaselineStale' -Target 'VersionBaseline.json' -Severity 'warn' `
            -Detail "The version baseline was last updated on $(Format-Day -Date $baselineDate), $([int]($today - $baselineDate.Date).TotalDays) days ago (more than $staleDays): a CVE or a Public Update published since is not in it, and what is said to be fine is only in line with that date." `
            -Recommendation 'Update SPSWeather (each release ships a new baseline), or add the recent entries to VersionBaseline.custom.json: the wiki page Version baseline says how.'
    }

    $rows = New-Object -TypeName System.Collections.ArrayList
    foreach ($finding in $findings) {
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = $finding.Server
                Product        = $names[$finding.Product]
                Check          = $finding.Check
                Target         = $finding.Target
                Detail         = $finding.Detail
                Recommendation = $finding.Recommendation
                IsInfo         = ($finding.Severity -ne 'fail')
            })
    }
    foreach ($group in @($claims | Group-Object -Property { "$($_.Product)|$($_.Sentence)" })) {
        $servers = @($group.Group | ForEach-Object -Process { $_.Server } | Sort-Object -Unique)
        [void]$rows.Add([PSCustomObject][ordered]@{
                Farm           = $Farm
                Server         = ($servers -join ', ')
                Product        = $names[$group.Group[0].Product]
                Check          = 'Verified'
                Target         = ''
                Detail         = "$($group.Group[0].Sentence)$suffix"
                Recommendation = ''
                IsInfo         = $true
            })
    }
    return @($rows | Sort-Object -Property @{ Expression = { if (-not $_.IsInfo) { 0 } elseif ($_.Recommendation) { 1 } else { 2 } } }, @{ Expression = { $_.Check } }, @{ Expression = { $_.Server } }, @{ Expression = { $_.Product } }, @{ Expression = { $_.Target } })
}
