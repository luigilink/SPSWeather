# Tests of the sections of the version baseline (#172): Get-SPSVersionBaselineProduct (the products, each with its section of the report) and
# Get-SPSVersionBaselineSection (spreads the rows over the sections). Each product has its own section so that the Versions & support card says at
# a glance which product is fine and which is not. What matters: no row is ever lost, the order is the one of the card, and every place that knows a
# section (the area of the dashboard, the email, the identity of a row, the texts in each language) knows every section of the registry.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:moduleRoot = Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common'

    function script:New-Row {
        param([string]$Product, [string]$Check = 'Verified', [string]$Server = 'APP1')
        [PSCustomObject][ordered]@{ Farm = 'CONTENT'; Server = $Server; Product = $Product; Check = $Check; Target = ''; Detail = 'd'; Recommendation = ''; IsInfo = $true }
    }
    function script:Get-Products {
        InModuleScope SPSWeather.Common { @(Get-SPSVersionBaselineProduct) }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineProduct' {
    It 'lists the four products and what is about no product, each with a section, in the order of the card' {
        $products = Get-Products
        @($products | ForEach-Object -Process { $_.Key }) | Should -Be @('WindowsServer', 'SharePointServer', 'DotNetFramework', 'WorkflowManagerClient', 'Versions')
        @($products | ForEach-Object -Process { $_.Name }) | Should -Be @('Windows Server', 'SharePoint Server', '.NET Framework', 'Workflow Manager client', 'Versions')
        @($products | ForEach-Object -Process { $_.Section }) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionBaselineStatus')
    }

    It 'has a different key, name and section for each product, and the section ends with Status like every section of the report' {
        $products = Get-Products
        foreach ($property in 'Key', 'Name', 'Section') {
            @($products | ForEach-Object -Process { $_.$property } | Select-Object -Unique).Count | Should -Be $products.Count
        }
        foreach ($product in $products) { $product.Section | Should -Match '^Version[A-Za-z]+Status$' }
    }

    It 'gives the judge the names of the products that it writes in the Product column' {
        $rows = InModuleScope SPSWeather.Common {
            $setting = Get-SPSWeatherVersionBaselineSetting -Config $null
            $baseline = [PSCustomObject]@{
                UpdatedOn = [datetime]'2026-12-09'
                Lifecycle = @([PSCustomObject]@{ Id = 'W'; Product = 'WindowsServer'; Name = 'Windows Server 2022'; WindowsBuild = 20348; MainstreamEnd = [datetime]'2026-10-13'; ExtendedEnd = [datetime]'2031-10-14'; Source = '' })
                Advisories = @(); SharePointBuilds = @()
                Minimums = @([PSCustomObject]@{ Id = 'M'; Product = 'WorkflowManagerClient'; Minimum = '16.0.19127.20336'; Kb = ''; Severity = 'Warning'; Reason = ''; Source = '' })
            }
            $fact = [PSCustomObject]@{ Farm = 'C'; Server = 'APP1'; Error = ''; OsName = 'Windows Server 2022'; OsBuild = 20348; OsUbr = 1; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''; WorkflowManagerClient = '16.0.1.1'; WorkflowManagerClientState = 'Installed' }
            @(Get-SPSVersionBaselineRow -Farm 'C' -Setting $setting -Baseline $baseline -Fact @($fact) -Now ([datetime]'2026-12-09'))
        }
        $known = @(Get-Products | ForEach-Object -Process { $_.Name })
        $rows.Count | Should -BeGreaterThan 2
        foreach ($row in $rows) { $known | Should -Contain $row.Product }
    }
}

Describe 'Get-SPSVersionBaselineSection' {
    It 'gives every section, in the order of the card, each empty when it has no row, for no row at all (<Name>)' -ForEach @(
        @{ Name = 'null'; Rows = $null }
        @{ Name = 'an empty list'; Rows = @() }
    ) {
        $sections = Get-SPSVersionBaselineSection -Row $Rows
        @($sections.Keys) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionBaselineStatus')
        foreach ($key in $sections.Keys) { @($sections[$key]).Count | Should -Be 0 }
    }

    It 'puts each row in the section of its product, and keeps the order of the rows inside a section' {
        $rows = @(
            (New-Row -Product '.NET Framework' -Check 'AdvisoryNotFixed' -Server 'WFE2'),
            (New-Row -Product 'Windows Server'),
            (New-Row -Product '.NET Framework' -Server 'APP1, WFE1'),
            (New-Row -Product 'Workflow Manager client' -Check 'BelowMinimum'),
            (New-Row -Product 'SharePoint Server'),
            (New-Row -Product 'Versions' -Check 'BaselineStale' -Server '')
        )
        $sections = Get-SPSVersionBaselineSection -Row $rows
        @($sections['VersionWindowsServerStatus']).Count | Should -Be 1
        @($sections['VersionSharePointServerStatus']).Count | Should -Be 1
        @($sections['VersionWorkflowManagerStatus']).Count | Should -Be 1
        @($sections['VersionBaselineStatus']).Count | Should -Be 1
        @($sections['VersionDotNetFrameworkStatus'] | ForEach-Object { $_.Server }) | Should -Be @('WFE2', 'APP1, WFE1')
    }

    It 'loses no row: a product that has no section, a row with no product and a row that is not a row all end in the section of the baseline, or are left out when they are null (<Name>)' -ForEach @(
        @{ Name = 'a product that is not known'; Row = [PSCustomObject]@{ Product = 'SQL Server'; Check = 'X' }; Expected = 1 }
        @{ Name = 'no Product property'; Row = [PSCustomObject]@{ Check = 'X' }; Expected = 1 }
        @{ Name = 'an empty product'; Row = [PSCustomObject]@{ Product = ''; Check = 'X' }; Expected = 1 }
    ) {
        $sections = Get-SPSVersionBaselineSection -Row @($Row)
        $total = 0
        foreach ($key in $sections.Keys) { $total += @($sections[$key]).Count }
        $total | Should -Be $Expected
        @($sections['VersionBaselineStatus']).Count | Should -Be $Expected
    }

    It 'takes the name of a product whatever its case' {
        $sections = Get-SPSVersionBaselineSection -Row @([PSCustomObject]@{ Product = 'windows SERVER'; Check = 'X' })
        @($sections['VersionWindowsServerStatus']).Count | Should -Be 1
        @($sections['VersionBaselineStatus']).Count | Should -Be 0
    }

    It 'skips a null in the rows, and keeps the others' {
        $sections = Get-SPSVersionBaselineSection -Row @($null, (New-Row -Product 'Windows Server'), $null)
        @($sections['VersionWindowsServerStatus']).Count | Should -Be 1
    }

    It 'keeps the number of rows, whatever the products: the sections hold as many rows as it was given' {
        $products = @('Windows Server', 'SharePoint Server', '.NET Framework', 'Workflow Manager client', 'Versions', 'SQL Server', 'Notepad++')
        $rows = @(1..40 | ForEach-Object { New-Row -Product $products[$_ % $products.Count] -Server "S$_" })
        $sections = Get-SPSVersionBaselineSection -Row $rows
        $total = 0
        foreach ($key in $sections.Keys) { $total += @($sections[$key]).Count }
        $total | Should -Be 40
    }

    It 'gives the same row objects, not copies, with their columns untouched' {
        $row = New-Row -Product 'Windows Server' -Check 'LifecycleEnded'
        $sections = Get-SPSVersionBaselineSection -Row @($row)
        $sections['VersionWindowsServerStatus'][0] | Should -Be $row
        @($sections['VersionWindowsServerStatus'][0].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Product', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
    }

    It 'gives an array for one row, which Windows PowerShell 5.1 would hand back as the row itself' {
        $sections = Get-SPSVersionBaselineSection -Row (New-Row -Product 'SharePoint Server')
        $sections['VersionSharePointServerStatus'] | Should -BeOfType [System.Object]
        @($sections['VersionSharePointServerStatus']).Count | Should -Be 1
        $sections['VersionSharePointServerStatus'].GetType().IsArray | Should -BeTrue
    }
}

Describe 'Every place that knows a section of the version baseline knows each section of the registry' {
    BeforeAll {
        $script:sectionNames = @(Get-Products | ForEach-Object -Process { $_.Section })
        $script:reportSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Public/Export-SPSWeatherReport.ps1') -Raw -Encoding UTF8
        $script:emailSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Public/ConvertTo-SPSWeatherEmailBody.ps1') -Raw -Encoding UTF8
        $script:areaSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherEmailAreaMap.ps1') -Raw -Encoding UTF8
        $script:identitySource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherItemIdentity.ps1') -Raw -Encoding UTF8
        $script:entrySource = Get-Content -LiteralPath (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
    }

    It 'has the section in the Versions area of the dashboard (<Section>)' -ForEach @(
        @{ Section = 'VersionWindowsServerStatus' }, @{ Section = 'VersionSharePointServerStatus' }, @{ Section = 'VersionDotNetFrameworkStatus' }
        @{ Section = 'VersionWorkflowManagerStatus' }, @{ Section = 'VersionBaselineStatus' }
    ) {
        $sectionNames | Should -Contain $Section
        $area = [regex]::Match($reportSource, "Id = 'Versions'; Icon = '[^']+'; Sections = @\(([^)]*)\)").Groups[1].Value
        $area | Should -Match "'$Section'"
    }

    It 'has every section in the same order in the area as in the registry, and then the .NET table of before' {
        $area = [regex]::Match($reportSource, "Id = 'Versions'; Icon = '[^']+'; Sections = @\(([^)]*)\)").Groups[1].Value
        $found = @([regex]::Matches($area, "'([A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value })
        $found | Should -Be (@($sectionNames) + 'SYSDOTNETVersion')
    }

    It 'maps each section to the Versions area of the short alert email, and gives it a label and a detail (<Section>)' -ForEach @(
        @{ Section = 'VersionWindowsServerStatus' }, @{ Section = 'VersionSharePointServerStatus' }, @{ Section = 'VersionDotNetFrameworkStatus' }
        @{ Section = 'VersionWorkflowManagerStatus' }, @{ Section = 'VersionBaselineStatus' }
    ) {
        $areaSource | Should -Match "$Section = @\('&#128230;', 'Versions'\)"
        $emailSource | Should -Match "$Section\s+= @\{ Label = @\('Server', 'Product', 'Check'\); Detail = @\('Detail'\) \}"
    }

    It 'gives each section an identity for its rows, and the product sections do not repeat the product, which the section says (<Section>)' -ForEach @(
        @{ Section = 'VersionWindowsServerStatus'; Expected = "@('Server', 'Check', 'Target')" }
        @{ Section = 'VersionSharePointServerStatus'; Expected = "@('Server', 'Check', 'Target')" }
        @{ Section = 'VersionDotNetFrameworkStatus'; Expected = "@('Server', 'Check', 'Target')" }
        @{ Section = 'VersionWorkflowManagerStatus'; Expected = "@('Server', 'Check', 'Target')" }
        @{ Section = 'VersionBaselineStatus'; Expected = "@('Server', 'Check', 'Product', 'Target')" }
    ) {
        $identitySource | Should -Match "$Section\s+= $([regex]::Escape($Expected))"
        $identitySource | Should -Match "-like 'Version\*Status'"
    }

    It 'gives each section a title in both languages, which is not its key' {
        InModuleScope SPSWeather.Common -Parameters @{ Names = $script:sectionNames } {
            param($Names)
            $en = Get-SPSWeatherResource -Language 'en-US'
            $fr = Get-SPSWeatherResource -Language 'fr-FR'
            foreach ($name in $Names) {
                $en["Section_$name"] | Should -Not -BeNullOrEmpty
                $fr["Section_$name"] | Should -Not -BeNullOrEmpty
                $en["Section_$name"] | Should -Match '^Versions - '
                $fr["Section_$name"] | Should -Match '^Versions - '
            }
        }
    }

    It 'has the section in the report that the entry script builds, from the splitter, and reads the .NET table of before only when the baseline does not give the version' {
        $entrySource | Should -Match '\$versionSections = Get-SPSVersionBaselineSection -Row \$tbVersionBaselineStatus'
        foreach ($name in $sectionNames) { $entrySource | Should -Match "$name\s+= \`$versionSections\['$name'\]" }
        $entrySource | Should -Match "if \(\`$ExclusionRules\.Contains\('VersionBaselineStatus'\) -or @\(\`$versionBaselineSetting\.Disabled\) -contains 'AdvisoryNotFixed'\) \{\s+Write-Output 'Getting \.Net Framework Version"
    }
}
