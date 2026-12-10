# Tests for the Test-SPSWeatherReadiness.ps1 standalone script.

# Whether this host has a way to make a folder refuse a new file (decided when the tests are discovered, as -Skip needs it then)
$canDenyWrite = $false
if (-not $IsWindows -and (Get-Command -Name chmod -ErrorAction SilentlyContinue)) {
    $denyProbe = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('deny-probe-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -Path $denyProbe -ItemType Directory)
    & chmod 555 $denyProbe
    try { [System.IO.File]::WriteAllText((Join-Path -Path $denyProbe -ChildPath 'x.tmp'), 'x') } catch { $canDenyWrite = $true }
    & chmod 755 $denyProbe
    Remove-Item -Path $denyProbe -Recurse -Force -ErrorAction SilentlyContinue
}

# Whether this host can make a folder that takes a new file but refuses to remove it (an ACL of macOS)
$canDenyRemoval = $false
if ($IsMacOS -and (Get-Command -Name chmod -ErrorAction SilentlyContinue)) {
    $removalProbe = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('remove-probe-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -Path $removalProbe -ItemType Directory)
    & chmod +a 'everyone deny delete_child' $removalProbe 2>$null
    $removalFile = Join-Path -Path $removalProbe -ChildPath 'x.tmp'
    try {
        [System.IO.File]::WriteAllText($removalFile, 'x')
        try { [System.IO.File]::Delete($removalFile) } catch { $canDenyRemoval = $true }
    }
    catch { $null = $_ }
    & chmod -N $removalProbe 2>$null
    Remove-Item -Path $removalProbe -Recurse -Force -ErrorAction SilentlyContinue
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $scriptPath = Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1'
}

Describe 'Readiness script (Test-SPSWeatherReadiness.ps1)' {
    It 'exists next to the entry script' {
        Test-Path -Path $scriptPath | Should -BeTrue
    }

    It 'parses without errors' {
        $tokens = $null; $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errs) | Out-Null
        $errs | Should -BeNullOrEmpty
    }

    It 'declares a mandatory -ConfigFile parameter' {
        $cmd = Get-Command -Name $scriptPath
        $cmd.Parameters.Keys | Should -Contain 'ConfigFile'
        $cmd.Parameters['ConfigFile'].Attributes.Where{ $_.TypeId.Name -eq 'ParameterAttribute' }[0].Mandatory | Should -BeTrue
        $cmd.Parameters.Keys | Should -Contain 'SkipNetwork'
        $cmd.Parameters.Keys | Should -Contain 'SkipSharePoint'
        $cmd.Parameters.Keys | Should -Contain 'TimeoutSeconds'
    }

    It 'is stored as UTF-8 with BOM' {
        $bytes = [System.IO.File]::ReadAllBytes($scriptPath)
        $bytes[0] | Should -Be 0xEF
        $bytes[1] | Should -Be 0xBB
        $bytes[2] | Should -Be 0xBF
    }
}

Describe 'Readiness script SMTP settings (SMTPEnabled / SMTPPreview)' {
    BeforeAll {
        # The script ends with `exit`, so it runs in a child process of the same PowerShell
        # edition, exactly like on the VM. Only the configuration checks are read.
        $script:hostExe = (Get-Process -Id $PID).Path

        function Invoke-Readiness {
            param([string]$Extra)
            $cfgPath = Join-Path -Path $TestDrive -ChildPath ('cfg-' + [guid]::NewGuid().ToString('N') + '.psd1')
            $body = @"
@{
    ConfigurationName = 'PROD'
    ApplicationName   = 'lab'
    Domain            = 'contoso.com'
    CredentialKey     = 'svc'
    Farms             = @( @{ Name = 'CONTENT'; Server = 'app1' } )
$Extra
}
"@
            Set-Content -Path $cfgPath -Value $body -Encoding UTF8
            $out = & $script:hostExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath -ConfigFile $cfgPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
            $out -split "`r?`n"
        }
        function Get-CheckLine {
            param([string[]]$Lines, [string]$Key)
            @($Lines | Where-Object { $_ -match "Key '$Key'" })[0]
        }

        $script:disabled = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SMTPPreview = `$true"
        $script:enabledNoKeys = Invoke-Readiness -Extra "    SMTPEnabled = `$true"
        $script:invalid = Invoke-Readiness -Extra "    SMTPEnabled = 'maybe'"
        $script:legacy = Invoke-Readiness -Extra ''
        $script:emptyValues = Invoke-Readiness -Extra "    SMTPEnabled = `$true`n    SMTPToAddress = @()`n    SMTPFromAddress = '  '`n    SMTPServer = ''"
        $script:nullFlags = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SMTPPreview = `$null"
        $script:nullEnabled = Invoke-Readiness -Extra "    SMTPEnabled = `$null"
        $script:full = Invoke-Readiness -Extra "    SMTPEnabled = `$true`n    SMTPToAddress = @('a@b.c')`n    SMTPFromAddress = 'n@b.c'`n    SMTPServer = 'smtp'"
    }

    It 'does not require the SMTP relay settings when SMTPEnabled = $false (lab without relay)' {
        foreach ($key in 'SMTPToAddress', 'SMTPFromAddress', 'SMTPServer') {
            (Get-CheckLine -Lines $disabled -Key $key) | Should -Match '^\[SKIP\]'
        }
    }

    It 'reports both boolean keys as valid' {
        (Get-CheckLine -Lines $disabled -Key 'SMTPEnabled') | Should -Match '^\[ OK \]'
        (Get-CheckLine -Lines $disabled -Key 'SMTPPreview') | Should -Match '^\[ OK \]'
    }

    It 'requires the SMTP relay settings when SMTPEnabled = $true' {
        foreach ($key in 'SMTPToAddress', 'SMTPFromAddress', 'SMTPServer') {
            (Get-CheckLine -Lines $enabledNoKeys -Key $key) | Should -Match '^\[FAIL\]'
            (Get-CheckLine -Lines $full -Key $key) | Should -Match '^\[ OK \]'
        }
    }

    It 'fails a key written with a $null value instead of treating it as omitted' {
        (Get-CheckLine -Lines $nullFlags -Key 'SMTPPreview') | Should -Match '^\[FAIL\].*Must be'
        (Get-CheckLine -Lines $nullEnabled -Key 'SMTPEnabled') | Should -Match '^\[FAIL\].*Must be'
    }

    It 'treats empty SMTP values like the runtime does: missing' {
        foreach ($key in 'SMTPToAddress', 'SMTPFromAddress', 'SMTPServer') {
            (Get-CheckLine -Lines $emptyValues -Key $key) | Should -Match '^\[FAIL\]'
        }
    }

    It 'fails a non-boolean SMTPEnabled and keeps requiring the relay settings' {
        (Get-CheckLine -Lines $invalid -Key 'SMTPEnabled') | Should -Match '^\[FAIL\].*Must be'
        (Get-CheckLine -Lines $invalid -Key 'SMTPServer') | Should -Match '^\[FAIL\]'
    }

    It 'keeps requiring the relay settings for a legacy config without SMTPEnabled' {
        (Get-CheckLine -Lines $legacy -Key 'SMTPServer') | Should -Match '^\[FAIL\]'
        (Get-CheckLine -Lines $legacy -Key 'SMTPEnabled') | Should -BeNullOrEmpty
    }

    Context 'EmailMode' {
        BeforeAll {
            $script:modeConsolidated = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EmailMode = 'Consolidated'"
            $script:modePerFarm = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EmailMode = 'perfarm'"
            $script:modeInvalid = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EmailMode = 'Single'"
            $script:modeAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports the mode it resolves to' {
            (Get-CheckLine -Lines $modeConsolidated -Key 'EmailMode') | Should -Match '^\[ OK \].*Consolidated'
            (Get-CheckLine -Lines $modePerFarm -Key 'EmailMode') | Should -Match '^\[ OK \].*PerFarm'
        }

        It 'warns, never fails, for a mode that does not exist' {
            $line = Get-CheckLine -Lines $modeInvalid -Key 'EmailMode'
            $line | Should -Match '^\[WARN\]'
            $line | Should -Match "EmailMode must be 'PerFarm' or 'Consolidated' \(got 'Single'\)"
            ($modeInvalid -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'EmailMode'"
        }

        It 'says nothing when no mode is configured' {
            (Get-CheckLine -Lines $modeAbsent -Key 'EmailMode') | Should -BeNullOrEmpty
        }
    }

    Context 'Language' {
        BeforeAll {
            $script:langFr = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Language = 'fr-FR'"
            $script:langRegion = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Language = 'fr-BE'"
            # 'qaa-QM' is in the ISO 639 range reserved for private use (qaa-qtz): it can never be a shipped language.
            $script:langUnknown = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Language = 'qaa-QM'"
            $script:langAuto = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Language = 'auto'"
            $script:langAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
            $script:langList = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Language = @('fr', 'en-US')"
        }

        It 'reports an available language with the culture it resolves to' {
            (Get-CheckLine -Lines $langFr -Key 'Language') | Should -Match '^\[ OK \].*fr-FR'
            (Get-CheckLine -Lines $langRegion -Key 'Language') | Should -Match '^\[ OK \].*fr-FR'
        }

        It 'resolves a list the way the run does (first item), not as one joined text' {
            $line = Get-CheckLine -Lines $langList -Key 'Language'
            $line | Should -Match '^\[ OK \].*fr-FR'
            $line | Should -Not -Match 'not available'
        }

        It 'warns, never fails, for a language that is not available' {
            $line = Get-CheckLine -Lines $langUnknown -Key 'Language'
            $line | Should -Match '^\[WARN\]'
            $line | Should -Match "Language 'qaa-QM' is not available"
            ($langUnknown -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'Language'"
        }

        It "tells that 'auto' depends on the account that runs the task" {
            (Get-CheckLine -Lines $langAuto -Key 'Language') | Should -Match '^\[ OK \].*auto ->.*may differ'
        }

        It 'says nothing when no language is configured' {
            (Get-CheckLine -Lines $langAbsent -Key 'Language') | Should -BeNullOrEmpty
        }
    }

    Context 'Limits' {
        BeforeAll {
            $script:limitsOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Limits = @{ ContentDatabaseSize = @{ Warning = 100; Failure = 180 }; Disabled = @('ManagedPaths'); Exceptions = @(@{ Limit = 'ContentDatabaseSize'; Object = 'Archive'; Failure = 4096; Reason = 'document archive' }) }"
            $script:limitsEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Limits = @{}"
            $script:limitsBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Limits = @{ ContentDatabaseSize = @{ Warning = 'lots' }; Disabled = @('NoSuchCheck') }"
            $script:limitsNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    Limits = 'yes'"
            $script:limitsAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with what it turns off and how many exceptions it holds' {
            $line = Get-CheckLine -Lines $limitsOk -Key 'Limits'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\)'
        }

        It 'accepts an empty block, which is the default thresholds' {
            (Get-CheckLine -Lines $limitsEmpty -Key 'Limits') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($limitsBad | Where-Object { $_ -match "Key 'Limits'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'ContentDatabaseSize'
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($limitsBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'Limits'"
        }

        It 'warns, never fails, when the block is not a table' {
            $line = Get-CheckLine -Lines $limitsNotATable -Key 'Limits'
            $line | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $limitsAbsent -Key 'Limits') | Should -BeNullOrEmpty
        }
    }

    Context 'EventLog' {
        BeforeAll {
            $script:eventOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EventLog = @{ LookbackHours = 12; AlertFromCount = 3; Alert = @(8313, 6398); Warning = @(1000); Exclude = @(1026) }"
            $script:eventEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EventLog = @{}"
            $script:eventBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EventLog = @{ LookbackHours = 'lots'; Alert = @(8313, 'abc'); Foo = 1 }"
            $script:eventNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    EventLog = 'yes'"
            $script:eventOff = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    ExclusionRules = @('EvtViewerStatus')`n    EventLog = @{ Alert = @(8313) }"
            $script:eventAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with what it watches' {
            $line = Get-CheckLine -Lines $eventOk -Key 'EventLog'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '2 alert ID\(s\), 1 warning ID\(s\), 1 excluded ID\(s\), the last 12 hour\(s\)'
        }

        It 'accepts an empty block, which is the check as it was' {
            (Get-CheckLine -Lines $eventEmpty -Key 'EventLog') | Should -Match '^\[ OK \].*0 alert ID\(s\), 0 warning ID\(s\), 0 excluded ID\(s\), the last 24 hour\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($eventBad | Where-Object { $_ -match "Key 'EventLog'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'LookbackHours'
            ($lines -join "`n") | Should -Match 'Alert\[2\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($eventBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'EventLog'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $eventNotATable -Key 'EventLog') | Should -Match '^\[WARN\]'
        }

        It 'warns when IDs are listed but the check is turned off by EvtViewerStatus' {
            $line = Get-CheckLine -Lines $eventOff -Key 'EventLog'
            $line | Should -Match '^\[WARN\]'
            $line | Should -Match 'EvtViewerStatus'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $eventAbsent -Key 'EventLog') | Should -BeNullOrEmpty
        }
    }

    Context 'IisDrift' {
        BeforeAll {
            $script:driftOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    IisDrift = @{ Disabled = @('PoolMismatch'); Exceptions = @(@{ Check = 'UnknownBinding'; Site = 'SharePoint'; Binding = '*:8081:probe.contoso.com'; Reason = 'monitoring' }) }"
            $script:driftEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    IisDrift = @{}"
            $script:driftBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    IisDrift = @{ Disabled = @('NoSuchCheck'); Exceptions = @(@{ Check = 'MissingSite' }); Foo = 1 }"
            $script:driftNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    IisDrift = 'yes'"
            $script:driftAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off and the exceptions' {
            $line = Get-CheckLine -Lines $driftOk -Key 'IisDrift'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\)'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $driftEmpty -Key 'IisDrift') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($driftBad | Where-Object { $_ -match "Key 'IisDrift'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($driftBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'IisDrift'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $driftNotATable -Key 'IisDrift') | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $driftAbsent -Key 'IisDrift') | Should -BeNullOrEmpty
        }
    }

    Context 'OfficeOnline' {
        BeforeAll {
            $script:oosOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    OfficeOnline = @{ Disabled = @('ZoneMismatch'); AllServers = `$true; Exceptions = @(@{ Check = 'ClassicAuthentication'; Target = 'Legacy'; Reason = 'planned' }) }"
            $script:oosEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    OfficeOnline = @{}"
            $script:oosBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    OfficeOnline = @{ Disabled = @('NoSuchCheck'); AllServers = 'yes'; Exceptions = @(@{ Check = 'ZoneMismatch' }); Foo = 1 }"
            $script:oosNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    OfficeOnline = 'yes'"
            $script:oosAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off and the exceptions' {
            $line = Get-CheckLine -Lines $oosOk -Key 'OfficeOnline'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\)'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $oosEmpty -Key 'OfficeOnline') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($oosBad | Where-Object { $_ -match "Key 'OfficeOnline'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'AllServers'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($oosBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'OfficeOnline'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $oosNotATable -Key 'OfficeOnline') | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $oosAbsent -Key 'OfficeOnline') | Should -BeNullOrEmpty
        }
    }

    Context 'SearchCrawl' {
        BeforeAll {
            $script:crawlOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SearchCrawl = @{ Disabled = @('StaleCrawl'); StaleAfterDays = 14; Exceptions = @(@{ Check = 'NoCrawlSchedule'; Source = 'Archive'; Reason = 'planned' }) }"
            $script:crawlEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SearchCrawl = @{}"
            $script:crawlBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SearchCrawl = @{ Disabled = @('NoSuchCheck'); StaleAfterDays = 0; MaxContentSourcesPerType = 'many'; Exceptions = @(@{ Check = 'StaleCrawl' }); Foo = 1 }"
            $script:crawlNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    SearchCrawl = 'yes'"
            $script:crawlAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off, the exceptions and the thresholds' {
            $line = Get-CheckLine -Lines $crawlOk -Key 'SearchCrawl'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\), stale after 14 day\(s\), 1 content source\(s\) per type'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $crawlEmpty -Key 'SearchCrawl') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\), stale after 7 day\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($crawlBad | Where-Object { $_ -match "Key 'SearchCrawl'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'StaleAfterDays'
            ($lines -join "`n") | Should -Match 'MaxContentSourcesPerType'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($crawlBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'SearchCrawl'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $crawlNotATable -Key 'SearchCrawl') | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $crawlAbsent -Key 'SearchCrawl') | Should -BeNullOrEmpty
        }
    }

    Context 'WebApplications' {
        BeforeAll {
            $script:waOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    WebApplications = @{ Disabled = @('DesignerPolicy'); Designer = @{ AllowDesigner = `$false }; Exceptions = @(@{ Check = 'ObjectCacheAccounts'; WebApplication = 'Team sites'; Reason = 'no publishing' }) }"
            $script:waEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    WebApplications = @{}"
            $script:waBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    WebApplications = @{ Disabled = @('NoSuchCheck'); Designer = @{ AllowDesigner = 'no'; Bad = `$true }; Exceptions = @(@{ Check = 'ObjectCacheAccounts' }); Foo = 1 }"
            $script:waNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    WebApplications = 'yes'"
            $script:waAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off, the exceptions and the expected Designer values' {
            $line = Get-CheckLine -Lines $waOk -Key 'WebApplications'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\), 1 expected Designer value\(s\)'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $waEmpty -Key 'WebApplications') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\), 0 expected Designer value\(s\)'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($waBad | Where-Object { $_ -match "Key 'WebApplications'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'Designer\.AllowDesigner'
            ($lines -join "`n") | Should -Match 'Designer\.Bad'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($waBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'WebApplications'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $waNotATable -Key 'WebApplications') | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $waAbsent -Key 'WebApplications') | Should -BeNullOrEmpty
        }
    }

    Context 'KerberosSpn' {
        BeforeAll {
            $script:spnOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    KerberosSpn = @{ Disabled = @('SpnMissing'); MaxQueries = 50; Exceptions = @(@{ Check = 'SpnDuplicate'; WebApplication = 'Legacy'; Reason = 'planned' }) }"
            $script:spnEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    KerberosSpn = @{}"
            $script:spnBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    KerberosSpn = @{ Disabled = @('NoSuchCheck'); MaxQueries = 5; Exceptions = @(@{ Check = 'SpnMissing' }); Foo = 1 }"
            $script:spnNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    KerberosSpn = 'yes'"
            $script:spnAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off, the exceptions and the queries' {
            $line = Get-CheckLine -Lines $spnOk -Key 'KerberosSpn'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\), 50 queries'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $spnEmpty -Key 'KerberosSpn') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\), 200 queries'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($spnBad | Where-Object { $_ -match "Key 'KerberosSpn'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'MaxQueries'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($spnBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'KerberosSpn'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $spnNotATable -Key 'KerberosSpn') | Should -Match '^\[WARN\]'
        }

        It 'says nothing when no block is configured' {
            (Get-CheckLine -Lines $spnAbsent -Key 'KerberosSpn') | Should -BeNullOrEmpty
        }
    }

    Context 'VersionBaseline' {
        BeforeAll {
            $script:vbOk = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    VersionBaseline = @{ Disabled = @('BuildSupportEnding'); WarnBeforeEndDays = 30; StaleAfterDays = 45; MinSeverity = 'Important'; Exceptions = @(@{ Check = 'LifecycleEnded'; Target = 'WindowsServer2016'; Reason = 'ESU' }) }"
            $script:vbEmpty = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    VersionBaseline = @{}"
            $script:vbBad = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    VersionBaseline = @{ Disabled = @('NoSuchCheck'); WarnBeforeEndDays = -5; StaleAfterDays = 0; MinSeverity = 'Huge'; Exceptions = @(@{ Check = 'LifecycleEnded' }); Foo = 1 }"
            $script:vbNotATable = Invoke-Readiness -Extra "    SMTPEnabled = `$false`n    VersionBaseline = 'yes'"
            $script:vbAbsent = Invoke-Readiness -Extra "    SMTPEnabled = `$false"
        }

        It 'reports a valid block with the checks that are off, the exceptions, the delay and the lowest severity of a CVE' {
            $line = Get-CheckLine -Lines $vbOk -Key 'VersionBaseline'
            $line | Should -Match '^\[ OK \]'
            $line | Should -Match '1 check\(s\) turned off, 1 exception\(s\), warning 30 day\(s\) before an end of support, CVE of severity Important and above'
        }

        It 'accepts an empty block, which is the check with its defaults' {
            (Get-CheckLine -Lines $vbEmpty -Key 'VersionBaseline') | Should -Match '^\[ OK \].*0 check\(s\) turned off, 0 exception\(s\), warning 90 day\(s\) before an end of support, CVE of severity Critical and above'
        }

        It 'warns, never fails, for a value that cannot be used, and says which one' {
            $lines = @($vbBad | Where-Object { $_ -match "Key 'VersionBaseline'" })
            $lines.Count | Should -BeGreaterThan 0
            foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
            ($lines -join "`n") | Should -Match 'NoSuchCheck'
            ($lines -join "`n") | Should -Match 'WarnBeforeEndDays'
            ($lines -join "`n") | Should -Match 'StaleAfterDays'
            ($lines -join "`n") | Should -Match 'MinSeverity'
            ($lines -join "`n") | Should -Match 'Exceptions\[1\]'
            ($lines -join "`n") | Should -Match 'Foo'
            ($vbBad -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'VersionBaseline'"
        }

        It 'warns, never fails, when the block is not a table' {
            (Get-CheckLine -Lines $vbNotATable -Key 'VersionBaseline') | Should -Match '^\[WARN\]'
        }

        It 'says nothing about the block when none is configured' {
            (Get-CheckLine -Lines $vbAbsent -Key 'VersionBaseline') | Should -BeNullOrEmpty
        }
    }
}

Describe 'Readiness script cockpit page (Dashboard.Cockpit)' {
    BeforeAll {
        $script:hostExe = (Get-Process -Id $PID).Path

        function Invoke-Readiness {
            param([string]$Dashboard, [string]$WorkingFolder)
            $cfgPath = Join-Path -Path $TestDrive -ChildPath ('cfg-' + [guid]::NewGuid().ToString('N') + '.psd1')
            $block = if ($Dashboard) { "    Dashboard = @{`n$Dashboard`n    }" } else { '' }
            $body = @"
@{
    ConfigurationName = 'PROD'
    ApplicationName   = 'lab'
    Domain            = 'contoso.com'
    CredentialKey     = 'svc'
    SMTPEnabled       = `$false
    Farms             = @( @{ Name = 'CONTENT'; Server = 'app1' } )
$block
}
"@
            Set-Content -Path $cfgPath -Value $body -Encoding UTF8
            if ($WorkingFolder) {
                # A relative OutputPath is read from the folder the script runs in: start it from there, in the child process
                $command = "Set-Location -LiteralPath '$WorkingFolder'; & '$scriptPath' -ConfigFile '$cfgPath' -SkipNetwork -SkipSharePoint"
                $out = & $script:hostExe -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1 | Out-String
            }
            else {
                $out = & $script:hostExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath -ConfigFile $cfgPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
            }
            $out -split "`r?`n"
        }
        function Get-CheckLine {
            param([string[]]$Lines, [string]$Pattern)
            @($Lines | Where-Object { $_ -match $Pattern })[0]
        }

        $script:folder = Join-Path -Path $TestDrive -ChildPath 'dash'
        New-Item -Path $script:folder -ItemType Directory | Out-Null
        $script:absent = Invoke-Readiness
        $script:noKey = Invoke-Readiness -Dashboard "        OutputPath = ''`n        Url = ''"
        $script:off = Invoke-Readiness -Dashboard "        Cockpit = `$false"
        $script:onWritable = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$script:folder'`n        Url = 'https://h/SPSWeather/'"
        $script:onNoUrl = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$script:folder'"
        $script:onNewFolder = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$(Join-Path -Path $script:folder -ChildPath 'not\yet\there')'"
        $blocker = Join-Path -Path $TestDrive -ChildPath 'a-file'
        Set-Content -Path $blocker -Value 'x'
        $script:onBlocked = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$(Join-Path -Path $blocker -ChildPath 'sub')'"
        # A folder that refuses a new file (a read-only mode on the Unix hosts of the test; a share that denies Modify is the Windows case)
        $script:readOnly = Join-Path -Path $TestDrive -ChildPath 'readonly'
        New-Item -Path $script:readOnly -ItemType Directory | Out-Null
        # The guard computed at discovery is not visible here (Pester 5 runs this block later): decide again
        $script:denies = $false
        if (-not $IsWindows -and (Get-Command -Name chmod -ErrorAction SilentlyContinue)) {
            & chmod 555 $script:readOnly
            try { [System.IO.File]::WriteAllText((Join-Path -Path $script:readOnly -ChildPath 'x.tmp'), 'x') } catch { $script:denies = $true }
        }
        $script:onDenied = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$script:readOnly'"
        $script:onDeniedNew = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$(Join-Path -Path $script:readOnly -ChildPath 'sub')'"
        # A relative folder is the one of the run: the folder the script starts from (the name of the working folder is 'dash')
        $script:onRelative = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = 'rel-new'" -WorkingFolder $script:folder
        $script:onRelativeDeep = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = 'rel\new\deep'" -WorkingFolder $script:folder
        # A drive that this host does not have: the path cannot be resolved
        $script:missingDrive = 'Z', 'Y', 'X', 'W', 'V', 'U' | Where-Object { $_ -notin @(Get-PSDrive -PSProvider FileSystem).Name } | Select-Object -First 1
        $script:onMissingDrive = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$($script:missingDrive):\spsweather\nope'"
        # A folder that takes a file but refuses to remove it
        $script:noRemoval = Join-Path -Path $TestDrive -ChildPath 'no-removal'
        New-Item -Path $script:noRemoval -ItemType Directory | Out-Null
        $script:removalDenied = $false
        if ($IsMacOS -and (Get-Command -Name chmod -ErrorAction SilentlyContinue)) {
            & chmod +a 'everyone deny delete_child' $script:noRemoval 2>$null
            $probeFile = Join-Path -Path $script:noRemoval -ChildPath 'probe.tmp'
            try {
                [System.IO.File]::WriteAllText($probeFile, 'x')
                try { [System.IO.File]::Delete($probeFile) } catch { $script:removalDenied = $true }
            }
            catch { $null = $_ }
        }
        $script:onNoRemoval = Invoke-Readiness -Dashboard "        Cockpit = `$true`n        OutputPath = '$script:noRemoval'"
        $script:onResults = Invoke-Readiness -Dashboard "        Cockpit = `$true"
        $script:text = Invoke-Readiness -Dashboard "        Cockpit = 'true'"
        $script:invalidMaybe = Invoke-Readiness -Dashboard "        Cockpit = 'maybe'"
        $script:invalidNull = Invoke-Readiness -Dashboard "        Cockpit = `$null"
        $script:invalidNumber = Invoke-Readiness -Dashboard "        Cockpit = 1"
    }

    It 'says nothing when the key is not written (the readiness output is what it was)' {
        (Get-CheckLine -Lines $absent -Pattern 'Cockpit') | Should -BeNullOrEmpty
        (Get-CheckLine -Lines $noKey -Pattern 'Cockpit') | Should -BeNullOrEmpty
    }

    It 'reports $false as a pass and does not look at any folder' {
        (Get-CheckLine -Lines $off -Pattern "Key 'Dashboard.Cockpit'") | Should -Match '^\[ OK \].*False'
        (Get-CheckLine -Lines $off -Pattern 'Cockpit page folder') | Should -BeNullOrEmpty
    }

    It 'reports $true and the page it will write, a writable folder and the address of the button' {
        (Get-CheckLine -Lines $onWritable -Pattern "Key 'Dashboard.Cockpit'") | Should -Match '^\[ OK \].*True: .*lab-PROD-cockpit\.html'
        (Get-CheckLine -Lines $onWritable -Pattern 'Cockpit page folder') | Should -Match '^\[ OK \].*Writable'
        (Get-CheckLine -Lines $onWritable -Pattern 'Cockpit page link') | Should -Match '^\[ OK \].*https://h/SPSWeather/lab-PROD-cockpit\.html'
    }

    It 'says that the email has no button when Dashboard.Url is empty' {
        (Get-CheckLine -Lines $onNoUrl -Pattern 'Cockpit page link') | Should -Match 'has no cockpit button'
    }

    It 'accepts the text true like the run does' {
        (Get-CheckLine -Lines $text -Pattern "Key 'Dashboard.Cockpit'") | Should -Match '^\[ OK \].*True'
    }

    It 'judges a folder that does not exist yet by its nearest existing parent and creates nothing' {
        (Get-CheckLine -Lines $onNewFolder -Pattern 'Cockpit page folder') | Should -Match '^\[ OK \].*Writable.*will be created by the run'
        Test-Path -LiteralPath (Join-Path -Path $script:folder -ChildPath 'not') | Should -BeFalse
    }

    It 'leaves no file behind in the folder it probed' {
        @(Get-ChildItem -Path $script:folder -Force).Count | Should -Be 0
    }

    It 'warns, never fails, when the folder cannot take the page' {
        $line = Get-CheckLine -Lines $onBlocked -Pattern 'Cockpit page folder'
        $line | Should -Match '^\[WARN\]'
        ($onBlocked -join "`n") | Should -Not -Match '\[FAIL\]\s+Cockpit'
    }

    It 'warns, never fails, when the folder refuses the file, whether it exists or has still to be created under one that refuses' -Skip:(-not $canDenyWrite) {
        foreach ($lines in $onDenied, $onDeniedNew) {
            $line = Get-CheckLine -Lines $lines -Pattern 'Cockpit page folder'
            $line | Should -Match '^\[WARN\].*Not writable by this account'
            ($lines -join "`n") | Should -Not -Match '\[FAIL\]\s+Cockpit'
        }
    }

    It 'reads a relative folder from the folder the script runs in, as the run does, and creates nothing' {
        foreach ($lines in $onRelative, $onRelativeDeep) {
            $line = Get-CheckLine -Lines $lines -Pattern 'Cockpit page folder'
            $line | Should -Match '^\[ OK \].*Writable: .*dash.*will be created by the run'
            $line | Should -Not -Match 'No existing folder'
        }
        Test-Path -LiteralPath (Join-Path -Path $script:folder -ChildPath 'rel-new') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path -Path $script:folder -ChildPath 'rel') | Should -BeFalse
        @(Get-ChildItem -Path $script:folder -Force).Count | Should -Be 0
    }

    It 'warns, never fails, when the path cannot be resolved (a drive this host does not have)' {
        $line = Get-CheckLine -Lines $onMissingDrive -Pattern 'Cockpit page folder'
        $line | Should -Match '^\[WARN\].*Cannot resolve'
        ($onMissingDrive -join "`n") | Should -Not -Match '\[FAIL\]\s+Cockpit'
    }

    It 'warns when a file can be created but not removed, and names the file left behind' -Skip:(-not $canDenyRemoval) {
        $script:removalDenied | Should -BeTrue
        $line = Get-CheckLine -Lines $onNoRemoval -Pattern 'Cockpit page folder'
        $line | Should -Match '^\[WARN\].*but not removed'
        $line | Should -Match '\.spsweather-write-test-[0-9a-f]{32}\.tmp was left behind'
        $line | Should -Not -Match '^\[ OK \]'
        ($onNoRemoval -join "`n") | Should -Not -Match '\[FAIL\]\s+Cockpit'
    }

    It 'removes the probe file without silencing the error, and checks that it is gone' {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errs)
        $removal = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] -and $n.Body.Extent.Text -match 'File\]::Delete' }, $true)
        $removal.Count | Should -BeGreaterThan 0
        $removal[0].Body.Extent.Text | Should -Match 'File\]::Exists'
        $removal[0].CatchClauses[0].Body.Extent.Text | Should -Match '\$removeError'
        $ast.Extent.Text | Should -Not -Match 'Remove-Item[^\r\n]*\$testFile'
    }

    It 'checks Results when OutputPath is empty' {
        (Get-CheckLine -Lines $onResults -Pattern 'Cockpit page folder') | Should -Match '^\[(\s*OK\s*|WARN)\]'
        (Get-CheckLine -Lines $onResults -Pattern "Key 'Dashboard.Cockpit'") | Should -Match 'Results'
    }

    It 'warns, never fails, for a value that is not a boolean, with the message of the run' -ForEach @(
        @{ Name = 'maybe'; Var = 'invalidMaybe'; Shown = "got 'maybe'" }
        @{ Name = '$null'; Var = 'invalidNull'; Shown = 'got \$null' }
        @{ Name = '1'; Var = 'invalidNumber'; Shown = 'got a value of type Int32' }
    ) {
        $lines = Get-Variable -Name $Var -ValueOnly -Scope Script
        $line = Get-CheckLine -Lines $lines -Pattern "Key 'Dashboard.Cockpit'"
        $line | Should -Match '^\[WARN\]'
        $line | Should -Match 'Dashboard\.Cockpit must be \$true or \$false'
        $line | Should -Match $Shown
        ($lines -join "`n") | Should -Not -Match "\[FAIL\]\s+Key 'Dashboard.Cockpit'"
        (Get-CheckLine -Lines $lines -Pattern 'Cockpit page folder') | Should -BeNullOrEmpty
    }

    AfterAll {
        if ($script:denies -and (Test-Path -LiteralPath $script:readOnly)) { & chmod 755 $script:readOnly }
        # The ACL that refuses the removal also stops the cleanup of the test folder
        if ($script:removalDenied -and (Test-Path -LiteralPath $script:noRemoval)) { & chmod -N $script:noRemoval }
    }

    It 'only writes a temporary probe file, removed at once, and says so in its help' {
        $help = Get-Content -Path $scriptPath -Raw
        $help | Should -Match 'temporary file, removed at once'
        $help | Should -Not -Match '(?i)Set-Content|Out-File|New-Item'
    }
}

Describe 'Readiness script version baseline file' {
    BeforeAll {
        # The script reads the baseline in the Config folder next to it: a copy of the script and of the module, with a Config folder of its own
        $script:hostExe = (Get-Process -Id $PID).Path
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $script:site = Join-Path -Path $TestDrive -ChildPath 'site'
        $script:siteConfig = Join-Path -Path $site -ChildPath 'Config'
        New-Item -Path $siteConfig -ItemType Directory -Force | Out-Null
        Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Destination $site
        Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/Modules') -Destination $site -Recurse

        function Get-BaselineJson {
            param([int]$AgeDays = 3)
            $updated = (Get-Date).Date.AddDays(-$AgeDays).ToString('yyyy-MM-dd')
            @"
{
  "SchemaVersion": 1,
  "UpdatedOn": "$updated",
  "Lifecycle": [ { "Id": "WindowsServer2022", "Product": "WindowsServer", "Name": "Windows Server 2022", "WindowsBuild": 20348, "MainstreamEnd": "2026-10-13", "ExtendedEnd": "2031-10-14" } ],
  "Advisories": [ { "Id": "CVE-2026-142748", "Severity": "Critical", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.4813.0", "4.8.1": "4.8.9366.0" } } ],
  "SharePointBuilds": [
    { "Version": "16.0.20326.20190", "Kb": "5002927", "Released": "2026-10-13" },
    { "Version": "16.0.20326.20278", "Kb": "5002945", "Released": "2026-11-10" }
  ],
  "Minimums": [ { "Id": "WorkflowManagerClient-KB5002799", "Product": "WorkflowManagerClient", "Minimum": "16.0.19127.20336", "Severity": "Warning", "Kb": "5002799" } ]
}
"@
        }
        function Invoke-Site {
            param([string]$Baseline, [string]$Custom, [string]$Extra = '')
            foreach ($name in 'VersionBaseline.json', 'VersionBaseline.custom.json') { Remove-Item -Path (Join-Path -Path $siteConfig -ChildPath $name) -Force -ErrorAction SilentlyContinue }
            if ($PSBoundParameters.ContainsKey('Baseline')) { [System.IO.File]::WriteAllText((Join-Path -Path $siteConfig -ChildPath 'VersionBaseline.json'), $Baseline) }
            if ($PSBoundParameters.ContainsKey('Custom')) { [System.IO.File]::WriteAllText((Join-Path -Path $siteConfig -ChildPath 'VersionBaseline.custom.json'), $Custom) }
            $cfgPath = Join-Path -Path $TestDrive -ChildPath ('cfg-' + [guid]::NewGuid().ToString('N') + '.psd1')
            $body = @"
@{
    ConfigurationName = 'PROD'
    ApplicationName   = 'lab'
    Domain            = 'contoso.com'
    CredentialKey     = 'svc'
    Farms             = @( @{ Name = 'CONTENT'; Server = 'app1' } )
    SMTPEnabled       = `$false
$Extra
}
"@
            Set-Content -Path $cfgPath -Value $body -Encoding UTF8
            $out = & $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $site -ChildPath 'Test-SPSWeatherReadiness.ps1') -ConfigFile $cfgPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
            $out -split "`r?`n"
        }
        function Get-BaselineLines {
            param([string[]]$Lines)
            , @($Lines | Where-Object { $_ -match 'Version baseline file' })
        }

        $script:fresh = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3)
        $script:missing = Invoke-Site
        $script:notJson = Invoke-Site -Baseline 'this is not JSON'
        $script:unknownSchema = Invoke-Site -Baseline '{ "SchemaVersion": 7, "UpdatedOn": "2026-01-01" }'
        $script:staleWithBadEntry = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 100) -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2020-01-01", "Lifecycle": [ { "Id": "X" } ] }'
        $script:badEntry = Invoke-Site -Baseline ((Get-BaselineJson -AgeDays 3) -replace '"MainstreamEnd": "2026-10-13"', '"MainstreamEnd": "soon"')
        $script:badCustom = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Custom 'not json either'
        $script:goodCustom = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Custom '{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01", "Advisories": [ { "Id": "CVE-2027-0001", "Severity": "Low", "Product": "DotNetFramework", "Fixed": { "4.8": "4.8.4820.0" } } ] }'
        $nppProduct = '{ "Key": "NotepadPlusPlus", "Name": "Notepad++", "Detect": { "Type": "UninstallEntry", "DisplayName": "^Notepad\\+\\+" } }'
        $script:validApp = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Custom ('{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01", "Products": [ ' + $nppProduct + ' ] }')
        $script:badApp = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Custom ('{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01", "Products": [ ' + $nppProduct + ', { "Key": "WindowsServer", "Name": "x", "Detect": { "Type": "UninstallEntry", "DisplayName": "^x" } } ] }')
        $script:appException = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Custom ('{ "SchemaVersion": 1, "UpdatedOn": "2026-01-01", "Products": [ ' + $nppProduct + ' ] }') -Extra "    VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Notepad++'; Reason = 'pinned' }) }"
        $script:appExceptionUndeclared = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Extra "    VersionBaseline = @{ Exceptions = @(@{ Check = 'BelowMinimum'; Product = 'Notepad++'; Reason = 'pinned' }) }"
        $script:atLimit = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 60)
        $script:pastLimit = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 61)
        $script:longLimit = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 100) -Extra "    VersionBaseline = @{ StaleAfterDays = 120 }"
        $script:shortLimit = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 45) -Extra "    VersionBaseline = @{ StaleAfterDays = 30 }"
        $script:excludedMissing = Invoke-Site -Extra "    ExclusionRules = @('WSPStatus', 'VersionBaselineStatus')"
        $script:excludedInvalid = Invoke-Site -Baseline 'this is not JSON' -Custom 'nor this' -Extra "    ExclusionRules = @('VersionBaselineStatus')"
        $script:excludedStale = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 400) -Extra "    ExclusionRules = @('VersionBaselineStatus')"
        $script:excludedAsText = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 400) -Extra "    ExclusionRules = 'VersionBaselineStatus'"
        $script:excludedInText = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 400) -Extra "    ExclusionRules = 'WSPStatus,VersionBaselineStatus'"
        $script:excludedOtherCase = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 400) -Extra "    ExclusionRules = @('versionbaselinestatus')"
        $script:excludedWithBlock = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 3) -Extra "    ExclusionRules = @('VersionBaselineStatus')`n    VersionBaseline = @{ StaleAfterDays = 30 }"
        $script:otherExclusion = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 400) -Extra "    ExclusionRules = @('WSPStatus', 'KerberosSpnStatus')"
        $script:today = Invoke-Site -Baseline (Get-BaselineJson -AgeDays 0)
        $script:tomorrow = Invoke-Site -Baseline (Get-BaselineJson -AgeDays -1)
        $script:nextYear = Invoke-Site -Baseline (Get-BaselineJson -AgeDays -365)
        $script:noDate = Invoke-Site -Baseline ((Get-BaselineJson -AgeDays 3) -replace '"UpdatedOn": "[^"]*",', '')
    }

    It 'passes for a file that is recent, with its date, its age and the number of entries of each list' {
        $lines = Get-BaselineLines -Lines $fresh
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[ OK \]'
        $lines[0] | Should -Match ('updated ' + (Get-Date).Date.AddDays(-3).ToString('yyyy-MM-dd') + ', 3 day\(s\) ago; 1 lifecycle, 1 CVE, 2 SharePoint build\(s\), 1 minimum\(s\)')
        ($fresh -join "`n") | Should -Not -Match '\[FAIL\]\s+Version baseline file'
    }

    It 'is there whatever the configuration says, with no VersionBaseline block' {
        ($fresh -join "`n") | Should -Not -Match "Key 'VersionBaseline'"
        (Get-BaselineLines -Lines $fresh).Count | Should -Be 1
    }

    It 'warns, never fails, when the file is missing, and says that the versions are not checked' {
        $lines = Get-BaselineLines -Lines $missing
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[WARN\]'
        $lines[0] | Should -Match 'VersionBaseline\.json'
        $lines[0] | Should -Match 'the versions are not checked'
        ($missing -join "`n") | Should -Not -Match "\[FAIL\]\s+Version baseline file"
    }

    It 'warns when the file is not JSON, or in a schema that this version does not know' {
        $json = Get-BaselineLines -Lines $notJson
        $json.Count | Should -Be 1
        $json[0] | Should -Match '^\[WARN\].*cannot be read as JSON.*the versions are not checked'
        $schema = Get-BaselineLines -Lines $unknownSchema
        $schema.Count | Should -Be 1
        $schema[0] | Should -Match '^\[WARN\].*SchemaVersion.*the versions are not checked'
    }

    It 'warns for each entry that is ignored, and for a custom file that cannot be used, naming the file and the entry' {
        $entry = Get-BaselineLines -Lines $badEntry
        $entry.Count | Should -Be 1
        $entry[0] | Should -Match '^\[WARN\].*Lifecycle\[1\]'
        $custom = Get-BaselineLines -Lines $badCustom
        $custom.Count | Should -BeGreaterThan 0
        foreach ($line in $custom) { $line | Should -Match '^\[WARN\]' }
        ($custom -join "`n") | Should -Match 'VersionBaseline\.custom\.json'
    }

    It 'passes for a custom file that is valid, with its entries in the counts' {
        $lines = Get-BaselineLines -Lines $goodCustom
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[ OK \].*2 CVE'
    }

    It 'counts the applications that the files declare, none for a file that declares none' {
        (Get-BaselineLines -Lines $fresh)[0] | Should -Match '^\[ OK \].*, 0 declared application\(s\)'
        $lines = Get-BaselineLines -Lines $validApp
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[ OK \].*, 1 declared application\(s\)'
    }

    It 'warns for each application that is ignored, naming the entry, and keeps the others in the count' {
        $lines = Get-BaselineLines -Lines $badApp
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[WARN\].*VersionBaseline\.custom\.json\.Products\[2\] needs a Key'
        $lines[0] | Should -Not -Match 'Products\[1\]'
    }

    It 'knows the applications that the files declare in an exception of the VersionBaseline block, and says when one is not declared' {
        @($appException | Where-Object { $_ -match "Key 'VersionBaseline'" })[0] | Should -Match '^\[ OK \]'
        @($appExceptionUndeclared | Where-Object { $_ -match "Key 'VersionBaseline'" })[0] | Should -Match '^\[WARN\].*Product must be one of'
    }

    It 'warns when the file is older than 60 days, the default of StaleAfterDays, and not before' {
        (Get-BaselineLines -Lines $atLimit)[0] | Should -Match '^\[ OK \].*60 day\(s\) ago'
        $stale = Get-BaselineLines -Lines $pastLimit
        $stale.Count | Should -Be 1
        $stale[0] | Should -Match '^\[WARN\].*61 day\(s\) ago'
        $stale[0] | Should -Match 'older than 60 days: update SPSWeather or add the recent entries to VersionBaseline\.custom\.json'
        ($pastLimit -join "`n") | Should -Not -Match '\[FAIL\]\s+Version baseline file'
    }

    It 'warns about the age of the file and about an entry that is ignored, both: the one does not hide the other' {
        $lines = Get-BaselineLines -Lines $staleWithBadEntry
        $lines.Count | Should -Be 2
        foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
        ($lines -join "`n") | Should -Match 'Lifecycle\[1\]'
        ($lines -join "`n") | Should -Match '100 day\(s\) ago'
    }

    It 'says that the check is excluded, with a SKIP and no WARN, when VersionBaselineStatus is in ExclusionRules and the file is missing' {
        $lines = Get-BaselineLines -Lines $excludedMissing
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[SKIP\]'
        $lines[0] | Should -Match 'VersionBaselineStatus is in ExclusionRules'
        ($excludedMissing -join "`n") | Should -Not -Match '\[(WARN|FAIL)\]\s+Version baseline file'
    }

    It 'does not read the file at all when the check is excluded: an invalid file and a custom file that is not JSON raise nothing' {
        $lines = Get-BaselineLines -Lines $excludedInvalid
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[SKIP\].*VersionBaselineStatus is in ExclusionRules'
        ($excludedInvalid -join "`n") | Should -Not -Match 'cannot be read as JSON|VersionBaseline\.custom\.json'
    }

    It 'does not warn about a file that is older than the limit when the check is excluded, whether ExclusionRules is a list or a text' {
        foreach ($output in $excludedStale, $excludedAsText) {
            $lines = Get-BaselineLines -Lines $output
            $lines.Count | Should -Be 1
            $lines[0] | Should -Match '^\[SKIP\].*VersionBaselineStatus is in ExclusionRules'
            ($output -join "`n") | Should -Not -Match 'day\(s\) ago|older than'
        }
    }

    It 'reads ExclusionRules the way the entry script does: a text that holds the name excludes the check' {
        $lines = Get-BaselineLines -Lines $excludedInText
        $lines[0] | Should -Match '^\[SKIP\].*VersionBaselineStatus is in ExclusionRules'
        ($excludedInText -join "`n") | Should -Not -Match 'Version baseline file.*(older|days)'
    }

    It 'reads ExclusionRules the way the entry script does: a name written in another case does not exclude the check, as in a run' {
        $lines = Get-BaselineLines -Lines $excludedOtherCase
        $lines[0] | Should -Not -Match 'VersionBaselineStatus is in ExclusionRules'
        ($excludedOtherCase -join "`n") | Should -Match '\[WARN\]\s+Version baseline file'
    }

    It 'still checks the VersionBaseline block, and only the block, when the check is excluded' {
        ($excludedWithBlock -join "`n") | Should -Match "\[ OK \]\s+Key 'VersionBaseline'"
        $lines = Get-BaselineLines -Lines $excludedWithBlock
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[SKIP\]'
    }

    It 'keeps checking the file when ExclusionRules holds other names' {
        $lines = Get-BaselineLines -Lines $otherExclusion
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[WARN\].*400 day\(s\) ago'
        ($otherExclusion -join "`n") | Should -Not -Match 'VersionBaselineStatus is in ExclusionRules'
    }

    It 'passes for a file updated today, with 0 day(s) ago' {
        $lines = Get-BaselineLines -Lines $today
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '^\[ OK \].*0 day\(s\) ago'
    }

    It 'warns, never fails, when UpdatedOn is in the future, with the date, the reason and what to check, even one day ahead' {
        foreach ($case in @(@{ Output = $tomorrow; Days = 1 }, @{ Output = $nextYear; Days = 365 })) {
            $lines = Get-BaselineLines -Lines $case.Output
            $lines.Count | Should -Be 1
            $lines[0] | Should -Match '^\[WARN\]'
            $lines[0] | Should -Match ('updated ' + (Get-Date).Date.AddDays($case.Days).ToString('yyyy-MM-dd') + ', which is in the future; 1 lifecycle, 1 CVE, 2 SharePoint build\(s\), 1 minimum\(s\)')
            $lines[0] | Should -Match '\(check the UpdatedOn date of the file\)$'
            $lines[0] | Should -Not -Match 'day\(s\) ago|older than'
            ($case.Output -join "`n") | Should -Not -Match '\[FAIL\]\s+Version baseline file'
        }
    }

    It 'warns, naming UpdatedOn, when the file has no valid date' {
        $lines = Get-BaselineLines -Lines $noDate
        $lines.Count | Should -BeGreaterThan 0
        foreach ($line in $lines) { $line | Should -Match '^\[WARN\]' }
        ($lines -join "`n") | Should -Match 'UpdatedOn'
    }

    It 'takes the limit from StaleAfterDays of the VersionBaseline block' {
        (Get-BaselineLines -Lines $longLimit)[0] | Should -Match '^\[ OK \].*100 day\(s\) ago'
        $short = Get-BaselineLines -Lines $shortLimit
        $short[0] | Should -Match '^\[WARN\].*45 day\(s\) ago'
        $short[0] | Should -Match 'older than 30 days'
    }
}

Describe 'Readiness script without the module' {
    BeforeAll {
        $script:hostExe = (Get-Process -Id $PID).Path
        $repoRoot = Split-Path -Path $PSScriptRoot -Parent
        $site = Join-Path -Path $TestDrive -ChildPath 'bare'
        New-Item -Path $site -ItemType Directory -Force | Out-Null
        Copy-Item -Path (Join-Path -Path $repoRoot -ChildPath 'src/Test-SPSWeatherReadiness.ps1') -Destination $site
        $cfgPath = Join-Path -Path $TestDrive -ChildPath 'bare.psd1'
        Set-Content -Path $cfgPath -Encoding UTF8 -Value @"
@{
    ConfigurationName = 'PROD'
    ApplicationName   = 'lab'
    Domain            = 'contoso.com'
    CredentialKey     = 'svc'
    Farms             = @( @{ Name = 'CONTENT'; Server = 'app1' } )
    SMTPEnabled       = `$false
    VersionBaseline   = @{}
}
"@
        $out = & $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $site -ChildPath 'Test-SPSWeatherReadiness.ps1') -ConfigFile $cfgPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
        $script:lines = $out -split "`r?`n"

        $excludedPath = Join-Path -Path $TestDrive -ChildPath 'bare-excluded.psd1'
        Set-Content -Path $excludedPath -Encoding UTF8 -Value @"
@{
    ConfigurationName = 'PROD'
    ApplicationName   = 'lab'
    Domain            = 'contoso.com'
    CredentialKey     = 'svc'
    Farms             = @( @{ Name = 'CONTENT'; Server = 'app1' } )
    SMTPEnabled       = `$false
    ExclusionRules    = @('VersionBaselineStatus')
}
"@
        $out = & $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $site -ChildPath 'Test-SPSWeatherReadiness.ps1') -ConfigFile $excludedPath -SkipNetwork -SkipSharePoint 2>&1 | Out-String
        $script:excludedLines = $out -split "`r?`n"
    }

    It 'skips the check of the VersionBaseline block, and says why' {
        $line = @($lines | Where-Object { $_ -match "Key 'VersionBaseline'" })[0]
        $line | Should -Match '^\[SKIP\]'
        $line | Should -Match 'SPSWeather\.Common is not loaded'
    }

    It 'skips the baseline file, which it cannot read without the module, and says why' {
        $line = @($lines | Where-Object { $_ -match 'Version baseline file' })
        $line.Count | Should -Be 1
        $line[0] | Should -Match '^\[SKIP\]'
        $line[0] | Should -Match 'SPSWeather\.Common is not loaded'
    }
    It 'says that the check is excluded, not that the module is missing, when VersionBaselineStatus is in ExclusionRules' {
        $line = @($excludedLines | Where-Object { $_ -match 'Version baseline file' })
        $line.Count | Should -Be 1
        $line[0] | Should -Match '^\[SKIP\]'
        $line[0] | Should -Match 'VersionBaselineStatus is in ExclusionRules'
        $line[0] | Should -Not -Match 'not loaded'
    }
}
