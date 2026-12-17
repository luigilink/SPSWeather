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
    It 'lists the five products, the applications of the baseline file and what is about no product, each with a section, in the order of the card' {
        $products = Get-Products
        @($products | ForEach-Object -Process { $_.Key }) | Should -Be @('WindowsServer', 'SharePointServer', 'DotNetFramework', 'WorkflowManagerClient', 'SqlServer', 'Applications', 'Versions')
        @($products | ForEach-Object -Process { $_.Name }) | Should -Be @('Windows Server', 'SharePoint Server', '.NET Framework', 'Workflow Manager client', 'SQL Server', 'Applications', 'Versions')
        @($products | ForEach-Object -Process { $_.Section }) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionSqlServerStatus', 'VersionApplicationStatus', 'VersionBaselineStatus')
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
        @($sections.Keys) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionSqlServerStatus', 'VersionApplicationStatus', 'VersionBaselineStatus')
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

    It 'loses no row: a row with no product ends in the section of the baseline (<Name>)' -ForEach @(
        @{ Name = 'no Product property'; Row = [PSCustomObject]@{ Check = 'X' } }
        @{ Name = 'an empty product'; Row = [PSCustomObject]@{ Product = ''; Check = 'X' } }
        @{ Name = 'a product that is only spaces'; Row = [PSCustomObject]@{ Product = '   '; Check = 'X' } }
    ) {
        $sections = Get-SPSVersionBaselineSection -Row @($Row)
        $total = 0
        foreach ($key in $sections.Keys) { $total += @($sections[$key]).Count }
        $total | Should -Be 1
        @($sections['VersionBaselineStatus']).Count | Should -Be 1
        @($sections['VersionApplicationStatus']).Count | Should -Be 0
    }

    It 'puts a row whose product is none of the products that SPSWeather judges by itself in the one section of the applications, whatever the application' {
        $rows = @((New-Row -Product 'Notepad++'), (New-Row -Product 'SQL Server Management Studio'), (New-Row -Product 'Notepad++' -Server 'WFE2'), (New-Row -Product 'Windows Server'))
        $sections = Get-SPSVersionBaselineSection -Row $rows
        @($sections['VersionApplicationStatus'] | ForEach-Object { $_.Product }) | Should -Be @('Notepad++', 'SQL Server Management Studio', 'Notepad++')
        @($sections['VersionWindowsServerStatus']).Count | Should -Be 1
        @($sections['VersionBaselineStatus']).Count | Should -Be 0
    }

    It 'never takes the name of a product that SPSWeather judges by itself for an application, and does not lose a row that is not a row' {
        $sections = Get-SPSVersionBaselineSection -Row @($null, (New-Row -Product 'Versions' -Check 'BaselineStale'), (New-Row -Product 'sql server'))
        @($sections['VersionApplicationStatus']).Count | Should -Be 0
        @($sections['VersionBaselineStatus']).Count | Should -Be 1
        @($sections['VersionSqlServerStatus']).Count | Should -Be 1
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

Describe 'Get-SPSVersionBaselineSection: the .NET table of before, kept for the servers that the version baseline says nothing about' {
    BeforeAll {
        function script:New-Legacy {
            param([string]$Server, [string]$Farm = 'CONTENT', [string]$Version = '4.8.04161', [bool]$Required = $true)
            [PSCustomObject][ordered]@{ Farm = $Farm; Server = $Server; NetVersion = $Version; NetRequiredVersion = $Required }
        }
        function script:Get-Legacy {
            param($Sections)
            , @($Sections['SYSDOTNETVersion'] | ForEach-Object -Process { $_.Server })
        }
    }

    It 'adds nothing to the sections when the old table is not given, so that the sections are the seven of the card' {
        $sections = Get-SPSVersionBaselineSection -Row @(New-Row -Product '.NET Framework')
        $sections.Contains('SYSDOTNETVersion') | Should -BeFalse
        @($sections.Keys) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionSqlServerStatus', 'VersionApplicationStatus', 'VersionBaselineStatus')
    }

    It 'keeps the seven sections, in the same order, and adds the old table after them' {
        $sections = Get-SPSVersionBaselineSection -Row @(New-Row -Product '.NET Framework') -DotNetVersion @(New-Legacy -Server 'APP1')
        @($sections.Keys) | Should -Be @('VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionSqlServerStatus', 'VersionApplicationStatus', 'VersionBaselineStatus', 'SYSDOTNETVersion')
    }

    It 'gives every server of the old table when the version baseline gives no row of .NET Framework (<Name>)' -ForEach @(
        @{ Name = 'no row at all'; Rows = @() }
        @{ Name = 'null'; Rows = $null }
        @{ Name = 'rows of other products only, even for the same servers'; Rows = @(@{ Product = 'Windows Server'; Server = 'APP1' }, @{ Product = 'SharePoint Server'; Server = 'WFE1' }) }
    ) {
        $Rows = @($Rows | ForEach-Object -Process { New-Row -Product $_.Product -Server $_.Server })
        $sections = Get-SPSVersionBaselineSection -Row $Rows -DotNetVersion @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'WFE1'))
        (Get-Legacy -Sections $sections) | Should -Be @('APP1', 'WFE1')
    }

    It 'leaves out a server that a row of .NET Framework speaks about, whatever the check of the row (<Check>)' -ForEach @(
        @{ Check = 'Verified' }
        @{ Check = 'AdvisoryNotFixed' }
        @{ Check = 'NotChecked' }
        @{ Check = 'NotInBaseline' }
    ) {
        $sections = Get-SPSVersionBaselineSection -Row @(New-Row -Product '.NET Framework' -Check $Check -Server 'APP1') -DotNetVersion @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'WFE1'))
        (Get-Legacy -Sections $sections) | Should -Be @('WFE1')
    }

    It 'keeps the server that an exception hides: the row of the CVE is not there, and the version of the server must not be lost' {
        $rows = @(New-Row -Product '.NET Framework' -Check 'Verified' -Server 'APP1, WFE2')
        $sections = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'WFE1'), (New-Legacy -Server 'WFE2'))
        (Get-Legacy -Sections $sections) | Should -Be @('WFE1')
    }

    It 'reads the servers that a row groups, with a comma and a space, one by one' {
        $rows = @(New-Row -Product '.NET Framework' -Check 'Verified' -Server 'APP1, WFE1,WFE2')
        $sections = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'WFE1'), (New-Legacy -Server 'WFE2'), (New-Legacy -Server 'WFE'))
        (Get-Legacy -Sections $sections) | Should -Be @('WFE')
    }

    It 'compares the names of the servers without the case, and the farms as well: the same name in another farm is another server' {
        $rows = @(New-Row -Product '.NET Framework' -Server 'app1')
        $sections = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'APP1' -Farm 'OTHER'))
        @($sections['SYSDOTNETVersion']).Count | Should -Be 1
        $sections['SYSDOTNETVersion'][0].Farm | Should -Be 'OTHER'
    }

    It 'does not let a row that has no server (the file, the list of the servers) hide any server' {
        $rows = @(New-Row -Product '.NET Framework' -Check 'NotChecked' -Server '')
        $sections = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion @((New-Legacy -Server 'APP1'))
        (Get-Legacy -Sections $sections) | Should -Be @('APP1')
    }

    It 'keeps the rows of the old table as they are, with the version that cannot be read as well' {
        $legacy = @((New-Legacy -Server 'APP1'), (New-Legacy -Server 'WFE1' -Version 'Unreachable' -Required $false))
        $sections = Get-SPSVersionBaselineSection -Row $null -DotNetVersion $legacy
        $sections['SYSDOTNETVersion'][1] | Should -Be $legacy[1]
        @($sections['SYSDOTNETVersion'][1].PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'NetVersion', 'NetRequiredVersion')
    }

    It 'gives an empty list, and an array for one row, when the old table has nothing or one server (<Name>)' -ForEach @(
        @{ Name = 'null'; Servers = $null; Count = 0 }
        @{ Name = 'an empty list'; Servers = @(); Count = 0 }
        @{ Name = 'one server'; Servers = @('APP1'); Count = 1 }
    ) {
        $Legacy = if ($null -eq $Servers) { $null } else { @($Servers | ForEach-Object -Process { New-Legacy -Server $_ }) }
        $sections = Get-SPSVersionBaselineSection -Row $null -DotNetVersion $Legacy
        @($sections['SYSDOTNETVersion']).Count | Should -Be $Count
        $sections['SYSDOTNETVersion'].GetType().IsArray | Should -BeTrue
    }

    It 'does not lose a server whose name is empty or missing in the old table' {
        $sections = Get-SPSVersionBaselineSection -Row @(New-Row -Product '.NET Framework' -Server 'APP1') -DotNetVersion @([PSCustomObject]@{ Farm = 'CONTENT'; NetVersion = 'x' }, (New-Legacy -Server ''))
        @($sections['SYSDOTNETVersion']).Count | Should -Be 2
    }

    It 'does not change the rows of the products when the old table is given' {
        $rows = @((New-Row -Product '.NET Framework' -Server 'APP1'), (New-Row -Product 'Windows Server' -Server 'APP1'))
        $without = Get-SPSVersionBaselineSection -Row $rows
        $with = Get-SPSVersionBaselineSection -Row $rows -DotNetVersion @((New-Legacy -Server 'WFE1'))
        foreach ($key in $without.Keys) { @($with[$key]).Count | Should -Be @($without[$key]).Count }
    }
}

Describe 'Every place that knows a section of the version baseline knows each section of the registry' {
    BeforeAll {
        $script:sectionNames = @(Get-Products | ForEach-Object -Process { $_.Section })
        $script:emailSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Public/ConvertTo-SPSWeatherEmailBody.ps1') -Raw -Encoding UTF8
        # The one table that gives the area of each section: the cards of the dashboard, the groups of the emails and of the cockpit read it
        $script:areaSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherAreaId.ps1') -Raw -Encoding UTF8
        $script:rowAreaSource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherRowArea.ps1') -Raw -Encoding UTF8
        $script:identitySource = Get-Content -LiteralPath (Join-Path -Path $moduleRoot -ChildPath 'Private/Get-SPSWeatherItemIdentity.ps1') -Raw -Encoding UTF8
        $script:entrySource = Get-Content -LiteralPath (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw -Encoding UTF8
    }

    It 'has the section in the Versions area of the dashboard, the emails and the cockpit, which read the same table (<Section>)' -ForEach @(
        @{ Section = 'VersionWindowsServerStatus' }, @{ Section = 'VersionSharePointServerStatus' }, @{ Section = 'VersionDotNetFrameworkStatus' }
        @{ Section = 'VersionWorkflowManagerStatus' }, @{ Section = 'VersionSqlServerStatus' }, @{ Section = 'VersionBaselineStatus' }
    ) {
        $sectionNames | Should -Contain $Section
        $areaSource | Should -Match "(?m)^\s+$Section\s+= 'Versions'\s*$"
    }

    It 'has every section in the same order in the area as in the registry, and then the .NET table of before' {
        $found = @([regex]::Matches($areaSource, "(?m)^\s+([A-Za-z]+)\s+= 'Versions'\s*$") | ForEach-Object { $_.Groups[1].Value })
        $found | Should -Be (@($sectionNames) + 'SYSDOTNETVersion')
    }

    It 'sends the rows of a section that are about the end of support or a CVE to the Security area, and gives each section a label and a detail in the short alert email (<Section>)' -ForEach @(
        @{ Section = 'VersionWindowsServerStatus' }, @{ Section = 'VersionSharePointServerStatus' }, @{ Section = 'VersionDotNetFrameworkStatus' }
        @{ Section = 'VersionWorkflowManagerStatus' }, @{ Section = 'VersionSqlServerStatus' }, @{ Section = 'VersionBaselineStatus' }
    ) {
        $rowAreaSource | Should -Match "-like 'Version\*Status'"
        foreach ($check in 'LifecycleEnded', 'LifecycleEnding', 'AdvisoryNotFixed', 'BuildOutOfSupport', 'BuildSupportEnding') { $areaSource | Should -Match "'$check'" }
        $row = InModuleScope SPSWeather.Common -Parameters @{ S = $Section } { param($S) @{ Security = (Get-SPSWeatherRowArea -Section $S -Row ([PSCustomObject]@{ Check = 'AdvisoryNotFixed' })); Versions = (Get-SPSWeatherRowArea -Section $S -Row ([PSCustomObject]@{ Check = 'BelowMinimum' })) } }
        $row.Security | Should -Be 'Security'
        $row.Versions | Should -Be 'Versions'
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

    It 'has the section in the report that the entry script builds, from the splitter, which also keeps the .NET table of before for the servers that the baseline says nothing about' {
        $entrySource | Should -Match '\$versionSections = Get-SPSVersionBaselineSection -Row \$tbVersionBaselineStatus -DotNetVersion \$tbSYSDOTNETVersion'
        foreach ($name in $sectionNames) { $entrySource | Should -Match "$name\s+= \`$versionSections\['$name'\]" }
        $entrySource | Should -Match "SYSDOTNETVersion\s+= \`$versionSections\['SYSDOTNETVersion'\]"
    }
}
