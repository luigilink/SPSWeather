# Tests of the judge of the version baseline for the applications that the baseline file declares (#176): Get-SPSVersionBaselineRow. Pure: the facts (with the
# list of the programs of each server) and a baseline in, rows out. What it must get right: an application that is not installed says nothing, a minimum
# and a CVE judged on the highest version of its entries (the fixed version of the major version, or All), what is fine said only when it was judged, and what
# could not be read never taken for a clean result. The rows say the name of the application in the Product column, so that one section holds them all.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:names = @('Notepad++', 'SQL Server Management Studio')

    function script:New-App {
        param([string]$Key = 'NotepadPlusPlus', [string]$Name = 'Notepad++', [string]$Pattern = '^Notepad\+\+')
        [PSCustomObject]@{ Key = $Key; Name = $Name; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = $Pattern } }
    }
    function script:New-AppMinimum {
        param([string]$Id = 'NPP-min', [string]$Product = 'NotepadPlusPlus', [string]$Minimum = '8.6.0', [string]$Severity = 'Warning')
        [PSCustomObject]@{ Id = $Id; Product = $Product; Minimum = $Minimum; Kb = ''; Severity = $Severity; Reason = 'It fixes a bug.'; Source = 'https://example.com/min' }
    }
    function script:New-AppAdvisory {
        param([string]$Id = 'NPP-2026-1', [string]$Product = 'NotepadPlusPlus', [string]$Severity = 'Critical', $Fixed = $null)
        if ($null -eq $Fixed) { $Fixed = [ordered]@{ All = '8.7.0' } }
        [PSCustomObject]@{ Id = $Id; Title = 'A flaw'; Severity = $Severity; Published = [datetime]'2026-12-08'; Product = $Product; File = ''; Fixed = $Fixed; Kb = [ordered]@{}; Source = 'https://example.com/cve' }
    }
    function script:New-AppBaseline {
        param($Products = $null, $Minimums = @(), $Advisories = @())
        if ($null -eq $Products) { $Products = @((New-App)) }
        [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @($Advisories); SharePointBuilds = @(); Minimums = @($Minimums); Products = @($Products) }
    }
    function script:New-Program { param([string]$Name, [string]$Version) [PSCustomObject]@{ Name = $Name; Version = $Version } }
    function script:New-AppFact {
        param([string]$Server = 'WFE1', $Programs = @(), [string]$State = 'Read', [string]$Error = '')
        [PSCustomObject]@{ Farm = 'CONTENT'; Server = $Server; Error = $Error; OsName = ''; OsBuild = 0; OsUbr = -1; DotNetRelease = 0; DotNetVersion = ''; DotNetFiles = @(); SharePointBuild = ''
            WorkflowManagerClient = ''; WorkflowManagerClientState = 'Absent'; ProgramsState = $State; Programs = @($Programs) }
    }
    # The rows about the applications only: what the judge says of Windows or .NET on a fact that holds nothing of them is not what is tested here
    function script:Invoke-Judge {
        param($Facts, $Baseline = $null, $Config = $null, [switch]$All)
        if ($null -eq $Baseline) { $Baseline = New-AppBaseline -Minimums @((New-AppMinimum)) -Advisories @((New-AppAdvisory)) }
        $setting = Get-SPSWeatherVersionBaselineSetting -Config $Config -DeclaredProduct $Baseline.Products
        $found = InModuleScope SPSWeather.Common -Parameters @{ S = $setting; B = $Baseline; F = @($Facts) } {
            param($S, $B, $F)
            @(Get-SPSVersionBaselineRow -Farm 'CONTENT' -Setting $S -Baseline $B -Fact $F -Now ([datetime]'2026-12-09'))
        }
        $list = @($found | Where-Object { $All -or $script:names -contains $_.Product })
        , $list
    }
    function script:Get-Config { param($Block) @{ VersionBaseline = $Block } }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineRow: an application that is not installed, or that has nothing to judge' {
    It 'says nothing of an application that is not installed, and nothing is said to be fine' {
        $rows = Invoke-Judge -Facts (New-AppFact -Programs @((New-Program 'Microsoft Edge' '120.0.1')))
        $rows.Count | Should -Be 0
    }

    It 'says nothing when the list of the programs is empty' {
        (Invoke-Judge -Facts (New-AppFact)).Count | Should -Be 0
    }

    It 'says nothing of an installed application that the baseline has no minimum and no CVE for, even when the list could not be read' {
        $baseline = New-AppBaseline
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '1.0')))).Count | Should -Be 0
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -State 'Unreadable')).Count | Should -Be 0
    }

    It 'adds nothing, and does not fail, when the baseline declares no application' {
        $baseline = [PSCustomObject]@{ UpdatedOn = [datetime]'2026-12-09'; Lifecycle = @(); Advisories = @(); SharePointBuilds = @(); Minimums = @() }
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '1.0')))).Count | Should -Be 0
    }

    It 'adds nothing for a fact that holds no list of the programs when nothing is declared, and never fails' {
        (Invoke-Judge -Baseline (New-AppBaseline -Products @()) -Facts (New-AppFact -State 'NotRead')).Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: the minimum version of an application' {
    BeforeAll { $script:minimumOnly = New-AppBaseline -Minimums @((New-AppMinimum)) }

    It 'reports an application under its minimum, with the name of the application in the Product column, the minimum as its target, the version and the reason' {
        $rows = Invoke-Judge -Baseline $script:minimumOnly -Facts (New-AppFact -Programs @((New-Program 'Notepad++ (64-bit x64)' '8.5.1')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'BelowMinimum'
        $rows[0].Product | Should -Be 'Notepad++'
        $rows[0].Server | Should -Be 'WFE1'
        $rows[0].Target | Should -Be 'NPP-min'
        $rows[0].Detail | Should -Be 'Notepad++ is 8.5.1, under the minimum 8.6.0. It fixes a bug.'
        $rows[0].Recommendation | Should -Match 'Update Notepad\+\+ on this server to 8\.6\.0 or later'
        $rows[0].Recommendation | Should -Match 'See https://example.com/min\.'
        $rows[0].Recommendation | Should -Match 'SPSWeather never installs an update'
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'is a failure for a Critical minimum and a warning for a Warning one' {
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum -Id 'W' -Minimum '8.6.0' -Severity 'Warning'), (New-AppMinimum -Id 'C' -Minimum '8.6.1' -Severity 'Critical'))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.5.1')))
        ($rows | Where-Object { $_.Target -eq 'W' }).IsInfo | Should -BeTrue
        ($rows | Where-Object { $_.Target -eq 'C' }).IsInfo | Should -BeFalse
    }

    It 'says that it is fine, as Verified, from the minimum up, and the minimum itself is fine (<Version>)' -ForEach @(
        @{ Version = '8.6.0' }, @{ Version = '8.6.0.0' }, @{ Version = '8.6.1' }, @{ Version = '9.0' }
    ) {
        $rows = Invoke-Judge -Baseline $script:minimumOnly -Facts (New-AppFact -Programs @((New-Program 'Notepad++' $Version)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Product | Should -Be 'Notepad++'
        $rows[0].Detail | Should -Be "version $Version is at least the minimum 8.6.0 (baseline of 2026-12-09)"
        $rows[0].Recommendation | Should -BeNullOrEmpty
    }

    It 'judges the highest version of the entries, by version and not by text' {
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum -Minimum '8.10.0'))) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.10.1'), (New-Program 'Notepad++ (old)' '8.9.0')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
    }

    It 'gives the servers that have the same statement one Verified row, and each server that is under its minimum its own row' {
        $facts = @((New-AppFact -Server 'WFE1' -Programs @((New-Program 'Notepad++' '8.6.9'))), (New-AppFact -Server 'WFE2' -Programs @((New-Program 'Notepad++' '8.6.9'))), (New-AppFact -Server 'APP1' -Programs @((New-Program 'Notepad++' '8.1.0'))))
        $rows = Invoke-Judge -Baseline $script:minimumOnly -Facts $facts
        $rows.Count | Should -Be 2
        ($rows | Where-Object { $_.Check -eq 'Verified' }).Server | Should -Be 'WFE1, WFE2'
        ($rows | Where-Object { $_.Check -eq 'BelowMinimum' }).Server | Should -Be 'APP1'
    }

    It 'does not judge the minimum, and does not say that it is fine, when BelowMinimum is turned off' {
        $rows = Invoke-Judge -Baseline $script:minimumOnly -Config (Get-Config @{ Disabled = @('BelowMinimum') }) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '1.0')))
        $rows.Count | Should -Be 0
    }
}

Describe 'Get-SPSVersionBaselineRow: a check that is turned off' {
    BeforeAll { $script:both = New-AppBaseline -Minimums @((New-AppMinimum)) -Advisories @((New-AppAdvisory)) }

    It 'says nothing of a minimum, not even that it is met, when BelowMinimum is turned off, and still judges the CVE' {
        $config = Get-Config @{ Disabled = @('BelowMinimum') }
        $fine = Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))
        $fine.Count | Should -Be 1
        $fine[0].Detail | Should -Not -Match 'minimum'
        $fine[0].Detail | Should -Match 'has the fix for NPP-2026-1'
        $old = Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.1.0')))
        @($old | ForEach-Object { $_.Check }) | Should -Be @('AdvisoryNotFixed')
    }

    It 'says nothing of a CVE, not even that it is fixed, when AdvisoryNotFixed is turned off, and still judges the minimum' {
        $config = Get-Config @{ Disabled = @('AdvisoryNotFixed') }
        $fine = Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))
        $fine.Count | Should -Be 1
        $fine[0].Detail | Should -Not -Match 'NPP-2026-1'
        $fine[0].Detail | Should -Match 'at least the minimum 8.6.0'
        $old = Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.1.0')))
        @($old | ForEach-Object { $_.Check }) | Should -Be @('BelowMinimum')
    }

    It 'says nothing at all, not even NotChecked, when both checks are turned off: nothing is judged, so nothing was not checked' {
        $config = Get-Config @{ Disabled = @('BelowMinimum', 'AdvisoryNotFixed') }
        (Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -State 'Unreadable')).Count | Should -Be 0
        (Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))).Count | Should -Be 0
    }

    It 'still says NotChecked when only one of the two checks is turned off, since the other one is not done' {
        $config = Get-Config @{ Disabled = @('BelowMinimum') }
        $rows = Invoke-Judge -Baseline $script:both -Config $config -Facts (New-AppFact -State 'Unreadable')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
    }
}

Describe 'Get-SPSVersionBaselineRow: what belongs to another product, and what is not usable' {
    It 'judges an application only with its own minimums and CVE, never with those of another product or application' {
        $other = New-App -Key 'Ssms' -Name 'SQL Server Management Studio' -Pattern '^SQL Server Management Studio'
        $dotNet = [PSCustomObject]@{ Id = 'CVE-DOTNET'; Title = ''; Severity = 'Critical'; Published = [datetime]'2026-12-08'; Product = 'DotNetFramework'; File = 'System.Web.dll'; Fixed = [ordered]@{ '4.8' = '4.8.9999.0' }; Kb = [ordered]@{}; Source = '' }
        $baseline = New-AppBaseline -Products @((New-App), $other) -Minimums @((New-AppMinimum), (New-AppMinimum -Id 'SSMS-min' -Product 'Ssms' -Minimum '99.0')) -Advisories @((New-AppAdvisory), (New-AppAdvisory -Id 'SSMS-CVE' -Product 'Ssms' -Fixed ([ordered]@{ '20' = '20.9.0.0' })), $dotNet)
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Be 'version 8.9.0 is at least the minimum 8.6.0; version 8.9.0 has the fix for NPP-2026-1 (baseline of 2026-12-09)'
    }

    It 'does not say that a CVE is fixed, or report it, when its fixed version is not a version: nothing is claimed for it' {
        $broken = New-AppAdvisory -Fixed ([ordered]@{ All = 'soon' })
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Advisories @($broken)) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))
        $rows.Count | Should -Be 0
    }

    It 'does not fail on a declared application that has no key' {
        $noKey = [PSCustomObject]@{ Name = 'No key'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^Notepad' } }
        $baseline = New-AppBaseline -Products @($noKey, (New-App)) -Minimums @((New-AppMinimum))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0'))) -All
        @($rows | Where-Object { $_.Product -eq 'Notepad++' }).Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: the CVE that a version of an application fixes' {
    It 'reports a version under the fixed version of All, as the CVE of the baseline, with its severity' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.6.9')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'AdvisoryNotFixed'
        $rows[0].Target | Should -Be 'NPP-2026-1'
        $rows[0].Product | Should -Be 'Notepad++'
        $rows[0].IsInfo | Should -BeFalse
        $rows[0].Detail | Should -Be 'NPP-2026-1 (Critical): A flaw. Notepad++ 8.6.9 is under the version that fixes it, 8.7.0.'
        $rows[0].Recommendation | Should -Match 'Update Notepad\+\+ on this server to 8\.7\.0 or later\. See https://example.com/cve\.'
    }

    It 'is a warning below Critical, once the severity is judged' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory -Severity 'Important'))
        $rows = Invoke-Judge -Baseline $baseline -Config (Get-Config @{ MinSeverity = 'Important' }) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.6.9')))
        $rows.Count | Should -Be 1
        $rows[0].IsInfo | Should -BeTrue
    }

    It 'does not report, and does not say fixed, a CVE below the lowest severity that is judged' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory -Severity 'Important'))
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.6.9')))).Count | Should -Be 0
    }

    It 'says that the fix is there, as Verified, from the fixed version up, the fixed version itself included (<Version>)' -ForEach @(
        @{ Version = '8.7.0' }, @{ Version = '8.7.0.0' }, @{ Version = '8.7.1' }, @{ Version = '9.0' }
    ) {
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Advisories @((New-AppAdvisory))) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' $Version)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Detail | Should -Be "version $Version has the fix for NPP-2026-1 (baseline of 2026-12-09)"
    }

    It 'judges a version on the fixed version of its own major version, and never as a raw number across the lines (<Version>)' -ForEach @(
        @{ Version = '20.1.0'; Check = 'AdvisoryNotFixed'; Fixed = '20.2.30.0' }
        @{ Version = '20.2.30.0'; Check = 'Verified'; Fixed = '' }
        @{ Version = '19.5.0'; Check = 'Verified'; Fixed = '' }
        @{ Version = '19.4.9'; Check = 'AdvisoryNotFixed'; Fixed = '19.5.0.0' }
    ) {
        $baseline = New-AppBaseline -Products @((New-App -Key 'Ssms' -Name 'SQL Server Management Studio' -Pattern '^SQL Server Management Studio')) -Advisories @((New-AppAdvisory -Product 'Ssms' -Fixed ([ordered]@{ '20' = '20.2.30.0'; '19' = '19.5.0.0' })))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'SQL Server Management Studio' $Version)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be $Check
        $rows[0].Product | Should -Be 'SQL Server Management Studio'
        if ($Fixed) { $rows[0].Detail | Should -Match ([regex]::Escape("the version that fixes it, $Fixed.")) }
    }

    It 'prefers the fixed version of the major version to All, and uses All for the others' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory -Fixed ([ordered]@{ '8' = '8.9.0'; All = '7.0.0' })))
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.8.0')))).Check | Should -Be 'AdvisoryNotFixed'
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '7.1.0')))).Check | Should -Be 'Verified'
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '6.9.0')))).Check | Should -Be 'AdvisoryNotFixed'
    }

    It 'says NotInBaseline, with the CVE as target, and says nothing fixed, when the major version is not listed and there is no All' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory -Fixed ([ordered]@{ '8' = '8.7.0' })))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '7.9.5')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotInBaseline'
        $rows[0].Target | Should -Be 'NPP-2026-1'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Detail | Should -Match 'gives no fixed version for the line 7 of Notepad\+\+ \(version 7\.9\.5\), so this update is not judged for it'
        $rows[0].Recommendation | Should -Match 'Add the line 7, or All, to Fixed of the entry NPP-2026-1'
    }

    It 'does not judge the CVE, and does not say that it is fine, when AdvisoryNotFixed is turned off' {
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Advisories @((New-AppAdvisory))) -Config (Get-Config @{ Disabled = @('AdvisoryNotFixed') }) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '1.0')))
        $rows.Count | Should -Be 0
    }

    It 'says the minimum and the CVE that are fine in one Verified row of the application' {
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum)) -Advisories @((New-AppAdvisory))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.7.0')))
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Be 'version 8.7.0 is at least the minimum 8.6.0; version 8.7.0 has the fix for NPP-2026-1 (baseline of 2026-12-09)'
    }

    It 'judges each CVE of the application apart' {
        $baseline = New-AppBaseline -Advisories @((New-AppAdvisory -Id 'A' -Fixed ([ordered]@{ All = '8.7.0' })), (New-AppAdvisory -Id 'B' -Fixed ([ordered]@{ All = '8.5.0' })))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.6.0')))
        ($rows | Where-Object { $_.Check -eq 'AdvisoryNotFixed' }).Target | Should -Be 'A'
        ($rows | Where-Object { $_.Check -eq 'Verified' }).Detail | Should -Match 'has the fix for B'
    }
}

Describe 'Get-SPSVersionBaselineRow: an application that could not be read' {
    It 'gives a NotChecked row, never a clean result, when the list of the programs could not be read (<State>)' -ForEach @(
        @{ State = 'Unreadable' }, @{ State = 'NotRead' }
    ) {
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum)) -Advisories @((New-AppAdvisory))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -State $State)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Product | Should -Be 'Notepad++'
        $rows[0].Server | Should -Be 'WFE1'
        $rows[0].IsInfo | Should -BeTrue
        $rows[0].Detail | Should -Be 'Notepad++ on this server could not be read (the list of the programs of this server could not be read): the check was not done.'
        $rows[0].Recommendation | Should -Match 'This is not a finding about the server'
    }

    It 'gives a NotChecked row when the entries of the application have no version that is a version (<Name>)' -ForEach @(
        @{ Name = 'none'; Version = '' }
        @{ Name = 'not a version'; Version = 'beta' }
    ) {
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum))) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' $Version)))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'could not be read \(no entry of the application has a version'
    }

    It 'gives one NotChecked row for the application, not one for each minimum and CVE' {
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum -Id 'A'), (New-AppMinimum -Id 'B')) -Advisories @((New-AppAdvisory -Id 'X'), (New-AppAdvisory -Id 'Y'))
        (Invoke-Judge -Baseline $baseline -Facts (New-AppFact -State 'Unreadable')).Count | Should -Be 1
    }

    It 'says NotChecked on a server whose list could not be read, and the verdict on the others' {
        $facts = @((New-AppFact -Server 'WFE1' -State 'Unreadable'), (New-AppFact -Server 'WFE2' -Programs @((New-Program 'Notepad++' '8.9.0'))))
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum))) -Facts $facts
        ($rows | Where-Object { $_.Check -eq 'NotChecked' }).Server | Should -Be 'WFE1'
        ($rows | Where-Object { $_.Check -eq 'Verified' }).Server | Should -Be 'WFE2'
    }

    It 'cannot be turned off, and is not hidden by an exception' {
        $config = Get-Config @{ Disabled = @('NotChecked', 'BaselineStale'); Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Notepad++' }) }
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum))) -Config $config -Facts (New-AppFact -State 'Unreadable')
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
    }

    It 'says what is wrong with a pattern that takes too long, as NotChecked, and judges the other applications' {
        $baseline = New-AppBaseline -Products @((New-App -Key 'Evil' -Name 'Evil' -Pattern '^(a+)+$'), (New-App)) -Minimums @((New-AppMinimum -Product 'Evil'), (New-AppMinimum))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program (('a' * 60) + '!') '1.0'), (New-Program 'Notepad++' '8.9.0'))) -All
        ($rows | Where-Object { $_.Product -eq 'Evil' }).Check | Should -Be 'NotChecked'
        ($rows | Where-Object { $_.Product -eq 'Evil' }).Detail | Should -Match 'took more than a second'
        ($rows | Where-Object { $_.Product -eq 'Notepad++' }).Check | Should -Be 'Verified'
    }

    It 'says NotChecked for a product whose detection is not valid, and does not fail' {
        $broken = [PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++' }
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Products @($broken) -Minimums @((New-AppMinimum))) -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0')))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'the DisplayName pattern of the product is not valid'
    }

    It 'keeps what could not be read on a server that failed to be read as one row about the versions, with no row for the applications' {
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum))) -Facts (New-AppFact -Error 'cannot reach') -All
        @($rows | Where-Object { $script:names -contains $_.Product }).Count | Should -Be 0
        @($rows | Where-Object { $_.Product -eq 'Versions' -and $_.Check -eq 'NotChecked' }).Count | Should -Be 1
    }
}

Describe 'Get-SPSVersionBaselineRow: the exceptions and several applications' {
    It 'hides the row of an application that an exception names by its Name, and says nothing fixed about it' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Notepad++'; Reason = 'pinned' }) }
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Minimums @((New-AppMinimum))) -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.1.0')))
        $rows.Count | Should -Be 0
    }

    It 'hides the row of an application that an exception names by its key, with the check and the target of the minimum, and not the others' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'NotepadPlusPlus'; Target = 'A' }) }
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum -Id 'A' -Minimum '8.6.0'), (New-AppMinimum -Id 'B' -Minimum '8.6.1'))
        $rows = Invoke-Judge -Baseline $baseline -Config $config -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.1.0')))
        $rows.Count | Should -Be 1
        $rows[0].Target | Should -Be 'B'
    }

    It 'hides a CVE for one server only when the exception names the server' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'AdvisoryNotFixed'; Product = 'Notepad++'; Server = 'WFE1' }) }
        $facts = @((New-AppFact -Server 'WFE1' -Programs @((New-Program 'Notepad++' '8.1.0'))), (New-AppFact -Server 'WFE2' -Programs @((New-Program 'Notepad++' '8.1.0'))))
        $rows = Invoke-Judge -Baseline (New-AppBaseline -Advisories @((New-AppAdvisory))) -Config $config -Facts $facts
        $rows.Count | Should -Be 1
        $rows[0].Server | Should -Be 'WFE2'
    }

    It 'does not hide the same check of another application' {
        $config = Get-Config @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Notepad++' }) }
        $baseline = New-AppBaseline -Products @((New-App), (New-App -Key 'Ssms' -Name 'SQL Server Management Studio' -Pattern '^SQL Server Management Studio')) -Minimums @((New-AppMinimum), (New-AppMinimum -Id 'SSMS-min' -Product 'Ssms' -Minimum '20.0'))
        $facts = @((New-AppFact -Programs @((New-Program 'Notepad++' '1.0'), (New-Program 'SQL Server Management Studio' '19.1'))))
        $rows = Invoke-Judge -Baseline $baseline -Config $config -Facts $facts
        $rows.Count | Should -Be 1
        $rows[0].Product | Should -Be 'SQL Server Management Studio'
    }

    It 'judges several applications on the same server apart, each under its own name, with the same columns' {
        $baseline = New-AppBaseline -Products @((New-App), (New-App -Key 'Ssms' -Name 'SQL Server Management Studio' -Pattern '^SQL Server Management Studio')) -Minimums @((New-AppMinimum), (New-AppMinimum -Id 'SSMS-min' -Product 'Ssms' -Minimum '20.0'))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0'), (New-Program 'SQL Server Management Studio' '19.1')))
        $rows.Count | Should -Be 2
        ($rows | Where-Object { $_.Product -eq 'Notepad++' }).Check | Should -Be 'Verified'
        ($rows | Where-Object { $_.Product -eq 'SQL Server Management Studio' }).Check | Should -Be 'BelowMinimum'
        foreach ($row in $rows) { @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Product', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo') }
    }

    It 'sorts a failure first, then what has a recommendation, then what is fine' {
        $baseline = New-AppBaseline -Products @((New-App), (New-App -Key 'Ssms' -Name 'SQL Server Management Studio' -Pattern '^SQL Server Management Studio')) -Minimums @((New-AppMinimum), (New-AppMinimum -Id 'SSMS-min' -Product 'Ssms' -Minimum '20.0')) -Advisories @((New-AppAdvisory))
        $rows = Invoke-Judge -Baseline $baseline -Facts (New-AppFact -Programs @((New-Program 'Notepad++' '8.6.9'), (New-Program 'SQL Server Management Studio' '21.0')))
        @($rows | ForEach-Object { $_.Check }) | Should -Be @('AdvisoryNotFixed', 'Verified', 'Verified')
    }

    It 'leaves the Workflow Manager client alone, and judges it as before on the same server' {
        $baseline = New-AppBaseline -Minimums @((New-AppMinimum), [PSCustomObject]@{ Id = 'WFM'; Product = 'WorkflowManagerClient'; Minimum = '16.0.19127.20336'; Kb = '5002799'; Severity = 'Warning'; Reason = ''; Source = '' })
        $fact = New-AppFact -Programs @((New-Program 'Notepad++' '8.9.0'))
        $fact.WorkflowManagerClient = '16.0.1.0'; $fact.WorkflowManagerClientState = 'Installed'
        $rows = Invoke-Judge -Baseline $baseline -Facts $fact -All
        ($rows | Where-Object { $_.Product -eq 'Workflow Manager client' }).Check | Should -Be 'BelowMinimum'
        ($rows | Where-Object { $_.Product -eq 'Notepad++' }).Check | Should -Be 'Verified'
    }
}
