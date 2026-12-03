# Tests that keep the documentation of the event log (wiki page, example configuration, change log) in step with the code (#151).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Documentation of the event log' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Event-Log.md') -Raw
        $script:examplePath = Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1'
        $script:example = Get-Content -Path $examplePath -Raw
        $script:defaults = Get-SPSWeatherEventLogSetting -Config @{}
    }

    It 'gives, in the table of the wiki, the defaults that the code uses (<Name>)' -ForEach @(
        @{ Name = 'LookbackHours'; Expected = '24' }
        @{ Name = 'AlertFromCount'; Expected = '1' }
    ) {
        $row = [regex]::Match($wiki, '(?m)^\| `' + $Name + '` \|(?<cells>.*)$').Groups['cells'].Value
        $row | Should -Not -BeNullOrEmpty
        $cells = @($row.TrimEnd().TrimEnd('|') -split '\|' | ForEach-Object { $_.Trim() })
        $cells[0] | Should -Be $Expected
        $defaults.$Name | Should -Be ([int]$Expected)
    }

    It 'names every setting of the block, and only those, in the table of the wiki' {
        $inWiki = @([regex]::Matches($wiki, '(?m)^\| `(\w+)` \| ') | ForEach-Object { $_.Groups[1].Value } | Where-Object { @('LookbackHours', 'AlertFromCount', 'Alert', 'Warning', 'Exclude') -contains $_ } | Sort-Object -Unique)
        $inWiki | Should -Be @('Alert', 'AlertFromCount', 'Exclude', 'LookbackHours', 'Warning')
    }

    It 'states the limits of the window and of the read that the code applies' {
        $wiki | Should -Match '168'
        (Get-SPSWeatherEventLogSetting -Config @{ EventLog = @{ LookbackHours = 168 } }).LookbackHours | Should -Be 168
        (Get-SPSWeatherEventLogSetting -Config @{ EventLog = @{ LookbackHours = 169 } }).LookbackHours | Should -Be 24
        $wiki | Should -Match '500'
    }

    It 'explains the fields of the event 8313 in the order the code reads them' {
        $wiki | Should -Match '8313'
        foreach ($position in 1, 5, 6, 7, 8) { $wiki | Should -Match "(?m)^\| $position \|" -Because "the field $position is described" }
        $wiki | Should -Match 'Properties'
    }

    It 'has the example configuration understood without a message, in the mode of before, and plain ASCII' {
        $config = Import-PowerShellDataFile -Path $examplePath
        $config.Contains('EventLog') | Should -BeTrue
        $resolved = Get-SPSWeatherEventLogSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        $resolved.Mode | Should -Be 'All'
        $resolved.LookbackHours | Should -Be $defaults.LookbackHours
        $resolved.AlertFromCount | Should -Be $defaults.AlertFromCount
        $example | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'shows, in the example configuration, a block that is understood once it is uncommented' {
        $commented = [regex]::Match($example, '(?ms)^\s*#\s+EventLog = @\{\r?\n(?<body>.*?)^\s*#\s+\}')
        $commented.Success | Should -BeTrue
        $lines = @($commented.Groups['body'].Value -split '\r?\n' | ForEach-Object { $_ -replace '^\s*#\s?', '' })
        $block = [scriptblock]::Create("@{ EventLog = @{`n" + ($lines -join "`n") + "`n} }")
        $resolved = Get-SPSWeatherEventLogSetting -Config (& $block)
        @($resolved.Messages).Count | Should -Be 0
        $resolved.Mode | Should -Be 'Listed'
    }

    It 'tells, next to the block, that EvtViewerStatus turns the check off' {
        $example | Should -Match 'EvtViewerStatus'
        $wiki | Should -Match 'EvtViewerStatus'
    }

    It 'is in the sidebar, and linked from the pages that speak about the check' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/_Sidebar.md') -Raw) | Should -Match '\(Event-Log\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Health-Checks.md') -Raw) | Should -Match '\(Event-Log\)'
        (Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Configuration.md') -Raw) | Should -Match '`EventLog`'
    }

    It 'is in the change log with its issue, in the unreleased part or in the version that shipped it' {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $changelog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw
        # One entry of the list: from its title to the next entry
        $changelog | Should -Match '(?s)- \*\*Event log:(?:(?!\n- \*\*).)*?`EventLog`(?:(?!\n- \*\*).)*?\(#151\)'
    }
}
