# Behavioural tests of the dates that the IIS drift section adds from the IIS configuration history (#168), in Get-SPSIisDriftRow
# (private, pure). The history of a server is a list of versions, oldest first, the live configuration last: the finding about a value that
# changed in IIS says when the content that holds it now was written. The facts are hand-built; the times are those of a lab where the
# configuration changed three times (0 = oldest version, 3 = the live one). A state of a version is a boolean: 'the thing is in that version'.

BeforeDiscovery {
    $dated = @(
        @{ Check = 'UnknownBinding' }
        @{ Check = 'MissingBinding' }
        @{ Check = 'PoolMismatch' }
        @{ Check = 'MissingSite' }
        @{ Check = 'UnexpectedSite' }
        @{ Check = 'PoolIdentity' }
    )
    # Suffix: what the date adds to the Detail of the finding without a history; $null when nothing is added. Unrelated: the history
    # knows other names than the ones of the finding
    $scenarios = @(
        @{ Check = 'UnknownBinding'; Name = 'changed in the middle'; States = @($false, $false, $true, $true); Unrelated = $false; Suffix = ' (added about 2026-12-10 14:15)' }
        @{ Check = 'UnknownBinding'; Name = 'in every version'; States = @($true, $true, $true, $true); Unrelated = $false; Suffix = ' (there since at least 2026-12-01 08:00)' }
        @{ Check = 'UnknownBinding'; Name = 'there, gone, back'; States = @($true, $false, $true, $true); Unrelated = $false; Suffix = ' (added about 2026-12-10 14:15)' }
        @{ Check = 'UnknownBinding'; Name = 'only in the live configuration'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = ' (added about 2026-12-12 09:45)' }
        @{ Check = 'UnknownBinding'; Name = 'one version, there'; States = @($true); Unrelated = $false; Suffix = ' (there since at least 2026-12-01 08:00)' }
        @{ Check = 'UnknownBinding'; Name = 'not in the last version'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'UnknownBinding'; Name = 'in no version'; States = @($false, $false, $false, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'UnknownBinding'; Name = 'the site is in no version'; States = @($true, $true, $true, $true); Unrelated = $true; Suffix = $null }

        @{ Check = 'MissingBinding'; Name = 'removed in the middle'; States = @($true, $true, $false, $false); Unrelated = $false; Suffix = ' (removed about 2026-12-10 14:15)' }
        @{ Check = 'MissingBinding'; Name = 'removed after the first version'; States = @($true, $false, $false, $false); Unrelated = $false; Suffix = ' (removed about 2026-12-05 10:30)' }
        @{ Check = 'MissingBinding'; Name = 'removed in the live configuration'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = ' (removed about 2026-12-12 09:45)' }
        @{ Check = 'MissingBinding'; Name = 'there, gone, back, gone'; States = @($true, $false, $true, $false); Unrelated = $false; Suffix = ' (removed about 2026-12-12 09:45)' }
        @{ Check = 'MissingBinding'; Name = 'never there'; States = @($false, $false, $false, $false); Unrelated = $false; Suffix = ' (not in any of the 4 IIS configurations kept since 2026-12-01 08:00)' }
        @{ Check = 'MissingBinding'; Name = 'never there, one version'; States = @($false); Unrelated = $false; Suffix = ' (not in any of the 1 IIS configurations kept since 2026-12-01 08:00)' }
        @{ Check = 'MissingBinding'; Name = 'in the last version'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = $null }
        @{ Check = 'MissingBinding'; Name = 'the site is in no version'; States = @($true, $true, $false, $false); Unrelated = $true; Suffix = $null }

        @{ Check = 'PoolMismatch'; Name = 'changed in the middle'; States = @($false, $false, $true, $true); Unrelated = $false; Suffix = ". The pool has been 'PoolOther' since about 2026-12-10 14:15 (before: 'Pool80')." }
        @{ Check = 'PoolMismatch'; Name = 'in every version'; States = @($true, $true, $true, $true); Unrelated = $false; Suffix = ". The pool has been 'PoolOther' since at least 2026-12-01 08:00." }
        @{ Check = 'PoolMismatch'; Name = 'there, gone, back'; States = @($true, $false, $true, $true); Unrelated = $false; Suffix = ". The pool has been 'PoolOther' since about 2026-12-10 14:15 (before: 'Pool80')." }
        @{ Check = 'PoolMismatch'; Name = 'only in the live configuration'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = ". The pool has been 'PoolOther' since about 2026-12-12 09:45 (before: 'Pool80')." }
        @{ Check = 'PoolMismatch'; Name = 'one version, there'; States = @($true); Unrelated = $false; Suffix = ". The pool has been 'PoolOther' since at least 2026-12-01 08:00." }
        @{ Check = 'PoolMismatch'; Name = 'not in the last version'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'PoolMismatch'; Name = 'in no version'; States = @($false, $false, $false, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'PoolMismatch'; Name = 'the site is in no version'; States = @($true, $true, $true, $true); Unrelated = $true; Suffix = $null }

        @{ Check = 'MissingSite'; Name = 'removed in the middle'; States = @($true, $true, $false, $false); Unrelated = $false; Suffix = '. The site was removed about 2026-12-10 14:15 (it was there at 2026-12-05 10:30).' }
        @{ Check = 'MissingSite'; Name = 'removed after the first version'; States = @($true, $false, $false, $false); Unrelated = $false; Suffix = '. The site was removed about 2026-12-05 10:30 (it was there at 2026-12-01 08:00).' }
        @{ Check = 'MissingSite'; Name = 'removed in the live configuration'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = '. The site was removed about 2026-12-12 09:45 (it was there at 2026-12-10 14:15).' }
        @{ Check = 'MissingSite'; Name = 'there, gone, back, gone'; States = @($true, $false, $true, $false); Unrelated = $false; Suffix = '. The site was removed about 2026-12-12 09:45 (it was there at 2026-12-10 14:15).' }
        @{ Check = 'MissingSite'; Name = 'never there'; States = @($false, $false, $false, $false); Unrelated = $false; Suffix = '. The site is in none of the 4 IIS configurations kept since 2026-12-01 08:00.' }
        @{ Check = 'MissingSite'; Name = 'the name is in no version'; States = @($true, $true, $true, $true); Unrelated = $true; Suffix = '. The site is in none of the 4 IIS configurations kept since 2026-12-01 08:00.' }
        @{ Check = 'MissingSite'; Name = 'in the last version'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = $null }

        @{ Check = 'UnexpectedSite'; Name = 'changed in the middle'; States = @($false, $false, $true, $true); Unrelated = $false; Suffix = '. The site has been in IIS since about 2026-12-10 14:15.' }
        @{ Check = 'UnexpectedSite'; Name = 'in every version'; States = @($true, $true, $true, $true); Unrelated = $false; Suffix = '. The site has been in IIS since at least 2026-12-01 08:00.' }
        @{ Check = 'UnexpectedSite'; Name = 'there, gone, back'; States = @($true, $false, $true, $true); Unrelated = $false; Suffix = '. The site has been in IIS since about 2026-12-10 14:15.' }
        @{ Check = 'UnexpectedSite'; Name = 'only in the live configuration'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = '. The site has been in IIS since about 2026-12-12 09:45.' }
        @{ Check = 'UnexpectedSite'; Name = 'one version, there'; States = @($true); Unrelated = $false; Suffix = '. The site has been in IIS since at least 2026-12-01 08:00.' }
        @{ Check = 'UnexpectedSite'; Name = 'not in the last version'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'UnexpectedSite'; Name = 'the name is in no version'; States = @($true, $true, $true, $true); Unrelated = $true; Suffix = $null }

        @{ Check = 'PoolIdentity'; Name = 'changed in the middle'; States = @($false, $false, $true, $true); Unrelated = $false; Suffix = ". The identity of the pool has been 'CONTOSO\svcother' since about 2026-12-10 14:15 (before: 'CONTOSO\svcapp')." }
        @{ Check = 'PoolIdentity'; Name = 'in every version'; States = @($true, $true, $true, $true); Unrelated = $false; Suffix = ". The identity of the pool has been 'CONTOSO\svcother' since at least 2026-12-01 08:00." }
        @{ Check = 'PoolIdentity'; Name = 'there, gone, back'; States = @($true, $false, $true, $true); Unrelated = $false; Suffix = ". The identity of the pool has been 'CONTOSO\svcother' since about 2026-12-10 14:15 (before: 'CONTOSO\svcapp')." }
        @{ Check = 'PoolIdentity'; Name = 'only in the live configuration'; States = @($false, $false, $false, $true); Unrelated = $false; Suffix = ". The identity of the pool has been 'CONTOSO\svcother' since about 2026-12-12 09:45 (before: 'CONTOSO\svcapp')." }
        @{ Check = 'PoolIdentity'; Name = 'one version, there'; States = @($true); Unrelated = $false; Suffix = ". The identity of the pool has been 'CONTOSO\svcother' since at least 2026-12-01 08:00." }
        @{ Check = 'PoolIdentity'; Name = 'the last version has another identity than IIS now'; States = @($true, $true, $true, $false); Unrelated = $false; Suffix = $null }
        @{ Check = 'PoolIdentity'; Name = 'the site is in no version'; States = @($true, $true, $true, $true); Unrelated = $true; Suffix = $null }
    )
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    $script:stamps = @('2026-12-01 08:00', '2026-12-05 10:30', '2026-12-10 14:15', '2026-12-12 09:45')
    $script:sixChecks = @('UnknownBinding', 'MissingBinding', 'PoolMismatch', 'MissingSite', 'UnexpectedSite', 'PoolIdentity')
    # The states of the versions in which the thing that the check is about changed in the middle: it is in the last two, but for the checks about a thing that is missing
    $script:changed = @{ UnknownBinding = @($false, $false, $true, $true); MissingBinding = @($true, $true, $false, $false); PoolMismatch = @($false, $false, $true, $true); MissingSite = @($true, $true, $false, $false); UnexpectedSite = @($false, $false, $true, $true); PoolIdentity = @($false, $false, $true, $true) }
    # The states of the versions in which the check is about something that is there (or missing) in every version: a lower bound
    $script:lowerBound = @{ UnknownBinding = @($true, $true, $true, $true); MissingBinding = @($false, $false, $false, $false); PoolMismatch = @($true, $true, $true, $true); MissingSite = @($false, $false, $false, $false); UnexpectedSite = @($true, $true, $true, $true); PoolIdentity = @($true, $true, $true, $true) }
    $script:columns = @('Farm', 'Server', 'Check', 'Site', 'Detail', 'Recommendation', 'IsInfo')
    # What the finding of each check says before the history is read
    $script:leads = @{
        UnknownBinding = 'In IIS, not known to SharePoint: http *:8080:probe.contoso.com'
        MissingBinding = 'Expected by SharePoint, missing in IIS: http *:8081:app.contoso.com'
        PoolMismatch   = "The application pool is 'PoolOther' in IIS and 'Pool80' in SharePoint"
        MissingSite    = 'The site is not in IIS on this server, which should host it'
        UnexpectedSite = 'The site is in IIS (state Started), but this server does not host it'
        PoolIdentity   = 'The pool runs as CONTOSO\svcother, not as CONTOSO\svcapp, the account SharePoint holds for the web application'
    }

    function script:ConvertTo-Time {
        param([string]$Text)
        [datetime]::ParseExact($Text, 'yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    function script:New-Bind {
        param([string]$Protocol = 'http', [string]$Ip = '', [int]$Port = 0, [string]$HostName = 'portal.contoso.com', [string]$Thumbprint = 'AAAA', [string]$Store = 'My')
        if ($Port -eq 0) { $Port = $(if ($Protocol -eq 'https') { 443 } else { 80 }) }
        $bind = [ordered]@{ Protocol = $Protocol; Ip = $Ip; Port = $Port; Host = $HostName; Thumbprint = ''; SslFlags = 0 }
        if ($Protocol -eq 'https') {
            $bind['Thumbprint'] = $Thumbprint
            $bind['Store'] = $Store
        }
        [PSCustomObject]$bind
    }
    function script:Merge-Extra {
        param($Base, $Extra)
        foreach ($key in @($Extra.Keys)) { $Base[$key] = $Extra[$key] }
        [PSCustomObject]$Base
    }
    function script:New-Want {
        param([string]$Name = 'SharePoint - 80', [string]$Pool = 'Pool80', $Bindings = $null, $Extra = @{})
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; Kind = 'WebApplication'; Pool = $Pool; Bindings = @($Bindings) }) -Extra $Extra
    }
    function script:New-Site {
        param([string]$Name = 'SharePoint - 80', [string]$Pool = 'Pool80', $Bindings = $null, [int]$Id = 100, $Extra = @{})
        if ($null -eq $Bindings) { $Bindings = @((New-Bind)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; Id = $Id; State = 'Started'; Pool = $Pool; Bindings = @($Bindings) }) -Extra $Extra
    }
    function script:New-Srv {
        param([string]$Name = 'SRVWFE1', [bool]$Web = $true, $Sites = $null, $Extra = @{})
        if ($null -eq $Sites) { $Sites = @((New-Site)) }
        Merge-Extra -Base ([ordered]@{ Name = $Name; WebApplicationOnline = $Web; CentralAdministrationOnline = $false; Read = $true; Sites = @($Sites) }) -Extra $Extra
    }
    function script:New-Unread {
        param([string]$Component, [string]$Reason = '')
        [PSCustomObject]@{ Component = $Component; Reason = $Reason }
    }
    function script:Get-Setting { param($Config = @{}) Get-SPSWeatherIisDriftSetting -Config $Config }
    function script:Get-Disabled { param([string[]]$Check) Get-Setting -Config @{ IisDrift = @{ Disabled = @($Check) } } }
    function script:Get-Excepting { param($Exception) Get-Setting -Config @{ IisDrift = @{ Exceptions = @($Exception) } } }
    function script:Get-Rows {
        param($Want, $Servers, $Setting = $null)
        if ($null -eq $Setting) { $Setting = Get-Setting }
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'CONTENT'; Setting = $Setting; Expected = @($Want); Server = @($Servers) } } {
            param($A)
            @(Get-SPSIisDriftRow @A)
        }
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }

    # The facts of the history
    function script:New-HSite {
        param([string]$Name = 'SharePoint - 80', [string]$Pool = 'Pool80', [string[]]$Bindings = @('http :80:portal.contoso.com'), [int]$Id = 100)
        [PSCustomObject]@{ Name = $Name; Id = $Id; Pool = $Pool; Bindings = @($Bindings) }
    }
    function script:New-HPool {
        param([string]$Name = 'Pool80', [string]$IdentityType = 'SpecificUser', [string]$User = 'CONTOSO\svcapp')
        [PSCustomObject]@{ Name = $Name; IdentityType = $IdentityType; User = $User }
    }
    function script:New-HVersion {
        param($Time, $Sites = @(), $Pools = @())
        [PSCustomObject]@{ Name = 'CFGHISTORY_0000000001'; Time = $Time; Sites = @($Sites); Pools = @($Pools) }
    }
    function script:New-History {
        param($Versions, [bool]$Enabled = $true)
        [PSCustomObject]@{ Enabled = $Enabled; Versions = @($Versions); Error = '' }
    }

    # What the finding of one check is about, as the facts of SharePoint and of the IIS of the server hold it now
    function script:New-CaseFacts {
        param([string]$Check, $ServerExtra = @{})
        $want = New-Want
        $sites = @((New-Site))
        $web = $true
        switch ($Check) {
            'UnknownBinding' { $sites = @((New-Site -Bindings @((New-Bind), (New-Bind -Port 8080 -HostName 'probe.contoso.com')))) }
            'MissingBinding' { $want = New-Want -Bindings @((New-Bind), (New-Bind -Port 8081 -HostName 'app.contoso.com')) }
            'PoolMismatch' { $sites = @((New-Site -Pool 'PoolOther')) }
            'MissingSite' { $sites = @() }
            'UnexpectedSite' { $web = $false }
            'PoolIdentity' {
                $want = New-Want -Extra @{ PoolAccount = 'CONTOSO\svcapp'; PoolAccountSid = 'S-1-5-21-1000-1' }
                $sites = @((New-Site -Extra @{ PoolIdentity = [PSCustomObject]@{ Type = 'SpecificUser'; User = 'CONTOSO\svcother'; Sid = 'S-1-5-21-1000-2' } }))
            }
        }
        [PSCustomObject]@{ Want = @($want); Servers = @((New-Srv -Web $web -Sites $sites -Extra $ServerExtra)) }
    }
    # The versions of the history for a check, one for each state: true when the thing that the check is about is in that version
    function script:New-CaseVersions {
        param([string]$Check, [bool[]]$States, [bool]$Unrelated = $false, [bool]$AsText = $false)
        $versions = New-Object -TypeName System.Collections.ArrayList
        for ($index = 0; $index -lt $States.Count; $index++) {
            $holds = $States[$index]
            $siteName = $(if ($Unrelated) { 'Another site' } else { 'SharePoint - 80' })
            $bindings = @('http :80:portal.contoso.com')
            $pool = 'Pool80'
            $user = 'CONTOSO\svcapp'
            $present = $true
            switch ($Check) {
                'UnknownBinding' { if ($holds) { $bindings += 'http :8080:probe.contoso.com' } }
                'MissingBinding' { if ($holds) { $bindings += 'http :8081:app.contoso.com' } }
                'PoolMismatch' { if ($holds) { $pool = 'PoolOther' } }
                'MissingSite' { $present = $holds }
                'UnexpectedSite' { $present = $holds }
                'PoolIdentity' { if ($holds) { $user = 'CONTOSO\svcother' } }
            }
            $sites = @()
            if ($present) { $sites = @((New-HSite -Name $siteName -Pool $pool -Bindings $bindings)) }
            $time = ConvertTo-Time -Text $script:stamps[$index]
            if ($AsText) { $time = $time.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
            [void]$versions.Add((New-HVersion -Time $time -Sites $sites -Pools @((New-HPool -Name $pool -User $user))))
        }
        , @($versions)
    }
    function script:Get-CaseRows {
        param([string]$Check, $History = $null, [bool]$WithHistory = $true, $Setting = $null)
        $extra = @{}
        if ($WithHistory) { $extra['History'] = $History }
        $facts = New-CaseFacts -Check $Check -ServerExtra $extra
        Get-Rows -Want $facts.Want -Servers $facts.Servers -Setting $Setting
    }
    function script:Get-CheckRow {
        param($Rows, [string]$Check)
        @($Rows | Where-Object -FilterScript { $_.Check -eq $Check })
    }
    function script:ConvertTo-Text { param($Rows) (@($Rows) | ConvertTo-Json -Compress -Depth 5) }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'the date of a change, from the history of the IIS configuration' {
    It 'is added to the finding of <Check> that changed (<Name>), or nothing when the history does not confirm it' -ForEach $scenarios {
        $versions = (New-CaseVersions -Check $Check -States $States -Unrelated $Unrelated)
        $rows = Get-CaseRows -Check $Check -History (New-History -Versions $versions)
        $found = Get-CheckRow -Rows $rows -Check $Check
        @($found).Count | Should -Be 1
        $expected = $script:leads[$Check]
        if ($null -ne $Suffix) { $expected = $expected + $Suffix }
        $found[0].Detail | Should -BeExactly $expected
        if ($null -eq $Suffix) {
            $baseline = Get-CaseRows -Check $Check -WithHistory $false
            ConvertTo-Text -Rows $rows | Should -BeExactly (ConvertTo-Text -Rows $baseline)
        }
    }

    It 'says nothing when the history is <Mode>, for each of the six checks' -ForEach @(
        @{ Mode = 'null' }
        @{ Mode = 'missing' }
        @{ Mode = 'off' }
        @{ Mode = 'withoutVersion' }
        @{ Mode = 'withoutVersions property' }
    ) {
        foreach ($check in $script:sixChecks) {
            $without = Get-CaseRows -Check $check -WithHistory $false
            $rows = switch ($Mode) {
                'null' { Get-CaseRows -Check $check -History $null }
                'missing' { Get-CaseRows -Check $check -WithHistory $false }
                'off' { Get-CaseRows -Check $check -History (New-History -Versions (New-CaseVersions -Check $check -States $script:changed[$check]) -Enabled $false) }
                'withoutVersion' { Get-CaseRows -Check $check -History (New-History -Versions @()) }
                'withoutVersions property' { Get-CaseRows -Check $check -History ([PSCustomObject]@{ Enabled = $true }) }
            }
            @(Get-CheckRow -Rows $rows -Check $check).Count | Should -Be 1
            ConvertTo-Text -Rows $rows | Should -BeExactly (ConvertTo-Text -Rows $without)
        }
    }

    It 'dates <Check> when the history is read, and not when it is off or empty' -ForEach $dated {
        $versions = New-CaseVersions -Check $Check -States $script:changed[$Check]
        $without = Get-CaseRows -Check $Check -WithHistory $false
        $on = Get-CaseRows -Check $Check -History (New-History -Versions $versions)
        $off = Get-CaseRows -Check $Check -History (New-History -Versions $versions -Enabled $false)
        $empty = Get-CaseRows -Check $Check -History (New-History -Versions @())
        ConvertTo-Text -Rows $on | Should -Not -BeExactly (ConvertTo-Text -Rows $without)
        ConvertTo-Text -Rows $off | Should -BeExactly (ConvertTo-Text -Rows $without)
        ConvertTo-Text -Rows $empty | Should -BeExactly (ConvertTo-Text -Rows $without)
    }

    It 'says about for the date of a change, and not for a lower bound (<Check>)' -ForEach $dated {
        $lead = $script:leads[$Check]
        $changed = Get-CheckRow -Rows (Get-CaseRows -Check $Check -History (New-History -Versions (New-CaseVersions -Check $Check -States $script:changed[$Check]))) -Check $Check
        $bound = Get-CheckRow -Rows (Get-CaseRows -Check $Check -History (New-History -Versions (New-CaseVersions -Check $Check -States $script:lowerBound[$Check]))) -Check $Check
        $changed[0].Detail | Should -BeLike "$lead*"
        $bound[0].Detail | Should -BeLike "$lead*"
        $changed[0].Detail.Substring($lead.Length) | Should -Match '\babout 20\d\d-\d\d-\d\d \d\d:\d\d'
        $bound[0].Detail.Length | Should -BeGreaterThan $lead.Length
        $bound[0].Detail.Substring($lead.Length) | Should -Match '20\d\d-\d\d-\d\d \d\d:\d\d'
        $bound[0].Detail.Substring($lead.Length) | Should -Not -Match 'about'
    }

    It 'changes nothing of the row but its Detail (<Check>)' -ForEach $dated {
        $versions = New-CaseVersions -Check $Check -States $script:changed[$Check]
        $without = Get-CheckRow -Rows (Get-CaseRows -Check $Check -WithHistory $false) -Check $Check
        $with = Get-CheckRow -Rows (Get-CaseRows -Check $Check -History (New-History -Versions $versions)) -Check $Check
        @($without).Count | Should -Be 1
        @($with).Count | Should -Be 1
        $with[0].Detail | Should -Not -BeExactly $without[0].Detail
        $with[0].Detail | Should -BeLike "$($without[0].Detail)*"
        @($with[0].PSObject.Properties.Name) | Should -Be $script:columns
        foreach ($column in @('Farm', 'Server', 'Check', 'Site', 'Recommendation', 'IsInfo')) {
            $with[0].$column | Should -BeExactly $without[0].$column
        }
        Get-Severity -Row $with[0] | Should -Be (Get-Severity -Row $without[0])
    }

    It 'dates nothing when ConfigurationHistory is turned off, whatever the case (<Check>)' -ForEach $dated {
        $history = New-History -Versions (New-CaseVersions -Check $Check -States $script:changed[$Check])
        foreach ($spelling in @('ConfigurationHistory', 'configurationhistory', 'CONFIGURATIONHISTORY')) {
            $setting = Get-Disabled -Check $spelling
            $without = Get-CaseRows -Check $Check -WithHistory $false -Setting $setting
            $rows = Get-CaseRows -Check $Check -History $history -Setting $setting
            @(Get-CheckRow -Rows $rows -Check $Check).Count | Should -Be 1
            ConvertTo-Text -Rows $rows | Should -BeExactly (ConvertTo-Text -Rows $without)
        }
    }

    It 'still dates <Check> when another check is turned off' -ForEach $dated {
        $history = New-History -Versions (New-CaseVersions -Check $Check -States $script:changed[$Check])
        $without = Get-CaseRows -Check $Check -WithHistory $false -Setting (Get-Disabled -Check 'LoopbackCheck')
        $rows = Get-CaseRows -Check $Check -History $history -Setting (Get-Disabled -Check 'LoopbackCheck')
        (Get-CheckRow -Rows $rows -Check $Check)[0].Detail | Should -Not -BeExactly (Get-CheckRow -Rows $without -Check $Check)[0].Detail
    }

    It 'adds nothing when the check of the finding is turned off: the finding is not there (<Check>)' -ForEach $dated {
        $versions = New-CaseVersions -Check $Check -States $script:changed[$Check]
        $rows = Get-CaseRows -Check $Check -History (New-History -Versions $versions) -Setting (Get-Disabled -Check $Check)
        @(Get-CheckRow -Rows $rows -Check $Check).Count | Should -Be 0
        (($rows | ForEach-Object -Process { $_.Detail }) -join ' ') | Should -Not -Match '20\d\d-\d\d-\d\d \d\d:\d\d'
    }
}

Describe 'the dates: what is compared, and how it is written' {
    It 'shows the pool that was before the change, not the one SharePoint expects' {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Pool 'PoolA')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Pool 'PoolB')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Pool 'PoolOther')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[3]) -Sites @((New-HSite -Pool 'pooLOTHER')))
        )
        $rows = Get-CaseRows -Check 'PoolMismatch' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'PoolMismatch')[0].Detail | Should -BeExactly "$($script:leads['PoolMismatch']). The pool has been 'PoolOther' since about 2026-12-10 14:15 (before: 'PoolB')."
    }

    It 'says no previous pool when the site was not there before it' {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @())
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Pool 'PoolOther')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Pool 'PoolOther')))
        )
        $rows = Get-CaseRows -Check 'PoolMismatch' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'PoolMismatch')[0].Detail | Should -BeExactly "$($script:leads['PoolMismatch']). The pool has been 'PoolOther' since about 2026-12-05 10:30."
    }

    It 'shows the identity that was before the change, the type when there is no user' {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @((New-HPool -IdentityType 'ApplicationPoolIdentity' -User '')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @((New-HPool -User 'CONTOSO\svcapp')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite)) -Pools @((New-HPool -User 'contoso\SVCOTHER')))
        )
        $rows = Get-CaseRows -Check 'PoolIdentity' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail | Should -BeExactly "$($script:leads['PoolIdentity']). The identity of the pool has been 'contoso\SVCOTHER' since about 2026-12-10 14:15 (before: 'CONTOSO\svcapp')."
        $first = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @((New-HPool -IdentityType 'NetworkService' -User '')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @((New-HPool -User 'CONTOSO\svcother')))
        )
        $rows = Get-CaseRows -Check 'PoolIdentity' -History (New-History -Versions $first)
        (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail | Should -BeExactly "$($script:leads['PoolIdentity']). The identity of the pool has been 'CONTOSO\svcother' since about 2026-12-05 10:30 (before: 'NetworkService')."
    }

    It 'compares the identity by type and user, whatever the case, and says nothing when the pool is not in the versions' {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @((New-HPool -User 'CONTOSO\SVCOTHER')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @((New-HPool -User 'contoso\svcother')))
        )
        $rows = Get-CaseRows -Check 'PoolIdentity' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail | Should -BeExactly "$($script:leads['PoolIdentity']). The identity of the pool has been 'contoso\svcother' since at least 2026-12-01 08:00."
        $other = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @((New-HPool -Name 'AnotherPool' -User 'CONTOSO\svcother')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @((New-HPool -Name 'AnotherPool' -User 'CONTOSO\svcother')))
        )
        $rows = Get-CaseRows -Check 'PoolIdentity' -History (New-History -Versions $other)
        (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail | Should -BeExactly $script:leads['PoolIdentity']
    }

    It 'only has names in what it adds to the identity of a pool, never a password' {
        $pool = [PSCustomObject]@{ Name = 'Pool80'; IdentityType = 'SpecificUser'; User = 'CONTOSO\svcother'; Password = 'S3cr3t-Value!' }
        $other = [PSCustomObject]@{ Name = 'Pool80'; IdentityType = 'SpecificUser'; User = 'CONTOSO\svcapp'; Password = 'S3cr3t-Value!' }
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @($other))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @($pool))
        )
        $rows = Get-CaseRows -Check 'PoolIdentity' -History (New-History -Versions $versions)
        $detail = (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail
        $detail | Should -Match 'since about 2026-12-05 10:30 \(before: ''CONTOSO\\svcapp''\)\.$'
        ConvertTo-Text -Rows $rows | Should -Not -Match 'S3cr3t'
        $detail | Should -Not -Match 'password|pwd'
    }

    It 'dates the identity that IIS has now, and says nothing of one that is not the live one (<Name>)' -ForEach @(
        @{ Name = 'a type without user'; Type = 'NetworkService'; User = ''; HistoryType = 'NetworkService'; HistoryUser = ''; Dated = $true }
        @{ Name = 'another type in the last version'; Type = 'NetworkService'; User = ''; HistoryType = 'LocalService'; HistoryUser = ''; Dated = $false }
        @{ Name = 'another user in the last version'; Type = 'SpecificUser'; User = 'CONTOSO\svcother'; HistoryType = 'SpecificUser'; HistoryUser = 'CONTOSO\svcelse'; Dated = $false }
        @{ Name = 'the same user, written in another case'; Type = 'specificuser'; User = 'contoso\SVCOTHER'; HistoryType = 'SpecificUser'; HistoryUser = 'CONTOSO\svcother'; Dated = $true }
    ) {
        $want = New-Want -Extra @{ PoolAccount = 'CONTOSO\svcapp'; PoolAccountSid = 'S-1-5-21-1000-1' }
        $site = New-Site -Extra @{ PoolIdentity = [PSCustomObject]@{ Type = $Type; User = $User; Sid = 'S-1-5-21-1000-2' } }
        $server = New-Srv -Sites @($site)
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite)) -Pools @((New-HPool)))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite)) -Pools @((New-HPool -IdentityType $HistoryType -User $HistoryUser)))
        )
        $server | Add-Member -NotePropertyName History -NotePropertyValue (New-History -Versions $versions)
        $rows = Get-Rows -Want $want -Servers @($server)
        $detail = (Get-CheckRow -Rows $rows -Check 'PoolIdentity')[0].Detail
        if ($Dated) {
            $shown = $(if ($HistoryUser) { $HistoryUser } else { $HistoryType })
            $detail | Should -Match "The identity of the pool has been '$([regex]::Escape($shown))' since about 2026-12-05 10:30 \(before: 'CONTOSO\\svcapp'\)\.$"
        }
        else { $detail | Should -Not -Match '20\d\d-\d\d-\d\d' }
    }

    It 'dates each binding of one row on its own' {
        $want = New-Want
        $sites = @((New-Site -Bindings @((New-Bind), (New-Bind -Port 8080 -HostName 'probe.contoso.com'), (New-Bind -Port 8090 -HostName 'warm.contoso.com'), (New-Bind -Port 8100 -HostName 'new.contoso.com'))))
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8090:warm.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8090:warm.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8090:warm.contoso.com', 'http :8080:probe.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[3]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8090:warm.contoso.com', 'http :8080:probe.contoso.com'))))
        )
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites $sites -Extra @{ History = (New-History -Versions $versions) }))
        $found = Get-CheckRow -Rows $rows -Check 'UnknownBinding'
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly 'In IIS, not known to SharePoint: http *:8080:probe.contoso.com (added about 2026-12-10 14:15); http *:8090:warm.contoso.com (there since at least 2026-12-01 08:00); http *:8100:new.contoso.com'
    }

    It 'dates each binding of MissingBinding on its own' {
        $want = New-Want -Bindings @((New-Bind), (New-Bind -Port 8081 -HostName 'app.contoso.com'), (New-Bind -Port 8082 -HostName 'old.contoso.com'), (New-Bind -Port 8083 -HostName 'never.contoso.com'))
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8081:app.contoso.com', 'http :8082:old.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8081:app.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
        )
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Extra @{ History = (New-History -Versions $versions) }))
        $found = Get-CheckRow -Rows $rows -Check 'MissingBinding'
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly 'Expected by SharePoint, missing in IIS: http *:8081:app.contoso.com (removed about 2026-12-10 14:15); http *:8082:old.contoso.com (removed about 2026-12-05 10:30); http *:8083:never.contoso.com (not in any of the 3 IIS configurations kept since 2026-12-01 08:00)'
    }

    It 'compares a binding as IIS and the facts write it, whatever the address and the case (<Text>)' -ForEach @(
        @{ Text = 'http :8080:probe.contoso.com' }
        @{ Text = 'http *:8080:probe.contoso.com' }
        @{ Text = 'HTTP :8080:PROBE.Contoso.com' }
        @{ Text = '  http   *:8080:Probe.contoso.com  ' }
    ) {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', $Text))))
        )
        $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly "$($script:leads['UnknownBinding']) (added about 2026-12-05 10:30)"
    }

    It 'does not take another binding for the one of the finding (<Text>)' -ForEach @(
        @{ Text = 'http :8081:probe.contoso.com' }
        @{ Text = 'https :8080:probe.contoso.com' }
        @{ Text = 'http :8080:probe2.contoso.com' }
        @{ Text = 'http 10.0.0.5:8080:probe.contoso.com' }
    ) {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', $Text))))
        )
        $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly $script:leads['UnknownBinding']
    }

    It 'compares the name of the site whatever the case, and dates the site it finds' {
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Name 'SHAREPOINT - 80' -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Name 'sharepoint - 80' -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com'))))
        )
        $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly "$($script:leads['UnknownBinding']) (added about 2026-12-05 10:30)"
        $gone = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Name 'SHAREPOINT - 80')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @())
        )
        $rows = Get-CaseRows -Check 'MissingSite' -History (New-History -Versions $gone)
        (Get-CheckRow -Rows $rows -Check 'MissingSite')[0].Detail | Should -BeExactly "$($script:leads['MissingSite']). The site was removed about 2026-12-05 10:30 (it was there at 2026-12-01 08:00)."
    }

    It 'takes a time that is a text as well as a date (<Text>)' -ForEach @(
        @{ Text = '2026-12-10 14:15:00' }
        @{ Text = '2026-12-10T14:15:00' }
        @{ Text = '2026-12-10T14:15:00.0000000' }
    ) {
        $versions = @(
            (New-HVersion -Time '2026-12-01 08:00:00' -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time $Text -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com'))))
        )
        $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly "$($script:leads['UnknownBinding']) (added about 2026-12-10 14:15)"
    }

    It 'dates every check from a history whose times are text (<Check>)' -ForEach @(
        @{ Check = 'UnknownBinding'; Suffix = ' (added about 2026-12-10 14:15)' }
        @{ Check = 'PoolMismatch'; Suffix = ". The pool has been 'PoolOther' since about 2026-12-10 14:15 (before: 'Pool80')." }
        @{ Check = 'MissingSite'; Suffix = '. The site was removed about 2026-12-10 14:15 (it was there at 2026-12-05 10:30).' }
    ) {
        $states = $(if ($Check -eq 'MissingSite') { @($true, $true, $false, $false) } else { @($false, $false, $true, $true) })
        $versions = New-CaseVersions -Check $Check -States $states -AsText $true
        $rows = Get-CaseRows -Check $Check -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check $Check)[0].Detail | Should -BeExactly ($script:leads[$Check] + $Suffix)
    }

    It 'dates nothing when a time of the history is not a date: it cannot be guessed' {
        $versions = @(
            (New-HVersion -Time 'not a date' -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com'))))
        )
        $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly $script:leads['UnknownBinding']
    }

    It 'writes the dates in the same way whatever the culture of the run (<Culture>)' -ForEach @(
        @{ Culture = 'fr-FR' }
        @{ Culture = 'th-TH' }
        @{ Culture = 'ar-SA' }
    ) {
        $previous = [System.Globalization.CultureInfo]::CurrentCulture
        try {
            [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo($Culture)
            $versions = New-CaseVersions -Check 'UnknownBinding' -States @($false, $false, $true, $true)
            $rows = Get-CaseRows -Check 'UnknownBinding' -History (New-History -Versions $versions)
            (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly "$($script:leads['UnknownBinding']) (added about 2026-12-10 14:15)"
            $removed = New-CaseVersions -Check 'MissingSite' -States @($true, $true, $false, $false) -AsText $true
            $rows = Get-CaseRows -Check 'MissingSite' -History (New-History -Versions $removed)
            (Get-CheckRow -Rows $rows -Check 'MissingSite')[0].Detail | Should -BeExactly "$($script:leads['MissingSite']). The site was removed about 2026-12-10 14:15 (it was there at 2026-12-05 10:30)."
        }
        finally { [System.Globalization.CultureInfo]::CurrentCulture = $previous }
    }
}

Describe 'the dates, the exceptions and the findings that are not about a change' {
    It 'adds no date to a finding that an exception drops (<Check>)' -ForEach @(
        @{ Check = 'UnknownBinding'; Exception = @{ Check = 'UnknownBinding'; Site = 'SharePoint - 80' } }
        @{ Check = 'UnknownBinding'; Exception = @{ Check = 'UnknownBinding'; Server = 'SRVWFE1.contoso.com' } }
        @{ Check = 'UnknownBinding'; Exception = @{ Check = 'UnknownBinding'; Binding = '*:8080:probe.contoso.com' } }
        @{ Check = 'MissingBinding'; Exception = @{ Check = 'MissingBinding'; Site = 'sharepoint - 80' } }
        @{ Check = 'MissingBinding'; Exception = @{ Check = 'MissingBinding'; Binding = ':8081:app.contoso.com' } }
        @{ Check = 'PoolMismatch'; Exception = @{ Check = 'PoolMismatch'; Server = 'SRVWFE1' } }
        @{ Check = 'MissingSite'; Exception = @{ Check = 'MissingSite'; Site = 'SharePoint - 80' } }
        @{ Check = 'UnexpectedSite'; Exception = @{ Check = 'UnexpectedSite'; Server = 'SRVWFE1' } }
        @{ Check = 'PoolIdentity'; Exception = @{ Check = 'PoolIdentity'; Site = 'SharePoint - 80' } }
    ) {
        $states = $(if ($Check -in @('MissingBinding', 'MissingSite')) { @($true, $true, $false, $false) } else { @($false, $false, $true, $true) })
        $history = New-History -Versions (New-CaseVersions -Check $Check -States $states)
        $before = Get-CaseRows -Check $Check -History $history
        @(Get-CheckRow -Rows $before -Check $Check).Count | Should -Be 1
        $rows = Get-CaseRows -Check $Check -History $history -Setting (Get-Excepting -Exception $Exception)
        @(Get-CheckRow -Rows $rows -Check $Check).Count | Should -Be 0
        ($rows | ForEach-Object -Process { $_.Detail }) -join ' ' | Should -Not -Match '20\d\d-\d\d-\d\d \d\d:\d\d'
    }

    It 'dates only the binding that an exception leaves, and says nothing of the one that it takes out' {
        $want = New-Want
        $sites = @((New-Site -Bindings @((New-Bind), (New-Bind -Port 8080 -HostName 'probe.contoso.com'), (New-Bind -Port 8090 -HostName 'warm.contoso.com'))))
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com', 'http :8090:warm.contoso.com'))))
        )
        $servers = @((New-Srv -Sites $sites -Extra @{ History = (New-History -Versions $versions) }))
        $rows = Get-Rows -Want @($want) -Servers $servers -Setting (Get-Excepting -Exception @{ Check = 'UnknownBinding'; Binding = '*:8080:probe.contoso.com' })
        $found = Get-CheckRow -Rows $rows -Check 'UnknownBinding'
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly 'In IIS, not known to SharePoint: http *:8090:warm.contoso.com (added about 2026-12-10 14:15)'
        $rows = Get-Rows -Want @($want) -Servers $servers -Setting (Get-Excepting -Exception @{ Check = 'UnknownBinding'; Binding = '*:8090:warm.contoso.com' })
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -BeExactly 'In IIS, not known to SharePoint: http *:8080:probe.contoso.com (added about 2026-12-05 10:30)'
    }

    It 'dates the finding that an exception does not reach (another site, another server, another check)' {
        $history = New-History -Versions (New-CaseVersions -Check 'PoolMismatch' -States @($false, $false, $true, $true))
        foreach ($exception in @(
                @{ Check = 'PoolMismatch'; Site = 'Another site' }
                @{ Check = 'PoolMismatch'; Server = 'SRVWFE2' }
                @{ Check = 'UnexpectedSite'; Site = 'SharePoint - 80' }
            )) {
            $rows = Get-CaseRows -Check 'PoolMismatch' -History $history -Setting (Get-Excepting -Exception $exception)
            (Get-CheckRow -Rows $rows -Check 'PoolMismatch')[0].Detail | Should -Match 'since about 2026-12-10 14:15 \(before: ''Pool80''\)\.$'
        }
    }

    It 'keeps the dates off the site or the server that an exception for ConfigurationHistory names' -ForEach @(
        @{ Exception = @{ Check = 'ConfigurationHistory'; Site = 'SharePoint - 80' }; Dated = $false }
        @{ Exception = @{ Check = 'ConfigurationHistory'; Server = 'SRVWFE1.contoso.com' }; Dated = $false }
        @{ Exception = @{ Check = 'ConfigurationHistory'; Site = 'Another site' }; Dated = $true }
        @{ Exception = @{ Check = 'ConfigurationHistory'; Server = 'SRVWFE2' }; Dated = $true }
    ) {
        $history = New-History -Versions (New-CaseVersions -Check 'PoolMismatch' -States @($false, $false, $true, $true))
        $rows = Get-CaseRows -Check 'PoolMismatch' -History $history -Setting (Get-Excepting -Exception $Exception)
        $found = Get-CheckRow -Rows $rows -Check 'PoolMismatch'
        @($found).Count | Should -Be 1
        if ($Dated) { $found[0].Detail | Should -Match 'since about 2026-12-10' }
        else { $found[0].Detail | Should -BeExactly $script:leads['PoolMismatch'] }
    }

    It 'gives no date to a finding that is not about a value that changed (<Name>)' -ForEach @(
        @{ Name = 'ServerDifference'; Check = 'ServerDifference' }
        @{ Name = 'CertificateCoverage'; Check = 'CertificateCoverage' }
        @{ Name = 'UrlNotBound'; Check = 'UrlNotBound' }
        @{ Name = 'AmbiguousBinding'; Check = 'AmbiguousBinding' }
        @{ Name = 'AuthenticationMismatch'; Check = 'AuthenticationMismatch' }
        @{ Name = 'LoopbackCheck'; Check = 'LoopbackCheck' }
    ) {
        $https = @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'AAAA'))
        $historySite = { param($Bindings) New-HSite -Bindings $Bindings }
        $texts = @('https :443:portal.contoso.com', 'http :8080:warm.contoso.com')
        $history = New-History -Versions @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Bindings @('https :443:portal.contoso.com'))) -Pools @((New-HPool)))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Bindings $texts)) -Pools @((New-HPool)))
        )
        $cert = [PSCustomObject]@{ Thumbprint = 'AAAA'; Store = 'My'; Found = $true; Subject = 'CN=other.contoso.com'; Names = @('other.contoso.com') }
        $other = [PSCustomObject]@{ Thumbprint = 'BBBB'; Store = 'My'; Found = $true; Subject = 'CN=portal.contoso.com'; Names = @('portal.contoso.com') }
        $wantAuth = [PSCustomObject]@{ Windows = $true; Anonymous = $false; Basic = $false; Claims = $true; NtlmOnly = $false }
        $haveAuth = [PSCustomObject]@{ Anonymous = $true; Windows = $false; Basic = $false; Providers = @() }
        $loop = [PSCustomObject]@{ DisableLoopbackCheck = $null; BackConnectionHostNames = @(); Hosts = @([PSCustomObject]@{ Name = 'portal.contoso.com'; ResolvesToServer = $true }) }
        $wantExtra = @{}
        $siteExtra = @{}
        $serverExtra = @{ Certificates = @($cert) }
        $bindings = $https
        $servers = @()
        switch ($Check) {
            'ServerDifference' {
                $servers = @(
                    (New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Bindings $https)) -Extra @{ Certificates = @($cert); History = $history })
                    (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Bindings @((New-Bind -Protocol 'https' -HostName 'portal.contoso.com' -Thumbprint 'BBBB')))) -Extra @{ Certificates = @($other); History = $history })
                )
            }
            'CertificateCoverage' { $servers = @((New-Srv -Sites @((New-Site -Bindings $https)) -Extra @{ Certificates = @($cert); History = $history })) }
            'UrlNotBound' {
                $wantExtra = @{ Urls = @('http://warm.contoso.com:8080/') }
                $servers = @((New-Srv -Sites @((New-Site -Bindings $https)) -Extra @{ History = $history }))
            }
            'AmbiguousBinding' {
                $first = New-Site -Name 'SharePoint - 80' -Bindings @((New-Bind -Port 8080 -HostName 'warm.contoso.com'))
                $second = New-Site -Name 'Other site' -Id 200 -Bindings @((New-Bind -Port 8080 -HostName 'warm.contoso.com'))
                $servers = @((New-Srv -Sites @($first, $second) -Extra @{ History = $history }))
            }
            'AuthenticationMismatch' {
                $wantExtra = @{ Authentication = $wantAuth }
                $servers = @((New-Srv -Sites @((New-Site -Bindings $https -Extra @{ Authentication = $haveAuth })) -Extra @{ History = $history }))
            }
            'LoopbackCheck' { $servers = @((New-Srv -Sites @((New-Site -Bindings $https)) -Extra @{ Loopback = $loop; History = $history })) }
        }
        $withoutServers = @($servers | ForEach-Object -Process {
                $copy = [ordered]@{}
                foreach ($property in $_.PSObject.Properties) { if ($property.Name -ne 'History') { $copy[$property.Name] = $property.Value } }
                [PSCustomObject]$copy
            })
        $want = @((New-Want -Bindings $(if ($Check -eq 'AmbiguousBinding') { @((New-Bind -Port 8080 -HostName 'warm.contoso.com')) } else { $https }) -Extra $wantExtra))
        $rows = Get-Rows -Want $want -Servers $servers
        $baseline = Get-Rows -Want $want -Servers $withoutServers
        @(Get-CheckRow -Rows $rows -Check $Check).Count | Should -BeGreaterThan 0
        ConvertTo-Text -Rows $rows | Should -BeExactly (ConvertTo-Text -Rows $baseline)
        ($rows | ForEach-Object -Process { $_.Detail }) -join ' ' | Should -Not -Match '20\d\d-\d\d-\d\d \d\d:\d\d'
    }

    It 'dates each server from its own history, and not a server that has none' {
        $first = New-History -Versions (New-CaseVersions -Check 'PoolMismatch' -States @($false, $false, $true, $true))
        $second = New-History -Versions @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Pool 'Pool80')))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[3]) -Sites @((New-HSite -Pool 'PoolOther')))
        )
        $servers = @(
            (New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'PoolOther')) -Extra @{ History = $first })
            (New-Srv -Name 'SRVWFE2' -Sites @((New-Site -Pool 'PoolOther')) -Extra @{ History = $second })
            (New-Srv -Name 'SRVWFE3' -Sites @((New-Site -Pool 'PoolOther')) -Extra @{ History = $null })
            (New-Srv -Name 'SRVWFE4' -Sites @((New-Site -Pool 'PoolOther')))
        )
        $rows = Get-Rows -Want @((New-Want)) -Servers $servers
        $found = Get-CheckRow -Rows $rows -Check 'PoolMismatch'
        @($found).Count | Should -Be 4
        ($found | Where-Object -FilterScript { $_.Server -eq 'SRVWFE1' }).Detail | Should -Match 'since about 2026-12-10 14:15 \(before: ''Pool80''\)\.$'
        ($found | Where-Object -FilterScript { $_.Server -eq 'SRVWFE2' }).Detail | Should -Match 'since about 2026-12-12 09:45 \(before: ''Pool80''\)\.$'
        ($found | Where-Object -FilterScript { $_.Server -eq 'SRVWFE3' }).Detail | Should -BeExactly $script:leads['PoolMismatch']
        ($found | Where-Object -FilterScript { $_.Server -eq 'SRVWFE4' }).Detail | Should -BeExactly $script:leads['PoolMismatch']
    }

    It 'keeps the Verified rows, the order and the number of rows whatever the history says' {
        $good = New-Srv -Name 'SRVWFE2' -Sites @((New-Site)) -Extra @{ History = (New-History -Versions (New-CaseVersions -Check 'PoolMismatch' -States @($false, $false, $true, $true))) }
        $bad = New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'PoolOther')) -Extra @{ History = (New-History -Versions (New-CaseVersions -Check 'PoolMismatch' -States @($false, $false, $true, $true))) }
        $plain = @((New-Srv -Name 'SRVWFE2' -Sites @((New-Site))), (New-Srv -Name 'SRVWFE1' -Sites @((New-Site -Pool 'PoolOther'))))
        $rows = Get-Rows -Want @((New-Want)) -Servers @($good, $bad)
        $baseline = Get-Rows -Want @((New-Want)) -Servers $plain
        @($rows | ForEach-Object -Process { "$($_.Server)|$($_.Check)|$($_.Site)" }) | Should -Be @($baseline | ForEach-Object -Process { "$($_.Server)|$($_.Check)|$($_.Site)" })
        @(Get-CheckRow -Rows $rows -Check 'Verified').Count | Should -Be 1
        (Get-CheckRow -Rows $rows -Check 'Verified')[0].Server | Should -Be 'SRVWFE2'
    }

    It 'dates the findings of the same server in the same rows: a site with a pool and a binding that changed' {
        $want = New-Want
        $site = New-Site -Pool 'PoolOther' -Bindings @((New-Bind), (New-Bind -Port 8080 -HostName 'probe.contoso.com'))
        $versions = @(
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[0]) -Sites @((New-HSite -Pool 'Pool80' -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[1]) -Sites @((New-HSite -Pool 'PoolOther' -Bindings @('http :80:portal.contoso.com'))))
            (New-HVersion -Time (ConvertTo-Time -Text $script:stamps[2]) -Sites @((New-HSite -Pool 'PoolOther' -Bindings @('http :80:portal.contoso.com', 'http :8080:probe.contoso.com'))))
        )
        $rows = Get-Rows -Want @($want) -Servers @((New-Srv -Sites @($site) -Extra @{ History = (New-History -Versions $versions) }))
        (Get-CheckRow -Rows $rows -Check 'PoolMismatch')[0].Detail | Should -Match "since about 2026-12-05 10:30 \(before: 'Pool80'\)\.$"
        (Get-CheckRow -Rows $rows -Check 'UnknownBinding')[0].Detail | Should -Match '\(added about 2026-12-10 14:15\)$'
        @($rows | Where-Object -FilterScript { $_.Check -ne 'Verified' }).Count | Should -Be 2
    }
}

Describe 'the history that could not be read' {
    BeforeAll {
        function script:Get-NotChecked { param($Rows) @($Rows | Where-Object -FilterScript { $_.Check -eq 'NotChecked' }) }
        function script:Get-UnreadRows {
            param($Unread = @((New-Unread -Component 'ConfigurationHistory' -Reason 'Access is denied')), $Setting = $null, $Sites = $null, $Want = $null, $ServerExtra = @{})
            if ($null -eq $Sites) { $Sites = @((New-Site)) }
            if ($null -eq $Want) { $Want = @((New-Want)) }
            $extra = @{ Unread = @($Unread) }
            foreach ($key in @($ServerExtra.Keys)) { $extra[$key] = $ServerExtra[$key] }
            Get-Rows -Want $Want -Servers @((New-Srv -Sites $Sites -Extra $extra)) -Setting $Setting
        }
    }

    It 'gives one NotChecked row for the server, with no site' {
        $rows = Get-UnreadRows
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 1
        $found[0].Server | Should -BeExactly 'SRVWFE1'
        $found[0].Site | Should -BeExactly ''
        $found[0].Detail | Should -BeExactly 'Could not be read: the IIS configuration history (Access is denied): the dates of the changes were not added for this server.'
        $found[0].IsInfo | Should -BeTrue
        Get-Severity -Row $found[0] | Should -Be 'warn'
        $found[0].Recommendation | Should -Match 'not a finding about IIS'
        $found[0].Recommendation | Should -Match 'inetpub\\history'
        @($found[0].PSObject.Properties.Name) | Should -Be $script:columns
    }

    It 'shows the copy that could not be read when the reason names it' {
        $reason = 'CFGHISTORY_0000000012: the copy could not be read (Access is denied)'
        $found = Get-NotChecked -Rows (Get-UnreadRows -Unread @((New-Unread -Component 'ConfigurationHistory' -Reason $reason)))
        @($found).Count | Should -Be 1
        $found[0].Site | Should -BeExactly ''
        $found[0].Detail | Should -BeExactly "Could not be read: the IIS configuration history ($reason): the dates of the changes were not added for this server."
        $found[0].Detail | Should -Match 'CFGHISTORY_0000000012'
    }

    It 'leaves the reason out when there is none (<Name>)' -ForEach @(
        @{ Name = 'an empty reason'; Unread = { @((New-Unread -Component 'ConfigurationHistory' -Reason '')) } }
        @{ Name = 'a plain name'; Unread = { @('ConfigurationHistory') } }
        @{ Name = 'the case of the name'; Unread = { @((New-Unread -Component 'CONFIGURATIONHISTORY')) } }
    ) {
        $rows = Get-UnreadRows -Unread (& $Unread)
        (Get-NotChecked -Rows $rows)[0].Detail | Should -BeExactly 'Could not be read: the IIS configuration history: the dates of the changes were not added for this server.'
    }

    It 'keeps the Verified rows of every site of the server' {
        $sites = @((New-Site -Name 'SharePoint - 80'), (New-Site -Name 'SharePoint - 8080' -Id 200 -Bindings @((New-Bind -Port 8080))))
        $want = @((New-Want -Name 'SharePoint - 80'), (New-Want -Name 'SharePoint - 8080' -Bindings @((New-Bind -Port 8080))))
        $rows = Get-UnreadRows -Sites $sites -Want $want
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
        $verified = @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site.Length -gt 0 })
        @($verified | ForEach-Object -Process { $_.Site } | Sort-Object) | Should -Be @('SharePoint - 80', 'SharePoint - 8080')
        @($rows | ForEach-Object -Process { $_.Check }) | Should -Be @('NotChecked', 'Verified', 'Verified')
    }

    It 'does not take away the Verified row of the loopback of the server' {
        $loop = [PSCustomObject]@{ DisableLoopbackCheck = 1; BackConnectionHostNames = @(); Hosts = @([PSCustomObject]@{ Name = 'portal.contoso.com'; ResolvesToServer = $true }) }
        $rows = Get-UnreadRows -ServerExtra @{ Loopback = $loop }
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' -and $_.Site -eq '' }).Count | Should -Be 1
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
    }

    It 'is one row for the server when the loopback could not be read as well' {
        $rows = Get-UnreadRows -Unread @((New-Unread -Component 'Loopback' -Reason 'registry not reachable'), (New-Unread -Component 'ConfigurationHistory' -Reason 'Access is denied'))
        $found = Get-NotChecked -Rows $rows
        @($found).Count | Should -Be 1
        $found[0].Detail | Should -BeExactly 'Could not be read: the loopback settings (registry not reachable): the check LoopbackCheck was not done for this server. | Could not be read: the IIS configuration history (Access is denied): the dates of the changes were not added for this server.'
    }

    It 'gives one row for each server that could not read it, and none for the others' {
        $servers = @(
            (New-Srv -Name 'SRVWFE1' -Extra @{ Unread = @((New-Unread -Component 'ConfigurationHistory' -Reason 'a')) })
            (New-Srv -Name 'SRVWFE2')
            (New-Srv -Name 'SRVWFE3' -Extra @{ Unread = @((New-Unread -Component 'ConfigurationHistory' -Reason 'b')) })
        )
        $rows = Get-Rows -Want @((New-Want)) -Servers $servers
        $found = Get-NotChecked -Rows $rows
        @($found | ForEach-Object -Process { $_.Server } | Sort-Object) | Should -Be @('SRVWFE1', 'SRVWFE3')
        @($found | ForEach-Object -Process { $_.Site } | Select-Object -Unique) | Should -Be @('')
    }

    It 'is not dropped by an exception (<Name>)' -ForEach @(
        @{ Name = 'NotChecked'; Exception = @{ Check = 'NotChecked'; Server = 'SRVWFE1' } }
        @{ Name = 'ConfigurationHistory by server'; Exception = @{ Check = 'ConfigurationHistory'; Server = 'SRVWFE1' } }
        @{ Name = 'ConfigurationHistory by site'; Exception = @{ Check = 'ConfigurationHistory'; Site = 'SharePoint - 80' } }
    ) {
        $rows = Get-UnreadRows -Setting (Get-Excepting -Exception $Exception)
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
    }

    It 'is not given when ConfigurationHistory is turned off, whatever the case, and the Verified rows stay' {
        $rows = Get-UnreadRows -Setting (Get-Disabled -Check 'configurationHISTORY')
        @(Get-NotChecked -Rows $rows).Count | Should -Be 0
        @($rows | Where-Object -FilterScript { $_.Check -eq 'Verified' }).Count | Should -Be 1
        $other = Get-UnreadRows -Setting (Get-Disabled -Check 'LoopbackCheck')
        @(Get-NotChecked -Rows $other).Count | Should -Be 1
    }

    It 'is given whether or not the server has a finding about a change, and does not date anything' {
        $rows = Get-UnreadRows -Sites @((New-Site -Pool 'PoolOther'))
        @(Get-NotChecked -Rows $rows).Count | Should -Be 1
        (Get-CheckRow -Rows $rows -Check 'PoolMismatch')[0].Detail | Should -BeExactly $script:leads['PoolMismatch']
        @($rows | ForEach-Object -Process { $_.Check } | Sort-Object) | Should -Be @('NotChecked', 'PoolMismatch')
    }

    It 'says nothing for a server that could not be read, and for a site that is not in IIS' {
        $off = Get-Rows -Want @((New-Want)) -Servers @((New-Srv -Extra @{ Read = $false; Unread = @((New-Unread -Component 'ConfigurationHistory')) }))
        @($off).Count | Should -Be 0
    }
}
