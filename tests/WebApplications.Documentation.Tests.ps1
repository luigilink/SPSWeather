# Tests of what the documents say about the web applications check (#166): the wiki page, the other pages that speak about it, the change log and the example
# configuration say what the code does, and the examples of the wiki are read without a message. A document that says something else than the code is a defect.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    function script:Read-Text { param([string]$Path) Get-Content -Path (Join-Path -Path $repoRoot -ChildPath $Path) -Raw -Encoding UTF8 }
    $script:wiki = Read-Text 'wiki/Web-Applications.md'
    $script:flat = $wiki -replace '\s+', ' '
    $script:changeLog = Read-Text 'CHANGELOG.md'
    $script:example = Read-Text 'src/Config/CONTOSO-PROD.example.psd1'
    $script:setting = Get-SPSWeatherWebApplicationSetting -Config $null

    function script:Get-Section {
        param([string]$Heading)
        [regex]::Match($wiki, '(?ms)^## ' + [regex]::Escape($Heading) + '\r?\n(?<body>.*?)(?=^## |\z)').Groups['body'].Value
    }
    function script:Get-Entry {
        $unreleased = (@([regex]::Matches($changeLog, '(?s)## \[(?:Unreleased|3\.10\.0)\][^\r\n]*(?<body>.*?)(?=\r?\n## \[\d|\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $added = (@([regex]::Matches($unreleased, '(?s)### Added(?<body>.*?)(?=\r?\n### |\z)') | ForEach-Object { $_.Groups['body'].Value }) -join "`n")
        $found = [regex]::Match($added, '(?s)(?<entry>- \*\*Web applications: check the settings of each web application.*?)(?=\r?\n- \*\*|\r?\n#|\z)')
        ($found.Groups['entry'].Value -replace '\s+', ' ').Trim()
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The wiki page: what it says that the code does' {
    It 'is a page of the wiki, in the sidebar and linked from the pages that speak about the check' {
        $wiki | Should -Match '^# Web applications'
        (Read-Text 'wiki/_Sidebar.md') | Should -Match '\[[^\]]*Web applications\]\(Web-Applications\)'
        foreach ($page in 'wiki/Health-Checks.md', 'wiki/Configuration.md', 'wiki/Cockpit-Data.md') { (Read-Text $page) | Should -Match '\(Web-Applications\)' -Because $page }
    }

    It 'says that it only reads, that it is on by default, and that a web application that passes a check gets a Verified row' {
        $flat | Should -Match 'It only \*\*reads\*\*: it \*\*never\*\* changes a setting'
        $flat | Should -Match 'The check is \*\*on by default\*\*'
        $flat | Should -Match 'A web application that passes a check gets a \*\*`Verified` row\*\*'
    }

    It 'lists in the table of the checks the checks that the code knows, then NotChecked, each with its severity' {
        $section = Get-Section 'The checks'
        $names = @([regex]::Matches($section, '(?m)^\| `(?<check>[A-Za-z]+)` \| (?<severity>[A-Za-z]+) \|') | ForEach-Object { $_.Groups['check'].Value })
        $names | Should -Be (@($setting.Checks) + 'NotChecked')
        $section | Should -Match '\| `ListViewThresholdRaised` \| Warning \|'
        $section | Should -Match '\| `ObjectCacheAccounts` \| Warning \|'
        $section | Should -Match '\| `DesignerPolicy` \| Information \|'
        $section | Should -Match '\| `NotChecked` \| Warning \|'
        $section | Should -Match '`NotChecked` cannot be turned off, and cannot be an exception'
    }

    It 'gives the settings that a row names, as the code writes them' {
        $section = Get-Section 'The checks'
        foreach ($name in 'MaxItemsPerThrottledOperation', 'MaxItemsPerThrottledOperationWarningLevel', 'portalsuperuseraccount', 'portalsuperreaderaccount', 'portalsuperuseraccount and portalsuperreaderaccount', 'Throttling', 'ObjectCache', 'Designer') { $section | Should -Match ('`' + $name + '`') }
        # Each of them is the Setting of a row that the judge gives
        $web = [PSCustomObject]@{ Name = 'W'; IsCentralAdministration = $false; Claims = $true; Throttle = [PSCustomObject]@{ Threshold = 9000; WarningLevel = 9500 }; ThrottleError = ''
            ObjectCache = [PSCustomObject]@{ SuperUser = 'x'; SuperReader = 'x'; SuperUserPolicy = @(); SuperReaderPolicy = @() }; ObjectCacheError = ''; Designer = $null; DesignerError = 'x' }
        $rows = InModuleScope SPSWeather.Common -Parameters @{ F = [PSCustomObject]@{ WebApplications = @($web); Error = '' }; S = (Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Designer = @{ AllowDesigner = $false } } }) } { param($F, $S) @(Get-SPSWebApplicationRow -Farm 'C' -Setting $S -Fact $F) }
        $given = @($rows | ForEach-Object -Process { $_.Setting } | Sort-Object -Unique)
        foreach ($name in 'MaxItemsPerThrottledOperation', 'MaxItemsPerThrottledOperationWarningLevel', 'portalsuperuseraccount', 'portalsuperreaderaccount', 'portalsuperuseraccount and portalsuperreaderaccount', 'Designer') { $given | Should -Contain $name }
    }

    It 'gives the 5,000 of the threshold and the 3000 of the warning level, as the code does' {
        $flat | Should -Match 'a list view threshold of \*\*5,000\*\*'
        $flat | Should -Match 'the default is 3000 under a threshold of 5000'
        $rows = InModuleScope SPSWeather.Common {
            $web = [PSCustomObject]@{ Name = 'W'; Throttle = [PSCustomObject]@{ Threshold = 5001; WarningLevel = 3000 } }
            @(Get-SPSWebApplicationRow -Farm 'C' -Setting (Get-SPSWeatherWebApplicationSetting -Config $null) -Fact ([PSCustomObject]@{ WebApplications = @($web); Error = '' }) | Where-Object { $_.Check -eq 'ListViewThresholdRaised' })
        }
        @($rows).Count | Should -Be 1
        @($rows)[0].Detail | Should -Match 'above the 5000 that Microsoft documents'
    }

    It 'says the object cache rules the judge applies, the types of role that it reads, and that Full Control is enough for the reader' {
        $flat | Should -Match 'it uses \*\*claims authentication\*\* and its \*\*Portal Super Reader is not set\*\*'
        $flat | Should -Match 'the Super User and the Super Reader are the \*\*same account\*\*'
        $flat | Should -Match 'the \*\*Super User has no Full Control user policy\*\* on the web application, or the \*\*Super Reader has no Full Read user policy\*\* \(a Full Control policy is enough for the reader'
        $flat | Should -Match 'by the \*\*type of its role\*\* \(`FullControl`, `FullRead`\)'
        $flat | Should -Match 'SPSWeather \*\*cannot tell\*\* whether a site of a web application uses a feature that needs the object cache'
        $flat | Should -Match 'NT Authority\\Local Service'
    }

    It 'says that no Designer value is assumed, that the check says nothing until the configuration does, and that Central Administration is not judged' {
        $flat | Should -Match 'So \*\*no expected value is assumed\*\*: the check reports nothing until the configuration says what to expect'
        $flat | Should -Match '\*\*Central Administration is not judged\*\*'
        $flat | Should -Match 'is a \*\*policy of each organization\*\*'
        $web = [PSCustomObject]@{ Name = 'CA'; IsCentralAdministration = $true; Claims = $false; Throttle = $null; ThrottleError = ''; ObjectCache = $null; ObjectCacheError = ''
            Designer = [PSCustomObject]@{ AllowDesigner = $true }; DesignerError = '' }
        $judge = {
            param($Config)
            InModuleScope SPSWeather.Common -Parameters @{ W = $web; S = (Get-SPSWeatherWebApplicationSetting -Config $Config) } { param($W, $S) @(Get-SPSWebApplicationRow -Farm 'C' -Setting $S -Fact ([PSCustomObject]@{ WebApplications = @($W); Error = '' }) | Where-Object { $_.Check -eq 'DesignerPolicy' }) }
        }
        (& $judge @{ WebApplications = @{ Disabled = @('ListViewThresholdRaised', 'ObjectCacheAccounts'); Designer = @{ AllowDesigner = $false } } }).Count | Should -Be 0
    }

    It 'documents every Designer setting that the setting accepts, and only those' {
        $section = Get-Section 'Configuration'
        $accepted = @('AllowDesigner', 'AllowRevertFromTemplate', 'AllowMasterPageEditing', 'ShowURLStructure', 'AllowCreateDeclarativeWorkflow', 'AllowSavePublishDeclarativeWorkflow')
        foreach ($name in $accepted) {
            $section | Should -Match ('`' + $name + '`')
            (Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Designer = @{ $name = $true } } }).Designer.Contains($name) | Should -BeTrue -Because $name
        }
        $section | Should -Match '`RequiredDesignerVersion`'
        (Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Designer = @{ RequiredDesignerVersion = '15.0.0.0' } } }).Designer.Contains('RequiredDesignerVersion') | Should -BeTrue
        (Get-SPSWeatherWebApplicationSetting -Config @{ WebApplications = @{ Designer = @{ AllowManageWebSite = $true } } }).Designer.Count | Should -Be 0
        $section | Should -Not -Match 'AllowManageWebSite'
    }

    It 'says the rules of the exceptions that the setting applies' {
        $section = Get-Section 'Configuration'
        $section | Should -Match 'at least one of \*\*`WebApplication`\*\* \(its display name\) and \*\*`Setting`\*\*'
        $section | Should -Match 'An exception that holds a \*\*key that is not known\*\* \(`Webapp` for `WebApplication`, for instance\) is \*\*ignored as a whole\*\*'
        $section | Should -Match 'An exception with \*\*nothing to narrow it\*\* \(a `Check` alone\) is refused'
        $section | Should -Match '`WebApplicationsStatus` in `ExclusionRules` turns \*\*the whole check\*\* off'
        $setting.Checks.Count | Should -Be 3
    }

    It 'has examples of the configuration that the code reads without a message' {
        $blocks = @([regex]::Matches($wiki, '(?s)```powershell\r?\n(?<code>WebApplications = @\{.*?)\r?\n```') | ForEach-Object { $_.Groups['code'].Value })
        $blocks.Count | Should -BeGreaterOrEqual 2
        foreach ($block in $blocks) {
            $table = [scriptblock]::Create("@{ $block }").Invoke()[0]
            $resolved = Get-SPSWeatherWebApplicationSetting -Config $table
            @($resolved.Messages) | Should -BeNullOrEmpty -Because $block
        }
        $defaults = [scriptblock]::Create("@{ $($blocks[0]) }").Invoke()[0]
        $resolved = Get-SPSWeatherWebApplicationSetting -Config $defaults
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        @($resolved.Designer.Keys).Count | Should -Be 0
        $withValues = [scriptblock]::Create("@{ $($blocks[1]) }").Invoke()[0]
        $resolved = Get-SPSWeatherWebApplicationSetting -Config $withValues
        @($resolved.Exceptions).Count | Should -Be 2
        @($resolved.Designer.Keys).Count | Should -Be 2
    }

    It 'says in the report section what the report has, with the Kerberos section that moved to the area and the identity of an item' {
        $section = Get-Section 'In the report, the cockpit and the journal'
        $section | Should -Match '\*\*Web applications - Settings\*\* \(fr-FR: \*Applications web - Param'
        $section | Should -Match 'in the \*\*Web applications\*\* area, after \*\*Kerberos - SPNs of the web applications\*\*, which moved to this area \(it was the \*\*Kerberos\*\* area\)'
        $section | Should -Match 'The\s+columns are `Farm`, `WebApplication`, `Check`, `Setting`, `Detail` and `Recommendation`'
        $section | Should -Match 'by its \*\*check, its web application and its setting\*\*'
        $section | Should -Match 'changes the heading of the card, not the\s+identity of an item'
        $section | Should -Match '`WebApplications\.Exceptions`'
        $section | Should -Match '`WebApplications\.DesignerValues`'
        $section | Should -Match '`WebApplications\.<Check>`'
        $section | Should -Match 'Key ''WebApplications'''
        InModuleScope SPSWeather.Common {
            (Get-SPSWeatherResource -Language 'en-US')['Section_WebApplicationsStatus'] | Should -Be 'Web applications - Settings'
            (Get-SPSWeatherResource -Language 'fr-FR')['Section_WebApplicationsStatus'] | Should -Match '^Applications web - Param'
        }
    }

    It 'links, in the page, only to headings of the page and to pages of the wiki that exist' {
        $withoutCode = [regex]::Replace($wiki, '(?s)```.*?```', '')
        $slugs = @([regex]::Matches($withoutCode, '(?m)^#{1,6} (?<heading>.+?)\s*$') | ForEach-Object { ($_.Groups['heading'].Value.ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]', '') -replace '\s', '-' })
        foreach ($link in @([regex]::Matches($wiki, '\]\(#(?<anchor>[^)]+)\)') | ForEach-Object { $_.Groups['anchor'].Value } | Select-Object -Unique)) { $slugs | Should -Contain $link -Because "the link #$link" }
        foreach ($page in @([regex]::Matches($wiki, '\]\((?<page>[A-Za-z][A-Za-z-]+)\)') | ForEach-Object { $_.Groups['page'].Value } | Select-Object -Unique)) {
            Test-Path -Path (Join-Path -Path $repoRoot -ChildPath "wiki/$page.md") | Should -BeTrue -Because "the page $page"
        }
    }

    It 'quotes the two Microsoft pages by their title, and says what the Designer settings have no source for' {
        $flat | Should -Match '\*Software boundaries and limits\*'
        $flat | Should -Match '\*Configure object cache user accounts in SharePoint Server\*'
        $flat | Should -Match 'No Microsoft page gives a recommended value for them'
    }
}

Describe 'The other pages, the change log and the example configuration: web applications' {
    It 'says in the Kerberos page that its section moved to the Web applications area, and in the dashboard page which areas there are' {
        $kerberos = (Read-Text 'wiki/Kerberos-Spn.md') -replace '\s+', ' '
        $kerberos | Should -Match 'in the \*\*Web applications\*\* area \(since 3\.10\.0, shared with the \[web application settings\]\(Web-Applications\); it was the \*\*Kerberos\*\* area\)'
        $kerberos | Should -Match 'lists the rows under \*\*Web applications\*\*'
        ((Read-Text 'wiki/Dashboard.md') -replace '\s+', ' ') | Should -Match 'Office Online Server, Web applications \(Kerberos and settings\), Versions & support'
    }

    It 'lists WebApplicationsStatus where the exclusions are listed, and the block where the keys are' {
        (Read-Text 'wiki/Configuration.md') | Should -Match '`WebApplicationsStatus` \(the \[Web applications\]\(Web-Applications\) check\)'
        (Read-Text 'wiki/Configuration.md') | Should -Match '\| `WebApplications` \| Optional\.'
        (Read-Text 'wiki/Health-Checks.md') | Should -Match '\| Web applications \|.*\| `WebApplicationsStatus` \|'
        $example | Should -Match 'KerberosSpnStatus, WebApplicationsStatus, SearchCrawlStatus'
        $run = Get-SPSWeatherRunSetting -Config @{ ExclusionRules = @('WebApplicationsStatus') }
        @($run.Messages | Where-Object { $_ -match 'WebApplicationsStatus' }).Count | Should -Be 0
    }

    It 'says in the cockpit page what the journal records for the check' {
        $cockpit = (Read-Text 'wiki/Cockpit-Data.md') -replace '\s+', ' '
        $cockpit | Should -Match '\(`WebApplications\.Exceptions`, `WebApplications\.DesignerValues`\), never a web application, an account or a value'
        $cockpit | Should -Match 'as `WebApplications\.<Check>`'
    }

    It 'has the example configuration read without a message, with the defaults of the code, and no Designer value assumed' {
        $config = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath 'src/Config/CONTOSO-PROD.example.psd1')
        $config.Contains('WebApplications') | Should -BeTrue
        $resolved = Get-SPSWeatherWebApplicationSetting -Config $config
        @($resolved.Messages).Count | Should -Be 0
        @($resolved.Disabled).Count | Should -Be 0
        @($resolved.Exceptions).Count | Should -Be 0
        @($resolved.Designer.Keys).Count | Should -Be 0
        $example | Should -Match 'See the wiki page Web applications'
        $example | Should -Match 'Central Administration is not judged'
        foreach ($name in $setting.Checks) { $example | Should -Match $name }
    }

    It 'has the entry of the change log, in the unreleased part, under Added, that says what the code does, and ends with its issue' {
        $entry = Get-Entry
        $entry | Should -Not -BeNullOrEmpty
        $entry | Should -Match '\(#166\)\.$'
        foreach ($phrase in '`ListViewThresholdRaised`', '`ObjectCacheAccounts`', '`DesignerPolicy`', '`NotChecked`', 'above the 5,000 that Microsoft documents', 'not set on a claims web application', 'same account', 'no user policy',
            'found by the type of the role', 'No Designer value is assumed', 'Central Administration is not judged', 'A web application that passes a check gets a `Verified` row', '*Web applications - Settings*', 'Applications web - Param',
            '**Kerberos - SPNs of the web applications** section **moves to**', 'no history is lost', '`WebApplications` block', '`WebApplicationsStatus` in `ExclusionRules`', 'ignored as a whole', 'New wiki page *Web applications*') {
            $entry | Should -Match ([regex]::Escape($phrase)) -Because $phrase
        }
    }
}
