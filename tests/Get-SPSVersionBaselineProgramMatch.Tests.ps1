# Tests of the match of an application of the version baseline in the list of the programs of a server (#176): Get-SPSVersionBaselineProgramMatch is pure.
# What it must get right: the programs whose name matches, the highest version of their entries (by version and not by text, on four components), Absent for
# a list that was read and holds no such program, and Unreadable, never Absent or fine, for a list that could not be read, a pattern that is not valid or
# takes too long, and entries that have no version that is a version.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-App { param([string]$Pattern = '^Notepad\+\+') [PSCustomObject]@{ Key = 'NotepadPlusPlus'; Name = 'Notepad++'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = $Pattern } } }
    function script:New-Program { param([string]$Name, [string]$Version) [PSCustomObject]@{ Name = $Name; Version = $Version } }
    function script:New-ServerFact { param($Programs = @(), [string]$State = 'Read') [PSCustomObject]@{ Server = 'WFE1'; ProgramsState = $State; Programs = @($Programs) } }
    function script:Find-Program {
        param($Product = (New-App), $Fact)
        InModuleScope SPSWeather.Common -Parameters @{ P = $Product; F = $Fact } { param($P, $F) Get-SPSVersionBaselineProgramMatch -Product $P -Fact $F }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSVersionBaselineProgramMatch: Installed' {
    It 'gives the version of the program whose name matches, and not the one of another program' {
        $found = Find-Program -Fact (New-ServerFact -Programs @((New-Program 'Microsoft Edge' '120.0.1'), (New-Program 'Notepad++ (64-bit x64)' '8.6.9')))
        $found.State | Should -Be 'Installed'
        $found.Version | Should -Be '8.6.9'
        $found.Reason | Should -BeNullOrEmpty
    }

    It 'takes the highest version of the entries, by version and not by text, whatever their order (<Name>)' -ForEach @(
        @{ Name = 'text order would say 8.9'; Versions = @('8.9.0', '8.10.0'); Expected = '8.10.0' }
        @{ Name = 'the same, reversed'; Versions = @('8.10.0', '8.9.0'); Expected = '8.10.0' }
        @{ Name = 'four components against three'; Versions = @('8.6.9.1', '8.6.9'); Expected = '8.6.9.1' }
        @{ Name = 'the same version with three and four components'; Versions = @('8.6.9', '8.6.9.0'); Expected = '8.6.9' }
        @{ Name = 'two components'; Versions = @('8.6', '8.5.9'); Expected = '8.6' }
    ) {
        $programs = @($Versions | ForEach-Object -Process { New-Program 'Notepad++' $_ })
        (Find-Program -Fact (New-ServerFact -Programs $programs)).Version | Should -Be $Expected
    }

    It 'ignores an entry that has no version or a version that is not a version when another has one' {
        $found = Find-Program -Fact (New-ServerFact -Programs @((New-Program 'Notepad++' ''), (New-Program 'Notepad++' 'beta'), (New-Program 'Notepad++' '8.5.1')))
        $found.State | Should -Be 'Installed'
        $found.Version | Should -Be '8.5.1'
    }

    It 'matches the beginning of the name without regard to case, and never the middle of it' {
        (Find-Program -Fact (New-ServerFact -Programs @((New-Program 'NOTEPAD++' '8.1.0')))).State | Should -Be 'Installed'
        (Find-Program -Fact (New-ServerFact -Programs @((New-Program 'My Notepad++ plugin' '8.1.0')))).State | Should -Be 'Absent'
    }

    It 'gives the version as the program wrote it, trimmed' {
        (Find-Program -Fact (New-ServerFact -Programs @((New-Program 'Notepad++' ' 8.6.9 ')))).Version | Should -Be '8.6.9'
    }

    It 'matches by the pattern of the product, whatever the key (<Pattern>)' -ForEach @(
        @{ Pattern = '^SQL Server Management Studio'; Name = 'SQL Server Management Studio 20'; State = 'Installed' }
        @{ Pattern = '^SQL Server Management Studio$'; Name = 'SQL Server Management Studio 20'; State = 'Absent' }
        @{ Pattern = '^Visual Studio Code'; Name = 'Microsoft Visual Studio Code'; State = 'Absent' }
        @{ Pattern = '^(Microsoft )?Visual Studio Code'; Name = 'Microsoft Visual Studio Code (User)'; State = 'Installed' }
    ) {
        (Find-Program -Product (New-App -Pattern $Pattern) -Fact (New-ServerFact -Programs @((New-Program $Name '1.2.3')))).State | Should -Be $State
    }
}

Describe 'Get-SPSVersionBaselineProgramMatch: Absent' {
    It 'says Absent for a list that was read and holds no such program, and for an empty list (<Name>)' -ForEach @(
        @{ Name = 'other programs'; Programs = @([PSCustomObject]@{ Name = 'Microsoft Edge'; Version = '1.0' }) }
        @{ Name = 'an empty list'; Programs = @() }
    ) {
        $found = Find-Program -Fact (New-ServerFact -Programs $Programs)
        $found.State | Should -Be 'Absent'
        $found.Version | Should -BeNullOrEmpty
    }

    It 'does not fail on a null program or a program with no name' {
        $found = Find-Program -Fact ([PSCustomObject]@{ ProgramsState = 'Read'; Programs = @($null, [PSCustomObject]@{ Version = '1.0' }, (New-Program 'Notepad++' '8.1.0')) })
        $found.State | Should -Be 'Installed'
    }
}

Describe 'Get-SPSVersionBaselineProgramMatch: Unreadable' {
    It 'says Unreadable, and why, when the list was not read (<Name>)' -ForEach @(
        @{ Name = 'a state of Unreadable'; Fact = [PSCustomObject]@{ ProgramsState = 'Unreadable'; Programs = @() } }
        @{ Name = 'a state of NotRead'; Fact = [PSCustomObject]@{ ProgramsState = 'NotRead'; Programs = @() } }
        @{ Name = 'no state at all'; Fact = [PSCustomObject]@{ Programs = @() } }
        @{ Name = 'no fact'; Fact = $null }
    ) {
        $found = Find-Program -Fact $Fact
        $found.State | Should -Be 'Unreadable'
        $found.Reason | Should -Match 'the list of the programs of this server could not be read'
    }

    It 'says Unreadable, and not Absent, when the programs are in the fact but the state is not Read' {
        (Find-Program -Fact (New-ServerFact -State 'Unreadable' -Programs @((New-Program 'Notepad++' '8.1.0')))).State | Should -Be 'Unreadable'
    }

    It 'says Unreadable when no entry has a version, and when none has one that is a version (<Name>)' -ForEach @(
        @{ Name = 'none has a version'; Versions = @('', ''); Match = 'no entry of the application has a version$' }
        @{ Name = 'none is a version'; Versions = @('beta', ''); Match = 'no entry of the application has a version that is a version' }
        @{ Name = 'one version that is only a number'; Versions = @('8'); Match = 'a version that is a version' }
    ) {
        $found = Find-Program -Fact (New-ServerFact -Programs @($Versions | ForEach-Object -Process { New-Program 'Notepad++' $_ }))
        $found.State | Should -Be 'Unreadable'
        $found.Version | Should -BeNullOrEmpty
        $found.Reason | Should -Match $Match
    }

    It 'says Unreadable when the pattern is not valid, is empty or is missing (<Name>)' -ForEach @(
        @{ Name = 'not valid'; Product = [PSCustomObject]@{ Key = 'A'; Name = 'A'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '^(Notepad' } } }
        @{ Name = 'empty'; Product = [PSCustomObject]@{ Key = 'A'; Name = 'A'; Detect = [PSCustomObject]@{ Type = 'UninstallEntry'; DisplayName = '' } } }
        @{ Name = 'no detection'; Product = [PSCustomObject]@{ Key = 'A'; Name = 'A' } }
        @{ Name = 'no product'; Product = $null }
    ) {
        $found = Find-Program -Product $Product -Fact (New-ServerFact -Programs @((New-Program 'Notepad++' '8.1.0')))
        $found.State | Should -Be 'Unreadable'
        $found.Reason | Should -Match 'the DisplayName pattern of the product is not valid'
    }

    It 'says Unreadable, and does not stop the run, when the pattern takes more than a second to match' {
        $started = Get-Date
        $found = Find-Program -Product (New-App -Pattern '^(a+)+$') -Fact (New-ServerFact -Programs @((New-Program (('a' * 60) + '!') '1.0')))
        $found.State | Should -Be 'Unreadable'
        $found.Reason | Should -Match 'took more than a second'
        ((Get-Date) - $started).TotalSeconds | Should -BeLessThan 10
    }
}
