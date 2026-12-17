# Behavioural tests for the cards of the dashboard (#189): nine areas, what needs attention first, then what was verified, and the percentage
# and the weather that count one unit for each kind of check.

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force

    function script:New-Row {
        param($Extra = @{}, [bool]$IsInfo = $true, [string]$Recommendation = '')
        $row = [ordered]@{ Farm = 'CONTENT'; IsInfo = $IsInfo; Recommendation = $Recommendation }
        foreach ($key in $Extra.Keys) { $row[$key] = $Extra[$key] }
        [PSCustomObject]$row
    }
    function script:Get-Dashboard {
        param($Section, [string]$Language = 'en-US')
        $report = [PSCustomObject]@{}
        foreach ($name in $Section.Keys) { $report | Add-Member -MemberType NoteProperty -Name $name -Value @($Section[$name]) }
        $file = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('spsw-cards-' + [guid]::NewGuid().ToString('N') + '.html')
        try {
            [void](Export-SPSWeatherReport -InputObject $report -OutputFile $file -Farm 'CONTENT' -Application 'zebes' -Environment 'PROD' -Language $Language)
            return (Get-Content -Path $file -Raw -Encoding UTF8)
        }
        finally { Remove-Item -Path $file -Force -ErrorAction SilentlyContinue }
    }
    function script:Get-Cards {
        param([string]$Html)
        $cards = New-Object -TypeName System.Collections.ArrayList
        foreach ($chunk in @($Html.Split([string[]]@('<div class="card">'), [System.StringSplitOptions]::None) | Select-Object -Skip 1)) {
            $card = $chunk.Split([string[]]@('<div class="foot">'), [System.StringSplitOptions]::None)[0]
            $title = [regex]::Match($card, '<h4>(.*?)</h4><div class="st (\w+)">(.*?)</div>')
            $lines = @([regex]::Matches($card, '<div class="rowline"><span>(.*?)</span><span class="v (\w+)">(.*?)</span></div>(<div class="vsent">(.*?)</div>)?') | ForEach-Object {
                    [PSCustomObject]@{ Label = $_.Groups[1].Value; Class = $_.Groups[2].Value; Text = $_.Groups[3].Value; Sentence = $_.Groups[5].Value }
                })
            [void]$cards.Add([PSCustomObject]@{ Title = [System.Net.WebUtility]::HtmlDecode($title.Groups[1].Value); Class = $title.Groups[2].Value; Pill = $title.Groups[3].Value; Lines = $lines })
        }
        , @($cards)
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'The cards of the dashboard' {
    It 'are the areas of the report, in order, and an area with nothing to say has no card' {
        $html = Get-Dashboard @{
            SQLDatabaseStatus  = @(New-Row @{ Name = 'DB1' })
            SPUpgradeStatus    = @(New-Row @{ server = 'WFE1' })
            SYSLastRebootStatus = @(New-Row)
            IISWebSiteCertStatus = @(New-Row @{ Server = 'WFE1' })
        }
        $cards = Get-Cards $html
        @($cards | ForEach-Object { $_.Title }) | Should -Be @('Farm health', 'Security', 'Servers', 'Databases')
    }

    It 'names the cards in French' {
        $html = Get-Dashboard -Language 'fr-FR' -Section @{ SQLDatabaseStatus = @(New-Row @{ Name = 'DB1' }); IISWebSiteCertStatus = @(New-Row @{ Server = 'WFE1' }) }
        @((Get-Cards $html) | ForEach-Object { $_.Title }) | Should -Be @('Sécurité', 'Bases de données')
    }

    It 'puts what needs attention first, then what was verified' {
        $html = Get-Dashboard @{
            SPUpgradeStatus  = @(New-Row @{ server = 'WFE1' })
            SPHealthAnalyzer = @([PSCustomObject]@{ severity = '2 - Warning'; title = 'x'; category = 'Performance' })
            SPFailedTimerJobs = @(New-Row @{ server = 'APP1' } -IsInfo $false)
        }
        $card = (Get-Cards $html)[0]
        $card.Title | Should -Be 'Farm health'
        $card.Class | Should -Be 'fail'
        @($card.Lines | ForEach-Object { $_.Class }) | Should -Be @('fail', 'warn', 'ok')
    }

    It 'says that a section was verified, with the sentence of its one verified row' {
        $sentence = 'HTTP/portal.contoso.com is registered on CONTOSO\svcpool and on no other account.'
        $html = Get-Dashboard @{ KerberosSpnStatus = @(New-Row @{ Check = 'Verified'; Detail = $sentence }) }
        $line = (Get-Cards $html)[0].Lines[0]
        $line.Text | Should -Be '1 verified'
        [System.Net.WebUtility]::HtmlDecode($line.Sentence) | Should -Be $sentence
    }

    It 'says a note when the row has a Note and no Detail' {
        $html = Get-Dashboard @{ SPSLimitStatus = @(New-Row @{ Limit = 'ManagedPaths'; Status = 'Verified'; Note = '2 managed paths were judged.' }) }
        (Get-Cards $html)[0].Lines[0].Sentence | Should -Be '2 managed paths were judged.'
    }

    It 'counts what was verified, without a sentence, when there are several verified rows' {
        $html = Get-Dashboard @{ OfficeOnlineStatus = @((New-Row @{ Check = 'Verified'; Detail = 'a' }), (New-Row @{ Check = 'Verified'; Detail = 'b' })) }
        $line = (Get-Cards $html)[0].Lines[0]
        $line.Text | Should -Be '2 verified'
        $line.Sentence | Should -BeNullOrEmpty
    }

    It 'keeps the plain count of the rows that were not said to be verified' {
        $html = Get-Dashboard @{ SQLDatabaseStatus = @(1..33 | ForEach-Object { New-Row @{ Name = "DB$_" } }) }
        (Get-Cards $html)[0].Lines[0].Text | Should -Be '33 OK'
    }

    It 'says what was verified on its own line, after what needs attention, in a section that has both' {
        $html = Get-Dashboard @{
            WebApplicationsStatus = @(
                (New-Row @{ WebApplication = 'Intranet'; Check = 'Verified'; Detail = 'The settings of Intranet are in line.' })
                (New-Row @{ WebApplication = 'Extranet'; Check = 'Setting'; Detail = 'x' } -IsInfo $false))
        }
        $lines = @((Get-Cards $html)[0].Lines)
        @($lines | ForEach-Object { $_.Text }) | Should -Be @('1 alert', '1 verified')
        $lines[0].Class | Should -Be 'fail'
        $lines[1].Sentence | Should -Be 'The settings of Intranet are in line.'
    }

    It 'says the verified rows apart from the other rows that are fine' {
        $html = Get-Dashboard @{
            WebApplicationsStatus = @(
                (New-Row @{ Check = 'Verified'; Detail = 'a' })
                (New-Row @{ Check = 'Setting'; Detail = 'b' })
                (New-Row @{ Check = 'Setting'; Detail = 'c' }))
        }
        @((Get-Cards $html)[0].Lines | ForEach-Object { $_.Text }) | Should -Be @('2 OK', '1 verified')
    }

    It 'leaves a section that holds only information out of the bar of its card' {
        $html = Get-Dashboard @{
            SYSDiskUsageStatus  = @(New-Row @{ Server = 'S1'; DriveLetter = 'C' } -IsInfo $false)
            SYSLastRebootStatus = @([PSCustomObject]@{ Farm = 'CONTENT'; Server = 'S1'; LastReboot = '2026-12-01' })
        }
        $html | Should -Match 'class="bar"><i style="width:0%;background:#2fae66"></i><i style="width:0%;background:#e8923a"></i><i style="width:100%;background:#e24a4a"></i>'
    }

    It 'cuts a long sentence' {
        $long = ('word ' * 60).Trim()
        $html = Get-Dashboard @{ KerberosSpnStatus = @(New-Row @{ Check = 'Verified'; Detail = $long }) }
        $sentence = (Get-Cards $html)[0].Lines[0].Sentence
        $sentence.Length | Should -BeLessOrEqual 150
        $sentence | Should -Match '\.\.\.$'
    }

    It 'shows a section that is split between two areas in each card, and its table of detail once' {
        $html = Get-Dashboard @{
            SPSLimitStatus = @(
                (New-Row @{ Limit = 'ContentDatabasesPerFarm'; Status = 'Verified'; Note = 'ok' })
                (New-Row @{ Limit = 'WebApplicationsPerFarm'; Status = 'Verified'; Note = 'ok' }))
        }
        @((Get-Cards $html) | ForEach-Object { $_.Title }) | Should -Be @('Web applications', 'Databases')
        ([regex]::Matches($html, '<details class="sec" id="d-SPSLimitStatus"')).Count | Should -Be 1
    }

    It 'sends the end of support of a version to Security and the other checks to Versions' {
        $html = Get-Dashboard @{
            VersionWindowsServerStatus = @(
                (New-Row @{ Server = 'WFE1'; Product = 'Windows Server'; Check = 'LifecycleEnded'; Detail = 'ended' } -IsInfo $false)
                (New-Row @{ Server = 'WFE1'; Product = 'Windows Server'; Check = 'Verified'; Detail = 'fine' }))
        }
        $cards = Get-Cards $html
        @($cards | ForEach-Object { $_.Title }) | Should -Be @('Security', 'Versions')
        $cards[0].Class | Should -Be 'fail'
        $cards[1].Class | Should -Be 'ok'
    }
}

Describe 'The percentage and the weather of the dashboard' {
    It 'count one unit for each kind of check, whatever the number of its rows' {
        $html = Get-Dashboard @{
            SQLDatabaseStatus = @(1..33 | ForEach-Object { New-Row @{ Name = "DB$_" } -IsInfo $false })
            SQLDiskStatus     = @(New-Row @{ Volume = 'E:' })
            SQLAliasStatus    = @(1..3 | ForEach-Object { New-Row @{ Name = "A$_" } })
        }
        $html | Should -Match '<i class="dot ok"></i>OK 2'
        $html | Should -Match '<i class="dot fail"></i>Fail 1'
        $html | Should -Match 'class="big">67%'
        $html | Should -Match 'Cloudy'
        $html | Should -Match '33 item\(s\) need attention'
        $html | Should -Match 'kinds of check: 3 (·|&#183;) items checked: 37'
    }

    It 'says in French how many kinds of check and how many items were checked' {
        $html = Get-Dashboard -Language 'fr-FR' -Section @{ SQLDiskStatus = @(New-Row @{ Volume = 'E:' }); SQLAliasStatus = @(1..4 | ForEach-Object { New-Row @{ Name = "A$_" } }) }
        $html | Should -Match 'types de contr(ô|&#244;)le : 2 (·|&#183;) (é|&#233;)l(é|&#233;)ments contr(ô|&#244;)l(é|&#233;)s : 5'
    }
}
