# Behavioural tests for the judgement of the Kerberos SPN check (#156): Get-SPSKerberosSpnRow (private, pure). The facts are the ones that
# the readers hand over: what SharePoint holds (Fact: the web applications with the account of their application pool and, for each zone,
# whether Kerberos applies and the host names it serves; the accounts of the farm) and what the directory says (Directory: who holds each
# SPN that SharePoint serves, the SPNs of the accounts of the farm, who holds the ones that SharePoint does not serve). The names are
# neutral. An account is the same one by its SID when both sides have one, else by its name.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    $script:sidPool = 'S-1-5-21-1111111111-2222222222-3333333333-1101'
    $script:sidOther = 'S-1-5-21-1111111111-2222222222-3333333333-1202'
    $script:sidFarm = 'S-1-5-21-1111111111-2222222222-3333333333-1103'

    function script:New-Zone {
        param([string]$Zone = 'Default', [bool]$Kerberos = $true, $Names = @('portal.contoso.com'))
        [PSCustomObject]@{ Zone = $Zone; Kerberos = $Kerberos; Names = @($Names) }
    }
    function script:New-WebApp {
        param([string]$Name = 'Intranet', [string]$Account = 'CONTOSO\svcpool', $Zones = $null)
        if ($null -eq $Zones) { $Zones = @((New-Zone)) }
        [PSCustomObject]@{ Name = $Name; Account = $Account; Zones = @($Zones) }
    }
    function script:New-Fact {
        param($WebApplications = $null, $FarmAccounts = $null, [string]$Error = '')
        if ($null -eq $WebApplications) { $WebApplications = @((New-WebApp)) }
        if ($null -eq $FarmAccounts) { $FarmAccounts = @('CONTOSO\svcpool', 'CONTOSO\svcfarm') }
        [PSCustomObject]@{ Farm = 'CONTENT'; WebApplications = @($WebApplications); FarmAccounts = @($FarmAccounts); Error = $Error }
    }
    function script:New-Holder {
        param([string]$Sam = 'svcpool', [string]$Domain = 'contoso.com', [string]$Sid = $script:sidPool, [string]$Class = 'user')
        [PSCustomObject]@{ Sam = $Sam; Domain = $Domain; Sid = $Sid; Class = $Class }
    }
    function script:New-Entry {
        param([string]$Spn = 'HTTP/portal.contoso.com', $Holders = $null, [string]$Error = '')
        if ($null -eq $Holders) { $Holders = @((New-Holder)) }
        [PSCustomObject]@{ Spn = $Spn; Holders = @($Holders); Error = $Error }
    }
    function script:New-DirAccount {
        param([string]$Account = 'CONTOSO\svcpool', [string]$Sid = $script:sidPool, [bool]$Found = $true, $Spns = @(), [string]$Error = '')
        [PSCustomObject]@{ Account = $Account; Sid = $Sid; Found = $Found; Spns = @($Spns); Error = $Error }
    }
    function script:New-Other {
        param([string]$Spn = 'MSSQLSvc/sql1.contoso.com:1433', $Owners = @('CONTOSO\svcfarm'), $Holders = $null, [string]$Error = '')
        if ($null -eq $Holders) { $Holders = @((New-Holder -Sam 'svcfarm' -Sid $script:sidFarm), (New-Holder -Sam 'svcsql' -Sid $script:sidOther)) }
        [PSCustomObject]@{ Spn = $Spn; Owners = @($Owners); Holders = @($Holders); Error = $Error }
    }
    function script:New-Dir {
        param($Spn = $null, $Accounts = $null, $Others = @(), [bool]$Truncated = $false, [string]$Error = '', [int]$Queries = 3)
        if ($null -eq $Spn) { $Spn = @((New-Entry)) }
        if ($null -eq $Accounts) { $Accounts = @((New-DirAccount), (New-DirAccount -Account 'CONTOSO\svcfarm' -Sid $script:sidFarm)) }
        [PSCustomObject]@{ Spn = @($Spn); Accounts = @($Accounts); Others = @($Others); Queries = $Queries; Truncated = $Truncated; Error = $Error }
    }
    function script:Get-Setting { param($Config = @{}) Get-SPSWeatherKerberosSpnSetting -Config $Config }
    function script:Get-Rows {
        param($Fact = (New-Fact), $Directory = (New-Dir), $Setting = $null)
        if ($null -eq $Setting) { $Setting = Get-Setting }
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'CONTENT'; Setting = $Setting; Fact = $Fact; Directory = $Directory } } {
            param($A)
            @(Get-SPSKerberosSpnRow @A)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    # The rows without the verified ones, for the tests of what a check finds
    function script:Get-Findings {
        param($Fact = (New-Fact), $Directory = (New-Dir), $Setting = $null)
        $list = @((Get-Rows -Fact $Fact -Directory $Directory -Setting $Setting) | Where-Object -FilterScript { $_.Check -ne 'Verified' })
        , $list
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    $script:columns = @('Farm', 'WebApplication', 'Spn', 'Check', 'Account', 'Detail', 'Recommendation', 'IsInfo')
    $script:holders = @((New-Holder), (New-Holder -Sam 'svcother' -Sid $script:sidOther))
    $script:everything = @{ Fact = (New-Fact -WebApplications @((New-WebApp -Name 'Intranet' -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com', 'c.contoso.com', 'd.contoso.com')))))); Directory = (New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @()), (New-Entry -Spn 'HTTP/b.contoso.com' -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther))), (New-Entry -Spn 'HTTP/c.contoso.com' -Holders $script:holders), (New-Entry -Spn 'HTTP/d.contoso.com')) -Others @((New-Other))) }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSKerberosSpnRow: nothing differs' {
    It 'gives no finding, and one verified row, when the name is registered on the account of the application pool, and on no other' {
        (Get-Findings).Count | Should -Be 0
        $rows = Get-Rows
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
    }

    It 'gives no row for a farm whose zones do not use Kerberos, whatever the directory says' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Kerberos $false))))
        (Get-Rows -Fact $fact -Directory (New-Dir -Spn @((New-Entry -Holders @())))).Count | Should -Be 0
    }

    It 'gives no row for a web application with no zone, or a zone with no name' {
        (Get-Rows -Fact (New-Fact -WebApplications @((New-WebApp -Zones @())))).Count | Should -Be 0
        (Get-Rows -Fact (New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @())))))).Count | Should -Be 0
    }

    It 'says nothing for a farm with no Kerberos zone, even when the directory could not be read' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Kerberos $false))))
        (Get-Rows -Fact $fact -Directory $null).Count | Should -Be 0
        (Get-Rows -Fact $fact -Directory (New-Dir -Spn @() -Accounts @() -Error 'the global catalog does not answer')).Count | Should -Be 0
    }

    It 'gives no row for a farm with no web application, a fact with an error, or no fact, and never throws (<Name>)' -ForEach @(
        @{ Name = 'no web application'; Fact = [PSCustomObject]@{ WebApplications = @(); FarmAccounts = @(); Error = '' } }
        @{ Name = 'an error'; Fact = [PSCustomObject]@{ WebApplications = @([PSCustomObject]@{ Name = 'x'; Account = 'a\b'; Zones = @() }); FarmAccounts = @(); Error = 'the farm is not reachable' } }
        @{ Name = 'null'; Fact = $null }
        @{ Name = 'an empty object'; Fact = [PSCustomObject]@{} }
    ) {
        { Get-Rows -Fact $Fact } | Should -Not -Throw
        (Get-Rows -Fact $Fact).Count | Should -Be 0
    }

    It 'never throws on malformed zones, holders or entries (<Name>)' -ForEach @(
        @{ Name = 'a zone that is null'; Fact = [PSCustomObject]@{ WebApplications = @([PSCustomObject]@{ Name = 'x'; Account = 'CONTOSO\a'; Zones = @($null) }); FarmAccounts = @(); Error = '' }; Directory = $null }
        @{ Name = 'null holders'; Fact = $null; Directory = [PSCustomObject]@{ Spn = @([PSCustomObject]@{ Spn = 'HTTP/portal.contoso.com'; Holders = $null; Error = '' }, $null); Accounts = @($null); Others = @($null); Truncated = $false; Error = '' } }
    ) {
        { Get-Rows -Fact $(if ($null -ne $Fact) { $Fact } else { New-Fact }) -Directory $Directory } | Should -Not -Throw
    }
}

Describe 'Get-SPSKerberosSpnRow: SpnMissing' {
    It 'is a warning when the name that a web application serves is registered on no account' {
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @())))
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'SpnMissing'
        $row.Farm | Should -Be 'CONTENT'
        $row.WebApplication | Should -Be 'Intranet'
        $row.Spn | Should -Be 'HTTP/portal.contoso.com'
        $row.Account | Should -Be 'CONTOSO\svcpool'
        $row.IsInfo | Should -BeTrue
        Get-Severity -Row $row | Should -Be 'warn'
        $row.Detail | Should -Match 'HTTP/portal\.contoso\.com'
        $row.Detail | Should -Match 'Default'
        $row.Recommendation | Should -Match 'setspn -S HTTP/portal\.contoso\.com "CONTOSO\\svcpool"'
        $row.Recommendation | Should -Match 'NTLM'
    }

    It 'has the columns of the section, in the same order for every row' {
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @())))
        @($rows[0].PSObject.Properties.Name) | Should -Be $columns
    }
}

Describe 'Get-SPSKerberosSpnRow: SpnOnOtherAccount' {
    It 'is a failure when the name is registered on another account only, and names it' {
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther)))))
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'SpnOnOtherAccount'
        $row.IsInfo | Should -BeFalse
        Get-Severity -Row $row | Should -Be 'fail'
        $row.WebApplication | Should -Be 'Intranet'
        $row.Account | Should -Be 'CONTOSO\svcpool'
        $row.Detail | Should -Match 'svcother'
        $row.Detail | Should -Match 'contoso\.com'
        $row.Recommendation | Should -Match 'setspn -D HTTP/portal\.contoso\.com "contoso\.com\\svcother"'
        $row.Recommendation | Should -Match 'setspn -S HTTP/portal\.contoso\.com "CONTOSO\\svcpool"'
    }

    It 'names every account that holds it' {
        $holders = @((New-Holder -Sam 'svcother' -Sid $script:sidOther), (New-Holder -Sam 'wfe9$' -Sid 'S-1-5-21-1111111111-2222222222-3333333333-1303' -Class 'computer'))
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders $holders)))
        $rows[0].Check | Should -Be 'SpnOnOtherAccount'
        $rows[0].Detail | Should -Match 'svcother'
        $rows[0].Detail | Should -Match 'wfe9\$'
    }

    It 'does not take an account of the same name in another domain for the account of the pool (<Name>)' -ForEach @(
        @{ Name = 'the SID differs'; Sam = 'svcpool'; Sid = 'S-1-5-21-9999999999-8888888888-7777777777-1101' }
    ) {
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam $Sam -Domain 'fabrikam.com' -Sid $Sid)))))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'SpnOnOtherAccount'
        $rows[0].Detail | Should -Match 'svcpool \(fabrikam\.com\)'
    }

    It 'gives the removal command with the domain of the account and quotes, and none for an account whose domain it does not know' {
        $known = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'svcother' -Domain 'fabrikam.com' -Sid $script:sidOther)))))
        $known[0].Recommendation | Should -Match 'setspn -D HTTP/portal\.contoso\.com "fabrikam\.com\\svcother"'
        $unknown = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'svcother' -Domain '' -Sid $script:sidOther)))))
        $unknown[0].Check | Should -Be 'SpnOnOtherAccount'
        $unknown[0].Recommendation | Should -Not -Match 'setspn -D'
        $unknown[0].Recommendation | Should -Match 'setspn -Q HTTP/portal\.contoso\.com'
        $noName = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam '' -Domain 'contoso.com' -Sid $script:sidOther), (New-Holder)))))
        $noName[0].Check | Should -Be 'SpnDuplicate'
        $noName[0].Recommendation | Should -Not -Match 'setspn -D'
        $noName[0].Recommendation | Should -Match 'setspn -Q'
    }
}

Describe 'Get-SPSKerberosSpnRow: SpnDuplicate' {
    It 'is a failure when the name is registered on the account of the pool and on another one, and names the other' {
        $holders = @((New-Holder), (New-Holder -Sam 'svcother' -Sid $script:sidOther))
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders $holders)))
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'SpnDuplicate'
        $row.IsInfo | Should -BeFalse
        Get-Severity -Row $row | Should -Be 'fail'
        $row.Account | Should -Be 'CONTOSO\svcpool'
        $row.Detail | Should -Match 'svcother'
        $row.Recommendation | Should -Match 'setspn -D HTTP/portal\.contoso\.com "contoso\.com\\svcother"'
        $row.Recommendation | Should -Match 'setspn -X'
        $row.Recommendation | Should -Not -Match 'setspn -D HTTP/portal\.contoso\.com "[^"]*svcpool"'
    }
}

Describe 'Get-SPSKerberosSpnRow: which account is the same one' {
    It 'tells the account by its SID when both sides have one, even if its name changed' {
        $holder = New-Holder -Sam 'svcpool-renamed' -Sid $script:sidPool
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @($holder))))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
    }

    It 'does not guess when a side has no SID, whatever the names, and says what it could not tell (<Name>)' -ForEach @(
        @{ Name = 'the holder, with the same name'; HolderSid = ''; HolderSam = 'svcpool'; AccountSid = 'S-1-5-21-1111111111-2222222222-3333333333-1101'; Where = 'holder' }
        @{ Name = 'the holder, with another name'; HolderSid = ''; HolderSam = 'svcother'; AccountSid = 'S-1-5-21-1111111111-2222222222-3333333333-1101'; Where = 'holder' }
        @{ Name = 'the account of the pool'; HolderSid = 'S-1-5-21-1111111111-2222222222-3333333333-1101'; HolderSam = 'svcpool'; AccountSid = ''; Where = 'account' }
        @{ Name = 'both'; HolderSid = ''; HolderSam = 'svcpool'; AccountSid = ''; Where = 'account' }
    ) {
        $dir = New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam $HolderSam -Sid $HolderSid)))) -Accounts @((New-DirAccount -Sid $AccountSid))
        $rows = Get-Rows -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'SID'
        $rows[0].Detail | Should -Not -Match 'setspn'
        $rows[0].WebApplication | Should -Be $(if ($Where -eq 'account') { 'Intranet' } else { '' })
    }

    It 'does not guess either when the SID of the account of the pool is not known at all, because the directory never gave the account' {
        $dir = New-Dir -Accounts @((New-DirAccount -Account 'CONTOSO\svcfarm' -Sid $script:sidFarm))
        $rows = Get-Rows -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'no SID is known for the account CONTOSO\\svcpool'
    }


    It 'counts an account that the directory gave twice once' {
        $once = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder), (New-Holder)))))
        $once.Count | Should -Be 1
        $once[0].Check | Should -Be 'Verified'
        (Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther), (New-Holder -Sam 'svcother' -Sid $script:sidOther)))))).Detail | Should -Not -Match 'svcother \(contoso\.com\), svcother'
    }

    It 'finds a managed service account by its name with the dollar sign' {
        $fact = New-Fact -WebApplications @((New-WebApp -Account 'CONTOSO\gmsa-pool$'))
        $dir = New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'gmsa-pool$' -Sid 'S-1-5-21-1-2-3-4001' -Class 'msDS-GroupManagedServiceAccount')))) -Accounts @((New-DirAccount -Account 'CONTOSO\gmsa-pool$' -Sid 'S-1-5-21-1-2-3-4001'))
        $rows = Get-Rows -Fact $fact -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
        $rows[0].Account | Should -Be 'CONTOSO\gmsa-pool$'
    }

    It 'matches the SPN of the directory to the name whatever the case on either side' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('Portal.CONTOSO.com')))))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir -Spn @((New-Entry -Spn 'http/PORTAL.contoso.com' -Holders @())))
        $rows.Count | Should -Be 1
        $rows[0].Spn | Should -BeExactly 'HTTP/portal.contoso.com'
        $rows[0].Check | Should -Be 'SpnMissing'
    }
}

Describe 'Get-SPSKerberosSpnRow: the names that a web application serves' {
    It 'asks for the Kerberos zones only, and says which zones serve the name' {
        $zones = @((New-Zone -Zone 'Default' -Names @('portal.contoso.com')), (New-Zone -Zone 'Intranet' -Names @('portal.contoso.com', 'intra.contoso.com')), (New-Zone -Zone 'Extranet' -Kerberos $false -Names @('ext.contoso.com')))
        $fact = New-Fact -WebApplications @((New-WebApp -Zones $zones))
        $dir = New-Dir -Spn @((New-Entry -Holders @()), (New-Entry -Spn 'HTTP/intra.contoso.com' -Holders @()), (New-Entry -Spn 'HTTP/ext.contoso.com' -Holders @()))
        $rows = Get-Rows -Fact $fact -Directory $dir
        @($rows | ForEach-Object -Process { $_.Spn } | Sort-Object) | Should -Be @('HTTP/intra.contoso.com', 'HTTP/portal.contoso.com')
        ($rows | Where-Object -FilterScript { $_.Spn -eq 'HTTP/portal.contoso.com' }).Detail | Should -Match 'Default, Intranet'
        ($rows | Where-Object -FilterScript { $_.Spn -eq 'HTTP/intra.contoso.com' }).Detail | Should -Not -Match 'Default'
    }

    It 'gives one row for a name in two zones of the same web application, and one for each web application' {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Intranet' -Zones @((New-Zone -Zone 'Default'), (New-Zone -Zone 'Intranet'))), (New-WebApp -Name 'Portal' -Account 'CONTOSO\svcpool' -Zones @((New-Zone -Zone 'Default'))))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir -Spn @((New-Entry -Holders @())))
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.WebApplication } | Sort-Object) | Should -Be @('Intranet', 'Portal')
    }

    It 'judges each web application against its own application pool account' {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Intranet' -Account 'CONTOSO\svcpool' -Zones @((New-Zone -Names @('portal.contoso.com')))), (New-WebApp -Name 'Extranet' -Account 'CONTOSO\svcother' -Zones @((New-Zone -Names @('ext.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry), (New-Entry -Spn 'HTTP/ext.contoso.com' -Holders @((New-Holder)))) -Accounts @((New-DirAccount), (New-DirAccount -Account 'CONTOSO\svcother' -Sid $script:sidOther))
        $rows = Get-Findings -Fact $fact -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'Extranet'
        $rows[0].Check | Should -Be 'SpnOnOtherAccount'
        $rows[0].Account | Should -Be 'CONTOSO\svcother'
        $verified = @((Get-Rows -Fact $fact -Directory $dir) | Where-Object -FilterScript { $_.Check -eq 'Verified' })
        $verified.Count | Should -Be 1
        $verified[0].WebApplication | Should -Be 'Intranet'
    }
}

Describe 'Get-SPSKerberosSpnRow: SpnDuplicateUnused' {
    It 'is information, with no recommendation, when an SPN of an account of the farm that SharePoint does not serve is held by another account too' {
        $rows = Get-Findings -Directory (New-Dir -Others @((New-Other)))
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'SpnDuplicateUnused'
        $row.IsInfo | Should -BeTrue
        $row.Recommendation | Should -Be ''
        Get-Severity -Row $row | Should -Be 'ok'
        $row.WebApplication | Should -Be ''
        $row.Spn | Should -Be 'MSSQLSvc/sql1.contoso.com:1433'
        $row.Account | Should -Be 'CONTOSO\svcfarm'
        $row.Detail | Should -Match 'svcsql'
        $row.Detail | Should -Match 'does not serve'
    }

    It 'tells an account of another domain with the same name from the account of the farm by their SIDs' {
        $other = New-Other -Owners @('CONTOSO\svcfarm') -Holders @((New-Holder -Sam 'svcfarm' -Sid $script:sidFarm), (New-Holder -Sam 'svcfarm' -Domain 'fabrikam.com' -Sid $script:sidOther))
        $rows = Get-Findings -Directory (New-Dir -Others @($other))
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match 'also registered on svcfarm \(fabrikam\.com\)'
    }

    It 'says nothing when only the account of the farm holds it' {
        $other = New-Other -Holders @((New-Holder -Sam 'svcfarm' -Sid $script:sidFarm))
        (Get-Findings -Directory (New-Dir -Others @($other))).Count | Should -Be 0
    }

    It 'says nothing about an SPN that SharePoint serves: it is judged as one' {
        $other = New-Other -Spn 'HTTP/portal.contoso.com'
        (Get-Findings -Directory (New-Dir -Others @($other))).Count | Should -Be 0
        $rows = Get-Rows -Directory (New-Dir -Others @($other))
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'Verified'
    }

    It 'reports it when two accounts of the farm hold it' {
        $other = New-Other -Owners @('CONTOSO\svcfarm', 'CONTOSO\svcpool') -Holders @((New-Holder -Sam 'svcfarm' -Sid $script:sidFarm), (New-Holder))
        $rows = Get-Findings -Directory (New-Dir -Others @($other))
        $rows.Count | Should -Be 1
        $rows[0].Account | Should -Be 'CONTOSO\svcfarm, CONTOSO\svcpool'
    }

    It 'is left out when the directory could not answer for that SPN, and says so with the rest that was not checked' {
        $rows = Get-Findings -Directory (New-Dir -Others @((New-Other -Holders @() -Error 'the query timed out')))
        @($rows | Where-Object -FilterScript { $_.Check -eq 'SpnDuplicateUnused' }).Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'MSSQLSvc/sql1\.contoso\.com:1433'
        $rows[0].Detail | Should -Match 'timed out'
    }
}

Describe 'Get-SPSKerberosSpnRow: NotChecked' {
    It 'says that the SPNs of an account of the farm could not be read, with the account and the reason, and keeps the other rows' {
        $accounts = @((New-DirAccount), (New-DirAccount -Account 'CONTOSO\svcfarm' -Sid '' -Found $false -Error 'the query timed out'))
        $rows = Get-Rows -Directory (New-Dir -Spn @((New-Entry -Holders @())) -Accounts $accounts)
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('NotChecked', 'SpnMissing')
        $notChecked = $rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }
        $notChecked.WebApplication | Should -Be ''
        $notChecked.Detail | Should -Match 'CONTOSO\\svcfarm'
        $notChecked.Detail | Should -Match 'timed out'
        $notChecked.Recommendation | Should -Not -Be ''
        Get-Severity -Row $notChecked | Should -Be 'warn'
    }

    It 'says it too when an account of the farm is not in the directory, and not twice for the account of a web application that is said already' {
        $accounts = @((New-DirAccount), (New-DirAccount -Account 'CONTOSO\svcfarm' -Sid '' -Found $false))
        $rows = Get-Findings -Directory (New-Dir -Accounts $accounts)
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match 'CONTOSO\\svcfarm'
        $rows[0].Detail | Should -Match 'not found'
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Intranet'))
        $gone = @((New-DirAccount -Found $false -Sid ''), (New-DirAccount -Account 'CONTOSO\svcfarm' -Sid $script:sidFarm))
        $perApp = Get-Rows -Fact $fact -Directory (New-Dir -Accounts $gone)
        $perApp.Count | Should -Be 1
        $perApp[0].WebApplication | Should -Be 'Intranet'
    }

    It 'gives the reason that the directory gave when the account of a web application could not be identified' {
        $accounts = @((New-DirAccount -Found $false -Sid '' -Error 'the account CONTOSO\svcpool could not be identified: it is held twice'))
        $rows = Get-Rows -Directory (New-Dir -Accounts $accounts)
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'Intranet'
        $rows[0].Detail | Should -Match 'could not be identified'
    }

    It 'is the only row, a warning and never a failure, when the directory could not be read at all' {
        $rows = Get-Rows -Directory (New-Dir -Spn @() -Accounts @() -Error 'the global catalog does not answer')
        $rows.Count | Should -Be 1
        $row = $rows[0]
        $row.Check | Should -Be 'NotChecked'
        $row.IsInfo | Should -BeTrue
        Get-Severity -Row $row | Should -Be 'warn'
        $row.Detail | Should -Match 'global catalog does not answer'
        $row.Detail | Should -Match 'not checked'
        $row.Recommendation | Should -Not -Be ''
        $row.WebApplication | Should -Be ''
        $row.Spn | Should -Be ''
    }

    It 'is said when there is no answer from the directory at all' {
        $rows = Get-Rows -Directory $null
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'no answer'
    }

    It 'says what was not checked when the queries stopped at the limit, and keeps the rows of what was' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com', 'c.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @())) -Truncated $true -Queries 12
        $rows = Get-Rows -Fact $fact -Directory $dir -Setting (Get-Setting -Config @{ KerberosSpn = @{ MaxQueries = 12 } })
        $missing = @($rows | Where-Object -FilterScript { $_.Check -eq 'SpnMissing' })
        $missing.Count | Should -Be 1
        $missing[0].Spn | Should -Be 'HTTP/a.contoso.com'
        $notChecked = @($rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' })
        $notChecked.Count | Should -Be 1
        $notChecked[0].Detail | Should -Match 'HTTP/b\.contoso\.com'
        $notChecked[0].Detail | Should -Match 'HTTP/c\.contoso\.com'
        $notChecked[0].Detail | Should -Match '12 queries'
        $notChecked[0].Recommendation | Should -Match 'KerberosSpn\.MaxQueries'
        Get-Severity -Row $notChecked[0] | Should -Be 'warn'
    }

    It 'says what was not checked when the directory could not answer for a name, with the reason' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @() -Error 'the query timed out'), (New-Entry -Spn 'HTTP/b.contoso.com' -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther))))
        $rows = Get-Rows -Fact $fact -Directory $dir
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('NotChecked', 'SpnOnOtherAccount')
        $notChecked = $rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }
        $notChecked.Detail | Should -Match 'HTTP/a\.contoso\.com'
        $notChecked.Detail | Should -Match 'timed out'
        $notChecked.Detail | Should -Not -Match 'HTTP/b\.contoso\.com'
    }

    It 'says that some SPNs were not checked when the queries stopped, even if every name that SharePoint serves was checked' {
        $rows = Get-Findings -Directory (New-Dir -Truncated $true)
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].Detail | Should -Match 'Some SPNs were not checked'
        $rows[0].Detail | Should -Match '12 queries|200 queries'
    }

    It 'counts the names that it does not list from the sixth' {
        $names = @(1..6 | ForEach-Object -Process { "n$_.contoso.com" })
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names $names))))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir -Spn @() -Truncated $true)
        $rows[0].Detail | Should -Match 'and 1 more'
        $rows[0].Detail | Should -Not -Match 'HTTP/n6\.contoso\.com'
    }

    It 'gives at most two of the reasons that the directory gave' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com', 'c.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @() -Error 'reason one'), (New-Entry -Spn 'HTTP/b.contoso.com' -Holders @() -Error 'reason two'), (New-Entry -Spn 'HTTP/c.contoso.com' -Holders @() -Error 'reason three'))
        $detail = (Get-Rows -Fact $fact -Directory $dir)[0].Detail
        $detail | Should -Match 'reason one'
        $detail | Should -Match 'reason two'
        $detail | Should -Not -Match 'reason three'
    }

    It 'never hides NotChecked, even with a setting that did not come from the resolver and turns it off or excepts it' {
        $setting = [PSCustomObject]@{ Checks = @('SpnMissing'); Disabled = @('NotChecked'); Exceptions = @([PSCustomObject]@{ Check = 'NotChecked'; Spn = ''; WebApplication = 'Local'; Reason = '' }); MaxQueries = 200 }
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Local' -Account 'svclocal'))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir) -Setting $setting
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].WebApplication | Should -Be 'Local'
        (Get-Rows -Fact $fact -Directory (New-Dir -Spn @() -Accounts @() -Error 'down') -Setting $setting).Count | Should -Be 1
    }

    It 'lists at most five names, and counts the others' {
        $names = @(1..8 | ForEach-Object -Process { "n$_.contoso.com" })
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names $names))))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir -Spn @() -Truncated $true)
        $rows.Count | Should -Be 1
        $rows[0].Detail | Should -Match 'and 3 more'
        $rows[0].Detail | Should -Match 'HTTP/n1\.contoso\.com'
        $rows[0].Detail | Should -Not -Match 'HTTP/n6\.contoso\.com'
    }

    It 'does not judge a web application whose account is not a domain account, and says so for it only (<Account>)' -ForEach @(
        @{ Account = 'NT AUTHORITY\NETWORK SERVICE' }
        @{ Account = 'svcpool' }
        @{ Account = '' }
    ) {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Local' -Account $Account), (New-WebApp -Name 'Intranet' -Zones @((New-Zone -Names @('portal.contoso.com')))))
        $rows = Get-Rows -Fact $fact -Directory (New-Dir -Spn @((New-Entry -Holders @())))
        $rows.Count | Should -Be 2
        $local = $rows | Where-Object -FilterScript { $_.WebApplication -eq 'Local' }
        $local.Check | Should -Be 'NotChecked'
        $local.Detail | Should -Match 'not a domain account'
        $local.Spn | Should -Be ''
        ($rows | Where-Object -FilterScript { $_.WebApplication -eq 'Intranet' }).Check | Should -Be 'SpnMissing'
    }

    It 'does not judge a web application whose account is not in the directory, and says so for it only' {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'Intranet'))
        $dir = New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther)))) -Accounts @((New-DirAccount -Found $false -Sid ''))
        $rows = Get-Rows -Fact $fact -Directory $dir
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
        $rows[0].WebApplication | Should -Be 'Intranet'
        $rows[0].Detail | Should -Match 'svcpool'
        $rows[0].Detail | Should -Match 'not found'
    }

    It 'cannot be turned off, not even by Disabled with every check in it' {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Disabled = @('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate', 'SpnDuplicateUnused', 'NotChecked') } }
        $rows = Get-Rows -Directory (New-Dir -Spn @() -Accounts @() -Error 'down') -Setting $setting
        $rows.Count | Should -Be 1
        $rows[0].Check | Should -Be 'NotChecked'
    }
}

Describe 'Get-SPSKerberosSpnRow: the configuration' {
    It 'gives the four findings, and the verified name, when nothing is turned off' {
        $rows = Get-Rows -Fact $everything.Fact -Directory $everything.Directory
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('SpnDuplicate', 'SpnDuplicateUnused', 'SpnMissing', 'SpnOnOtherAccount', 'Verified')
    }

    It 'leaves out a check that is turned off (<Check>)' -ForEach @(
        @{ Check = 'SpnMissing'; Count = 3 }, @{ Check = 'SpnOnOtherAccount'; Count = 3 }, @{ Check = 'SpnDuplicate'; Count = 3 }, @{ Check = 'SpnDuplicateUnused'; Count = 4 }
    ) {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Disabled = @($Check) } }
        $rows = Get-Rows -Fact $everything.Fact -Directory $everything.Directory -Setting $setting
        @($rows | Where-Object -FilterScript { $_.Check -eq $Check }).Count | Should -Be 0
        $rows.Count | Should -Be $Count
    }

    It 'drops the rows that an exception matches (<Name>)' -ForEach @(
        @{ Name = 'by SPN, with the check'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/a.contoso.com' }; Dropped = @('SpnMissing') }
        @{ Name = 'by SPN, whatever the case and the prefix'; Exception = @{ Check = 'SpnMissing'; Spn = 'A.CONTOSO.com' }; Dropped = @('SpnMissing') }
        @{ Name = 'by web application, whatever the case'; Exception = @{ Check = 'SpnDuplicate'; WebApplication = 'INTRANET' }; Dropped = @('SpnDuplicate') }
        @{ Name = 'by both parts'; Exception = @{ Check = 'SpnOnOtherAccount'; Spn = 'HTTP/b.contoso.com'; WebApplication = 'Intranet' }; Dropped = @('SpnOnOtherAccount') }
        @{ Name = 'an SPN that SharePoint does not serve'; Exception = @{ Check = 'SpnDuplicateUnused'; Spn = 'MSSQLSvc/sql1.contoso.com:1433' }; Dropped = @('SpnDuplicateUnused') }
    ) {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Exceptions = @($Exception) } }
        $rows = Get-Rows -Fact $everything.Fact -Directory $everything.Directory -Setting $setting
        $rows.Count | Should -Be 4
        @($rows | Where-Object -FilterScript { $Dropped -contains $_.Check }).Count | Should -Be 0
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 1
    }

    It 'keeps a row that the exception does not match (<Name>)' -ForEach @(
        @{ Name = 'another check'; Exception = @{ Check = 'SpnDuplicate'; Spn = 'HTTP/a.contoso.com' } }
        @{ Name = 'another SPN'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/zzz.contoso.com' } }
        @{ Name = 'another web application'; Exception = @{ Check = 'SpnMissing'; WebApplication = 'Other' } }
        @{ Name = 'a part that does not match among two'; Exception = @{ Check = 'SpnMissing'; Spn = 'HTTP/a.contoso.com'; WebApplication = 'Other' } }
    ) {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Exceptions = @($Exception) } }
        (Get-Rows -Fact $everything.Fact -Directory $everything.Directory -Setting $setting).Count | Should -Be 5
    }
}

Describe 'Get-SPSKerberosSpnRow: the order' {
    It 'sorts the failures first, then the warnings, then the fine rows, by check, web application and SPN' {
        $rows = Get-Rows -Fact $everything.Fact -Directory $everything.Directory
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('SpnDuplicate', 'SpnOnOtherAccount', 'SpnMissing', 'SpnDuplicateUnused', 'Verified')
    }
}

Describe 'Get-SPSKerberosSpnRow: Verified' {
    BeforeAll {
        $script:twoZonesTwoApps = New-Fact -WebApplications @(
            (New-WebApp -Name 'Portal' -Zones @((New-Zone -Zone 'Default' -Names @('portal.contoso.com', 'www.contoso.com')), (New-Zone -Zone 'Intranet' -Names @('portal.contoso.com')))),
            (New-WebApp -Name 'Extranet' -Account 'CONTOSO\svcother' -Zones @((New-Zone -Zone 'Default' -Names @('ext.contoso.com')))))
        $script:twoZonesDir = New-Dir -Spn @((New-Entry), (New-Entry -Spn 'HTTP/www.contoso.com'), (New-Entry -Spn 'HTTP/ext.contoso.com' -Holders @((New-Holder -Sam 'svcother' -Sid $script:sidOther)))) -Accounts @((New-DirAccount), (New-DirAccount -Account 'CONTOSO\svcother' -Sid $script:sidOther))
    }

    It 'says in one line what was checked and found fine, in the columns of the section' {
        $rows = Get-Rows -Fact (New-Fact -WebApplications @((New-WebApp -Name 'Portal')))
        $rows.Count | Should -Be 1
        $row = $rows[0]
        @($row.PSObject.Properties.Name) | Should -Be $columns
        $row.Farm | Should -Be 'CONTENT'
        $row.WebApplication | Should -Be 'Portal'
        $row.Spn | Should -Be 'HTTP/portal.contoso.com'
        $row.Check | Should -Be 'Verified'
        $row.Account | Should -Be 'CONTOSO\svcpool'
        $row.Recommendation | Should -BeExactly ''
        $row.IsInfo | Should -BeTrue
        $row.Detail | Should -BeExactly "HTTP/portal.contoso.com is registered on CONTOSO\svcpool, the application pool account of the web application 'Portal' (zone Default), and on no other account."
        $row.Detail | Should -Not -Match '[\r\n]'
    }

    It 'counts as OK for the dashboard' {
        Get-Severity -Row (Get-Rows)[0] | Should -Be 'ok'
    }

    It 'gives one row for each web application and name, whatever the number of zones that serve it' {
        $rows = Get-Rows -Fact $twoZonesTwoApps -Directory $twoZonesDir
        $rows.Count | Should -Be 3
        @($rows | ForEach-Object -Process { $_.Check } | Select-Object -Unique) | Should -Be @('Verified')
        @($rows | ForEach-Object -Process { "$($_.WebApplication)|$($_.Spn)" } | Sort-Object) | Should -Be @('Extranet|HTTP/ext.contoso.com', 'Portal|HTTP/portal.contoso.com', 'Portal|HTTP/www.contoso.com')
        ($rows | Where-Object -FilterScript { $_.Spn -eq 'HTTP/portal.contoso.com' }).Detail | Should -Match 'zone Default, Intranet'
        ($rows | Where-Object -FilterScript { $_.WebApplication -eq 'Extranet' }).Account | Should -Be 'CONTOSO\svcother'
        @($rows | ForEach-Object -Process { "$($_.Check)|$($_.WebApplication)|$($_.Spn)" } | Select-Object -Unique).Count | Should -Be 3
    }

    It 'gives one row for the same name in two web applications' {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'One'), (New-WebApp -Name 'Two'))
        $rows = Get-Rows -Fact $fact
        $rows.Count | Should -Be 2
        @($rows | ForEach-Object -Process { $_.WebApplication } | Sort-Object) | Should -Be @('One', 'Two')
    }

    It 'is not given for a name that has a finding (<Check>), and the other names keep theirs' -ForEach @(
        @{ Check = 'SpnMissing'; Holders = { @() } }
        @{ Check = 'SpnOnOtherAccount'; Holders = { @((New-Holder -Sam 'svcother' -Sid $script:sidOther)) } }
        @{ Check = 'SpnDuplicate'; Holders = { @((New-Holder), (New-Holder -Sam 'svcother' -Sid $script:sidOther)) } }
    ) {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @(& $Holders)), (New-Entry -Spn 'HTTP/b.contoso.com'))
        $rows = Get-Rows -Fact $fact -Directory $dir
        $rows.Count | Should -Be 2
        @($rows | Where-Object -FilterScript { $_.Spn -eq 'HTTP/a.contoso.com' }).Check | Should -Be $Check
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Spn | Should -Be 'HTTP/b.contoso.com'
    }

    It 'is not given for what was not checked (<Name>)' -ForEach @(
        @{ Name = 'an application pool that is not a domain account'; Fact = { New-Fact -WebApplications @((New-WebApp -Account 'NT AUTHORITY\NETWORK SERVICE')) }; Directory = { (New-Dir) } }
        @{ Name = 'an account that is not in the directory'; Fact = { New-Fact }; Directory = { (New-Dir -Accounts @((New-DirAccount -Found $false -Sid ''))) } }
        @{ Name = 'an account with no SID'; Fact = { New-Fact }; Directory = { (New-Dir -Accounts @((New-DirAccount -Sid ''))) } }
        @{ Name = 'an SPN that the directory could not answer for'; Fact = { New-Fact }; Directory = { (New-Dir -Spn @((New-Entry -Holders @() -Error 'the query timed out'))) } }
        @{ Name = 'a holder with no SID'; Fact = { New-Fact }; Directory = { (New-Dir -Spn @((New-Entry -Holders @((New-Holder -Sid ''))))) } }
        @{ Name = 'a name that the directory did not return'; Fact = { New-Fact }; Directory = { (New-Dir -Spn @()) } }
        @{ Name = 'a directory that could not be read'; Fact = { New-Fact }; Directory = { (New-Dir -Spn @() -Accounts @() -Error 'down') } }
        @{ Name = 'no answer from the directory'; Fact = { New-Fact }; Directory = { $null } }
    ) {
        $rows = Get-Rows -Fact (& $Fact) -Directory (& $Directory)
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 0
        @($rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Count | Should -BeGreaterThan 0
    }

    It 'is only given for the names that were checked when the web application has other names that were not' {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @() -Error 'the query timed out'), (New-Entry -Spn 'HTTP/b.contoso.com'))
        $rows = Get-Rows -Fact $fact -Directory $dir
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Spn | Should -Be 'HTTP/b.contoso.com'
        @($rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }).Detail | Should -Match 'HTTP/a\.contoso\.com'
    }

    It 'is not given when <Check> is turned off, and not either when the two others are on' -ForEach @(
        @{ Check = 'SpnMissing' }, @{ Check = 'SpnOnOtherAccount' }, @{ Check = 'SpnDuplicate' }
    ) {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Disabled = @($Check) } }
        (Get-Rows -Setting $setting).Count | Should -Be 0
        (Get-Rows -Fact $twoZonesTwoApps -Directory $twoZonesDir -Setting $setting).Count | Should -Be 0
    }

    It 'is given when only SpnDuplicateUnused is turned off' {
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Disabled = @('SpnDuplicateUnused') } }
        @(Get-Rows -Setting $setting).Check | Should -Be @('Verified')
    }

    It 'is given only for the names whose three checks are on when the setting does not come from the resolver' {
        $setting = [PSCustomObject]@{ Checks = @('SpnMissing'); Disabled = @('SpnMissing', 'SpnOnOtherAccount', 'SpnDuplicate'); Exceptions = @(); MaxQueries = 200 }
        (Get-Rows -Setting $setting).Count | Should -Be 0
    }

    It 'is not given for a name whose finding an exception drops, and the exception does not drop another name (<Check>)' -ForEach @(
        @{ Check = 'SpnMissing'; Holders = { @() } }
        @{ Check = 'SpnOnOtherAccount'; Holders = { @((New-Holder -Sam 'svcother' -Sid $script:sidOther)) } }
        @{ Check = 'SpnDuplicate'; Holders = { @((New-Holder), (New-Holder -Sam 'svcother' -Sid $script:sidOther)) } }
    ) {
        $fact = New-Fact -WebApplications @((New-WebApp -Zones @((New-Zone -Names @('a.contoso.com', 'b.contoso.com')))))
        $dir = New-Dir -Spn @((New-Entry -Spn 'HTTP/a.contoso.com' -Holders @(& $Holders)), (New-Entry -Spn 'HTTP/b.contoso.com'))
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = $Check; Spn = 'HTTP/a.contoso.com' }) } }
        $rows = Get-Rows -Fact $fact -Directory $dir -Setting $setting
        @($rows | Where-Object -FilterScript { $_.Spn -eq 'HTTP/a.contoso.com' }).Count | Should -Be 0
        $rows.Count | Should -Be 1
        $rows[0].Spn | Should -Be 'HTTP/b.contoso.com'
        $rows[0].Check | Should -Be 'Verified'
    }

    It 'is not given for the web application that an exception on it drops, and is for the other one' {
        $fact = New-Fact -WebApplications @((New-WebApp -Name 'One'), (New-WebApp -Name 'Two'))
        $dir = New-Dir -Spn @((New-Entry -Holders @()))
        $setting = Get-Setting -Config @{ KerberosSpn = @{ Exceptions = @(@{ Check = 'SpnMissing'; WebApplication = 'One' }) } }
        $rows = Get-Rows -Fact $fact -Directory $dir -Setting $setting
        $rows.Count | Should -Be 1
        $rows[0].WebApplication | Should -Be 'Two'
        $rows[0].Check | Should -Be 'SpnMissing'
    }

    It 'keeps the information rows about the SPNs that SharePoint does not serve as they are' {
        $rows = Get-Rows -Directory (New-Dir -Others @((New-Other)))
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('SpnDuplicateUnused', 'Verified')
    }

    It 'comes last, after the failures, the warnings and the information with a recommendation or not' {
        $rows = Get-Rows -Fact $everything.Fact -Directory $everything.Directory
        @($rows | ForEach-Object -Process { $_.Check })[-1] | Should -Be 'Verified'
        $order = @($rows | ForEach-Object -Process { (Get-Severity -Row $_) })
        $order | Should -Be @('fail', 'fail', 'warn', 'ok', 'ok')
    }

    It 'never throws, whatever the zones and the directory give' {
        { Get-Rows -Fact $twoZonesTwoApps -Directory $null } | Should -Not -Throw
        { Get-Rows -Fact $twoZonesTwoApps -Directory (New-Dir -Spn @($null) -Accounts @($null) -Others @($null)) } | Should -Not -Throw
    }
}
