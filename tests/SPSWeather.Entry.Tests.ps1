# Contract tests for the SPSWeather.ps1 entry script parameters.

Describe 'Entry script -Action contract' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $entryPath = Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1'
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($entryPath, [ref]$tokens, [ref]$errs)
        $script:entryParams = $ast.ParamBlock.Parameters.Name.VariablePath.UserPath
    }

    It 'parses without errors (a malformed string would only fail at run time)' {
        $tokens = $null; $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($entryPath, [ref]$tokens, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }

    It 'exposes an -Action parameter' {
        $entryParams | Should -Contain 'Action'
    }

    It 'no longer exposes -Install or -Uninstall switches' {
        $entryParams | Should -Not -Contain 'Install'
        $entryParams | Should -Not -Contain 'Uninstall'
    }
}

Describe 'Entry script email settings (SMTPEnabled / SMTPPreview)' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $entryPath = Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1'
        $script:entrySource = Get-Content -Path $entryPath -Raw
        $tokens = $null; $errs = $null
        $script:entryAst = [System.Management.Automation.Language.Parser]::ParseFile($entryPath, [ref]$tokens, [ref]$errs)
    }

    It 'keeps -EnableSmtp as a switch for backward compatibility' {
        $param = $entryAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'EnableSmtp' }
        $param | Should -Not -BeNullOrEmpty
        $param.StaticType.Name | Should -Be 'SwitchParameter'
    }

    It 'documents -EnableSmtp as deprecated in favor of SMTPEnabled' {
        $entrySource | Should -Match '(?s)\.PARAMETER EnableSmtp\s+DEPRECATED.*SMTPEnabled'
    }

    It 'shows the email configuration warnings after Start-Transcript so an unattended run keeps them' {
        $transcript = $entrySource.IndexOf('Start-Transcript -Path')
        $resolve = $entrySource.IndexOf('$smtpSetting = Resolve-SPSSmtpSetting')
        $transcript | Should -BeGreaterThan 0
        $resolve | Should -BeGreaterThan $transcript
    }

    It 'records the email configuration warnings in the Event Log (ID 2001) on runs' {
        $entrySource | Should -Match '(?s)foreach \(\$smtpMessage in \$smtpSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather email configuration: \$smtpMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'resolves the email behavior once through Resolve-SPSSmtpSetting and shows its messages' {
        $entrySource | Should -Match '\$smtpSetting = Resolve-SPSSmtpSetting -Config \$envCfg -EnableSmtp:\$EnableSmtp'
        $entrySource | Should -Match 'foreach \(\$smtpMessage in \$smtpSetting\.Messages\)'
    }

    It 'no longer lets the switch drive the sending directly' {
        $entrySource | Should -Match 'if \(\$smtpSetting\.Send\)'
        $entrySource | Should -Not -Match 'if \(\$EnableSmtp\)'
    }

    It 'only keeps the deprecated -EnableSMTP switch in the scheduled task when SMTPEnabled is not defined' {
        $entrySource | Should -Match '\$keepEnableSmtp = -not \$smtpSetting\.ConfigDefinesEnabled'
        $entrySource | Should -Match '-KeepEnableSmtp:\$keepEnableSmtp'
        $entrySource | Should -Match 'Add-SPSSheduledTask .*-ActionArguments \$taskArguments'
        $entrySource | Should -Not -Match "\`$taskArguments \+= ' -EnableSMTP'"
    }

    It 'registers the task with a full path to the configuration file and builds the arguments in one place' {
        $entrySource | Should -Match '(?s)\$taskArguments = Get-SPSWeatherTaskArgument\s+-ScriptRoot \$scriptRootPath\s+-ConfigFile \(Convert-Path -LiteralPath \$ConfigFile\)'
        $entrySource | Should -Not -Match '-Execution Bypass'
        $entrySource | Should -Not -Match '-ConfigFile \$\(\$ConfigFile\)'
    }

    It 'writes the email preview next to the JSON snapshot, before any send attempt' {
        $entrySource | Should -Match '(?s)if \(\$smtpSetting\.Preview -and \$smtpSetting\.Mode -eq ''PerFarm''\) \{.*?-mail\.html.*?Set-Content -Path \$mailPreviewFile -Value \$mailHTMLBody.*?\}.*?if \(\$smtpSetting\.Send -and \$smtpSetting\.Mode -eq ''PerFarm''\)'
        $entrySource | Should -Match '\$mailPreviewFile = Join-Path -Path \$pathResultsFolder -ChildPath \(\$farmStem \+ ''-mail\.html''\)'
    }

    It 'resolves the display language after Start-Transcript and shows its warnings' {
        $transcript = $entrySource.IndexOf('Start-Transcript -Path')
        $resolve = $entrySource.IndexOf('$languageSetting = Resolve-SPSWeatherLanguage -Language $envCfg.Language')
        $transcript | Should -BeGreaterThan 0
        $resolve | Should -BeGreaterThan $transcript
        $entrySource | Should -Match 'foreach \(\$languageMessage in \$languageSetting\.Messages\) \{ Write-Warning -Message \$languageMessage \}'
    }

    It 'records an unavailable language in the Event Log (ID 2001) on runs' {
        $entrySource | Should -Match '(?s)foreach \(\$languageMessage in \$languageSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather language configuration: \$languageMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'passes the resolved culture to the dashboard and to the email' {
        $entrySource | Should -Match '(?s)Export-SPSWeatherReport -InputObject.*?-Language \$languageSetting\.Culture [`\)]'
        $entrySource | Should -Match '(?s)ConvertTo-SPSWeatherEmailBody -InputObject.*?-Language \$languageSetting\.Culture'
    }

    It 'keeps the English severity tags in the email subject (inbox rules filter on them)' {
        $entrySource | Should -Match '\$farmAlert = ''ALERT''; \$farmPriority = ''High'''
        $entrySource | Should -Match '\$farmAlert = ''WARN''; \$farmPriority = ''Normal'''
        $entrySource | Should -Match '\$farmAlert = ''OK''; \$farmPriority = ''Normal'''
        $entrySource | Should -Match '\$mailSubject = "\[\$farmAlert\] \$Application/\$Environment/\$farmName - SPSWeather"'
    }

    Context 'EmailMode = Consolidated (one email for all the farms)' {
        It 'only builds, previews and sends the per-farm email in the PerFarm mode' {
            $entrySource | Should -Match '(?s)if \(\$smtpSetting\.Mode -eq ''PerFarm''\) \{\s*\$mailHTMLBody = ConvertTo-SPSWeatherEmailBody'
            $entrySource | Should -Match 'if \(\$smtpSetting\.Preview -and \$smtpSetting\.Mode -eq ''PerFarm''\)'
            $entrySource | Should -Match 'if \(\$smtpSetting\.Send -and \$smtpSetting\.Mode -eq ''PerFarm''\)'
        }

        It 'keeps the outcome and the Event Log entries of every farm in both modes' {
            $perFarm = $entrySource.IndexOf('if ($smtpSetting.Mode -eq ''PerFarm'') {')
            $events = $entrySource.IndexOf('EventID 2000')
            $events | Should -BeGreaterThan $perFarm
            $entrySource | Should -Match '(?s)if \(\$farmResult\.IsAlert\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather outcome'
        }

        It 'registers an entry for a farm that cannot be reached, before skipping it, so it is not left out' {
            $entrySource | Should -Match '(?s)-EventID 3001\s*\$consolidatedEntries\["\$\(\$spFarm\.Name\)"\] = \[PSCustomObject\]@\{ Name = "\$\(\$spFarm\.Name\)"; Server = "\$\(\$spFarm\.Server\)"; Reachable = \$false \}\s*continue'
        }

        It 'registers an entry for each farm that was reached, before rendering, so a render failure cannot drop it' {
            $entry = $entrySource.IndexOf('$consolidatedEntries[$farmName] = [PSCustomObject]@{ Name = $farmName')
            $try = $entrySource.IndexOf('try {', $entry)
            $entry | Should -BeGreaterThan 0
            $try | Should -BeGreaterThan $entry
            $entrySource | Should -Match 'Reachable = \$true; Report = \$farmJson; Summary = \$farmResult\.Summary; DashboardUrl = \$dashUrl'
        }

        It 'computes the dashboard URL once, before the entry and the per-farm email use it' {
            ([regex]::Matches($entrySource, '\$dashUrl = if \(\$dashBaseUrl\)')).Count | Should -Be 1
            $entrySource.IndexOf('$dashUrl = if ($dashBaseUrl)') | Should -BeLessThan $entrySource.IndexOf('$consolidatedEntries[$farmName]')
        }

        It 'builds the single email after the loop over the farms and before the log cleanup' {
            $loop = $entrySource.IndexOf('foreach ($farmName in @($probedFarms))')
            $block = $entrySource.IndexOf('ConvertTo-SPSWeatherConsolidatedEmail -FarmResult $consolidatedInput')
            $clean = $entrySource.IndexOf('Clear-SPSLog -path')
            $loop | Should -BeGreaterThan 0
            $block | Should -BeGreaterThan $loop
            $clean | Should -BeGreaterThan $block
        }

        It 'follows the order of the configuration and passes the display language' {
            $entrySource | Should -Match '\$consolidatedInput = @\(\$spFarms \| ForEach-Object -Process \{ \$consolidatedEntries\["\$\(\$_\.Name\)"\] \}'
            $entrySource | Should -Match '(?s)ConvertTo-SPSWeatherConsolidatedEmail -FarmResult \$consolidatedInput.*?-Language \$languageSetting\.Culture'
        }

        It 'builds the list of entries from the real expression, whatever the shape of Farms (array, bare hashtable, several)' {
            $line = [regex]::Match($entrySource, '\$consolidatedInput = (@\(\$spFarms \| ForEach-Object[^\r\n]+\))').Groups[1].Value
            $line | Should -Not -BeNullOrEmpty
            $build = [scriptblock]::Create('param($spFarms, $consolidatedEntries) ' + $line)
            $entries = @{ A = 'entry A'; B = 'entry B' }

            $one = & $build @(@{ Name = 'A'; Server = 'sa' }) $entries
            @($one).Count | Should -Be 1
            @($one)[0] | Should -Be 'entry A'

            $bare = & $build @{ Name = 'A'; Server = 'sa' } $entries
            @($bare).Count | Should -Be 1
            @($bare)[0] | Should -Be 'entry A'

            $two = & $build @(@{ Name = 'B' }, @{ Name = 'A' }) $entries
            (@($two) -join ',') | Should -Be 'entry B,entry A'

            $missing = & $build @(@{ Name = 'A' }, @{ Name = 'Z' }) $entries
            (@($missing) -join ',') | Should -Be 'entry A'
        }

        It 'only runs when the mode is Consolidated and an email is wanted (preview or send)' {
            $entrySource | Should -Match 'if \(\$smtpSetting\.Mode -eq ''Consolidated'' -and \(\$smtpSetting\.Preview -or \$smtpSetting\.Send\)\)'
        }

        It 'writes the preview to Results\<App>-<Env>-mail.html, before any send attempt' {
            $entrySource | Should -Match '\$mailPreviewFile = Join-Path -Path \$pathResultsFolder -ChildPath \("\$\(\$Application\)-\$\(\$Environment\)-mail\.html"\)'
            $entrySource | Should -Match '(?s)if \(\$smtpSetting\.Preview\) \{\s*\$mailPreviewFile = Join-Path -Path \$pathResultsFolder -ChildPath \("\$\(\$Application\)-\$\(\$Environment\)-mail\.html"\).*?Set-Content -Path \$mailPreviewFile -Value \$consolidatedMail\.Body.*?if \(\$smtpSetting\.Send\) \{\s*\$SmtpToAddress'
        }

        It 'sends the single email with the subject and the priority computed by the function' {
            $entrySource | Should -Match '(?s)Send-MailMessage -To \$SmtpToAddress `\s*-From \$SmtpFromAddress `\s*-Subject \$consolidatedMail\.Subject `\s*-Body \$consolidatedMail\.Body `.*?-Priority \$consolidatedMail\.Priority'
        }

        It 'records a failure to build or send the email in the Event Log (ID 3000) without stopping the run' {
            $entrySource | Should -Match '(?s)catch \{\s*Write-Output \$_\s*Add-SPSWeatherEvent -Message "SPSWeather failed to produce the consolidated email.*?-EventID 3000'
        }
    }
}

Describe 'Entry script run journal' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $entryPath = Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1'
        $script:entrySource = Get-Content -Path $entryPath -Raw
    }

    It 'writes one record per run, into Results\<App>-<Env>.runs.json, before the log cleanup' {
        $call = $entrySource.IndexOf('Add-SPSWeatherRunJournalEntry -Path (Join-Path -Path $pathResultsFolder -ChildPath "$($Application)-$($Environment).runs.json")')
        $cleanup = $entrySource.IndexOf('Clear-SPSLog -path $pathLogsFolder')
        $call | Should -BeGreaterThan 0
        $cleanup | Should -BeGreaterThan $call
        ([regex]::Matches($entrySource, 'Add-SPSWeatherRunJournalEntry')).Count | Should -Be 1
    }

    It 'passes the run facts to the journal and keeps its size in line with the history retention' {
        $entrySource | Should -Match '(?s)Add-SPSWeatherRunJournalEntry .*?-Started \$DateStarted.*?-Version \$spsWeatherVersion.*?-Language \$languageSetting\.Culture.*?-EmailMode \$smtpSetting\.Mode.*?-Mail \$mailOutcome.*?-Farm \$journalFarms.*?-RetentionDays \(\[uint32\]\[math\]::Max\(0, \$jsonHistoryRetentionDays\)\)'
    }

    It 'lists every configured farm, the unreachable ones included, in configuration order' {
        $entrySource | Should -Match '\$journalFarms = @\(\$spFarms \| ForEach-Object -Process \{ \$consolidatedEntries\["\$\(\$_\.Name\)"\] \}'
        $entrySource | Should -Match "Outcome = 'unreachable'"
        $entrySource | Should -Match "Outcome = 'ok'; Ok = \`$_\.Summary\.Ok; Warn = \`$_\.Summary\.Warn; Fail = \`$_\.Summary\.Fail"
    }

    It 'names the journal so that no farm snapshot can ever have the same file name' -ForEach @('runs', 'RUNS', 'Runs', 'a.b', 'x y', 'runs.json') {
        # The snapshot of a farm is <App>-<Env>-<farm with every character outside A-Za-z0-9_- replaced by _>.json
        $entrySource | Should -Match ([regex]::Escape("`$safeFarm = (`$farmName -replace '[^A-Za-z0-9_-]', '_')"))
        $safeFarm = $_ -replace '[^A-Za-z0-9_-]', '_'
        "zebes-PROD-$safeFarm.json".ToLowerInvariant() | Should -Not -Be 'zebes-prod.runs.json'
    }

    It 'resolves the thresholds once, through Get-SPSWeatherRunSetting, so the run and its journal record agree' {
        ([regex]::Matches($entrySource, 'Get-SPSWeatherRunSetting')).Count | Should -Be 1
        $entrySource | Should -Match '\$runSetting = Get-SPSWeatherRunSetting -Config \$envCfg -ConfigFile \$ConfigFile'
        foreach ($pair in @(
                @{ Variable = 'sqlDiskThreshold'; Key = 'SQLDiskFreeThresholdPercent' }
                @{ Variable = 'sqlBackupMaxAge'; Key = 'SQLBackupMaxAgeDays' }
                @{ Variable = 'jsonHistoryRetentionDays'; Key = 'JsonHistoryRetentionDays' }
                @{ Variable = 'emailMaxItemsPerArea'; Key = 'EmailMaxItemsPerArea' }
                @{ Variable = 'logRetentionDays'; Key = 'LogRetentionDays' })) {
            $entrySource | Should -Match ('\$' + $pair.Variable + ' = \$runSetting\.Value\.' + $pair.Key + '\r?\n')
            # No second, inline reading of the same key: the journal could then record another value than the one used.
            $entrySource | Should -Not -Match ('\$envCfg\.' + $pair.Key)
        }
    }

    It 'shows the threshold messages in the transcript and records them in the Event Log (ID 2001)' {
        $entrySource | Should -Match 'foreach \(\$settingMessage in \$runSetting\.Messages\) \{ Write-Warning -Message \$settingMessage \}'
        $entrySource | Should -Match '(?s)foreach \(\$settingMessage in \$runSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather configuration: \$settingMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'also hands the record of the settings to the dashboard, which shows the SQL thresholds in its footer' {
        $entrySource | Should -Match '(?s)Export-SPSWeatherReport -InputObject.*?-Setting \$runSetting\.Record\b'
    }

    It 'hands the record of the settings, not the configuration, to the run journal' {
        $entrySource | Should -Match '(?s)Add-SPSWeatherRunJournalEntry .*?-Setting \$runSetting\.Record'
        $entrySource | Should -Not -Match '-Setting \$envCfg'
    }

    It 'reads the bars of a farm from the archives of its own application and environment only' {
        $entrySource | Should -Match 'Get-SPSWeatherHistory -HistoryFolder \$farmHistFolder -NamePrefix "\$farmStem-" -Max \$historyBars'
        $entrySource | Should -Match '\$farmStem = "\$\(\$Application\)-\$\(\$Environment\)-\$\(\$safeFarm\)"'
    }

    It 'counts an email as sent only after Send-MailMessage succeeded' {
        ([regex]::Matches($entrySource, '(?s)-ea stop\s+\$mailsSent\+\+\s+Write-Output "Email sent successfully')).Count | Should -Be 2
    }

    Context 'mail outcome' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(\$mailExpected = .*?)\r?\n\s*\$journalFarms')
            $script:outcomeSnippet = $match.Groups[1].Value
            function script:Get-Outcome {
                param ($Setting, $Probed, $Entries, $Sent)
                & {
                    param ($smtpSetting, $probedFarms, $consolidatedEntries, $mailsSent, $snippet)
                    Invoke-Expression -Command $snippet
                    $mailOutcome
                } $Setting $Probed $Entries $Sent $outcomeSnippet
            }
        }

        It 'finds the outcome logic in the entry script' {
            $outcomeSnippet | Should -Match '\$mailOutcome = '
        }

        It 'reports <Expected> for <Name>' -ForEach @(
            @{ Name = 'email disabled'; Setting = @{ Send = $false; Preview = $false; Mode = 'PerFarm' }; Probed = @('A', 'B'); Entries = @{ A = 1; B = 1 }; Sent = 0; Expected = 'disabled' }
            @{ Name = 'preview only'; Setting = @{ Send = $false; Preview = $true; Mode = 'PerFarm' }; Probed = @('A'); Entries = @{ A = 1 }; Sent = 0; Expected = 'preview' }
            @{ Name = 'every farm unreachable in PerFarm (no email to send)'; Setting = @{ Send = $true; Preview = $false; Mode = 'PerFarm' }; Probed = @(); Entries = @{ A = 1 }; Sent = 0; Expected = 'none' }
            @{ Name = 'one email per farm, all sent'; Setting = @{ Send = $true; Preview = $false; Mode = 'PerFarm' }; Probed = @('A', 'B', 'C'); Entries = @{ A = 1; B = 1; C = 1 }; Sent = 3; Expected = 'sent' }
            @{ Name = 'one email per farm, one missing'; Setting = @{ Send = $true; Preview = $false; Mode = 'PerFarm' }; Probed = @('A', 'B', 'C'); Entries = @{ A = 1; B = 1; C = 1 }; Sent = 2; Expected = 'failed' }
            @{ Name = 'one consolidated email, sent (unreachable farms included)'; Setting = @{ Send = $true; Preview = $false; Mode = 'Consolidated' }; Probed = @('A'); Entries = @{ A = 1; B = 1; C = 1 }; Sent = 1; Expected = 'sent' }
            @{ Name = 'one consolidated email, not sent'; Setting = @{ Send = $true; Preview = $false; Mode = 'Consolidated' }; Probed = @('A'); Entries = @{ A = 1; B = 1 }; Sent = 0; Expected = 'failed' }
            @{ Name = 'send and preview together, sent'; Setting = @{ Send = $true; Preview = $true; Mode = 'PerFarm' }; Probed = @('A'); Entries = @{ A = 1 }; Sent = 1; Expected = 'sent' }
            @{ Name = 'sending requested but a relay setting is missing (Send turned off)'; Setting = @{ Send = $false; SendRequested = $true; Preview = $false; Mode = 'PerFarm' }; Probed = @('A'); Entries = @{ A = 1 }; Sent = 0; Expected = 'failed' }
            @{ Name = 'sending requested but a relay setting is missing, with a preview'; Setting = @{ Send = $false; SendRequested = $true; Preview = $true; Mode = 'Consolidated' }; Probed = @('A'); Entries = @{ A = 1 }; Sent = 0; Expected = 'failed' }
            @{ Name = 'sending not requested, preview only'; Setting = @{ Send = $false; SendRequested = $false; Preview = $true; Mode = 'PerFarm' }; Probed = @('A'); Entries = @{ A = 1 }; Sent = 0; Expected = 'preview' }
        ) {
            Get-Outcome -Setting ([PSCustomObject]$Setting) -Probed $Probed -Entries $Entries -Sent $Sent | Should -Be $Expected
        }
    }
}

Describe 'Entry script cockpit page (Dashboard.Cockpit)' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $entryPath = Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1'
        $script:entrySource = Get-Content -Path $entryPath -Raw
        $script:call = $entrySource.IndexOf('Export-SPSWeatherCockpit -OutputFile')
    }

    It 'resolves the setting once, through Resolve-SPSCockpitSetting, with the other settings and shows its messages in the transcript' {
        ([regex]::Matches($entrySource, 'Resolve-SPSCockpitSetting')).Count | Should -Be 1
        $entrySource | Should -Match '\$cockpitSetting = Resolve-SPSCockpitSetting -Config \$envCfg -Application \$Application -Environment \$Environment -ResultsFolder \$pathResultsFolder'
        $entrySource | Should -Match 'foreach \(\$cockpitMessage in \$cockpitSetting\.Messages\) \{ Write-Warning -Message \$cockpitMessage \}'
        $entrySource.IndexOf('Resolve-SPSCockpitSetting') | Should -BeGreaterThan $entrySource.IndexOf('Get-SPSWeatherRunSetting -Config')
    }

    It 'records an invalid value in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$cockpitMessage in \$cockpitSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather cockpit configuration: \$cockpitMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'produces the page once, and only when the key is on' {
        ([regex]::Matches($entrySource, 'Export-SPSWeatherCockpit')).Count | Should -Be 1
        $entrySource | Should -Match '(?s)if \(\$cockpitSetting\.Enabled\) \{\s*try \{\s*\$cockpitFile = Export-SPSWeatherCockpit'
    }

    It 'produces the page after the emails and after the run journal (so that it shows this run and never delays an alert), before the log cleanup' {
        $mails = $entrySource.IndexOf('Sending the consolidated Email')
        $perFarmMail = $entrySource.IndexOf('Send-MailMessage')
        $journal = $entrySource.IndexOf('Add-SPSWeatherRunJournalEntry -Path')
        $cleanup = $entrySource.IndexOf('Clear-SPSLog -path $pathLogsFolder')
        $mails | Should -BeGreaterThan 0
        $call | Should -BeGreaterThan $perFarmMail
        $call | Should -BeGreaterThan $mails
        $call | Should -BeGreaterThan $journal
        $cleanup | Should -BeGreaterThan $call
    }

    It 'gives the function the facts of the run: the page path, Results, the names, the configured farms, the retention, the language and the version' {
        $block = $entrySource.Substring($call, 700)
        $block | Should -Match '-OutputFile \$cockpitSetting\.Path'
        $block | Should -Match '-ResultsFolder \$pathResultsFolder'
        $block | Should -Match '-Application \$Application'
        $block | Should -Match '-Environment \$Environment'
        $block | Should -Match '-FarmName @\(\$spFarms \| ForEach-Object -Process \{ "\$\(\$_\.Name\)" \}\)'
        $block | Should -Match '-RetentionDays \(\[uint32\]\[math\]::Max\(0, \$jsonHistoryRetentionDays\)\)'
        $block | Should -Match '-Language \$languageSetting\.Culture'
        $block | Should -Match '-Version \$spsWeatherVersion'
    }

    It 'never fails the run: an error is written and recorded in the Event Log (ID 3002) and the run goes on' {
        $entrySource | Should -Match '(?s)catch \{\s*Write-Output \$_\s*Add-SPSWeatherEvent -Message "SPSWeather failed to produce the cockpit page for \$Application/\$Environment\. Exception: \$\(\$_\.Exception\.Message\)" -EntryType ''Error'' -EventID 3002'
        $afterCatch = $entrySource.Substring($entrySource.IndexOf('-EventID 3002'), 200)
        $afterCatch | Should -Match 'Clear-SPSLog'
    }

    It 'gives the consolidated email the address of the page only when the page is produced' {
        $entrySource | Should -Match '-CockpitUrl \$\(if \(\$cockpitSetting\.Enabled\) \{ \$cockpitSetting\.Url \} else \{ '''' \}\)'
    }

    It 'leaves the per-farm email without any mention of the cockpit, and gives the dashboard only the link arguments' {
        $perFarm = $entrySource.Substring($entrySource.IndexOf('# --- Per-farm reporting'), $entrySource.IndexOf('# EmailMode = ''Consolidated'': one email for all the farms of the environment, built from the') - $entrySource.IndexOf('# --- Per-farm reporting'))
        # What the dashboard gets (the comment, the arguments and their use) is the one mention allowed; the email gets none
        $withoutDashboardLink = [regex]::Replace($perFarm, '(?im)^[^\r\n]*(?:dashboardCockpitLink|link to the cockpit only)[^\r\n]*\r?\n', '')
        $withoutDashboardLink | Should -Not -Match '(?i)cockpit'
    }

    It 'produces nothing for the default configuration: the page call sits under the opt-in test only' {
        $before = $entrySource.Substring(0, $call)
        $lastIf = $before.LastIndexOf('if (')
        $before.Substring($lastIf) | Should -Match '^if \(\$cockpitSetting\.Enabled\)'
    }

    Context 'the run does what the entry script says' {
        BeforeAll {
            # The real block of the entry script, run against a Results folder: it must write the page, name it, and survive a failure
            $match = [regex]::Match($entrySource, '(?s)(if \(\$cockpitSetting\.Enabled\) \{\s*try \{\s*\$cockpitFile = Export-SPSWeatherCockpit.*?-EventID 3002\r?\n\s*\}\r?\n\s*\})')
            $script:pageBlock = $match.Groups[1].Value
            Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
            function script:Invoke-PageBlock {
                param($Setting, $Results, $Farms = @(@{ Name = 'CONTENT' }), [scriptblock]$OnEvent)
                $events = New-Object -TypeName System.Collections.ArrayList
                & {
                    param($cockpitSetting, $pathResultsFolder, $spFarms, $block, $events)
                    $Application = 'zebes'; $Environment = 'PROD'; $jsonHistoryRetentionDays = 30; $spsWeatherVersion = '3.5.0'
                    $languageSetting = [PSCustomObject]@{ Culture = 'en-US' }
                    function Add-SPSWeatherEvent { param($Message, $EntryType, $EventID) [void]$events.Add([PSCustomObject]@{ Message = $Message; EntryType = $EntryType; EventID = $EventID }) }
                    $output = & ([scriptblock]::Create($block)) 6>&1
                    $output
                } $Setting $Results $Farms $pageBlock $events | Out-Null
                @($events)
            }
        }
        AfterAll { Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue }

        It 'finds the block' {
            $pageBlock | Should -Match 'Export-SPSWeatherCockpit'
            $pageBlock | Should -Match '-EventID 3002'
        }

        It 'writes nothing when the key is off' {
            $results = Join-Path -Path $TestDrive -ChildPath 'off'
            New-Item -Path $results -ItemType Directory | Out-Null
            $setting = Resolve-SPSCockpitSetting -Config @{ Dashboard = @{ OutputPath = $results } } -Application 'zebes' -Environment 'PROD' -ResultsFolder $results
            @(Invoke-PageBlock -Setting $setting -Results $results).Count | Should -Be 0
            @(Get-ChildItem -Path $results).Count | Should -Be 0
        }

        It 'writes <App>-<Env>-cockpit.html into Results when the key is on and OutputPath is empty' {
            $results = Join-Path -Path $TestDrive -ChildPath 'on-results'
            New-Item -Path $results -ItemType Directory | Out-Null
            $setting = Resolve-SPSCockpitSetting -Config @{ Dashboard = @{ Cockpit = $true } } -Application 'zebes' -Environment 'PROD' -ResultsFolder $results
            @(Invoke-PageBlock -Setting $setting -Results $results).Count | Should -Be 0
            $page = Join-Path -Path $results -ChildPath 'zebes-PROD-cockpit.html'
            Test-Path -LiteralPath $page | Should -BeTrue
            [System.IO.File]::ReadAllText($page) | Should -Match '^<!DOCTYPE html>'
        }

        It 'writes the page next to the dashboards when OutputPath is set, and creates that folder' {
            $results = Join-Path -Path $TestDrive -ChildPath 'on-results2'
            $dashboards = Join-Path -Path $TestDrive -ChildPath 'shared/dashboards'
            New-Item -Path $results -ItemType Directory | Out-Null
            $setting = Resolve-SPSCockpitSetting -Config @{ Dashboard = @{ Cockpit = 'true'; OutputPath = $dashboards } } -Application 'zebes' -Environment 'PROD' -ResultsFolder $results
            [void](Invoke-PageBlock -Setting $setting -Results $results)
            Test-Path -LiteralPath (Join-Path -Path $dashboards -ChildPath 'zebes-PROD-cockpit.html') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path -Path $results -ChildPath 'zebes-PROD-cockpit.html') | Should -BeFalse
        }

        It 'does not stop the run and records ID 3002 when the page cannot be written' {
            $results = Join-Path -Path $TestDrive -ChildPath 'fail-results'
            New-Item -Path $results -ItemType Directory | Out-Null
            $blocker = Join-Path -Path $TestDrive -ChildPath 'a-file'
            Set-Content -Path $blocker -Value 'not a folder'
            $setting = Resolve-SPSCockpitSetting -Config @{ Dashboard = @{ Cockpit = $true; OutputPath = (Join-Path -Path $blocker -ChildPath 'sub') } } -Application 'zebes' -Environment 'PROD' -ResultsFolder $results
            $recorded = @(Invoke-PageBlock -Setting $setting -Results $results)
            $recorded.Count | Should -Be 1
            $recorded[0].EventID | Should -Be 3002
            $recorded[0].EntryType | Should -Be 'Error'
            $recorded[0].Message | Should -Match 'failed to produce the cockpit page for zebes/PROD'
        }

        It 'does not stop the run when the Results folder holds a damaged journal and a farm that left nothing' {
            $results = Join-Path -Path $TestDrive -ChildPath 'damaged'
            New-Item -Path $results -ItemType Directory | Out-Null
            Set-Content -Path (Join-Path -Path $results -ChildPath 'zebes-PROD.runs.json') -Value '{ not json'
            $setting = Resolve-SPSCockpitSetting -Config @{ Dashboard = @{ Cockpit = $true } } -Application 'zebes' -Environment 'PROD' -ResultsFolder $results
            $recorded = @(Invoke-PageBlock -Setting $setting -Results $results -Farms @(@{ Name = 'CONTENT' }, @{ Name = 'SEARCH' }))
            $recorded.Count | Should -Be 0
            Test-Path -LiteralPath (Join-Path -Path $results -ChildPath 'zebes-PROD-cockpit.html') | Should -BeTrue
        }
    }
}

Describe 'Entry script event log' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the EventLog block once, before the run setting that records it, and shows the messages in the transcript' {
        $event = $entrySource.IndexOf('$eventLogSetting = Get-SPSWeatherEventLogSetting -Config $envCfg')
        $run = $entrySource.IndexOf('$runSetting = Get-SPSWeatherRunSetting -Config $envCfg -ConfigFile $ConfigFile -LimitSetting $limitSetting -EventLogSetting $eventLogSetting')
        $event | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $event
        ([regex]::Matches($entrySource, 'Get-SPSWeatherEventLogSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$eventLogMessage in \$eventLogSetting\.Messages\) \{ Write-Warning -Message \$eventLogMessage \}'
    }

    It 'records the messages of the EventLog block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$eventLogMessage in \$eventLogSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather event log configuration: \$eventLogMessage" -EntryType ''Warning'' -EventID 2001'
    }

    Context 'the block that reads the event log' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''EvtViewerStatus''\)\)\) \{.*?-Setting \$eventLogSetting\s*\r?\n\s*\})')
            $script:eventBlock = $match.Groups[1].Value
            function script:Invoke-EventBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $spServers = @('APP1', 'WFE1'); $eventLogSetting = 'setting'
                    $tbSYSEventViewerAppErrors = @('already')
                    function Write-Output { param($InputObject) }
                    function Get-SYSEvtAppErrors {
                        param($Server, $InstallAccount, $Farm, $Servers, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Servers = @($Servers); Setting = $Setting })
                        [PSCustomObject]@{ Server = 'APP1'; ID = 8313 }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbSYSEventViewerAppErrors
                } $Exclusions $eventBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block' {
            $eventBlock | Should -Match 'Get-SYSEvtAppErrors -Server \$spTargetServer'
        }

        It 'calls the collector once for the farm, with its servers and the resolved setting, and adds the rows to the table' {
            $r = Invoke-EventBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Servers | Should -Be @('APP1', 'WFE1')
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].ID | Should -Be 8313
        }

        It 'does not read the event log when EvtViewerStatus is excluded' {
            $r = Invoke-EventBlock -Exclusions @('EvtViewerStatus')
            $r.Calls.Count | Should -Be 0
            $r.Rows.Count | Should -Be 1
        }
    }

    It 'hands the setting to the collector, and keeps the exclusion that turns the whole check off' {
        $entrySource | Should -Match '(?s)if \(-not\(\$ExclusionRules\.Contains\(''EvtViewerStatus''\)\)\) \{.*?Get-SYSEvtAppErrors -Server \$spTargetServer `\s*-InstallAccount \$ADM `\s*-Farm "\$\(\$spFarm\.Name\)" `\s*-Servers \$spServers `\s*-Setting \$eventLogSetting'
    }

}

Describe 'Entry script supported limits' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the limits before the run setting, which records them, and shows the messages in the transcript' {
        $limit = $entrySource.IndexOf('$limitSetting = Get-SPSWeatherLimitSetting -Config $envCfg')
        $run = $entrySource.IndexOf('$runSetting = Get-SPSWeatherRunSetting -Config $envCfg -ConfigFile $ConfigFile -LimitSetting $limitSetting')
        $limit | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $limit
        ([regex]::Matches($entrySource, 'Get-SPSWeatherLimitSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$limitMessage in \$limitSetting\.Messages\) \{ Write-Warning -Message \$limitMessage \}'
    }

    It 'records the messages of the limits in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$limitMessage in \$limitSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather limits configuration: \$limitMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'checks the limits of each farm after the SQL block (whose databases it needs) and never before the sections it judges' {
        $sql = $entrySource.IndexOf('$sqlStatus = Get-SPSSqlStatus')
        $limits = $entrySource.IndexOf('Get-SPSLimitStatus -Server')
        $sql | Should -BeGreaterThan 0
        $limits | Should -BeGreaterThan $sql
        foreach ($table in '$tbSPSContentDBStatus', '$tbAppFabricStatus', '$tbIISApplicationPoolStatus', '$tbSPSSearchEntTopology') {
            $entrySource.LastIndexOf("$table +=", $limits) | Should -BeGreaterThan 0 -Because "$table is collected before the limits are judged"
        }
    }

    It 'resets the SQL result for every farm, so that a farm never judges the databases of the previous one' {
        $entrySource | Should -Match '(?s)\$sqlStatus = \$null\r?\n.*?\$sqlStatus = Get-SPSSqlStatus'
    }

    It 'can be turned off with the LimitStatus exclusion, and adds the section to the report' {
        $entrySource | Should -Match 'if \(-not \$ExclusionRules\.Contains\(''LimitStatus''\)\) \{\s*Write-Output "Checking the supported limits'
        $entrySource | Should -Match '\$tbSPSLimitStatus = @\(\)'
        $entrySource | Should -Match 'SPSLimitStatus\s+= \$tbSPSLimitStatus'
    }

    Context 'the block that runs the checks' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not \$ExclusionRules\.Contains\(''LimitStatus''\)\) \{.*?-SearchTopology @\(.*?\r?\n\s*\})')
            $script:limitBlock = $match.Groups[1].Value
            function script:Invoke-LimitBlock {
                param($Exclusions = @('None'), $Sql = $null)
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured, $sqlStatus)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $limitSetting = 'setting'
                    $tbSPSLimitStatus = @('already')
                    $tbSPSContentDBStatus = @([PSCustomObject]@{ Farm = 'CONTENT'; DatabaseName = 'A' }, [PSCustomObject]@{ Farm = 'OTHER'; DatabaseName = 'B' })
                    $tbAppFabricStatus = @([PSCustomObject]@{ Farm = 'OTHER'; Server = 'W1' })
                    $tbIISApplicationPoolStatus = @([PSCustomObject]@{ Farm = 'CONTENT'; ApplicationPool = 'P' })
                    $tbSPSSearchEntTopology = @()
                    function Write-Output { param($InputObject) }
                    function Get-SPSLimitStatus {
                        param($Server, $InstallAccount, $Farm, $Setting, $SqlDatabase, $ContentDatabaseStatus, $DistributedCache, $ApplicationPool, $SearchTopology)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Setting = $Setting; Sql = @($SqlDatabase); Content = @($ContentDatabaseStatus); Cache = @($DistributedCache); Pools = @($ApplicationPool); Search = @($SearchTopology) })
                        [PSCustomObject]@{ Limit = 'ContentDatabaseSize' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbSPSLimitStatus
                } $Exclusions $limitBlock $captured $Sql
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block' {
            $limitBlock | Should -Match 'Get-SPSLimitStatus -Server \$spTargetServer'
        }

        It 'adds the rows to the table of the report without losing the ones of the other farms' {
            $r = Invoke-LimitBlock
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Limit | Should -Be 'ContentDatabaseSize'
        }

        It 'calls the check once, for the farm, with the resolved setting and only the rows of this farm' {
            $sql = @([PSCustomObject]@{ Farm = 'CONTENT'; Name = 'A' }, [PSCustomObject]@{ Farm = 'OTHER'; Name = 'B' })
            $r = Invoke-LimitBlock -Sql ([PSCustomObject]@{ Databases = $sql })
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Calls[0].Sql.Count | Should -Be 1
            $r.Calls[0].Sql[0].Name | Should -Be 'A'
            $r.Calls[0].Content.Count | Should -Be 1
            $r.Calls[0].Content[0].DatabaseName | Should -Be 'A'
            $r.Calls[0].Cache.Count | Should -Be 0
            $r.Calls[0].Pools.Count | Should -Be 1
        }

        It 'still runs, without any database, when the SQL block did not run for this farm' {
            $r = Invoke-LimitBlock -Sql $null
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Sql.Count | Should -Be 0
        }

        It 'does nothing when LimitStatus is excluded' {
            $r = Invoke-LimitBlock -Exclusions @('LimitStatus')
            $r.Calls.Count | Should -Be 0
            $r.Rows.Count | Should -Be 1
        }

        It 'is not turned off by the other exclusions' {
            (Invoke-LimitBlock -Exclusions @('SQLDatabaseStatus', 'WSPStatus')).Calls.Count | Should -Be 1
        }
    }
}

Describe 'Entry script IIS drift' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the IisDrift block once, before the run setting that records it, and shows the messages in the transcript' {
        $drift = $entrySource.IndexOf('$iisDriftSetting = Get-SPSWeatherIisDriftSetting -Config $envCfg')
        $run = $entrySource.IndexOf('$runSetting = Get-SPSWeatherRunSetting -Config $envCfg -ConfigFile $ConfigFile -LimitSetting $limitSetting -EventLogSetting $eventLogSetting -IisDriftSetting $iisDriftSetting')
        $drift | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $drift
        ([regex]::Matches($entrySource, 'Get-SPSWeatherIisDriftSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$iisDriftMessage in \$iisDriftSetting\.Messages\) \{ Write-Warning -Message \$iisDriftMessage \}'
    }

    It 'records the messages of the IisDrift block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$iisDriftMessage in \$iisDriftSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather IIS drift configuration: \$iisDriftMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbIISDriftStatus = @\(\)'
        $entrySource | Should -Match 'IISDriftStatus\s+= \$tbIISDriftStatus'
    }

    Context 'the block that checks IIS against SharePoint' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''IISDriftStatus''\)\)\) \{.*?-Setting \$iisDriftSetting\s*\r?\n\s*\})')
            $script:driftBlock = $match.Groups[1].Value
            function script:Invoke-DriftBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $spServers = @('APP1', 'WFE1'); $iisDriftSetting = 'setting'
                    $tbIISDriftStatus = @('already')
                    function Write-Output { param($InputObject) }
                    function Get-SPSIisDriftStatus {
                        param($Server, $InstallAccount, $Farm, $Servers, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Servers = @($Servers); Setting = $Setting })
                        [PSCustomObject]@{ Server = 'WFE1'; Check = 'MissingSite' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbIISDriftStatus
                } $Exclusions $driftBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block, in the part of the run that has the servers of the farm' {
            $driftBlock | Should -Match 'Get-SPSIisDriftStatus -Server \$spTargetServer'
            $inside = $entrySource.IndexOf('if ($null -ne $spServers) {')
            $inside | Should -BeGreaterThan 0
            $entrySource.IndexOf($driftBlock) | Should -BeGreaterThan $inside
            $entrySource.IndexOf($driftBlock) | Should -BeLessThan $entrySource.IndexOf('$sqlStatus = $null')
        }

        It 'calls the collector once for the farm, with its servers and the resolved setting, and adds the rows to the table' {
            $r = Invoke-DriftBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Servers | Should -Be @('APP1', 'WFE1')
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'MissingSite'
        }

        It 'does nothing when IISDriftStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-DriftBlock -Exclusions @('IISDriftStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-DriftBlock -Exclusions @('LimitStatus', 'EvtViewerStatus', 'IISW3WPStatus')).Calls.Count | Should -Be 1
        }
    }
}

Describe 'Entry script Office Online Server' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the OfficeOnline block once, before the run setting that records it, and shows the messages in the transcript' {
        $setting = $entrySource.IndexOf('$officeOnlineSetting = Get-SPSWeatherOfficeOnlineSetting -Config $envCfg')
        $run = $entrySource.IndexOf('-IisDriftSetting $iisDriftSetting -OfficeOnlineSetting $officeOnlineSetting')
        $setting | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $setting
        ([regex]::Matches($entrySource, 'Get-SPSWeatherOfficeOnlineSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$officeOnlineMessage in \$officeOnlineSetting\.Messages\) \{ Write-Warning -Message \$officeOnlineMessage \}'
    }

    It 'records the messages of the OfficeOnline block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$officeOnlineMessage in \$officeOnlineSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather Office Online Server configuration: \$officeOnlineMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbOfficeOnlineStatus = @\(\)'
        $entrySource | Should -Match 'OfficeOnlineStatus\s+= \$tbOfficeOnlineStatus'
    }

    Context 'the block that checks the link with the Office Online Server' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''OfficeOnlineStatus''\)\)\) \{.*?-Setting \$officeOnlineSetting\s*\r?\n\s*\})')
            $script:oosBlock = $match.Groups[1].Value
            function script:Invoke-OosBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $spServers = @('APP1', 'WFE1'); $officeOnlineSetting = 'setting'
                    $tbOfficeOnlineStatus = @('already')
                    function Write-Output { param($InputObject) }
                    function Get-SPSOfficeOnlineStatus {
                        param($Server, $InstallAccount, $Farm, $Servers, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Servers = @($Servers); Setting = $Setting })
                        [PSCustomObject]@{ Server = ''; Check = 'ProofKeyMismatch' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbOfficeOnlineStatus
                } $Exclusions $oosBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block, in the part of the run that has the servers of the farm' {
            $oosBlock | Should -Match 'Get-SPSOfficeOnlineStatus -Server \$spTargetServer'
            $inside = $entrySource.IndexOf('if ($null -ne $spServers) {')
            $inside | Should -BeGreaterThan 0
            $entrySource.IndexOf($oosBlock) | Should -BeGreaterThan $inside
            $entrySource.IndexOf($oosBlock) | Should -BeLessThan $entrySource.IndexOf('$sqlStatus = $null')
        }

        It 'calls the collector once for the farm, with its servers and the resolved setting, and adds the rows to the table' {
            $r = Invoke-OosBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Servers | Should -Be @('APP1', 'WFE1')
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'ProofKeyMismatch'
        }

        It 'does nothing when OfficeOnlineStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-OosBlock -Exclusions @('OfficeOnlineStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-OosBlock -Exclusions @('LimitStatus', 'IISDriftStatus', 'EvtViewerStatus')).Calls.Count | Should -Be 1
        }
    }
}

Describe 'Entry script Kerberos SPNs' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the KerberosSpn block once, before the run setting that records it, and shows the messages in the transcript' {
        $setting = $entrySource.IndexOf('$kerberosSpnSetting = Get-SPSWeatherKerberosSpnSetting -Config $envCfg')
        $run = $entrySource.IndexOf('-OfficeOnlineSetting $officeOnlineSetting -KerberosSpnSetting $kerberosSpnSetting')
        $setting | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $setting
        ([regex]::Matches($entrySource, 'Get-SPSWeatherKerberosSpnSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$kerberosSpnMessage in \$kerberosSpnSetting\.Messages\) \{ Write-Warning -Message \$kerberosSpnMessage \}'
    }

    It 'records the messages of the KerberosSpn block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$kerberosSpnMessage in \$kerberosSpnSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather Kerberos SPN configuration: \$kerberosSpnMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbKerberosSpnStatus = @\(\)'
        $entrySource | Should -Match 'KerberosSpnStatus\s+= \$tbKerberosSpnStatus'
    }

    Context 'the block that checks the SPNs of the Kerberos web applications' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''KerberosSpnStatus''\)\)\) \{.*?-Setting \$kerberosSpnSetting\s*\r?\n\s*\})')
            $script:spnBlock = $match.Groups[1].Value
            function script:Invoke-SpnBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $kerberosSpnSetting = 'setting'
                    $tbKerberosSpnStatus = @('already')
                    function Write-Output { param($InputObject) }
                    function Get-SPSKerberosSpnStatus {
                        param($Server, $InstallAccount, $Farm, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Setting = $Setting })
                        [PSCustomObject]@{ Check = 'SpnMissing' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbKerberosSpnStatus
                } $Exclusions $spnBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block, in the part of the run that has the servers of the farm' {
            $spnBlock | Should -Match 'Get-SPSKerberosSpnStatus -Server \$spTargetServer'
            $inside = $entrySource.IndexOf('if ($null -ne $spServers) {')
            $inside | Should -BeGreaterThan 0
            $entrySource.IndexOf($spnBlock) | Should -BeGreaterThan $inside
            $entrySource.IndexOf($spnBlock) | Should -BeLessThan $entrySource.IndexOf('$sqlStatus = $null')
        }

        It 'calls the collector once for the farm, with the resolved setting, and adds the rows to the table' {
            $r = Invoke-SpnBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'SpnMissing'
        }

        It 'does nothing when KerberosSpnStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-SpnBlock -Exclusions @('KerberosSpnStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-SpnBlock -Exclusions @('LimitStatus', 'IISDriftStatus', 'OfficeOnlineStatus')).Calls.Count | Should -Be 1
        }
    }
}

Describe 'Entry script Search crawl settings' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the SearchCrawl block once, before the run setting that records it, and shows the messages in the transcript' {
        $setting = $entrySource.IndexOf('$searchCrawlSetting = Get-SPSWeatherSearchCrawlSetting -Config $envCfg')
        $run = $entrySource.IndexOf('-KerberosSpnSetting $kerberosSpnSetting -SearchCrawlSetting $searchCrawlSetting')
        $setting | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $setting
        ([regex]::Matches($entrySource, 'Get-SPSWeatherSearchCrawlSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$searchCrawlMessage in \$searchCrawlSetting\.Messages\) \{ Write-Warning -Message \$searchCrawlMessage \}'
    }

    It 'records the messages of the SearchCrawl block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$searchCrawlMessage in \$searchCrawlSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather Search crawl settings configuration: \$searchCrawlMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbSearchCrawlStatus = @\(\)'
        $entrySource | Should -Match 'SearchCrawlStatus\s+= \$tbSearchCrawlStatus'
    }

    Context 'the block that checks the crawl settings' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''SearchCrawlStatus''\)\)\) \{.*?-Setting \$searchCrawlSetting\s*\r?\n\s*\})')
            $script:crawlBlock = $match.Groups[1].Value
            function script:Invoke-CrawlBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $searchCrawlSetting = 'setting'
                    $tbSearchCrawlStatus = @('already')
                    function Write-Output { param($InputObject) }
                    function Get-SPSSearchCrawlStatus {
                        param($Server, $InstallAccount, $Farm, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Setting = $Setting })
                        [PSCustomObject]@{ Check = 'NoCrawlSchedule' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbSearchCrawlStatus
                } $Exclusions $crawlBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls) }
            }
        }

        It 'finds the block, among the Search collectors and before the Distributed Cache one' {
            $crawlBlock | Should -Match 'Get-SPSSearchCrawlStatus -Server \$spTargetServer'
            $entrySource.IndexOf($crawlBlock) | Should -BeGreaterThan $entrySource.IndexOf('Get-SPSSearchEntTopology -Server $spTargetServer')
            $entrySource.IndexOf($crawlBlock) | Should -BeLessThan $entrySource.IndexOf('Get-AppFabricStatus -Server $spTargetServer')
        }

        It 'calls the collector once for the farm, with the resolved setting, and adds the rows to the table' {
            $r = Invoke-CrawlBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'NoCrawlSchedule'
        }

        It 'does nothing when SearchCrawlStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-CrawlBlock -Exclusions @('SearchCrawlStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-CrawlBlock -Exclusions @('LimitStatus', 'IISDriftStatus', 'OfficeOnlineStatus')).Calls.Count | Should -Be 1
        }
    }
}

Describe 'Entry script version baseline' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the VersionBaseline block once, before the run setting that records it, and shows the messages in the transcript' {
        $setting = $entrySource.IndexOf('$versionBaselineSetting = Get-SPSWeatherVersionBaselineSetting -Config $envCfg')
        $run = $entrySource.IndexOf('-SearchCrawlSetting $searchCrawlSetting -VersionBaselineSetting $versionBaselineSetting')
        $setting | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $setting
        ([regex]::Matches($entrySource, 'Get-SPSWeatherVersionBaselineSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$versionBaselineMessage in \$versionBaselineSetting\.Messages\) \{ Write-Warning -Message \$versionBaselineMessage \}'
    }

    It 'records the messages of the VersionBaseline block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$versionBaselineMessage in \$versionBaselineSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather version baseline configuration: \$versionBaselineMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbVersionBaselineStatus = @\(\)'
        $entrySource | Should -Match '\$versionSections = Get-SPSVersionBaselineSection -Row \$tbVersionBaselineStatus'
        foreach ($section in 'VersionWindowsServerStatus', 'VersionSharePointServerStatus', 'VersionDotNetFrameworkStatus', 'VersionWorkflowManagerStatus', 'VersionSqlServerStatus', 'VersionBaselineStatus') {
            $entrySource | Should -Match "$section\s+= \`$versionSections\['$section'\]"
        }
    }

    It 'always reads the .NET table of before, whatever the version baseline does, and hands it to the splitter that keeps the servers that the baseline says nothing about' {
        $match = [regex]::Match($entrySource, '(?s)(?<before>[^\r\n]*\r?\n)\s*Write-Output ''Getting \.Net Framework Version for Each SharePoint Server''\s*\r?\n\s*\$tbSYSDOTNETVersion \+= Get-SYSDOTNETVersion')
        $match.Success | Should -BeTrue
        $match.Groups['before'].Value | Should -Not -Match '^\s*(if|elseif|else)\b'
        $entrySource | Should -Not -Match '(?m)^\s*if \(.*\)\s*\{\s*\r?\n\s*Write-Output ''Getting \.Net Framework Version'
        $entrySource | Should -Match '\$versionSections = Get-SPSVersionBaselineSection -Row \$tbVersionBaselineStatus -DotNetVersion \$tbSYSDOTNETVersion'
        $entrySource | Should -Match "SYSDOTNETVersion\s+= \`$versionSections\['SYSDOTNETVersion'\]"
        $entrySource | Should -Not -Match 'SYSDOTNETVersion\s+= \$tbSYSDOTNETVersion'
    }

    Context 'the block that checks the versions against the baseline' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)((?<![a-z])if \(-not\(\$ExclusionRules\.Contains\(''VersionBaselineStatus''\)\)\) \{.*?-ConfigFolder \$pathConfigFolder\s*\r?\n\s*\})')
            $script:baselineBlock = $match.Groups[1].Value
            function script:Invoke-BaselineBlock {
                param($Exclusions = @('None'), $SqlStatus = $null)
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList); Output = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured, $sqlStatus)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $spServers = @('APP1', 'WFE1'); $versionBaselineSetting = 'setting'; $pathConfigFolder = 'C:\SPSWeather\Config'
                    $tbVersionBaselineStatus = @('already')
                    function Write-Output { param($InputObject) [void]$captured.Output.Add($InputObject) }
                    function Get-SPSVersionBaselineStatus {
                        param($Server, $InstallAccount, $Farm, $Servers, $Setting, $SqlInstance, $ConfigFolder)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Servers = $Servers; Setting = $Setting; SqlInstance = @($SqlInstance); ConfigFolder = $ConfigFolder })
                        [PSCustomObject]@{ Check = 'AdvisoryNotFixed' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbVersionBaselineStatus
                } $Exclusions $baselineBlock $captured $SqlStatus
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls); Output = @($captured.Output) }
            }
        }

        It 'finds the block after the SQL Server part of the run, whose instances it judges, and only for a farm whose servers were listed' {
            $baselineBlock | Should -Match 'Get-SPSVersionBaselineStatus -Server \$spTargetServer'
            $at = $entrySource.IndexOf($baselineBlock)
            $at | Should -BeGreaterThan $entrySource.IndexOf('$sqlStatus = Get-SPSSqlStatus')
            $at | Should -BeLessThan $entrySource.IndexOf('$tbSPSLimitStatus += Get-SPSLimitStatus')
            $entrySource.Substring($at - 80, 80) | Should -Match 'if \(\$null -ne \$spServers\) \{\s*$'
        }

        It 'gives the baseline the instances that the SQL checks read, and says so in the transcript when they were not read' {
            $notRead = 'SQL Server is not judged against the version baseline: every SQL check is in ExclusionRules, so the SQL servers were not read'
            $status = [PSCustomObject]@{ Instances = @([PSCustomObject]@{ SqlServer = 'SQL1'; Version = '16.0.1000.6' }, [PSCustomObject]@{ SqlServer = 'SQL2'; Version = '15.0.4430.1' }) }
            $read = Invoke-BaselineBlock -SqlStatus $status
            @($read.Calls[0].SqlInstance).Count | Should -Be 2
            @($read.Calls[0].SqlInstance | ForEach-Object { $_.SqlServer }) | Should -Be @('SQL1', 'SQL2')
            $read.Output | Should -Not -Contain $notRead
            $none = Invoke-BaselineBlock
            @($none.Calls[0].SqlInstance).Count | Should -Be 0
            $none.Output | Should -Contain $notRead
            (Invoke-BaselineBlock -Exclusions @('VersionBaselineStatus')).Output | Should -Not -Contain $notRead
        }

        It 'calls the collector once for the farm, with the servers, the resolved setting and the Config folder, and adds the rows to the table' {
            $r = Invoke-BaselineBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            @($r.Calls[0].Servers) | Should -Be @('APP1', 'WFE1')
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Calls[0].ConfigFolder | Should -Be 'C:\SPSWeather\Config'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'AdvisoryNotFixed'
        }

        It 'tells in the transcript that it checks the versions against the baseline' {
            (Invoke-BaselineBlock).Output | Should -Contain 'Checking the versions of the servers against the version baseline'
            (Invoke-BaselineBlock -Exclusions @('VersionBaselineStatus')).Output | Should -Not -Contain 'Checking the versions of the servers against the version baseline'
        }

        It 'does nothing when VersionBaselineStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-BaselineBlock -Exclusions @('VersionBaselineStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-BaselineBlock -Exclusions @('LimitStatus', 'IISDriftStatus', 'OfficeOnlineStatus', 'KerberosSpnStatus', 'SearchCrawlStatus')).Calls.Count | Should -Be 1
        }
    }

    Context 'the farm whose servers cannot be listed' {
        BeforeAll {
            $start = $entrySource.IndexOf('elseif (-not($ExclusionRules.Contains(''VersionBaselineStatus''))) {')
            $script:unlistedBlock = ''
            if ($start -ge 0) {
                $depth = 0
                for ($i = $entrySource.IndexOf('{', $start); $i -lt $entrySource.Length; $i++) {
                    if ($entrySource[$i] -eq '{') { $depth++ }
                    elseif ($entrySource[$i] -eq '}') { $depth--; if ($depth -eq 0) { $script:unlistedBlock = $entrySource.Substring($start, $i - $start + 1); break } }
                }
            }
            function script:Invoke-UnlistedBlock {
                param($Exclusions = @('None'), $Servers = $null)
                $rows = & {
                    param($ExclusionRules, $block, $spServers)
                    $spFarm = @{ Name = 'CONTENT' }
                    $tbVersionBaselineStatus = @('already')
                    . ([scriptblock]::Create('if ($null -ne $spServers) { $tbVersionBaselineStatus += ''collected'' }' + [Environment]::NewLine + $block)) | Out-Null
                    $tbVersionBaselineStatus
                } $Exclusions $unlistedBlock $Servers
                @($rows)
            }
        }

        It 'finds the block right after the part of the run that has the servers of the farm, and before the SQL Server part' {
            $unlistedBlock | Should -Not -BeNullOrEmpty
            $inside = $entrySource.IndexOf('if ($null -ne $spServers) {')
            $inside | Should -BeGreaterThan 0
            $entrySource.IndexOf($unlistedBlock) | Should -BeGreaterThan $entrySource.IndexOf('-Servers $spServers `' + [Environment]::NewLine + '                    -WarningPercentage 20')
            $entrySource.IndexOf($unlistedBlock) | Should -BeLessThan $entrySource.IndexOf('$sqlStatus = $null')
        }

        It 'adds one NotChecked row for the farm, told as not a finding about the servers, when the servers cannot be listed' {
            $rows = Invoke-UnlistedBlock
            $rows.Count | Should -Be 2
            $rows[0] | Should -Be 'already'
            $row = $rows[1]
            $row.Farm | Should -Be 'CONTENT'
            $row.Server | Should -Be ''
            $row.Product | Should -Be 'Versions'
            $row.Check | Should -Be 'NotChecked'
            $row.Target | Should -Be ''
            $row.IsInfo | Should -BeTrue
            $row.Detail | Should -Match 'The list of the servers of the farm could not be read: the versions of the servers were not checked'
            $row.Recommendation | Should -Match 'not a finding about the servers'
            @($row.PSObject.Properties.Name) | Should -Be @('Farm', 'Server', 'Product', 'Check', 'Target', 'Detail', 'Recommendation', 'IsInfo')
        }

        It 'adds nothing when VersionBaselineStatus is excluded, and nothing when the servers are listed' {
            (Invoke-UnlistedBlock -Exclusions @('VersionBaselineStatus')).Count | Should -Be 1
            $listed = Invoke-UnlistedBlock -Servers @('APP1')
            $listed.Count | Should -Be 2
            $listed[1] | Should -Be 'collected'
            (Invoke-UnlistedBlock -Exclusions @('LimitStatus', 'KerberosSpnStatus', 'SearchCrawlStatus')).Count | Should -Be 2
        }
    }
}

Describe 'Entry script web applications' {
    BeforeAll {
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:entrySource = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'src/SPSWeather.ps1') -Raw
    }

    It 'resolves the WebApplications block once, before the run setting that records it, and shows the messages in the transcript' {
        $setting = $entrySource.IndexOf('$webApplicationSetting = Get-SPSWeatherWebApplicationSetting -Config $envCfg')
        $run = $entrySource.IndexOf('-VersionBaselineSetting $versionBaselineSetting -WebApplicationSetting $webApplicationSetting')
        $setting | Should -BeGreaterThan 0
        $run | Should -BeGreaterThan $setting
        ([regex]::Matches($entrySource, 'Get-SPSWeatherWebApplicationSetting')).Count | Should -Be 1
        $entrySource | Should -Match 'foreach \(\$webApplicationMessage in \$webApplicationSetting\.Messages\) \{ Write-Warning -Message \$webApplicationMessage \}'
    }

    It 'records the messages of the WebApplications block in the Event Log (ID 2001), like the other configuration warnings' {
        $entrySource | Should -Match '(?s)foreach \(\$webApplicationMessage in \$webApplicationSetting\.Messages\) \{\s*Add-SPSWeatherEvent -Message "SPSWeather web applications configuration: \$webApplicationMessage" -EntryType ''Warning'' -EventID 2001'
    }

    It 'adds the section to the report, with its table started empty' {
        $entrySource | Should -Match '\$tbWebApplicationsStatus = @\(\)'
        $entrySource | Should -Match 'WebApplicationsStatus\s+= \$tbWebApplicationsStatus'
    }

    Context 'the block that checks the settings of the web applications' {
        BeforeAll {
            $match = [regex]::Match($entrySource, '(?s)(if \(-not\(\$ExclusionRules\.Contains\(''WebApplicationsStatus''\)\)\) \{.*?-Setting \$webApplicationSetting\s*\r?\n\s*\})')
            $script:webBlock = $match.Groups[1].Value
            function script:Invoke-WebBlock {
                param($Exclusions = @('None'))
                $captured = @{ Calls = (New-Object -TypeName System.Collections.ArrayList); Output = (New-Object -TypeName System.Collections.ArrayList) }
                $rows = & {
                    param($ExclusionRules, $block, $captured)
                    $spFarm = @{ Name = 'CONTENT' }; $spTargetServer = 'APP1.contoso.com'; $ADM = 'credential'; $webApplicationSetting = 'setting'
                    $tbWebApplicationsStatus = @('already')
                    function Write-Output { param($InputObject) [void]$captured.Output.Add($InputObject) }
                    function Get-SPSWebApplicationStatus {
                        param($Server, $InstallAccount, $Farm, $Setting)
                        [void]$captured.Calls.Add(@{ Server = $Server; Farm = $Farm; Setting = $Setting })
                        [PSCustomObject]@{ Check = 'ListViewThresholdRaised' }
                    }
                    . ([scriptblock]::Create($block)) | Out-Null
                    $tbWebApplicationsStatus
                } $Exclusions $webBlock $captured
                [PSCustomObject]@{ Rows = @($rows); Calls = @($captured.Calls); Output = @($captured.Output) }
            }
        }

        It 'finds the block, once for each farm, outside of the part that needs the servers of the farm: it reads the entry point only' {
            $webBlock | Should -Match 'Get-SPSWebApplicationStatus -Server \$spTargetServer'
            $at = $entrySource.IndexOf($webBlock)
            $at | Should -BeGreaterThan $entrySource.IndexOf('$sqlStatus = Get-SPSSqlStatus')
            $at | Should -BeLessThan $entrySource.IndexOf('$tbSPSLimitStatus += Get-SPSLimitStatus')
            # Not inside "if ($null -ne $spServers) { ... }", which ends before the SQL part: the check does not wait for the list of the servers
            $serversBlockEnd = $entrySource.IndexOf('elseif (-not($ExclusionRules.Contains(''VersionBaselineStatus''))) {')
            $at | Should -BeGreaterThan $serversBlockEnd
        }

        It 'calls the collector once for the farm, with the resolved setting, and adds the rows to the table' {
            $r = Invoke-WebBlock
            $r.Calls.Count | Should -Be 1
            $r.Calls[0].Server | Should -Be 'APP1.contoso.com'
            $r.Calls[0].Farm | Should -Be 'CONTENT'
            $r.Calls[0].Setting | Should -Be 'setting'
            $r.Rows.Count | Should -Be 2
            $r.Rows[0] | Should -Be 'already'
            $r.Rows[1].Check | Should -Be 'ListViewThresholdRaised'
        }

        It 'tells in the transcript that it checks the settings of the web applications, only when it does' {
            (Invoke-WebBlock).Output | Should -Contain 'Checking the settings of the web applications'
            (Invoke-WebBlock -Exclusions @('WebApplicationsStatus')).Output | Should -Not -Contain 'Checking the settings of the web applications'
        }

        It 'does nothing when WebApplicationsStatus is excluded, and is not turned off by the other exclusions' {
            $off = Invoke-WebBlock -Exclusions @('WebApplicationsStatus')
            $off.Calls.Count | Should -Be 0
            $off.Rows.Count | Should -Be 1
            (Invoke-WebBlock -Exclusions @('LimitStatus', 'IISDriftStatus', 'OfficeOnlineStatus', 'KerberosSpnStatus', 'VersionBaselineStatus')).Calls.Count | Should -Be 1
        }
    }
}
