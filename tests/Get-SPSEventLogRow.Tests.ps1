# Behavioural tests for the judgement of the events to watch (#151): Get-SPSEventDetail (what an event says, private, pure) and
# Get-SPSEventLogRow (the rows of the Event Log section for the events of one server, private, pure). The read has its own file.
# The events have the shape that the collector hands over: Id, Provider, Level, Time, Strings (the insertion strings of the
# event) and Message (its first line). The names are neutral.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    $script:spf = 'Microsoft-SharePoint Products-SharePoint Foundation'
    $script:t0 = [datetime]'2026-12-02T06:00:00'

    function script:New-Evt {
        param([int]$Id = 1000, [string]$Provider = 'Contoso-Provider', [string]$Level = 'Error', [datetime]$Time = $script:t0, $Strings = @(), $Message = '')
        [PSCustomObject]@{ Id = $Id; Provider = $Provider; Level = $Level; Time = $Time; Strings = @($Strings); Message = $Message }
    }
    # The event 8313 of SharePoint Foundation, with the nine insertion strings that it has on a real farm
    function script:New-Endpoint {
        param([string]$Process = 'OWSTIMER', $Active = 3, $Failed = 1, [string]$Url = 'http://srvapp2.contoso.com:32843/11111111111111111111111111111111/ProfileService.svc', [datetime]$Time = $script:t0)
        $uri = 'urn:schemas-microsoft-com:sharepoint:service:22222222222222222222222222222222#authority=urn:uuid:33333333333333333333333333333333&authority=https://srvapp1.contoso.com:32844/Topology/topology.svc'
        New-Evt -Id 8313 -Provider $script:spf -Time $Time -Strings @('EndpointFailure', $Process, '5700', 'DefaultDomain', '1', $uri, "$Active", "$Failed", $Url) -Message 'A failure was reported when trying to invoke a service application: EndpointFailure'
    }
    function script:Get-Setting { param($Config) Get-SPSWeatherEventLogSetting -Config $Config }
    function script:Get-Severity {
        param($Row)
        InModuleScope SPSWeather.Common -Parameters @{ R = $Row } { param($R) Get-SPSWeatherRowSeverity -Row $R }
    }
    function script:Get-Detail {
        param($EventFact)
        InModuleScope SPSWeather.Common -Parameters @{ E = $EventFact } { param($E) Get-SPSEventDetail -EventFact $E }
    }
    function script:Get-Rows {
        param($Setting, $Events = @(), [string]$Server = 'SRVAPP1', [int]$TruncatedAt = 0)
        $found = InModuleScope SPSWeather.Common -Parameters @{ A = @{ Farm = 'CONTENT'; Server = $Server; Setting = $Setting; EventFact = @($Events); TruncatedAt = $TruncatedAt } } {
            param($A)
            @(Get-SPSEventLogRow @A)
        }
        # One row is not an array on Windows PowerShell 5.1: hand back a real array
        $list = @()
        if ($null -ne $found) { $list = @($found) }
        , $list
    }
    $script:columns = @('Farm', 'Server', 'ID', 'Severity', 'Name', 'Count', 'Detail', 'LastSeen', 'FindingKey')
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSEventDetail' {
    Context 'the event 8313 (EndpointFailure) of SharePoint Foundation' {
        It 'names the process, the service and the server of the endpoint that failed' {
            $d = Get-Detail -EventFact (New-Endpoint)
            $d.Kind | Should -Be 'EndpointFailure'
            $d.Process | Should -Be 'OWSTIMER'
            $d.Service | Should -Be 'ProfileService.svc'
            $d.EndpointHost | Should -Be 'srvapp2.contoso.com'
            $d.Active | Should -Be 3
            $d.Failed | Should -Be 1
            $d.Key | Should -Be 'srvapp2.contoso.com|ProfileService.svc'
            $d.Text | Should -Be 'OWSTIMER: ProfileService.svc on srvapp2.contoso.com (active 3, failed 1)'
        }

        It 'does not let the process, the numbers of endpoints or the identifiers of the service split the key' {
            $a = Get-Detail -EventFact (New-Endpoint -Process 'OWSTIMER' -Active 3 -Failed 1)
            $b = Get-Detail -EventFact (New-Endpoint -Process 'w3wp' -Active 2 -Failed 2 -Url 'http://srvapp2.contoso.com:32843/99999999999999999999999999999999/ProfileService.svc')
            $a.Key | Should -Be $b.Key
        }

        It 'tells two services, and two servers, apart' {
            $profileKey = (Get-Detail -EventFact (New-Endpoint)).Key
            $search = (Get-Detail -EventFact (New-Endpoint -Url 'http://srvapp2.contoso.com:32843/11111111111111111111111111111111/SearchService.svc')).Key
            $other = (Get-Detail -EventFact (New-Endpoint -Url 'http://srvapp3.contoso.com:32843/11111111111111111111111111111111/ProfileService.svc')).Key
            @($profileKey, $search, $other | Select-Object -Unique).Count | Should -Be 3
        }

        It 'reads the endpoint written with <Name>' -ForEach @(
            @{ Name = 'https and no port'; Url = 'https://SRVAPP2.Contoso.com/aaaa/ProfileService.svc'; HostName = 'srvapp2.contoso.com'; Service = 'ProfileService.svc' }
            @{ Name = 'a short name'; Url = 'http://srvapp2:32843/aaaa/SearchService.svc'; HostName = 'srvapp2'; Service = 'SearchService.svc' }
            @{ Name = 'a dot at the end'; Url = 'http://srvapp2:32843/aaaa/SearchService.svc.'; HostName = 'srvapp2'; Service = 'SearchService.svc' }
            @{ Name = 'a space around it'; Url = ' http://srvapp2:32843/aaaa/MetadataWebService.svc '; HostName = 'srvapp2'; Service = 'MetadataWebService.svc' }
        ) {
            $d = Get-Detail -EventFact (New-Endpoint -Url $Url)
            $d.Kind | Should -Be 'EndpointFailure'
            $d.EndpointHost | Should -BeExactly $HostName
            $d.Service | Should -BeExactly $Service
        }

        It 'leaves the numbers out of the text when they are not numbers' {
            $d = Get-Detail -EventFact (New-Endpoint -Active 'x' -Failed '')
            $d.Kind | Should -Be 'EndpointFailure'
            $d.Active | Should -BeNullOrEmpty
            $d.Failed | Should -BeNullOrEmpty
            $d.Text | Should -Be 'OWSTIMER: ProfileService.svc on srvapp2.contoso.com'
        }

        It 'reads an event whose first string is not EndpointFailure, when the endpoint is there' {
            $e = New-Endpoint
            $e.Strings[0] = 'Something'
            (Get-Detail -EventFact $e).Kind | Should -Be 'EndpointFailure'
        }
    }

    Context 'an event that is not shaped like that' {
        It 'falls back to the first line of the message (<Name>)' -ForEach @(
            @{ Name = 'another ID'; Make = { $e = New-Endpoint; $e.Id = 8314; $e } }
            @{ Name = 'another provider'; Make = { $e = New-Endpoint; $e.Provider = 'Contoso-Provider'; $e } }
            @{ Name = 'too few strings'; Make = { $e = New-Endpoint; $e.Strings = @('EndpointFailure', 'w3wp'); $e } }
            @{ Name = 'a string that is not a URL'; Make = { $e = New-Endpoint -Url 'not a url'; $e } }
            @{ Name = 'no strings'; Make = { $e = New-Endpoint; $e.Strings = $null; $e } }
            @{ Name = 'an address without a service'; Make = { $e = New-Endpoint -Url 'http://srvapp2.contoso.com:32843/'; $e } }
        ) {
            $e = & $Make
            $d = Get-Detail -EventFact $e
            $d.Kind | Should -Be 'Message'
            $d.Key | Should -Be ''
            $d.Text | Should -Be 'A failure was reported when trying to invoke a service application: EndpointFailure'
        }

        It 'keeps one line, without control characters, cut at 200 characters' {
            (Get-Detail -EventFact (New-Evt -Message "first line`r`nsecond line")).Text | Should -Be 'first line'
            (Get-Detail -EventFact (New-Evt -Message "`r`n  `r`nfirst  `t line`0 end")).Text | Should -Be 'first line end'
            $long = Get-Detail -EventFact (New-Evt -Message ('x' * 500))
            $long.Text.Length | Should -BeLessOrEqual 200
            $long.Text | Should -Match '\.\.\.$'
            (Get-Detail -EventFact (New-Evt -Message ('y' * 200))).Text | Should -Be ('y' * 200)
        }

        It 'gives an empty text when there is nothing to say' {
            (Get-Detail -EventFact (New-Evt -Message $null)).Text | Should -Be ''
            (Get-Detail -EventFact (New-Evt -Message '')).Text | Should -Be ''
        }
    }
}

Describe 'Get-SPSEventLogRow' {
    Context 'what is reported' {
        It 'reports only the IDs that are listed, whatever their level, and nothing else' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(2000) } }
            $rows = Get-Rows -Setting $s -Events @(
                (New-Evt -Id 1000 -Level 'Error'), (New-Evt -Id 2000 -Level 'Warning'), (New-Evt -Id 1000 -Level 'Critical'), (New-Evt -Id 3000 -Level 'Error')
            )
            @($rows | ForEach-Object -Process { $_.ID } | Sort-Object) | Should -Be @(1000, 2000)
        }

        It 'does not report an ID that is excluded, and an exclusion wins over the lists' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(2000); Exclude = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000), (New-Evt -Id 2000))
            @($rows | ForEach-Object -Process { $_.ID }) | Should -Be @(2000)
        }

        It 'lets an exclusion win over a listing, whatever the provider of either (<Name>)' -ForEach @(
            @{ Name = 'an ID excluded for all providers, listed for one'; Config = @{ Alert = @(@{ Id = 1000; Provider = 'Contoso-Provider' }); Exclude = @(1000) }; Expected = 0 }
            @{ Name = 'an ID listed for all providers, excluded for one'; Config = @{ Alert = @(1000); Exclude = @(@{ Id = 1000; Provider = 'Contoso-Provider' }) }; Expected = 1 }
        ) {
            $s = Get-Setting -Config @{ EventLog = $Config }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'Contoso-Provider'), (New-Evt -Id 1000 -Provider 'Other-Provider'))
            @($rows | Where-Object -FilterScript { $_.ID -eq 1000 }).Count | Should -Be $Expected
            if ($Expected -eq 1) { ($rows | Where-Object -FilterScript { $_.ID -eq 1000 }).Name | Should -Be 'Other-Provider' }
        }

        It 'matches the provider when the entry has one, whatever its case' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(@{ Id = 1000; Provider = 'Contoso-Provider' }) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'CONTOSO-PROVIDER'), (New-Evt -Id 1000 -Provider 'Other-Provider'))
            @($rows).Count | Should -Be 1
            $rows[0].Name | Should -Be 'CONTOSO-PROVIDER'
            $rows[0].Count | Should -Be 1
        }

        It 'takes an ID of Alert for an alert even when a warning names the same ID for one provider' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(@{ Id = 1000; Provider = 'Contoso-Provider' }) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'Contoso-Provider'))
            $rows[0].Severity | Should -Be 'Error'
        }

        It 'does not merge two providers that use the same ID' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'Provider-A'), (New-Evt -Id 1000 -Provider 'Provider-B'), (New-Evt -Id 1000 -Provider 'Provider-B'))
            @($rows).Count | Should -Be 2
            ($rows | Where-Object -FilterScript { $_.Name -eq 'Provider-B' }).Count | Should -Be 2
        }

        It 'counts the events of a group and shows the time of the last one' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @(
                (New-Evt -Id 1000 -Time ([datetime]'2026-12-02T03:10:00')), (New-Evt -Id 1000 -Time ([datetime]'2026-12-02T05:45:30')), (New-Evt -Id 1000 -Time ([datetime]'2026-12-01T23:00:00'))
            )
            $rows[0].Count | Should -Be 3
            $rows[0].LastSeen | Should -Be '2026-12-02 05:45'
        }

        It 'gives the row the key of its finding, which does not change with the count or the numbers' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }
            $a = (Get-Rows -Setting $s -Events @((New-Endpoint -Active 3 -Failed 1)))[0]
            $b = (Get-Rows -Setting $s -Events @((New-Endpoint -Active 1 -Failed 3), (New-Endpoint -Process 'w3wp')))[0]
            $a.FindingKey | Should -Be 'srvapp2.contoso.com|ProfileService.svc'
            $b.FindingKey | Should -Be $a.FindingKey
        }

        It 'fills the row' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'Contoso-Provider' -Message 'the disk is full'))
            $rows[0].Farm | Should -Be 'CONTENT'
            $rows[0].Server | Should -Be 'SRVAPP1'
            $rows[0].ID | Should -Be 1000
            $rows[0].Name | Should -Be 'Contoso-Provider'
            $rows[0].Severity | Should -Be 'Error'
            $rows[0].Detail | Should -Be 'the disk is full'
        }

        It 'takes the detail of the last event of the group' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @(
                (New-Evt -Id 1000 -Time ([datetime]'2026-12-02T05:00:00') -Message 'newest'), (New-Evt -Id 1000 -Time ([datetime]'2026-12-02T01:00:00') -Message 'oldest')
            )
            $rows[0].Detail | Should -Be 'newest'
        }
    }

    Context 'the severity' {
        It 'is an alert for an ID of Alert, and a warning for an ID of Warning, from the first event' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); Warning = @(2000) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000), (New-Evt -Id 2000), (New-Evt -Id 2000), (New-Evt -Id 2000))
            ($rows | Where-Object -FilterScript { $_.ID -eq 1000 }).Severity | Should -Be 'Error'
            ($rows | Where-Object -FilterScript { $_.ID -eq 2000 }).Severity | Should -Be 'Warning'
            Get-Severity -Row ($rows | Where-Object -FilterScript { $_.ID -eq 1000 }) | Should -Be 'fail'
            Get-Severity -Row ($rows | Where-Object -FilterScript { $_.ID -eq 2000 }) | Should -Be 'warn'
        }

        It 'is a warning below AlertFromCount and an alert from it, for an ID of Alert (<Count> events)' -ForEach @(
            @{ Count = 1; Expected = 'Warning' }
            @{ Count = 2; Expected = 'Warning' }
            @{ Count = 3; Expected = 'Error' }
            @{ Count = 4; Expected = 'Error' }
        ) {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); AlertFromCount = 3 } }
            $rows = Get-Rows -Setting $s -Events @(1..$Count | ForEach-Object -Process { New-Evt -Id 1000 })
            $rows[0].Count | Should -Be $Count
            $rows[0].Severity | Should -Be $Expected
        }

        It 'does not turn a warning into an alert, however many events there are' {
            $s = Get-Setting -Config @{ EventLog = @{ Warning = @(2000); AlertFromCount = 1 } }
            $rows = Get-Rows -Setting $s -Events @(1..20 | ForEach-Object -Process { New-Evt -Id 2000 })
            $rows[0].Severity | Should -Be 'Warning'
        }

        It 'counts the events of one group, not the events of the server' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); AlertFromCount = 3 } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000 -Provider 'Provider-A'), (New-Evt -Id 1000 -Provider 'Provider-A'), (New-Evt -Id 1000 -Provider 'Provider-B'), (New-Evt -Id 1000 -Provider 'Provider-B'))
            @($rows | ForEach-Object -Process { $_.Severity }) | Should -Be @('Warning', 'Warning')
        }
    }

    Context 'the event 8313' {
        It 'has one row for each service and each server of the endpoint, with the detail' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }
            $events = @(
                (New-Endpoint -Process 'OWSTIMER' -Time ([datetime]'2026-12-02T03:00:00')),
                (New-Endpoint -Process 'OWSTIMER' -Time ([datetime]'2026-12-02T04:00:00')),
                (New-Endpoint -Process 'w3wp' -Active 2 -Failed 2 -Time ([datetime]'2026-12-02T05:30:00')),
                (New-Endpoint -Url 'http://srvapp1.contoso.com:32843/44444444444444444444444444444444/SearchService.svc' -Active 1 -Failed 1 -Time ([datetime]'2026-12-02T02:00:00'))
            )
            $rows = Get-Rows -Setting $s -Events $events
            @($rows).Count | Should -Be 2
            $profileRow = $rows | Where-Object -FilterScript { $_.Detail -match 'ProfileService' }
            $profileRow.Count | Should -Be 3
            $profileRow.LastSeen | Should -Be '2026-12-02 05:30'
            $profileRow.Detail | Should -Be 'OWSTIMER/w3wp: ProfileService.svc on srvapp2.contoso.com (active 2, failed 2)'
            $profileRow.Name | Should -Be $spf
            $search = $rows | Where-Object -FilterScript { $_.Detail -match 'SearchService' }
            $search.Count | Should -Be 1
            $search.Detail | Should -Be 'OWSTIMER: SearchService.svc on srvapp1.contoso.com (active 1, failed 1)'
        }

        It 'takes the numbers of endpoints from the last event' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }
            $rows = Get-Rows -Setting $s -Events @((New-Endpoint -Active 1 -Failed 3 -Time ([datetime]'2026-12-02T01:00:00')), (New-Endpoint -Active 3 -Failed 1 -Time ([datetime]'2026-12-02T05:00:00')))
            $rows[0].Detail | Should -Match 'active 3, failed 1'
        }

        It 'falls back to the message for an event of the same ID that does not have the strings' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(8313) } }
            $e = New-Endpoint
            $e.Strings = @()
            $rows = Get-Rows -Setting $s -Events @($e)
            $rows[0].Detail | Should -Be 'A failure was reported when trying to invoke a service application: EndpointFailure'
        }
    }

    Context 'nothing to report' {
        It 'gives one row that says so (<Name>)' -ForEach @(
            @{ Name = 'no event'; EventIds = @() }
            @{ Name = 'only events that are not listed'; EventIds = @(3000) }
            @{ Name = 'only events that are excluded'; EventIds = @(1000); Exclude = @(1000) }
        ) {
            $config = @{ EventLog = @{ Alert = @(1000); Warning = @(2000) } }
            if ($Exclude) { $config.EventLog.Exclude = $Exclude }
            $rows = Get-Rows -Setting (Get-Setting -Config $config) -Events @($EventIds | ForEach-Object -Process { New-Evt -Id $_ })
            @($rows).Count | Should -Be 1
            $rows[0].ID | Should -Be 'Non Applicable'
            $rows[0].Severity | Should -Be 'Non Applicable'
            $rows[0].Name | Should -Be 'No watched event found the last 24h'
            $rows[0].Count | Should -Be '0'
            $rows[0].Detail | Should -Be ''
            $rows[0].LastSeen | Should -Be ''
            Get-Severity -Row $rows[0] | Should -Be 'ok'
        }

        It 'says the window of the configuration' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000); LookbackHours = 6 } }
            (Get-Rows -Setting $s -Events @())[0].Name | Should -Be 'No watched event found the last 6h'
        }

        It 'does not stop on events that have no strings, no message or no time' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $bare = [PSCustomObject]@{ Id = 1000; Provider = 'Contoso-Provider'; Level = 'Error'; Time = $null; Strings = $null; Message = $null }
            { Get-Rows -Setting $s -Events @($bare) } | Should -Not -Throw
            (Get-Rows -Setting $s -Events @($bare))[0].LastSeen | Should -Be ''
        }
    }

    Context 'the shape of the rows' {
        It 'has the same columns, in the same order, in every row (the report takes them from the first row)' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000, 8313) } }
            $some = Get-Rows -Setting $s -Events @((New-Evt -Id 1000), (New-Endpoint)) -TruncatedAt 500
            $none = Get-Rows -Setting $s -Events @()
            foreach ($row in @($some) + @($none)) {
                @($row.PSObject.Properties.Name) | Should -Be $columns
            }
        }

        It 'lists the alerts first, then the more frequent, then by ID' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000, 1001); Warning = @(2000); AlertFromCount = 2 } }
            $events = @((New-Evt -Id 2000), (New-Evt -Id 2000), (New-Evt -Id 2000), (New-Evt -Id 1001), (New-Evt -Id 1001), (New-Evt -Id 1000), (New-Evt -Id 1000), (New-Evt -Id 1000))
            $rows = Get-Rows -Setting $s -Events $events
            @($rows | ForEach-Object -Process { "$($_.ID)/$($_.Severity)/$($_.Count)" }) | Should -Be @('1000/Error/3', '1001/Error/2', '2000/Warning/3')
        }

        It 'says when only the latest events were read, without making it an alert' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            $rows = Get-Rows -Setting $s -Events @((New-Evt -Id 1000)) -TruncatedAt 500
            @($rows).Count | Should -Be 2
            $note = $rows | Where-Object -FilterScript { $_.ID -eq 'Non Applicable' }
            $note.Name | Should -Match '500'
            $note.Severity | Should -Be 'Non Applicable'
            Get-Severity -Row $note | Should -Be 'ok'
            ($rows | Where-Object -FilterScript { $_.ID -eq 1000 }).Count | Should -Be 1
        }

        It 'does not say it when the events were not cut' {
            $s = Get-Setting -Config @{ EventLog = @{ Alert = @(1000) } }
            @((Get-Rows -Setting $s -Events @((New-Evt -Id 1000)))).Count | Should -Be 1
        }
    }
}
