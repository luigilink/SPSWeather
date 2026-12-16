# Tests of the documents of the applications that the version baseline file declares (#176): the wiki section *Adding an application to the baseline*, the
# change log and the example of the configuration say what the code does. The examples of the wiki are loaded as they are written, the rules that the page
# gives are tried against the loader and the judge, and the rows that the page lists are the ones that a run gives.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:wiki = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'wiki/Version-Baseline.md') -Raw -Encoding UTF8
    $script:flat = $wiki -replace '\s+', ' '
    $script:changeLog = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'CHANGELOG.md') -Raw -Encoding UTF8
    $script:example = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1') -Raw -Encoding UTF8
    $script:shippedFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'
    $script:section = [regex]::Match($wiki, '(?s)## Adding an application to the baseline\r?\n(?<body>.*?)\r?\n## ').Groups['body'].Value
    $script:sectionFlat = $section -replace '\s+', ' '
    $script:examples = @([regex]::Matches($section, '(?s)```json\r?\n(?<json>.*?)\r?\n```') | ForEach-Object { $_.Groups['json'].Value })

    function script:Read-Custom {
        param([string]$Json)
        $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $folder
        Copy-Item -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Destination $folder
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), $Json)
        Get-SPSVersionBaselineData -ConfigFolder $folder
    }
    function script:New-AppFact {
        param($Programs = @(), [string]$State = 'Read', [string]$Server = 'WFE1')
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = ''; OsName = ''; OsBuild = 0; OsUbr = -1; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''
            WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent'; ProgramsState = $State; Programs = @($Programs) }
    }
    function script:Get-AppRows {
        param($Baseline, $Fact, [string]$Product = 'Notepad++')
        $setting = Get-SPSWeatherVersionBaselineSetting -Config $null -DeclaredProduct $Baseline.Products
        $rows = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $Baseline; F = @($Fact) } { param($S, $B, $F) @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact $F -Now ([datetime]'2026-12-10')) }
        $found = @($rows | Where-Object { $_.Product -eq $Product })
        , $found
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The wiki: Adding an application to the baseline' {
    It 'has the section, with its three parts, and the table of contents of the page reaches it' {
        $section | Should -Not -BeNullOrEmpty
        foreach ($heading in '### 1. Declare the application', '### 2. What the rows say', '### 3. What an application is not') { $section | Should -Match ([regex]::Escape($heading)) }
        $wiki | Should -Match ([regex]::Escape('(#adding-an-application-to-the-baseline)'))
    }

    It 'has the two examples of the file of the site, which the loader reads as they are written, without a message' {
        $examples.Count | Should -Be 2
        $notepad = Read-Custom -Json $examples[0]
        $notepad.Error | Should -BeNullOrEmpty
        @($notepad.Messages).Count | Should -Be 0
        $notepad.Baseline.Products[0].Key | Should -Be 'NotepadPlusPlus'
        $notepad.Baseline.Products[0].Name | Should -Be 'Notepad++'
        $notepad.Baseline.Products[0].Detect.DisplayName | Should -Be '^Notepad\+\+'
        @($notepad.Baseline.Minimums | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 1
        @($notepad.Baseline.Advisories | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 1
        $ssms = Read-Custom -Json $examples[1]
        $ssms.Error | Should -BeNullOrEmpty
        @($ssms.Messages).Count | Should -Be 0
        $fixed = @($ssms.Baseline.Advisories | Where-Object { $_.Product -eq 'Ssms' })[0].Fixed
        @($fixed.Keys) | Should -Be @('20', '19')
    }

    It 'gives the reserved keys of the wiki that the registry has, and refuses each of them' {
        $registry = @(InModuleScope SPSWeather.Common { Get-SPSVersionBaselineProduct })
        $listed = [regex]::Match($section, '\(`WindowsServer`.*?`Versions`\)').Value
        $listed | Should -Not -BeNullOrEmpty
        foreach ($product in $registry) { $listed | Should -Match ('`' + [regex]::Escape($product.Key) + '`') }
        foreach ($product in $registry) {
            $data = Read-Custom -Json ('{ "SchemaVersion": 1, "UpdatedOn": "2026-12-10", "Products": [ { "Key": "' + $product.Key.ToUpperInvariant() + '", "Name": "Fine", "Detect": { "Type": "UninstallEntry", "DisplayName": "^Fine" } } ] }')
            @($data.Baseline.Products).Count | Should -Be 0 -Because $product.Key
        }
    }

    It 'gives the limits of the key, the name and the pattern that the loader has' {
        $wiki | Should -Match ([regex]::Escape('`^[A-Za-z][A-Za-z0-9]{0,63}$`'))
        $sectionFlat | Should -Match '64 at most, starting with a letter'
        $sectionFlat | Should -Match '100 characters at most, on one line'
        $sectionFlat | Should -Match 'with 200 characters at most'
        $make = { param($Key, $Name, $Pattern) Read-Custom -Json ('{ "SchemaVersion": 1, "UpdatedOn": "2026-12-10", "Products": [ { "Key": "' + $Key + '", "Name": "' + $Name + '", "Detect": { "Type": "UninstallEntry", "DisplayName": "' + $Pattern + '" } } ] }') }
        @((& $make ('A' * 64) 'x' '^x').Baseline.Products).Count | Should -Be 1
        @((& $make ('A' * 65) 'x' '^x').Baseline.Products).Count | Should -Be 0
        @((& $make 'K' ('n' * 100) '^x').Baseline.Products).Count | Should -Be 1
        @((& $make 'K' ('n' * 101) '^x').Baseline.Products).Count | Should -Be 0
        @((& $make 'K' 'x' ('^' + ('a' * 199))).Baseline.Products).Count | Should -Be 1
        @((& $make 'K' 'x' ('^' + ('a' * 200))).Baseline.Products).Count | Should -Be 0
    }

    It 'says what the pattern matches and what it does not, as the code does' {
        $sectionFlat | Should -Match ([regex]::Escape('`^Notepad\+\+` is `Notepad++ (64-bit x64)`, and is not `My Notepad++ plugin`'))
        $regex = InModuleScope SPSWeather.Common { ConvertTo-SPSVersionBaselineRegex -Pattern '^Notepad\+\+' }
        $regex.IsMatch('Notepad++ (64-bit x64)') | Should -BeTrue
        $regex.IsMatch('My Notepad++ plugin') | Should -BeFalse
        $sectionFlat | Should -Match 'without regard to case'
        $regex.IsMatch('NOTEPAD++') | Should -BeTrue
        $sectionFlat | Should -Match ([regex]::Escape('`^.*` would be every program'))
        @((Read-Custom -Json '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-10", "Products": [ { "Key": "All", "Name": "Everything", "Detect": { "Type": "UninstallEntry", "DisplayName": "^.*" } } ] }').Baseline.Products).Count | Should -Be 0
        $sectionFlat | Should -Match 'more than \*\*one second\*\* is stopped'
        $regex.MatchTimeout | Should -Be ([System.TimeSpan]::FromSeconds(1))
    }

    It 'reads the programs from the two uninstall keys that the page names, which are the ones that the collector reads' {
        $snippet = [regex]::Match($section, '(?s)```powershell\r?\n(?<code>.*?)\r?\n```').Groups['code'].Value
        $collector = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/Private/Get-SPSVersionBaselineFact.ps1') -Raw -Encoding UTF8
        foreach ($key in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*') {
            $snippet | Should -Match ([regex]::Escape($key))
            $collector | Should -Match ([regex]::Escape($key))
        }
        $snippet | Should -Match 'DisplayName, DisplayVersion'
    }
}

Describe 'The wiki: the rows of an application' {
    BeforeAll {
        $script:baseline = (Read-Custom -Json $examples[0]).Baseline
        $script:notepad = { param($Version) New-AppFact -Programs @([PSCustomObject]@{ Name = 'Notepad++ (64-bit x64)'; Version = $Version }) }
    }

    It 'says nothing of an application that is not installed' {
        $sectionFlat | Should -Match 'Nothing\*\*: no row, and nothing said to be fine'
        (Get-AppRows -Baseline $baseline -Fact (New-AppFact -Programs @([PSCustomObject]@{ Name = 'Microsoft Edge'; Version = '1.0' }))).Count | Should -Be 0
    }

    It 'gives BelowMinimum and AdvisoryNotFixed with the target that the page says, and the severity of the entry' {
        $rows = Get-AppRows -Baseline $baseline -Fact (& $notepad '8.5.1')
        @($rows | ForEach-Object { $_.Check } | Sort-Object) | Should -Be @('AdvisoryNotFixed', 'BelowMinimum')
        ($rows | Where-Object { $_.Check -eq 'BelowMinimum' }).Target | Should -Be 'NotepadPlusPlus-8.6'
        ($rows | Where-Object { $_.Check -eq 'BelowMinimum' }).IsInfo | Should -BeTrue
        ($rows | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }).Target | Should -Be 'CVE-2026-0001'
        ($rows | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }).IsInfo | Should -BeFalse
        $sectionFlat | Should -Match 'under the `Minimum`\*\*'
        $sectionFlat | Should -Match '`Critical` is a failure'
    }

    It 'gives a Verified row that says what the page quotes, and the servers that have the same statement share it' {
        $quote = [regex]::Match($sectionFlat, '\*(?<text>version 8\.9\.0 is at least the minimum [^*]+)\*').Groups['text'].Value
        $quote | Should -Be 'version 8.9.0 is at least the minimum 8.6.0; version 8.9.0 has the fix for CVE-2026-0001'
        $rows = Get-AppRows -Baseline $baseline -Fact @((& $notepad '8.9.0'), (New-AppFact -Server 'WFE2' -Programs @([PSCustomObject]@{ Name = 'Notepad++'; Version = '8.9.0' })))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Server | Should -Be 'WFE1, WFE2'
        $rows[0].Detail | Should -Match ('^' + [regex]::Escape($quote))
    }

    It 'gives one NotChecked row, with the reason, for each case that the page lists (<Name>)' -ForEach @(
        @{ Name = 'the list could not be read'; State = 'Unreadable'; Programs = @(); Reason = 'the list of the programs of this server could not be read' }
        @{ Name = 'no entry has a version that is a version'; State = 'Read'; Programs = @([PSCustomObject]@{ Name = 'Notepad++'; Version = 'beta' }); Reason = 'no entry of the application has a version that is a version' }
    ) {
        $rows = Get-AppRows -Baseline $baseline -Fact (New-AppFact -State $State -Programs $Programs)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match ([regex]::Escape($Reason))
        $sectionFlat | Should -Match 'One `NotChecked` row for the application on that server, with the reason: never a clean result'
    }

    It 'judges the highest version, by version and not by text, as the page says' {
        $sectionFlat | Should -Match ([regex]::Escape('(`8.10.0` is above `8.9.0`)'))
        $fact = New-AppFact -Programs @([PSCustomObject]@{ Name = 'Notepad++'; Version = '8.9.0' }, [PSCustomObject]@{ Name = 'Notepad++ (x86)'; Version = '8.10.0' })
        @(Get-AppRows -Baseline $baseline -Fact $fact)[0].Detail | Should -Match 'version 8\.10\.0 is at least'
    }

    It 'judges a version on the fixed version of its own major version, All for the others, and says NotInBaseline for a major version that is not listed' {
        $ssms = (Read-Custom -Json $examples[1]).Baseline
        $judge = { param($Version) Get-AppRows -Baseline $ssms -Product 'SQL Server Management Studio' -Fact (New-AppFact -Programs @([PSCustomObject]@{ Name = 'SQL Server Management Studio'; Version = $Version })) }
        @(& $judge '20.1.0')[0].Check | Should -Be 'AdvisoryNotFixed'
        @(& $judge '20.2.30.0')[0].Check | Should -Be 'Verified'
        @(& $judge '19.5.0')[0].Check | Should -Be 'Verified'
        @(& $judge '19.4.0')[0].Check | Should -Be 'AdvisoryNotFixed'
        $unlisted = @(& $judge '18.12.1')
        $unlisted[0].Check | Should -Be 'NotInBaseline'
        $unlisted[0].Target | Should -Be 'CVE-2026-0002'
        $sectionFlat | Should -Match 'is a `NotInBaseline` row for that CVE'
    }

    It 'puts the rows of every application in the one section of the applications, with the title that the code has' {
        $texts = InModuleScope SPSWeather.Common { @{ en = (Get-SPSWeatherResource -Language 'en-US')['Section_VersionApplicationStatus']; fr = (Get-SPSWeatherResource -Language 'fr-FR')['Section_VersionApplicationStatus'] } }
        $sectionFlat | Should -Match ([regex]::Escape('*' + $texts.en + '*'))
        $rows = Get-AppRows -Baseline $baseline -Fact (& $notepad '8.5.1')
        $sections = Get-SPSVersionBaselineSection -Row $rows
        @($sections['VersionApplicationStatus']).Count | Should -Be $rows.Count
        $sectionFlat | Should -Match 'A new application adds rows and never a section'
    }

    It 'says nothing of an application that has no minimum and no CVE, even when the list could not be read' {
        $bare = (Read-Custom -Json '{ "SchemaVersion": 1, "UpdatedOn": "2026-12-10", "Products": [ { "Key": "Bare", "Name": "Bare", "Detect": { "Type": "UninstallEntry", "DisplayName": "^Bare" } } ] }').Baseline
        (Get-AppRows -Baseline $bare -Product 'Bare' -Fact (New-AppFact -State 'Unreadable')).Count | Should -Be 0
        $sectionFlat | Should -Match 'has \*\*no minimum and no CVE\*\* for says nothing'
    }

    It 'lets an exception name the application by its name or its key, and never hides NotChecked' {
        $setting = Get-SPSWeatherVersionBaselineSetting -Config @{ VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'NotepadPlusPlus'; Reason = 'pinned' }) } } -DeclaredProduct $baseline.Products
        @($setting.Messages).Count | Should -Be 0
        $setting.Exceptions[0].Product | Should -Be 'Notepad++'
        $sectionFlat | Should -Match 'by its `Name` or by its `Key` in `Product`'
        $sectionFlat | Should -Match '`NotChecked` cannot be turned off or be an exception'
    }
}

Describe 'The change log and the example of the configuration: applications of the baseline file' {
    BeforeAll {
        $script:entry = ([regex]::Match($changeLog, '(?s)(?<entry>- \*\*Applications in the version baseline: .*?)(?=\r?\n- \*\*|\r?\n## |\z)').Groups['entry'].Value -replace '\s+', ' ').Trim()
    }

    It 'has the entry in the unreleased part, under Added, and it ends with its issue' {
        $entry | Should -Not -BeNullOrEmpty
        $entry | Should -Match '\(#176\)\.$'
        $unreleased = (@([regex]::Matches($changeLog, '(?s)## \[(?:Unreleased|3\.10\.0)\][^\r\n]*(?<body>.*?)(?=\r?\n## \[\d|\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $added = (@([regex]::Matches($unreleased, '(?s)### Added(?<body>.*?)(?=\r?\n### |\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $added | Should -Match ([regex]::Escape('- **Applications in the version baseline: '))
    }

    It 'says the list, the shape of an entry, the limits and that nothing is sent to a server' {
        foreach ($text in '`Products`', '`Detect`', '`UninstallEntry`', 'regular expression that starts with `^`', '**more than one second**', '**the data file is never sent to a server**', '`SchemaVersion` stays `1`', '*Versions - Applications*', '`-ConfigFolder`', 'is not seen') {
            $entry | Should -Match ([regex]::Escape($text))
        }
        foreach ($check in 'BelowMinimum', 'AdvisoryNotFixed', 'Verified', 'NotChecked', 'NotInBaseline') { $entry | Should -Match ('`' + $check + '`') }
        $entry | Should -Match ([regex]::Escape('`"20": "20.2.30.0"`'))
    }

    It 'says in the example of the configuration that an exception can name an application' {
        $example | Should -Match 'the\s+#\s+Name of an application that Config\\VersionBaseline\.custom\.json declares in its\s+#\s+list Products'
        { [scriptblock]::Create($example) | Out-Null } | Should -Not -Throw
    }
}
