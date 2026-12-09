# Tests of the version baseline file (#172): Get-SPSVersionBaselineData reads the shipped file and the file of the site, validates them and
# merges them, and Get-SPSSecondTuesday gives the end of support of a Public Update. The shipped file is checked here too: a typo in it would
# raise a false alert on every farm.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:shippedFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'

    # Get-SPSSecondTuesday is private: it is reached from the module
    function script:Get-SecondTuesday {
        param([int]$Year, [int]$Month)
        InModuleScope SPSWeather.Common -Parameters @{ Y = $Year; M = $Month } { param($Y, $M) Get-SPSSecondTuesday -Year $Y -Month $M }
    }
    function script:Write-Baseline {
        param([string]$Folder, [string]$Name = 'VersionBaseline.json', $Content, [switch]$Raw, [switch]$Bom)
        $text = if ($Raw) { $Content } else { $Content | ConvertTo-Json -Depth 10 }
        $encoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList ([bool]$Bom)
        [System.IO.File]::WriteAllText((Join-Path -Path $Folder -ChildPath $Name), $text, $encoding)
    }
    function script:New-Folder {
        $path = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $path
        $path
    }
    function script:New-Doc {
        param([string]$UpdatedOn = '2026-12-09', $Lifecycle = @(), $Advisories = @(), $SharePointBuilds = @(), $Minimums = @(), $SchemaVersion = 1)
        [ordered]@{ SchemaVersion = $SchemaVersion; UpdatedOn = $UpdatedOn; Lifecycle = @($Lifecycle); Advisories = @($Advisories); SharePointBuilds = @($SharePointBuilds); Minimums = @($Minimums) }
    }
    function script:New-LifecycleEntry {
        param([string]$Id = 'WindowsServer2022', [string]$MainstreamEnd = '2026-10-13', [string]$ExtendedEnd = '2031-10-14')
        [ordered]@{ Id = $Id; Product = 'WindowsServer'; Name = 'Windows Server 2022'; WindowsBuild = 20348; MainstreamEnd = $MainstreamEnd; ExtendedEnd = $ExtendedEnd; Source = 'https://learn.microsoft.com/' }
    }
    function script:New-AdvisoryEntry {
        param([string]$Id = 'CVE-2026-1', [string]$Severity = 'Critical')
        [ordered]@{ Id = $Id; Title = 'A title'; Severity = $Severity; Product = 'DotNetFramework'; File = 'System.Web.dll'; Fixed = [ordered]@{ '4.8' = '4.8.4813.0'; '4.8.1' = '4.8.9366.0' }; Kb = [ordered]@{ '20348' = [ordered]@{ '4.8' = '5137287' } }; Source = 'https://msrc.microsoft.com/' }
    }
    function script:New-BuildEntry {
        param([string]$Version = '16.0.20326.20278', [string]$Released = '2026-11-10', [string]$Kb = '5002945')
        [ordered]@{ Version = $Version; Kb = $Kb; Released = $Released }
    }
    function script:New-MinimumEntry {
        param([string]$Id = 'WorkflowManagerClient-KB1', [string]$Minimum = '16.0.19127.20336', [string]$Severity = 'Warning')
        [ordered]@{ Id = $Id; Product = 'WorkflowManagerClient'; Minimum = $Minimum; Kb = '5002799'; Severity = $Severity; Reason = 'A reason.'; Source = 'https://support.microsoft.com/' }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSSecondTuesday (private)' {
    It 'gives the second Tuesday of <Year>-<Month>: <Expected>' -ForEach @(
        @{ Year = 2026; Month = 12; Expected = '2026-12-08' }
        @{ Year = 2026; Month = 11; Expected = '2026-11-10' }
        @{ Year = 2027; Month = 1; Expected = '2027-01-12' }
        @{ Year = 2026; Month = 6; Expected = '2026-06-09' }
        @{ Year = 2024; Month = 2; Expected = '2024-02-13' }
    ) {
        (Get-SecondTuesday -Year $Year -Month $Month).ToString('yyyy-MM-dd') | Should -Be $Expected
    }

    It 'always gives a Tuesday between the 8th and the 14th, for every month of the next years' {
        foreach ($year in 2023..2032) {
            foreach ($month in 1..12) {
                $day = Get-SecondTuesday -Year $year -Month $month
                $day.DayOfWeek | Should -Be 'Tuesday'
                $day.Day | Should -BeGreaterOrEqual 8
                $day.Day | Should -BeLessOrEqual 14
                $day.Month | Should -Be $month
            }
        }
    }

    It 'gives the support end dates of the servicing policy of Microsoft for the first Public Updates of 2023' {
        # Learn, Updated Product Servicing Policy for SharePoint Server Subscription Edition: January 2023 -> 1/9/2024, February -> 2/13/2024, March -> 3/12/2024, April -> 4/9/2024
        (Get-SecondTuesday -Year 2024 -Month 1).ToString('yyyy-MM-dd') | Should -Be '2024-01-09'
        (Get-SecondTuesday -Year 2024 -Month 2).ToString('yyyy-MM-dd') | Should -Be '2024-02-13'
        (Get-SecondTuesday -Year 2024 -Month 3).ToString('yyyy-MM-dd') | Should -Be '2024-03-12'
        (Get-SecondTuesday -Year 2024 -Month 4).ToString('yyyy-MM-dd') | Should -Be '2024-04-09'
    }
}

Describe 'The shipped version baseline file' {
    BeforeAll {
        $script:shipped = Get-SPSVersionBaselineData -ConfigFolder $script:shippedFolder
    }

    It 'is read without an error and without a message (a typo in it would raise a false alert on every farm)' {
        $script:shipped.Error | Should -BeNullOrEmpty
        @($script:shipped.Messages) | Should -BeNullOrEmpty
        $script:shipped.Baseline | Should -Not -BeNullOrEmpty
    }

    It 'says when it was updated, and holds the four lists' {
        $script:shipped.Baseline.UpdatedOn | Should -BeOfType [System.DateTime]
        @($script:shipped.Baseline.Lifecycle).Count | Should -BeGreaterOrEqual 4
        @($script:shipped.Baseline.Advisories).Count | Should -BeGreaterOrEqual 1
        @($script:shipped.Baseline.SharePointBuilds).Count | Should -BeGreaterOrEqual 40
        @($script:shipped.Baseline.Minimums).Count | Should -BeGreaterOrEqual 1
    }

    It 'has the same number of entries as the file, so that no entry is dropped as invalid' {
        $json = Get-Content -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        @($script:shipped.Baseline.Lifecycle).Count | Should -Be @($json.Lifecycle).Count
        @($script:shipped.Baseline.Advisories).Count | Should -Be @($json.Advisories).Count
        @($script:shipped.Baseline.SharePointBuilds).Count | Should -Be @($json.SharePointBuilds).Count
        @($script:shipped.Baseline.Minimums).Count | Should -Be @($json.Minimums).Count
    }

    It 'covers the four versions of Windows Server that SharePoint Server can run on, with the dates of Microsoft (the last day of support)' {
        $byBuild = @{}
        foreach ($entry in @($script:shipped.Baseline.Lifecycle)) { $byBuild[[int]$entry.WindowsBuild] = $entry }
        $byBuild[14393].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2027-01-12'
        $byBuild[17763].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2029-01-09'
        $byBuild[20348].MainstreamEnd.ToString('yyyy-MM-dd') | Should -Be '2026-10-13'
        $byBuild[20348].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2031-10-14'
        $byBuild[26100].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2034-11-14'
        foreach ($entry in @($script:shipped.Baseline.Lifecycle)) { $entry.ExtendedEnd | Should -BeGreaterOrEqual $entry.MainstreamEnd }
    }

    It 'has a unique Id for every entry of every list' {
        foreach ($list in 'Lifecycle', 'Advisories', 'Minimums') {
            $ids = @($script:shipped.Baseline.$list | ForEach-Object -Process { $_.Id })
            @($ids | Select-Object -Unique).Count | Should -Be $ids.Count -Because "the Ids of $list must be unique"
        }
        $versions = @($script:shipped.Baseline.SharePointBuilds | ForEach-Object -Process { $_.Version })
        @($versions | Select-Object -Unique).Count | Should -Be $versions.Count
    }

    It 'lists the SharePoint builds in ascending order, with the end of support one year after the month of the release (second Tuesday)' {
        $previous = [version]'0.0.0.0'
        foreach ($build in @($script:shipped.Baseline.SharePointBuilds)) {
            [version]$build.Version | Should -BeGreaterThan $previous
            $previous = [version]$build.Version
            $build.SupportEnd | Should -Be (Get-SecondTuesday -Year ($build.Released.Year + 1) -Month $build.Released.Month)
            $build.SupportEnd | Should -BeGreaterThan $build.Released
        }
    }

    It 'has the build of the update of the lab (November 2026) and the last update known on the date of the file' {
        $builds = @($script:shipped.Baseline.SharePointBuilds)
        $november = @($builds | Where-Object -FilterScript { $_.Version -eq '16.0.20326.20278' })[0]
        $november.Kb | Should -Be '5002945'
        $november.SupportEnd.ToString('yyyy-MM-dd') | Should -Be '2027-11-09'
        $builds[-1].Version | Should -Be '16.0.20326.20440'
        $builds[-1].Kb | Should -Be '5002953'
    }

    It 'gives the fixed build of CVE-2026-142748 for each line of .NET Framework, and the KB of each Windows Server' {
        $advisory = @($script:shipped.Baseline.Advisories | Where-Object -FilterScript { $_.Id -eq 'CVE-2026-142748' })[0]
        $advisory.Severity | Should -Be 'Critical'
        $advisory.Product | Should -Be 'DotNetFramework'
        $advisory.File | Should -Be 'System.Web.dll'
        $advisory.Fixed['4.8'] | Should -Be '4.8.4813.0'
        $advisory.Fixed['4.8.1'] | Should -Be '4.8.9366.0'
        $advisory.Kb['20348']['4.8'] | Should -Be '5137287'
        $advisory.Kb['20348']['4.8.1'] | Should -Be '5137284'
        $advisory.Kb['17763']['4.8'] | Should -Be '5137289'
        $advisory.Kb['14393']['4.8'] | Should -Be '5137295'
        $advisory.Kb['26100']['4.8.1'] | Should -Be '5137282'
    }

    It 'holds the minimum of the Workflow Manager client (KB5002799)' {
        $minimum = @($script:shipped.Baseline.Minimums | Where-Object -FilterScript { $_.Product -eq 'WorkflowManagerClient' })[0]
        $minimum.Minimum | Should -Be '16.0.19127.20336'
        $minimum.Kb | Should -Be '5002799'
        $minimum.Severity | Should -Be 'Warning'
    }
}

Describe 'Get-SPSVersionBaselineData: the shipped file cannot be used' {
    It 'is an error when the file does not exist, which names the file' {
        $folder = New-Folder
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline | Should -BeNullOrEmpty
        $data.Error | Should -Match 'does not exist'
        $data.Error | Should -Match 'VersionBaseline\.json'
    }

    It 'is an error when the file is not JSON, or not one object (<Name>)' -ForEach @(
        @{ Name = 'text'; Content = 'not json at all'; Expected = 'cannot be read as JSON' }
        @{ Name = 'truncated'; Content = '{ "SchemaVersion": 1, '; Expected = 'cannot be read as JSON' }
        @{ Name = 'a list'; Content = '[ 1, 2 ]'; Expected = 'must hold one JSON object' }
        @{ Name = 'a text'; Content = '"text"'; Expected = 'must hold one JSON object' }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content $Content -Raw
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline | Should -BeNullOrEmpty
        $data.Error | Should -Match $Expected
    }

    It 'is an error when the schema is not the one this version reads (<Name>)' -ForEach @(
        @{ Name = 'a newer schema'; Schema = 2 }
        @{ Name = 'text'; Schema = '1' }
        @{ Name = 'null'; Schema = $null }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SchemaVersion $Schema)
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline | Should -BeNullOrEmpty
        $data.Error | Should -Match 'SchemaVersion'
    }

    It 'is an error when there is no schema at all' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content '{ "UpdatedOn": "2026-12-09" }' -Raw
        (Get-SPSVersionBaselineData -ConfigFolder $folder).Error | Should -Match 'SchemaVersion'
    }

    It 'reads a file that has a byte order mark' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @(New-LifecycleEntry)) -Bom
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Baseline.Lifecycle).Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineData: the entries' {
    It 'reads a list of one entry, which a function would hand back as the entry itself (<List>)' -ForEach @(
        @{ List = 'Lifecycle' }
        @{ List = 'Advisories' }
        @{ List = 'SharePointBuilds' }
        @{ List = 'Minimums' }
    ) {
        $folder = New-Folder
        $one = @{ Lifecycle = (New-LifecycleEntry); Advisories = (New-AdvisoryEntry); SharePointBuilds = (New-BuildEntry); Minimums = (New-MinimumEntry) }
        $doc = New-Doc
        $doc[$List] = @($one[$List])
        Write-Baseline -Folder $folder -Content $doc
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.$List).Count | Should -Be 1
    }

    It 'reads the empty lists, and the lists that are absent' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09" }' -Raw
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Lifecycle).Count | Should -Be 0
        @($data.Baseline.SharePointBuilds).Count | Should -Be 0
    }

    It 'reads a date as yyyy-MM-dd, and a month as yyyy-MM, for the release of a build' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry -Version '16.0.20326.20278' -Released '2026-11-10'), (New-BuildEntry -Version '16.0.19127.20338' -Released '2025-11'))) 
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        $month = @($data.Baseline.SharePointBuilds | Where-Object -FilterScript { $_.Version -eq '16.0.19127.20338' })[0]
        $month.Released.ToString('yyyy-MM') | Should -Be '2025-11'
        $month.SupportEnd.ToString('yyyy-MM-dd') | Should -Be '2026-11-10'
    }

    It 'completes the end of support of a build, unless the entry gives SupportEnd' {
        $folder = New-Folder
        $explicit = New-BuildEntry -Version '16.0.19127.20338' -Released '2025-11-11'
        $explicit['SupportEnd'] = '2026-12-31'
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry), $explicit))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.SharePointBuilds | Where-Object -FilterScript { $_.Version -eq '16.0.20326.20278' })[0].SupportEnd.ToString('yyyy-MM-dd') | Should -Be '2027-11-09'
        @($data.Baseline.SharePointBuilds | Where-Object -FilterScript { $_.Version -eq '16.0.19127.20338' })[0].SupportEnd.ToString('yyyy-MM-dd') | Should -Be '2026-12-31'
    }

    It 'sorts the SharePoint builds by version, whatever the order of the file' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry -Version '16.0.20326.20278'), (New-BuildEntry -Version '16.0.19127.20338' -Released '2025-11-11'), (New-BuildEntry -Version '16.0.19725.20076' -Released '2026-03-10')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.SharePointBuilds | ForEach-Object -Process { $_.Version }) | Should -Be @('16.0.19127.20338', '16.0.19725.20076', '16.0.20326.20278')
    }

    It 'ignores an entry that is not valid, says which one, and keeps the others (<Name>)' -ForEach @(
        @{ Name = 'a lifecycle entry without an Id'; List = 'Lifecycle'; Bad = @{ Product = 'WindowsServer'; Name = 'X'; WindowsBuild = 1; MainstreamEnd = '2020-01-01'; ExtendedEnd = '2021-01-01' }; Good = 'New-LifecycleEntry'; Expected = 'Lifecycle\[1\]' }
        @{ Name = 'a lifecycle entry whose extended end is before the mainstream end'; List = 'Lifecycle'; Bad = @{ Id = 'X'; Product = 'WindowsServer'; Name = 'X'; WindowsBuild = 1; MainstreamEnd = '2022-01-01'; ExtendedEnd = '2021-01-01' }; Good = 'New-LifecycleEntry'; Expected = 'Lifecycle\[1\]' }
        @{ Name = 'a lifecycle entry with a date that is not a date'; List = 'Lifecycle'; Bad = @{ Id = 'X'; Product = 'WindowsServer'; Name = 'X'; WindowsBuild = 1; MainstreamEnd = 'soon'; ExtendedEnd = '2021-01-01' }; Good = 'New-LifecycleEntry'; Expected = 'Lifecycle\[1\]' }
        @{ Name = 'a lifecycle entry for another product'; List = 'Lifecycle'; Bad = @{ Id = 'X'; Product = 'SqlServer'; Name = 'X'; WindowsBuild = 1; MainstreamEnd = '2020-01-01'; ExtendedEnd = '2021-01-01' }; Good = 'New-LifecycleEntry'; Expected = 'Lifecycle\[1\]' }
        @{ Name = 'an advisory with a severity that does not exist'; List = 'Advisories'; Bad = @{ Id = 'X'; Severity = 'Huge'; Product = 'DotNetFramework'; Fixed = @{ '4.8' = '4.8.1.0' } }; Good = 'New-AdvisoryEntry'; Expected = 'Advisories\[1\]' }
        @{ Name = 'an advisory for a product that is not known'; List = 'Advisories'; Bad = @{ Id = 'X'; Severity = 'Critical'; Product = 'Excel'; Fixed = @{ '4.8' = '4.8.1.0' } }; Good = 'New-AdvisoryEntry'; Expected = 'Advisories\[1\]' }
        @{ Name = 'an advisory without a fixed build'; List = 'Advisories'; Bad = @{ Id = 'X'; Severity = 'Critical'; Product = 'DotNetFramework' }; Good = 'New-AdvisoryEntry'; Expected = 'Advisories\[1\]' }
        @{ Name = 'an advisory with a fixed build that is not a version'; List = 'Advisories'; Bad = @{ Id = 'X'; Severity = 'Critical'; Product = 'DotNetFramework'; Fixed = @{ '4.8' = 'latest' } }; Good = 'New-AdvisoryEntry'; Expected = 'Advisories\[1\]' }
        @{ Name = 'a SharePoint build that is not a version'; List = 'SharePointBuilds'; Bad = @{ Version = 'november'; Kb = '1'; Released = '2026-11-10' }; Good = 'New-BuildEntry'; Expected = 'SharePointBuilds\[1\]' }
        @{ Name = 'a SharePoint build without a release'; List = 'SharePointBuilds'; Bad = @{ Version = '16.0.1.1'; Kb = '1' }; Good = 'New-BuildEntry'; Expected = 'SharePointBuilds\[1\]' }
        @{ Name = 'a SharePoint build with a SupportEnd that is not a date'; List = 'SharePointBuilds'; Bad = @{ Version = '16.0.1.1'; Released = '2026-11-10'; SupportEnd = 'never' }; Good = 'New-BuildEntry'; Expected = 'SharePointBuilds\[1\]' }
        @{ Name = 'a minimum without a version'; List = 'Minimums'; Bad = @{ Id = 'X'; Product = 'WorkflowManagerClient'; Severity = 'Warning' }; Good = 'New-MinimumEntry'; Expected = 'Minimums\[1\]' }
        @{ Name = 'a minimum with a severity that does not exist'; List = 'Minimums'; Bad = @{ Id = 'X'; Product = 'WorkflowManagerClient'; Minimum = '1.0.0.0'; Severity = 'Low' }; Good = 'New-MinimumEntry'; Expected = 'Minimums\[1\]' }
        @{ Name = 'an entry that is a text'; List = 'Minimums'; Bad = 'text'; Good = 'New-MinimumEntry'; Expected = 'Minimums\[1\]' }
    ) {
        $folder = New-Folder
        $doc = New-Doc
        $doc[$List] = @($Bad, (& $Good))
        Write-Baseline -Folder $folder -Content $doc
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match $Expected
        $data.Messages[0] | Should -Match 'ignored'
        @($data.Baseline.$List).Count | Should -Be 1
    }

    It 'ignores an advisory whose File is not the name of a DLL: the file is read on every server by that name (<Name>)' -ForEach @(
        @{ Name = 'a relative path'; File = '..\\..\\secret.dll' }
        @{ Name = 'a full path'; File = 'C:\\Windows\\System32\\System.Web.dll' }
        @{ Name = 'a path with a slash'; File = 'sub/System.Web.dll' }
        @{ Name = 'not a DLL'; File = 'System.Web.exe' }
        @{ Name = 'two dots'; File = 'a..b.dll' }
    ) {
        $folder = New-Folder
        $bad = New-AdvisoryEntry -Id 'CVE-BAD'
        $bad['File'] = $File
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($bad, (New-AdvisoryEntry -Id 'CVE-GOOD')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Advisories | ForEach-Object -Process { $_.Id }) | Should -Be @('CVE-GOOD')
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'File that is the name of a DLL'
    }

    It 'accepts an advisory with no File, which is System.Web.dll by default, and a File that is a plain name' {
        $folder = New-Folder
        $noFile = New-AdvisoryEntry -Id 'CVE-1'
        $noFile.Remove('File')
        $named = New-AdvisoryEntry -Id 'CVE-2'
        $named['File'] = 'mscorlib.dll'
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($noFile, $named))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Advisories).Count | Should -Be 2
    }

    It 'keeps the KB of an advisory when it is a text (Windows, SharePoint) as well as when it is a table by line (.NET Framework)' {
        $folder = New-Folder
        $entry = New-AdvisoryEntry
        $entry['Kb'] = [ordered]@{ '20348' = '5041234'; '17763' = [ordered]@{ '4.8' = '5137289' } }
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $kb = (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.Advisories[0].Kb
        $kb['20348'] | Should -Be '5041234'
        $kb['17763']['4.8'] | Should -Be '5137289'
    }

    It 'keeps a KB that JSON gives as a number, as its text, everywhere a KB is read' {
        $folder = New-Folder
        $advisory = New-AdvisoryEntry
        $advisory['Kb'] = [ordered]@{ '20348' = 5041234; '17763' = [ordered]@{ '4.8' = 5137289 } }
        $build = New-BuildEntry
        $build['Kb'] = 5002945
        $minimum = New-MinimumEntry
        $minimum['Kb'] = 5002799
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($advisory) -SharePointBuilds @($build) -Minimums @($minimum))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline.Advisories[0].Kb['20348'] | Should -Be '5041234'
        $data.Baseline.Advisories[0].Kb['17763']['4.8'] | Should -Be '5137289'
        $data.Baseline.SharePointBuilds[0].Kb | Should -Be '5002945'
        $data.Baseline.Minimums[0].Kb | Should -Be '5002799'
    }

    It 'says so when a list is not a list, and ignores it' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-09", "Advisories": { "Id": "X" } }' -Raw
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Advisories must be a list'
    }

    It 'says so when the date of the update is missing or is not a date, and reads the file as not updated' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -UpdatedOn 'yesterday')
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline.UpdatedOn | Should -BeNullOrEmpty
        @($data.Messages | Where-Object -FilterScript { $_ -match 'UpdatedOn' }).Count | Should -Be 1
    }

    It 'keeps the fixed build of each line and the KB of each Windows build of an advisory' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-AdvisoryEntry)))
        $advisory = (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.Advisories[0]
        $advisory.Fixed['4.8'] | Should -Be '4.8.4813.0'
        $advisory.Fixed['4.8.1'] | Should -Be '4.8.9366.0'
        $advisory.Kb['20348']['4.8'] | Should -Be '5137287'
        $advisory.Severity | Should -Be 'Critical'
    }

    It 'takes a severity and a product whatever their case, and gives them back with the case of the list' {
        $folder = New-Folder
        $entry = New-AdvisoryEntry
        $entry['Severity'] = 'critical'
        $entry['Product'] = 'dotnetframework'
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $advisory = (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.Advisories[0]
        $advisory.Severity | Should -Be 'Critical'
        $advisory.Product | Should -Be 'DotNetFramework'
    }
}

Describe 'Get-SPSVersionBaselineData: what a review found' {
    It 'refuses a table Fixed whose lines or builds the judge would never match, and keeps the shipped CVE that it would replace (<Name>)' -ForEach @(
        @{ Name = '.NET Framework, the line 4.8.0'; Product = 'DotNetFramework'; Fixed = @{ '4.8.0' = '4.8.4813.0' } }
        @{ Name = '.NET Framework, a line that does not exist'; Product = 'DotNetFramework'; Fixed = @{ '4.7.2' = '4.7.4152.0' } }
        @{ Name = '.NET Framework, the build of the product (4.8.1.9366) under a build of 4.8'; Product = 'DotNetFramework'; Fixed = @{ '4.8' = '10.0.1.1' } }
        @{ Name = 'Windows, the build of the update guide with 10.0.'; Product = 'WindowsServer'; Fixed = @{ '20348' = '10.0.20348.5900' } }
        @{ Name = 'Windows, a build that is not the key'; Product = 'WindowsServer'; Fixed = @{ '20348' = '17763.5900' } }
        @{ Name = 'Windows, a key that is not a build'; Product = 'WindowsServer'; Fixed = @{ '2022' = '2022.5900.1.1' } }
        @{ Name = 'Windows, a build with a leading zero, which the judge would never look up'; Product = 'WindowsServer'; Fixed = @{ '020348' = '20348.5900' } }
        @{ Name = 'Windows, a build with two leading zeros'; Product = 'WindowsServer'; Fixed = @{ '0020348' = '20348.5900' } }
        @{ Name = 'Windows, the build 0'; Product = 'WindowsServer'; Fixed = @{ '0' = '0.1' } }
        @{ Name = 'Windows, a build with four parts'; Product = 'WindowsServer'; Fixed = @{ '20348' = '20348.5900.1.1' } }
        @{ Name = 'SharePoint, the line SPSE'; Product = 'SharePointServer'; Fixed = @{ 'SPSE' = '16.0.20326.20440' } }
        @{ Name = 'SharePoint, a build of 15'; Product = 'SharePointServer'; Fixed = @{ 'SE' = '15.0.5000.1000' } }
        @{ Name = 'one good line and one bad line'; Product = 'DotNetFramework'; Fixed = @{ '4.8' = '4.8.4813.0'; '4.9' = '4.9.1.1' } }
    ) {
        $folder = New-Folder
        $good = New-AdvisoryEntry -Id 'CVE-SHIPPED'
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($good))
        $bad = New-AdvisoryEntry -Id 'CVE-SHIPPED'
        $bad['Product'] = $Product
        $bad['Fixed'] = $Fixed
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @($bad))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'Advisories\[1\]'
        @($data.Baseline.Advisories).Count | Should -Be 1
        $data.Baseline.Advisories[0].Product | Should -Be 'DotNetFramework'
        $data.Baseline.Advisories[0].Fixed['4.8'] | Should -Be '4.8.4813.0'
    }

    It 'accepts the fixed builds that the judge asks for (<Name>)' -ForEach @(
        @{ Name = '.NET Framework, both lines'; Product = 'DotNetFramework'; Fixed = @{ '4.8' = '4.8.4813.0'; '4.8.1' = '4.8.9366.0' } }
        @{ Name = 'Windows, the build and the revision'; Product = 'WindowsServer'; Fixed = @{ '20348' = '20348.5900'; '17763' = '17763.7000' } }
        @{ Name = 'SharePoint, SE'; Product = 'SharePointServer'; Fixed = @{ 'SE' = '16.0.20326.20440' } }
    ) {
        $folder = New-Folder
        $entry = New-AdvisoryEntry
        $entry['Product'] = $Product
        $entry['Fixed'] = $Fixed
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @($entry))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages) | Should -BeNullOrEmpty
        @($data.Baseline.Advisories).Count | Should -Be 1
    }

    It 'ignores a lifecycle entry whose build is out of range, instead of failing for the whole file (<Name>)' -ForEach @(
        @{ Name = 'bigger than an Int32'; Build = 2147483648 }
        @{ Name = 'zero'; Build = 0 }
        @{ Name = 'negative'; Build = -1 }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-LifecycleEntry)))
        $bad = New-LifecycleEntry -Id 'WindowsServer9999'
        $bad['WindowsBuild'] = $Build
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Lifecycle @($bad))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 1
        @($data.Baseline.Lifecycle).Count | Should -Be 1
    }

    It 'does not fail for a schema number that does not fit an Int32, or a release in the year 9998' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry)))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content '{ "SchemaVersion": 5000000000 }' -Raw
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 1
        $folder2 = New-Folder
        Write-Baseline -Folder $folder2 -Content (New-Doc -SharePointBuilds @((New-BuildEntry), (New-BuildEntry -Version '16.0.99999.1' -Released '9998-12-01')))
        $data2 = Get-SPSVersionBaselineData -ConfigFolder $folder2
        $data2.Error | Should -BeNullOrEmpty
        @($data2.Baseline.SharePointBuilds).Count | Should -Be 1
        $data2.Messages[0] | Should -Match 'SharePointBuilds\[2\]'
    }

    It 'replaces a shipped lifecycle entry that has the same Windows build, whatever the Id of the custom one' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-LifecycleEntry -Id 'WindowsServer2022' -ExtendedEnd '2031-10-14')))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Lifecycle @((New-LifecycleEntry -Id 'WS2022-ESU' -ExtendedEnd '2034-10-10')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Lifecycle).Count | Should -Be 1
        $data.Baseline.Lifecycle[0].Id | Should -Be 'WS2022-ESU'
        $data.Baseline.Lifecycle[0].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2034-10-10'
    }

    It 'takes 16.0.20326 and 16.0.20326.0 for one build, so that the custom entry replaces the shipped one' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry -Version '16.0.20326.0' -Kb '1')))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -SharePointBuilds @((New-BuildEntry -Version '16.0.20326' -Kb '2')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.SharePointBuilds).Count | Should -Be 1
        $data.Baseline.SharePointBuilds[0].Kb | Should -Be '2'
        $data.Baseline.SharePointBuilds[0].Version | Should -Be '16.0.20326.0'
    }

    It 'ignores a SharePoint build that is not a build of 16.0' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry), (New-BuildEntry -Version '15.0.5000.1000' -Released '2020-01-01')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.SharePointBuilds).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'SharePointBuilds\[2\]'
    }

    It 'reads an entry apart even when something unforeseen throws while it is read: a message, and the other entries are kept' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -SharePointBuilds @((New-BuildEntry -Version '16.0.20326.20278' -Released '2026-11-10'), (New-BuildEntry -Version '16.0.19127.20338' -Released '2025-11-11'), (New-BuildEntry -Version '16.0.20326.20190' -Released '2026-10-13')) -Lifecycle @((New-LifecycleEntry)))
        $data = InModuleScope SPSWeather.Common -Parameters @{ Folder = $folder } {
            param($Folder)
            $global:BlCalls = 0
            Mock Get-SPSSecondTuesday { $global:BlCalls++; if ($global:BlCalls -eq 2) { throw 'boom' }; [datetime]'2027-11-09' }
            Get-SPSVersionBaselineData -ConfigFolder $Folder
        }
        Remove-Variable -Name BlCalls -Scope Global -ErrorAction SilentlyContinue
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'SharePointBuilds\[2\] could not be read \(boom\): it is ignored'
        @($data.Baseline.SharePointBuilds).Count | Should -Be 2
        @($data.Baseline.Lifecycle).Count | Should -Be 1
    }

    It 'refuses a file that is a list, as Windows PowerShell 5.1 does, and as PowerShell 7 would not without looking at the text' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content '[ { "SchemaVersion": 1, "UpdatedOn": "2026-12-09" } ]' -Raw
        (Get-SPSVersionBaselineData -ConfigFolder $folder).Error | Should -Match 'must hold one JSON object'
    }

    It 'refuses a date that has a time, as Windows PowerShell 5.1 does, and a year that is not plausible (<Name>)' -ForEach @(
        @{ Name = 'a time with an offset'; Value = '2026-12-09T00:30:00-05:00' }
        @{ Name = 'a date and an hour'; Value = '2026-12-09 10:00' }
        @{ Name = 'the year 1'; Value = '0001-01-01' }
        @{ Name = 'the year 9999'; Value = '9999-12-31' }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -UpdatedOn $Value)
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline.UpdatedOn | Should -BeNullOrEmpty
        @($data.Messages | Where-Object -FilterScript { $_ -match 'UpdatedOn' }).Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineData: the file of the site' {
    It 'adds the entries of the file of the site to the shipped ones' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Advisories @((New-AdvisoryEntry -Id 'CVE-2026-1')))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @((New-AdvisoryEntry -Id 'CVE-2026-2')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Baseline.Advisories | ForEach-Object -Process { $_.Id } | Sort-Object) | Should -Be @('CVE-2026-1', 'CVE-2026-2')
    }

    It 'replaces the shipped entry that has the same Id, whatever its case, and the build that has the same Version' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-LifecycleEntry -ExtendedEnd '2031-10-14')) -SharePointBuilds @((New-BuildEntry -Kb '1')))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Lifecycle @((New-LifecycleEntry -Id 'windowsserver2022' -ExtendedEnd '2032-01-01')) -SharePointBuilds @((New-BuildEntry -Kb '2')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Lifecycle).Count | Should -Be 1
        $data.Baseline.Lifecycle[0].ExtendedEnd.ToString('yyyy-MM-dd') | Should -Be '2032-01-01'
        @($data.Baseline.SharePointBuilds).Count | Should -Be 1
        $data.Baseline.SharePointBuilds[0].Kb | Should -Be '2'
    }

    It 'takes the later date of the update of the two files, so that a site that keeps its file up to date is not told that it is old' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -UpdatedOn '2020-06-01')
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -UpdatedOn '2020-07-15')
        (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.UpdatedOn.ToString('yyyy-MM-dd') | Should -Be '2020-07-15'
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -UpdatedOn '2020-01-01')
        (Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.UpdatedOn.ToString('yyyy-MM-dd') | Should -Be '2020-06-01'
    }

    It 'ignores a file of the site that cannot be used, says so, and keeps the shipped file (<Name>)' -ForEach @(
        @{ Name = 'not JSON'; Content = 'nope'; Expected = 'VersionBaseline\.custom\.json cannot be read as JSON' }
        @{ Name = 'a schema that is not known'; Content = '{ "SchemaVersion": 7 }'; Expected = 'SchemaVersion' }
    ) {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Lifecycle @((New-LifecycleEntry)))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content $Content -Raw
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Baseline.Lifecycle).Count | Should -Be 1
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match $Expected
        $data.Messages[0] | Should -Match 'ignored'
    }

    It 'does not let a date of the future of the file of the site hide an old baseline, and says so' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -UpdatedOn '2026-12-09')
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -UpdatedOn ((Get-Date).Date.AddDays(30).ToString('yyyy-MM-dd')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Baseline.UpdatedOn.ToString('yyyy-MM-dd') | Should -Be '2026-12-09'
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'UpdatedOn in the future'
    }

    It 'takes the date of today of the file of the site, which is not in the future' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -UpdatedOn '2020-01-01')
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -UpdatedOn ((Get-Date).Date.ToString('yyyy-MM-dd')))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 0
        $data.Baseline.UpdatedOn | Should -Be (Get-Date).Date
    }

    It 'reports an entry of the file of the site that is not valid with the name of that file' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc)
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @(@{ Id = 'X' }))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'VersionBaseline\.custom\.json\.Advisories\[1\]'
    }

    It 'reads a file of the site alone as an addition, never as the baseline: without the shipped file there is nothing to judge' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content (New-Doc -Advisories @((New-AdvisoryEntry)))
        (Get-SPSVersionBaselineData -ConfigFolder $folder).Error | Should -Match 'does not exist'
    }
}
