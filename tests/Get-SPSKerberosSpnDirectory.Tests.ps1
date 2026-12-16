# Tests of the directory read of the Kerberos SPN check (#156): Get-SPSKerberosSpnDirectory. The remote session is mocked: the script block
# runs here. The directory is faked by a shim of New-Object, which is how the block builds every .NET object it needs (DirectoryEntry,
# DirectorySearcher, NTAccount, SecurityIdentifier): the filter that the block builds is parsed and answered from a list of fake objects.
# Invoke-Command does not throw for an error of the remote side (#154): the reader says so in an Error and never hands back an empty read.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    $script:cred = [System.Management.Automation.PSCredential]::new('CONTOSO\svc', (ConvertTo-SecureString 'p' -AsPlainText -Force))

    function global:New-Object {
        [CmdletBinding()]
        param([Parameter(Position = 0)][string]$TypeName, [Parameter(Position = 1)][object[]]$ArgumentList, [hashtable]$Property)
        switch ($TypeName) {
            'System.DirectoryServices.DirectoryEntry' {
                $path = "$($ArgumentList[0])"
                [void]$global:DirTest.Entries.Add($path)
                $entry = Microsoft.PowerShell.Utility\New-Object -TypeName PSObject -Property @{ Path = $path }
                if ($path -eq 'LDAP://RootDSE') {
                    if ($global:DirTest.RootThrow) { throw 'The server is not operational' }
                    $entry | Add-Member -MemberType NoteProperty -Name Properties -Value @{ rootDomainNamingContext = @($global:DirTest.Root) }
                }
                $entry
            }
            'System.DirectoryServices.DirectorySearcher' {
                [void]$global:DirTest.SearchRoots.Add("$($ArgumentList[0].Path)")
                $searcher = Microsoft.PowerShell.Utility\New-Object -TypeName PSObject -Property @{ Filter = ''; ServerTimeLimit = $null; ClientTimeout = $null; SizeLimit = 0; PropertiesToLoad = $null }
                $searcher.PropertiesToLoad = Microsoft.PowerShell.Utility\New-Object -TypeName PSObject
                $searcher.PropertiesToLoad | Add-Member -MemberType ScriptMethod -Name AddRange -Value { param($names) }
                $searcher | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
                $searcher | Add-Member -MemberType ScriptMethod -Name FindAll -Value {
                    [void]$global:DirTest.Searches.Add("$($this.Filter)")
                    if ($null -ne $global:DirTest.FailWhen -and (& $global:DirTest.FailWhen "$($this.Filter)")) { throw 'The operation timed out' }
                    $found = New-Object -TypeName System.Collections.ArrayList
                    $unescape = { param($text) [regex]::Replace($text, '\\([0-9a-fA-F]{2})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) }) }
                    $filter = "$($this.Filter)"
                    foreach ($object in $global:DirTest.Objects) {
                        $hit = $false
                        if ($filter -match '^\(servicePrincipalName=(.*)\)$') { $value = & $unescape $Matches[1]; $hit = @($object.Spns | Where-Object -FilterScript { $_ -ieq $value }).Count -gt 0 }
                        elseif ($filter -match '^\(objectSid=(.*)\)$') { $hit = ($object.Sid -ieq $Matches[1]) }
                        elseif ($filter -match '^\(sAMAccountName=(.*)\)$') { $hit = ($object.Sam -ieq (& $unescape $Matches[1])) }
                        if ($hit) {
                            [void]$found.Add([PSCustomObject]@{ Properties = @{
                                        samaccountname       = @($object.Sam)
                                        distinguishedname    = @($object.Dn)
                                        objectclass          = @($object.Class)
                                        objectsid            = @(, [System.Text.Encoding]::UTF8.GetBytes($object.Sid))
                                        serviceprincipalname = @($object.Spns)
                                    }
                                })
                        }
                    }
                    Add-Member -InputObject $found -MemberType ScriptMethod -Name Dispose -Value { }
                    , $found
                }
                $searcher
            }
            'System.Security.Principal.NTAccount' {
                $name = "$($ArgumentList[0])"
                $account = Microsoft.PowerShell.Utility\New-Object -TypeName PSObject -Property @{ Name = $name }
                $account | Add-Member -MemberType ScriptMethod -Name Translate -Value {
                    param($type)
                    $sid = $global:DirTest.Sids[$this.Name]
                    if ($null -eq $sid) { throw 'Some or all identity references could not be translated.' }
                    [PSCustomObject]@{ Value = $sid }
                }
                $account
            }
            'System.Security.Principal.SecurityIdentifier' {
                [PSCustomObject]@{ Value = [System.Text.Encoding]::UTF8.GetString([byte[]]$ArgumentList[0]) }
            }
            default { Microsoft.PowerShell.Utility\New-Object @PSBoundParameters }
        }
    }

    $script:sidPool = 'S-1-5-21-1111111111-2222222222-3333333333-1101'
    $script:sidFarm = 'S-1-5-21-1111111111-2222222222-3333333333-1103'
    $script:sidOther = 'S-1-5-21-1111111111-2222222222-3333333333-1202'

    function script:New-Object-Directory {
        param([string]$Sam, [string]$Sid, [string]$Dn = $null, $Spns = @(), $Class = @('top', 'person', 'organizationalPerson', 'user'))
        if (-not $Dn) { $Dn = "CN=$Sam,CN=Users,DC=contoso,DC=com" }
        @{ Sam = $Sam; Sid = $Sid; Dn = $Dn; Spns = @($Spns); Class = $Class }
    }
    function script:Set-Directory {
        param($Objects = $null, $Sids = $null, [string]$Root = 'DC=contoso,DC=com', [switch]$RootThrow, [scriptblock]$FailWhen = $null)
        if ($null -eq $Objects) {
            $Objects = @(
                (New-Object-Directory -Sam 'svcpool' -Sid $script:sidPool -Spns @('HTTP/portal.contoso.com'))
                (New-Object-Directory -Sam 'svcfarm' -Sid $script:sidFarm)
                (New-Object-Directory -Sam 'svcother' -Sid $script:sidOther -Spns @('HTTP/portal.contoso.com', 'MSSQLSvc/sql1.contoso.com:1433')))
        }
        if ($null -eq $Sids) { $Sids = @{ 'CONTOSO\svcpool' = $script:sidPool; 'CONTOSO\svcfarm' = $script:sidFarm } }
        $global:DirTest = @{ Objects = @($Objects); Sids = $Sids; Root = $Root; RootThrow = [bool]$RootThrow; FailWhen = $FailWhen; Searches = (New-Object -TypeName System.Collections.ArrayList); Entries = (New-Object -TypeName System.Collections.ArrayList); SearchRoots = (New-Object -TypeName System.Collections.ArrayList) }
    }
    function script:Invoke-Directory {
        param([string[]]$Names = @('HTTP/portal.contoso.com'), [string[]]$Accounts = @('CONTOSO\svcpool', 'CONTOSO\svcfarm'), [int]$MaxQueries = 200, [int]$Seconds = 120)
        $global:DirArgs = @{ Names = $Names; Accounts = $Accounts; MaxQueries = $MaxQueries; Seconds = $Seconds }
        InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock $Arguments }
            Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name $global:DirArgs.Names -Account $global:DirArgs.Accounts -MaxQueries $global:DirArgs.MaxQueries -TimeBudgetSeconds $global:DirArgs.Seconds
        }
    }
}

AfterAll {
    Remove-Item -Path 'Function:\New-Object' -ErrorAction SilentlyContinue
    Remove-Variable -Name DirTest, DirArgs -Scope Global -ErrorAction SilentlyContinue
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSKerberosSpnDirectory: who holds the names that SharePoint serves' {
    It 'gives the accounts that hold each name, with their name, domain, SID and class' {
        Set-Directory
        $answer = Invoke-Directory
        $answer.Error | Should -Be ''
        @($answer.Spn).Count | Should -Be 1
        $entry = $answer.Spn[0]
        $entry.Spn | Should -Be 'HTTP/portal.contoso.com'
        $entry.Error | Should -Be ''
        @($entry.Holders).Count | Should -Be 2
        $pool = $entry.Holders | Where-Object -FilterScript { $_.Sam -eq 'svcpool' }
        $pool.Domain | Should -Be 'contoso.com'
        $pool.Sid | Should -Be $sidPool
        $pool.Class | Should -Be 'user'
    }

    It 'gives no holder for a name that nobody holds, and no error' {
        Set-Directory
        $entry = (Invoke-Directory -Names @('HTTP/nobody.contoso.com')).Spn[0]
        @($entry.Holders).Count | Should -Be 0
        $entry.Error | Should -Be ''
    }

    It 'takes the most specific class of the object, and the domain from the distinguished name, even with an escaped comma' {
        Set-Directory -Objects @((New-Object-Directory -Sam 'svc' -Sid $sidOther -Dn 'CN=Smith\,DC=bogus,OU=Service,DC=fabrikam,DC=com' -Spns @('HTTP/x.contoso.com') -Class @('top', 'msDS-GroupManagedServiceAccount')))
        $holder = (Invoke-Directory -Names @('HTTP/x.contoso.com') -Accounts @()).Spn[0].Holders[0]
        $holder.Domain | Should -Be 'fabrikam.com'
        $holder.Class | Should -Be 'msDS-GroupManagedServiceAccount'
    }

    It 'searches the whole global catalog, from the root of its namespace (the forest root domain, with no distinguished name), and not from a domain' {
        Set-Directory -Root 'DC=corp,DC=example'
        $null = Invoke-Directory
        $global:DirTest.SearchRoots.Count | Should -BeGreaterThan 0
        @($global:DirTest.SearchRoots | Select-Object -Unique) | Should -Be @('GC://corp.example')
        @($global:DirTest.Entries | Where-Object -FilterScript { $_ -match '^GC://[^/]+/' }).Count | Should -Be 0
    }

    It 'names the forest root domain by its DNS name, whatever the number of its parts' {
        Set-Directory -Root 'DC=example'
        $null = Invoke-Directory
        @($global:DirTest.SearchRoots | Select-Object -Unique) | Should -Be @('GC://example')
        Set-Directory -Root 'DC=emea,DC=corp,DC=example,DC=com'
        $null = Invoke-Directory
        @($global:DirTest.SearchRoots | Select-Object -Unique) | Should -Be @('GC://emea.corp.example.com')
    }

    It 'escapes what an LDAP filter does not allow in a name (<Name>)' -ForEach @(
        @{ Name = 'an asterisk'; Spn = 'HTTP/we*ird.contoso.com'; Expected = 'HTTP/we\2aird.contoso.com' }
        @{ Name = 'parentheses'; Spn = 'HTTP/a(b).contoso.com'; Expected = 'HTTP/a\28b\29.contoso.com' }
        @{ Name = 'a backslash'; Spn = 'HTTP/a\b.contoso.com'; Expected = 'HTTP/a\5cb.contoso.com' }
    ) {
        Set-Directory
        $null = Invoke-Directory -Names @($Spn) -Accounts @()
        $global:DirTest.Searches[0] | Should -Be "(servicePrincipalName=$Expected)"
    }
}

Describe 'Get-SPSKerberosSpnDirectory: the accounts of the farm' {
    It 'finds an account by its SID, and gives its SPNs' {
        Set-Directory
        $answer = Invoke-Directory -Names @()
        @($global:DirTest.Searches) | Should -Contain "(objectSid=$sidPool)"
        $pool = $answer.Accounts | Where-Object -FilterScript { $_.Account -eq 'CONTOSO\svcpool' }
        $pool.Found | Should -BeTrue
        $pool.Sid | Should -Be $sidPool
        @($pool.Spns) | Should -Be @('HTTP/portal.contoso.com')
        $pool.Error | Should -Be ''
    }

    It 'falls back to the name of the account when its SID cannot be found, and takes the SID of what it finds in its domain' {
        Set-Directory -Sids @{}
        $answer = Invoke-Directory -Names @() -Accounts @('CONTOSO\svcpool')
        @($global:DirTest.Searches) | Should -Contain '(sAMAccountName=svcpool)'
        $answer.Accounts[0].Found | Should -BeTrue
        $answer.Accounts[0].Sid | Should -Be $sidPool
        $answer.Accounts[0].Error | Should -Be ''
    }

    It 'picks the account of its own domain among accounts of the same name in several domains' {
        $objects = @(
            (New-Object-Directory -Sam 'svcpool' -Sid $sidOther -Dn 'CN=svcpool,CN=Users,DC=fabrikam,DC=com' -Spns @('HTTP/x.fabrikam.com'))
            (New-Object-Directory -Sam 'svcpool' -Sid $sidPool -Dn 'CN=svcpool,CN=Users,DC=contoso,DC=com' -Spns @('HTTP/portal.contoso.com')))
        Set-Directory -Objects $objects -Sids @{}
        $account = (Invoke-Directory -Names @() -Accounts @('CONTOSO\svcpool')).Accounts[0]
        $account.Found | Should -BeTrue
        $account.Sid | Should -Be $sidPool
        @($account.Spns) | Should -Be @('HTTP/portal.contoso.com')
    }

    It 'does not take the account of another domain for the one that it was asked for (<Name>)' -ForEach @(
        @{ Name = 'the only one is in another domain'; Domains = @('fabrikam') }
        @{ Name = 'two in the domain asked for, none to choose'; Domains = @('contoso', 'contoso') }
    ) {
        $objects = @($Domains | ForEach-Object -Begin { $n = 0 } -Process { $n++; New-Object-Directory -Sam 'svcpool' -Sid ("S-1-5-21-9-9-9-$n") -Dn "CN=svcpool$n,CN=Users,DC=$_,DC=com" -Spns @('HTTP/x.contoso.com') })
        Set-Directory -Objects $objects -Sids @{}
        $account = (Invoke-Directory -Names @() -Accounts @('CONTOSO\svcpool')).Accounts[0]
        $account.Found | Should -BeFalse
        $account.Sid | Should -Be ''
        @($account.Spns).Count | Should -Be 0
        $account.Error | Should -Match 'could not be identified'
        $account.Error | Should -Match 'svcpool'
    }

    It 'says that an account is not in the directory, with no SID' {
        Set-Directory -Objects @() -Sids @{}
        $account = (Invoke-Directory -Names @() -Accounts @('CONTOSO\ghost')).Accounts[0]
        $account.Found | Should -BeFalse
        $account.Sid | Should -Be ''
        @($account.Spns).Count | Should -Be 0
    }

    It 'asks who holds the SPNs of those accounts that SharePoint does not serve, once each, with the accounts that hold them' {
        $objects = @(
            (New-Object-Directory -Sam 'svcpool' -Sid $sidPool -Spns @('HTTP/portal.contoso.com', 'MSSQLSvc/sql1.contoso.com:1433'))
            (New-Object-Directory -Sam 'svcfarm' -Sid $sidFarm -Spns @('mssqlsvc/SQL1.contoso.com:1433', 'HTTP/other.contoso.com'))
            (New-Object-Directory -Sam 'svcother' -Sid $sidOther -Spns @('MSSQLSvc/sql1.contoso.com:1433')))
        Set-Directory -Objects $objects
        $answer = Invoke-Directory
        @($answer.Others | ForEach-Object -Process { $_.Spn } | Sort-Object) | Should -Be @('HTTP/other.contoso.com', 'MSSQLSvc/sql1.contoso.com:1433')
        $sql = $answer.Others | Where-Object -FilterScript { $_.Spn -like 'MSSQLSvc*' }
        @($sql.Owners | Sort-Object) | Should -Be @('CONTOSO\svcfarm', 'CONTOSO\svcpool')
        @($sql.Holders).Count | Should -Be 3
        $answer.Queries | Should -Be 5
    }

    It 'gives an account that holds no SPN an empty list of SPNs, and never asks for an SPN that is empty' {
        Set-Directory -Objects @((New-Object-Directory -Sam 'svcpool' -Sid $sidPool -Spns @()), (New-Object-Directory -Sam 'svcfarm' -Sid $sidFarm -Spns @()))
        $answer = Invoke-Directory
        foreach ($account in $answer.Accounts) {
            $account.Found | Should -BeTrue
            $null -eq $account.Spns | Should -BeFalse
            @($account.Spns).Count | Should -Be 0
        }
        @($answer.Others).Count | Should -Be 0
        $answer.Queries | Should -Be 3
        @($global:DirTest.Searches | Where-Object -FilterScript { $_ -eq '(servicePrincipalName=)' }).Count | Should -Be 0
    }

    It 'gives an owner once for an SPN that an account holds in two spellings' {
        Set-Directory -Objects @((New-Object-Directory -Sam 'svcfarm' -Sid $sidFarm -Spns @('MSSQLSvc/x', 'mssqlsvc/X')))
        $answer = Invoke-Directory -Names @() -Accounts @('CONTOSO\svcfarm')
        @($answer.Others).Count | Should -Be 1
        @($answer.Others[0].Owners) | Should -Be @('CONTOSO\svcfarm')
    }

    It 'asks for no other SPN when it is told not to' {
        $objects = @((New-Object-Directory -Sam 'svcpool' -Sid $sidPool -Spns @('HTTP/portal.contoso.com', 'MSSQLSvc/x')))
        Set-Directory -Objects $objects
        $answer = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { & $ScriptBlock $Arguments }
            Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @('HTTP/portal.contoso.com') -Account @('CONTOSO\svcpool') -NoOthers
        }
        @($answer.Others).Count | Should -Be 0
        $answer.Queries | Should -Be 2
        @($global:DirTest.Searches) | Should -Not -Contain '(servicePrincipalName=MSSQLSvc/x)'
    }

    It 'asks in this order: the accounts, the names that SharePoint serves, then the other SPNs' {
        $objects = @((New-Object-Directory -Sam 'svcpool' -Sid $sidPool -Spns @('HTTP/portal.contoso.com', 'MSSQLSvc/x')))
        Set-Directory -Objects $objects
        $null = Invoke-Directory -Accounts @('CONTOSO\svcpool')
        @($global:DirTest.Searches) | Should -Be @("(objectSid=$sidPool)", '(servicePrincipalName=HTTP/portal.contoso.com)', '(servicePrincipalName=MSSQLSvc/x)')
    }
}

Describe 'Get-SPSKerberosSpnDirectory: the limits' {
    It 'stops at the number of queries that it was given, says so, and leaves out what it did not ask' {
        Set-Directory
        $answer = Invoke-Directory -Names @('HTTP/a.contoso.com', 'HTTP/b.contoso.com', 'HTTP/c.contoso.com') -Accounts @('CONTOSO\svcpool') -MaxQueries 3
        $answer.Queries | Should -Be 3
        $answer.Truncated | Should -BeTrue
        @($answer.Spn | ForEach-Object -Process { $_.Spn }) | Should -Be @('HTTP/a.contoso.com', 'HTTP/b.contoso.com')
        @($global:DirTest.Searches).Count | Should -Be 3
    }

    It 'is not truncated when it asked for everything within the limit' {
        Set-Directory
        $answer = Invoke-Directory -MaxQueries 3
        $answer.Truncated | Should -BeFalse
    }

    It 'stops when its time is up, and says so' {
        Set-Directory
        $answer = Invoke-Directory -Seconds 0
        $answer.Truncated | Should -BeTrue
        $answer.Queries | Should -Be 0
        @($global:DirTest.Searches).Count | Should -Be 0
    }
}

Describe 'Get-SPSKerberosSpnDirectory: when the directory does not answer' {
    It 'keeps the reason on the name that failed, and goes on with the others' {
        Set-Directory -FailWhen { param($filter) $filter -like '*b.contoso.com*' }
        $answer = Invoke-Directory -Names @('HTTP/a.contoso.com', 'HTTP/b.contoso.com', 'HTTP/c.contoso.com') -Accounts @()
        $answer.Error | Should -Be ''
        @($answer.Spn).Count | Should -Be 3
        ($answer.Spn | Where-Object -FilterScript { $_.Spn -like '*b.contoso.com' }).Error | Should -Match 'timed out'
        ($answer.Spn | Where-Object -FilterScript { $_.Spn -like '*a.contoso.com' }).Error | Should -Be ''
        ($answer.Spn | Where-Object -FilterScript { $_.Spn -like '*c.contoso.com' }).Error | Should -Be ''
    }

    It 'gives up after three queries in a row that fail, and says the directory does not answer' {
        Set-Directory -FailWhen { param($filter) $true }
        $answer = Invoke-Directory -Names @('HTTP/a.contoso.com', 'HTTP/b.contoso.com', 'HTTP/c.contoso.com', 'HTTP/d.contoso.com', 'HTTP/e.contoso.com') -Accounts @()
        $answer.Error | Should -Match 'does not answer'
        $answer.Error | Should -Match 'timed out'
        @($answer.Spn).Count | Should -Be 0
        @($global:DirTest.Searches).Count | Should -Be 3
    }

    It 'does not give up when a success comes between the failures' {
        Set-Directory -FailWhen { param($filter) $global:DirTest.N = 1 + [int]$global:DirTest.N; ($global:DirTest.N % 2) -eq 1 }
        $answer = Invoke-Directory -Names @('HTTP/a.contoso.com', 'HTTP/b.contoso.com', 'HTTP/c.contoso.com', 'HTTP/d.contoso.com', 'HTTP/e.contoso.com', 'HTTP/f.contoso.com') -Accounts @()
        $answer.Error | Should -Be ''
        @($answer.Spn).Count | Should -Be 6
    }

    It 'gives an Error and nothing else when the directory cannot be reached at all' {
        Set-Directory -RootThrow
        $answer = Invoke-Directory
        $answer.Error | Should -Match 'not operational'
        @($answer.Spn).Count | Should -Be 0
        @($answer.Accounts).Count | Should -Be 0
        @($answer.Others).Count | Should -Be 0
    }

    It 'gives an Error when the root of the forest is not found' {
        Set-Directory -Root ''
        (Invoke-Directory).Error | Should -Match 'root of the forest'
    }

    It 'gives an Error when the remote side hands back an error record, as Invoke-Command does' {
        $answer = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('Access is denied'), 'AccessDenied', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null) }
            Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @('HTTP/a.contoso.com') -Account @()
        }
        $answer.Error | Should -Match 'Access is denied'
        @($answer.Spn).Count | Should -Be 0
    }

    It 'gives the remote command an execution deadline 60 seconds after its own time budget (#167)' {
        $asked = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            $global:DeadlineAsked = New-Object -TypeName System.Collections.ArrayList
            Mock Invoke-SPSCommand { [void]$global:DeadlineAsked.Add($TimeoutSeconds) }
            $null = Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @('HTTP/a.contoso.com') -Account @() -TimeBudgetSeconds 30
            $null = Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @('HTTP/a.contoso.com') -Account @()
            $list = @($global:DeadlineAsked); Remove-Variable -Name DeadlineAsked -Scope Global
            $list
        }
        $asked | Should -Be @(90, 180)
    }

    It 'gives an Error when nothing comes back' {
        $answer = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { }
            Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @('HTTP/a.contoso.com') -Account @()
        }
        $answer.Error | Should -Be 'no answer'
    }

    It 'opens no session when there is nothing to ask' {
        $answer = InModuleScope SPSWeather.Common -Parameters @{ Cred = $script:cred } {
            param($Cred)
            Mock Invoke-SPSCommand { throw 'no session expected' }
            Get-SPSKerberosSpnDirectory -Server 'APP1.contoso.com' -InstallAccount $Cred -Name @() -Account @()
        }
        $answer.Error | Should -Be ''
        @($answer.Spn).Count | Should -Be 0
        $answer.Queries | Should -Be 0
    }
}
