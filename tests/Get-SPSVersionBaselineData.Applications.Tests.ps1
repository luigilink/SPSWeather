# Tests of the applications that the version baseline file declares (#176): Get-SPSVersionBaselineData reads the list Products of the shipped file and
# of the file of the site, validates each entry apart (a key or a name that is the one of a product that SPSWeather judges by itself, a pattern that
# is not anchored, that matches every program, that is not valid or that could be written to take too long would switch a check off or fail a run),
# merges them by Key, and lets Minimums and Advisories name a declared Key. A site adds an application with no release of SPSWeather.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:shippedFolder = Join-Path -Path $repoRoot -ChildPath 'src/Config'

    function script:Write-Baseline {
        param([string]$Folder, [string]$Name = 'VersionBaseline.json', $Content)
        $encoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
        [System.IO.File]::WriteAllText((Join-Path -Path $Folder -ChildPath $Name), ($Content | ConvertTo-Json -Depth 10), $encoding)
    }
    function script:New-Folder {
        $path = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $path
        $path
    }
    function script:New-Doc {
        param($Products = $null, $Advisories = @(), $Minimums = @())
        $doc = [ordered]@{ SchemaVersion = 1; UpdatedOn = '2026-12-09'; Lifecycle = @(); Advisories = @($Advisories); SharePointBuilds = @(); Minimums = @($Minimums) }
        if ($null -ne $Products) { $doc['Products'] = @($Products) }
        $doc
    }
    function script:New-Product {
        param([string]$Key = 'NotepadPlusPlus', [string]$Name = 'Notepad++', [string]$Type = 'UninstallEntry', $DisplayName = '^Notepad\+\+')
        [ordered]@{ Key = $Key; Name = $Name; Detect = [ordered]@{ Type = $Type; DisplayName = $DisplayName } }
    }
    function script:New-AppAdvisory {
        param([string]$Id = 'NPP-2026-1', [string]$Product = 'NotepadPlusPlus', $Fixed = $null)
        if ($null -eq $Fixed) { $Fixed = [ordered]@{ All = '8.7.0' } }
        [ordered]@{ Id = $Id; Title = 'A flaw'; Severity = 'Critical'; Product = $Product; Fixed = $Fixed; Source = 'https://example.com/' }
    }
    function script:New-AppMinimum {
        param([string]$Id = 'NPP-min', [string]$Product = 'NotepadPlusPlus', [string]$Minimum = '8.6.0')
        [ordered]@{ Id = $Id; Product = $Product; Minimum = $Minimum; Severity = 'Warning'; Reason = 'A reason.' }
    }
    # The shipped file, copied, with a custom file written next to it
    function script:Read-WithCustom {
        param($Custom = $null, $Shipped = $null)
        $folder = New-Folder
        if ($null -ne $Shipped) { Write-Baseline -Folder $folder -Content $Shipped }
        else { Copy-Item -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Destination $folder }
        if ($null -ne $Custom) { Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content $Custom }
        Get-SPSVersionBaselineData -ConfigFolder $folder
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineData: the list Products' {
    It 'has an empty list and no message when the files declare none' {
        $data = Read-WithCustom
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products).Count | Should -Be 0
    }

    It 'reads an application of the file of the site: its key, its name and how it is recognised' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Type 'uninstallentry')))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products).Count | Should -Be 1
        $product = $data.Baseline.Products[0]
        $product.Key | Should -Be 'NotepadPlusPlus'
        $product.Name | Should -Be 'Notepad++'
        $product.Detect.Type | Should -BeExactly 'UninstallEntry'
        $product.Detect.DisplayName | Should -Be '^Notepad\+\+'
        @($product.PSObject.Properties.Name) | Should -Be @('Key', 'Name', 'Detect')
    }

    It 'reads an application of the shipped file too, and a text with spaces around it' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product -Key ' Ssms ' -Name ' SQL Server Management Studio ' -DisplayName ' ^SQL Server Management Studio ')))
        @($data.Messages).Count | Should -Be 0
        $data.Baseline.Products[0].Key | Should -Be 'Ssms'
        $data.Baseline.Products[0].Name | Should -Be 'SQL Server Management Studio'
        $data.Baseline.Products[0].Detect.DisplayName | Should -Be '^SQL Server Management Studio'
    }

    It 'keeps every valid application and says what is wrong with the others, never discarding the file (<Name>)' -ForEach @(
        @{ Name = 'a key with a space'; Bad = { New-Product -Key 'My App' -Name 'My app' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a key that starts with a digit'; Bad = { New-Product -Key '7zip' -Name '7-Zip' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a key that is too long'; Bad = { New-Product -Key ('A' * 65) -Name 'Long' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a key that is not text'; Bad = { [ordered]@{ Key = $true; Name = 'Flag'; Detect = [ordered]@{ Type = 'UninstallEntry'; DisplayName = '^Flag' } } }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'no name'; Bad = { New-Product -Key 'NoName' -Name '' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a name that is too long'; Bad = { New-Product -Key 'LongName' -Name ('N' * 101) }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a name with a control character'; Bad = { New-Product -Key 'Control' -Name "Two`nlines" }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a detection that is missing'; Bad = { [ordered]@{ Key = 'NoDetect'; Name = 'No detect' } }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a detection of a type that is not known'; Bad = { New-Product -Key 'Files' -Name 'Files' -Type 'FileVersion' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'no DisplayName'; Bad = { New-Product -Key 'NoPattern' -Name 'No pattern' -DisplayName '' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is not anchored'; Bad = { New-Product -Key 'Loose' -Name 'Loose' -DisplayName 'Notepad' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is not anchored at the start, only somewhere'; Bad = { New-Product -Key 'Middle' -Name 'Middle' -DisplayName '(^Notepad)|Other' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that has no letter or digit, which would match every program'; Bad = { New-Product -Key 'Everything' -Name 'Everything' -DisplayName '^.*' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is only the anchor'; Bad = { New-Product -Key 'Anchor' -Name 'Anchor' -DisplayName '^' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is not a valid expression'; Bad = { New-Product -Key 'Broken' -Name 'Broken' -DisplayName '^(Notepad' }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is too long'; Bad = { New-Product -Key 'Huge' -Name 'Huge' -DisplayName ('^' + ('a' * 200)) }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'a DisplayName that is a number'; Bad = { New-Product -Key 'Number' -Name 'Number' -DisplayName 8 }; Match = 'Products\[2\] needs a Key' }
        @{ Name = 'an item that is not an object'; Bad = { 'text' }; Match = 'Products\[2\] needs a Key' }
    ) {
        $bad = & $Bad
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product), $bad, (New-Product -Key 'Other' -Name 'Other' -DisplayName '^Other')))
        $data.Error | Should -BeNullOrEmpty
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('NotepadPlusPlus', 'Other')
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match $Match
        $data.Messages[0] | Should -Match 'VersionBaseline\.custom\.json'
        $data.Messages[0] | Should -Match 'it is ignored'
    }

    It 'never lets an application take the key or the name of a product that SPSWeather judges by itself, without regard to case (<Value>)' -ForEach @(
        @{ Value = 'WindowsServer' }, @{ Value = 'sharepointserver' }, @{ Value = 'DotNetFramework' }, @{ Value = 'WORKFLOWMANAGERCLIENT' }, @{ Value = 'SqlServer' }
        @{ Value = 'Versions' }, @{ Value = 'Applications' }
        @{ Value = 'Windows Server' }, @{ Value = 'SharePoint server' }, @{ Value = '.NET Framework' }, @{ Value = 'Workflow Manager client' }, @{ Value = 'SQL Server' }
    ) {
        foreach ($product in @((New-Product -Key $Value -Name 'Fine name'), (New-Product -Key 'FineKey' -Name $Value))) {
            $data = Read-WithCustom -Custom (New-Doc -Products @($product))
            @($data.Baseline.Products).Count | Should -Be 0
            @($data.Messages).Count | Should -Be 1
            $data.Messages[0] | Should -Match 'not the key of a product that SPSWeather already judges'
        }
    }

    It 'says so when the list is not a list, and keeps the rest of the file' {
        $folder = New-Folder
        Copy-Item -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Destination $folder
        $doc = New-Doc
        $doc['Products'] = 'Notepad++'
        $doc['Minimums'] = @((New-AppMinimum -Product 'WorkflowManagerClient' -Id 'WFM-custom'))
        Write-Baseline -Folder $folder -Name 'VersionBaseline.custom.json' -Content $doc
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Baseline.Products).Count | Should -Be 0
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'VersionBaseline\.custom\.json\.Products must be a list'
        @($data.Baseline.Minimums | Where-Object { $_.Id -eq 'WFM-custom' }).Count | Should -Be 1
    }

    It 'compiles the pattern with a timeout, so that a pattern that backtracks stops the match and never the run' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'Evil' -Name 'Evil' -DisplayName '^(a+)+$')))
        @($data.Baseline.Products).Count | Should -Be 1
        $regex = InModuleScope SPSWeather.Common { ConvertTo-SPSVersionBaselineRegex -Pattern '^(a+)+$' }
        $regex.MatchTimeout | Should -Be ([System.TimeSpan]::FromSeconds(1))
        { $regex.IsMatch(('a' * 60) + '!') } | Should -Throw -ExpectedMessage '*timed out*'
    }

    It 'matches without regard to case' {
        $regex = InModuleScope SPSWeather.Common { ConvertTo-SPSVersionBaselineRegex -Pattern '^notepad\+\+' }
        $regex.IsMatch('NOTEPAD++ (64-bit)') | Should -BeTrue
        $regex.IsMatch('My Notepad++') | Should -BeFalse
    }

    It 'anchors every alternative of the pattern at the start of the name, so that a word in the middle of another name never matches' {
        $regex = InModuleScope SPSWeather.Common { ConvertTo-SPSVersionBaselineRegex -Pattern '^Notepad|Code' }
        $regex.IsMatch('Notepad++ (64-bit x64)') | Should -BeTrue
        $regex.IsMatch('Code Editor') | Should -BeTrue
        $regex.IsMatch('My Code plugin') | Should -BeFalse
        $regex.IsMatch('My Notepad') | Should -BeFalse
    }

    It 'never makes a pattern that is not valid on its own valid by anchoring it, and keeps refusing it in the loader' {
        InModuleScope SPSWeather.Common { ConvertTo-SPSVersionBaselineRegex -Pattern '^Notepad)|(Code' } | Should -BeNullOrEmpty
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'Split' -Name 'Split' -DisplayName '^Notepad)|(Code')))
        @($data.Baseline.Products).Count | Should -Be 0
        @($data.Messages).Count | Should -Be 1
    }

    It 'keeps a pattern with alternatives that all start with the anchor, which the loader accepts' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'Editors' -Name 'Editors' -DisplayName '^Notepad|^Code')))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products).Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineData: merging the applications of the two files' {
    It 'adds the applications of the site to the shipped ones' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product -Key 'Ssms' -Name 'SQL Server Management Studio' -DisplayName '^SQL Server Management Studio'))) -Custom (New-Doc -Products @((New-Product)))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('Ssms', 'NotepadPlusPlus')
    }

    It 'lets the file of the site replace a shipped application that has the same key, whatever the case of the key' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product -DisplayName '^Notepad\+\+ \(old\)'))) -Custom (New-Doc -Products @((New-Product -Key 'NOTEPADPLUSPLUS' -Name 'Notepad plus plus' -DisplayName '^Notepad\+\+')))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products).Count | Should -Be 1
        $data.Baseline.Products[0].Name | Should -Be 'Notepad plus plus'
        $data.Baseline.Products[0].Detect.DisplayName | Should -Be '^Notepad\+\+'
    }

    It 'lets the file of the site replace a shipped application with the same key and the same name, which is not a clash of names' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product -DisplayName '^Notepad\+\+ \(old\)'))) -Custom (New-Doc -Products @((New-Product -DisplayName '^Notepad\+\+')))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products).Count | Should -Be 1
        $data.Baseline.Products[0].Detect.DisplayName | Should -Be '^Notepad\+\+'
    }

    It 'lets a later entry of a file replace an earlier one that has the same key' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Name 'First'), (New-Product -Name 'Second')))
        @($data.Baseline.Products).Count | Should -Be 1
        $data.Baseline.Products[0].Name | Should -Be 'Second'
    }

    It 'never gives two applications the same name, since the name is the one of its rows: the one of the site is ignored, and says so' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product))) -Custom (New-Doc -Products @((New-Product -Key 'Other' -Name 'NOTEPAD++' -DisplayName '^Other')))
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('NotepadPlusPlus')
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match "the Name 'NOTEPAD\+\+' of 'Other' is the one of 'NotepadPlusPlus'"
    }

    It 'never gives two applications of the shipped file the same name, and keeps the first one' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product -Key 'First' -Name 'Editor' -DisplayName '^First'), (New-Product -Key 'Second' -Name 'EDITOR' -DisplayName '^Second')))
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('First')
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match "VersionBaseline\.json\.Products\[2\].*the Name 'EDITOR' of 'Second' is the one of 'First'"
    }

    It 'never gives two applications of the file of the site the same name, and keeps the first one' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'First' -Name 'Editor' -DisplayName '^First'), (New-Product -Key 'Second' -Name 'editor' -DisplayName '^Second')))
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('First')
        @($data.Messages).Count | Should -Be 1
    }

    It 'frees the name of an application that a later entry of the same key replaces' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'K' -Name 'Old name' -DisplayName '^K'), (New-Product -Key 'K' -Name 'New name' -DisplayName '^K'), (New-Product -Key 'J' -Name 'Old name' -DisplayName '^J')))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products | ForEach-Object -Process { $_.Name }) | Should -Be @('New name', 'Old name')
    }

    It 'never lets an application that is refused for its name replace the rules of the shipped one that has the same Id' {
        $shipped = New-Doc -Products @((New-Product -Key 'EditorA' -Name 'Editor' -DisplayName '^EditorA')) -Minimums @((New-AppMinimum -Id 'ED-min' -Product 'EditorA' -Minimum '8.6.0')) -Advisories @((New-AppAdvisory -Id 'ED-cve' -Product 'EditorA' -Fixed ([ordered]@{ All = '8.7.0' })))
        $custom = New-Doc -Products @((New-Product -Key 'EditorB' -Name 'editor' -DisplayName '^EditorB')) -Minimums @((New-AppMinimum -Id 'ED-min' -Product 'EditorB' -Minimum '1.0.0')) -Advisories @((New-AppAdvisory -Id 'ED-cve' -Product 'EditorB' -Fixed ([ordered]@{ All = '1.1.0' })))
        $data = Read-WithCustom -Shipped $shipped -Custom $custom
        @($data.Baseline.Products | ForEach-Object -Process { $_.Key }) | Should -Be @('EditorA')
        $minimum = @($data.Baseline.Minimums | Where-Object { $_.Id -eq 'ED-min' })
        $minimum.Count | Should -Be 1
        $minimum[0].Product | Should -Be 'EditorA'
        $minimum[0].Minimum | Should -Be '8.6.0'
        $advisory = @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'ED-cve' })
        $advisory.Count | Should -Be 1
        $advisory[0].Product | Should -Be 'EditorA'
        $advisory[0].Fixed['All'] | Should -Be '8.7.0'
        @($data.Messages).Count | Should -Be 3
    }

    It 'keeps the shipped application when the entry of the site that would replace it is not valid' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product))) -Custom (New-Doc -Products @((New-Product -DisplayName 'Notepad')))
        @($data.Baseline.Products).Count | Should -Be 1
        $data.Baseline.Products[0].Detect.DisplayName | Should -Be '^Notepad\+\+'
        @($data.Messages).Count | Should -Be 1
    }

    It 'ignores the applications of a custom file that cannot be read, with the rest of it' {
        $folder = New-Folder
        Write-Baseline -Folder $folder -Content (New-Doc -Products @((New-Product)))
        [System.IO.File]::WriteAllText((Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json'), '{ not json', (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        @($data.Baseline.Products).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'the file is ignored'
    }
}

Describe 'Get-SPSVersionBaselineData: Minimums and Advisories of an application' {
    It 'accepts the key of a declared application as the product of a minimum, without regard to case' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Minimums @((New-AppMinimum -Product 'notepadplusplus')))
        @($data.Messages).Count | Should -Be 0
        $minimum = @($data.Baseline.Minimums | Where-Object { $_.Id -eq 'NPP-min' })
        $minimum.Count | Should -Be 1
        $minimum[0].Product | Should -Be 'NotepadPlusPlus'
        $minimum[0].Minimum | Should -Be '8.6.0'
    }

    It 'accepts a minimum of the site for an application that the shipped file declares' {
        $data = Read-WithCustom -Shipped (New-Doc -Products @((New-Product))) -Custom (New-Doc -Minimums @((New-AppMinimum)))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Minimums | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 1
    }

    It 'ignores a minimum or an advisory that names an application that no file declares, and says which (<List>)' -ForEach @(
        @{ List = 'Minimums'; Doc = { New-Doc -Minimums @((New-AppMinimum -Product 'Unknown')) } }
        @{ List = 'Advisories'; Doc = { New-Doc -Advisories @((New-AppAdvisory -Product 'Unknown')) } }
    ) {
        $data = Read-WithCustom -Custom (& $Doc)
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match "VersionBaseline\.custom\.json\.$List\[1\] needs an Id"
        $data.Messages[0] | Should -Match 'the Key of an application that Products declares'
        @($data.Baseline.Minimums | Where-Object { $_.Product -eq 'Unknown' }).Count | Should -Be 0
        @($data.Baseline.Advisories | Where-Object { $_.Product -eq 'Unknown' }).Count | Should -Be 0
    }

    It 'ignores an entry that names an application whose own declaration is not valid' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -DisplayName 'Notepad')) -Minimums @((New-AppMinimum)))
        @($data.Messages).Count | Should -Be 2
        @($data.Baseline.Minimums | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 0
    }

    It 'ignores an entry of the shipped file that names an application that only the file of the site declares' {
        $data = Read-WithCustom -Shipped (New-Doc -Minimums @((New-AppMinimum))) -Custom (New-Doc -Products @((New-Product)))
        @($data.Baseline.Minimums | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 0
        $data.Messages[0] | Should -Match 'VersionBaseline\.json\.Minimums\[1\]'
    }

    It 'does not let an application key stand for a product that SPSWeather judges by itself in a list that does not take it' {
        $data = Read-WithCustom -Custom (New-Doc -Advisories @((New-AppAdvisory -Product 'WorkflowManagerClient')))
        @($data.Messages).Count | Should -Be 1
        @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'NPP-2026-1' }).Count | Should -Be 0
    }

    It 'rejects a minimum that is not a version, for an application' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Minimums @((New-AppMinimum -Minimum 'latest')))
        @($data.Messages).Count | Should -Be 1
        @($data.Baseline.Minimums | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 0
    }

    It 'reads the fixed version of an advisory for the major version, and All, and gives the lines as the judge asks for them' {
        $fixed = [ordered]@{ '20' = '20.2.30.0'; '019' = '19.5.0.0'; all = '18.9.0' }
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product -Key 'Ssms' -Name 'SQL Server Management Studio' -DisplayName '^SQL Server Management Studio')) -Advisories @((New-AppAdvisory -Product 'ssms' -Fixed $fixed)))
        @($data.Messages).Count | Should -Be 0
        $advisory = @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'NPP-2026-1' })[0]
        $advisory.Product | Should -Be 'Ssms'
        @($advisory.Fixed.Keys) | Should -Be @('20', '19', 'All')
        $advisory.Fixed['19'] | Should -Be '19.5.0.0'
        $advisory.Fixed['All'] | Should -Be '18.9.0'
    }

    It 'refuses a fixed table that would switch an advisory off without a word, and says so (<Name>)' -ForEach @(
        @{ Name = 'an empty table'; Fixed = [ordered]@{} }
        @{ Name = 'a line that is not a major version'; Fixed = [ordered]@{ '8.6' = '8.6.9' } }
        @{ Name = 'a line that is a word'; Fixed = [ordered]@{ latest = '8.7.0' } }
        @{ Name = 'a line that is too long'; Fixed = [ordered]@{ '1234567890' = '1234567890.0' } }
        @{ Name = 'a version of another major version than its line'; Fixed = [ordered]@{ '20' = '19.5.0.0' } }
        @{ Name = 'a version that is not a version'; Fixed = [ordered]@{ All = 'soon' } }
        @{ Name = 'a version that has one component'; Fixed = [ordered]@{ All = '8' } }
        @{ Name = 'a version that is a number'; Fixed = [ordered]@{ All = 8.7 } }
        @{ Name = 'two lines that are the same line'; Fixed = [ordered]@{ '8' = '8.7.0'; '08' = '8.7.1' } }
    ) {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Advisories @((New-AppAdvisory -Fixed $Fixed)))
        @($data.Messages).Count | Should -Be 1
        $data.Messages[0] | Should -Match 'VersionBaseline\.custom\.json\.Advisories\[1\] needs an Id'
        $data.Messages[0] | Should -Match 'an application: the major version of the installed version, as 20, or All'
        @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'NPP-2026-1' }).Count | Should -Be 0
    }

    It 'keeps an advisory that has only All, whatever its version, and one that has only a line' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Advisories @((New-AppAdvisory -Id 'A' -Fixed ([ordered]@{ All = '1.0' })), (New-AppAdvisory -Id 'B' -Fixed ([ordered]@{ '8' = '8.7.0' }))))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Advisories | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 2
    }

    It 'still checks the other fields of an advisory of an application (<Name>)' -ForEach @(
        @{ Name = 'a severity that is not known'; Change = { param($a) $a['Severity'] = 'Huge' } }
        @{ Name = 'no id'; Change = { param($a) $a['Id'] = '' } }
        @{ Name = 'a CVE that is not a CVE number'; Change = { param($a) $a['Cves'] = @('CVE-1') } }
        @{ Name = 'a file that is a path'; Change = { param($a) $a['File'] = '..\x.dll' } }
    ) {
        $advisory = New-AppAdvisory
        & $Change $advisory
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Advisories @($advisory))
        @($data.Messages).Count | Should -Be 1
        @($data.Baseline.Advisories | Where-Object { $_.Product -eq 'NotepadPlusPlus' }).Count | Should -Be 0
    }

    It 'does not change what an older kind of entry holds: the three lists of the other products read as before' {
        $data = Read-WithCustom -Custom (New-Doc -Products @((New-Product)) -Advisories @((New-AppAdvisory), [ordered]@{ Id = 'W-1'; Severity = 'Critical'; Product = 'WindowsServer'; Fixed = [ordered]@{ '20348' = '20348.5900' } }))
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Advisories | Where-Object { $_.Id -eq 'W-1' })[0].Fixed['20348'] | Should -Be '20348.5900'
    }
}

Describe 'VersionBaseline.custom.example.json: the file to copy' {
    BeforeAll {
        $script:examplePath = Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.custom.example.json'
    }

    It 'is read as the file of the site with no message, and declares the four applications' {
        $folder = New-Folder
        Copy-Item -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Destination $folder
        Copy-Item -LiteralPath $script:examplePath -Destination (Join-Path -Path $folder -ChildPath 'VersionBaseline.custom.json')
        $data = Get-SPSVersionBaselineData -ConfigFolder $folder
        $data.Error | Should -BeNullOrEmpty
        @($data.Messages).Count | Should -Be 0
        @($data.Baseline.Products | ForEach-Object -Process { $_.Name }) | Should -Be @('SQL Server Management Studio', '7-Zip', 'Notepad++', 'Visual Studio Code')
    }

    It 'is never read by itself, since the loader only reads VersionBaseline.custom.json' {
        $folder = New-Folder
        Copy-Item -LiteralPath (Join-Path -Path $script:shippedFolder -ChildPath 'VersionBaseline.json') -Destination $folder
        Copy-Item -LiteralPath $script:examplePath -Destination $folder
        @((Get-SPSVersionBaselineData -ConfigFolder $folder).Baseline.Products).Count | Should -Be 0
    }

    It 'recognises <Name> by the entry that its installer writes, and no other program (<Shown>)' -ForEach @(
        @{ Name = 'SQL Server Management Studio'; Shown = 'SSMS'; Yes = @('SQL Server Management Studio', 'Microsoft SQL Server Management Studio - 18'); No = @('My SQL Server Management Studio tool', 'SQL Server 2022') }
        @{ Name = '7-Zip'; Shown = '7-Zip'; Yes = @('7-Zip 24.08 (x64 edition)', '7-Zip 23.01 (x64)'); No = @('Add 7-Zip shell', 'WinZip') }
        @{ Name = 'Notepad++'; Shown = 'Notepad++'; Yes = @('Notepad++ (64-bit x64)'); No = @('My Notepad++ plugin', 'Notepad') }
        @{ Name = 'Visual Studio Code'; Shown = 'VS Code'; Yes = @('Microsoft Visual Studio Code'); No = @('Microsoft Visual Studio Code Insiders', 'Visual Studio Community 2022') }
    ) {
        $declared = @((Get-Content -LiteralPath $script:examplePath -Raw | ConvertFrom-Json).Products | Where-Object { $_.Name -eq $Name })
        $declared.Count | Should -Be 1
        $regex = InModuleScope SPSWeather.Common -Parameters @{ Pattern = $declared[0].Detect.DisplayName } { param($Pattern) ConvertTo-SPSVersionBaselineRegex -Pattern $Pattern }
        foreach ($program in $Yes) { $regex.IsMatch($program) | Should -BeTrue -Because $program }
        foreach ($program in $No) { $regex.IsMatch($program) | Should -BeFalse -Because $program }
    }
}
