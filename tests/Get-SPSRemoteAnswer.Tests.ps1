# Tests of the validation of an answer of a remote session: Get-SPSRemoteAnswer (private, pure). Invoke-Command does not throw for an error of
# the remote side, it hands the error record back as an output: an answer is only an answer when it has the property that the reader
# expects, and a failure of the remote side must never look like an empty read (#154).

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $repoRoot -ChildPath 'src/Modules/SPSWeather.Common/SPSWeather.Common.psd1') -Force
    function script:New-ErrorRecord { param([string]$Message) [System.Management.Automation.ErrorRecord]::new([System.Exception]::new($Message), 'RemoteError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null) }
    function script:Get-Answer {
        param($Result, [string]$Property = 'Sites')
        InModuleScope SPSWeather.Common -Parameters @{ R = $Result; P = $Property } { param($R, $P) Get-SPSRemoteAnswer -Result $R -Property $P }
    }
}

AfterAll {
    Remove-Module -Name SPSWeather.Common -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SPSRemoteAnswer: an answer' {
    It 'is the object that has the property, with no error, whatever its other properties' {
        $r = Get-Answer -Result ([PSCustomObject]@{ Sites = @(1, 2); Error = '' })
        $r.Error | Should -Be ''
        @($r.Answer.Sites).Count | Should -Be 2
    }

    It 'does not need an Error property' {
        $r = Get-Answer -Result ([PSCustomObject]@{ Sites = @() })
        $r.Error | Should -Be ''
        $null -ne $r.Answer | Should -BeTrue
    }

    It 'is found among several outputs: an error record before it does not hide it, and the error is not reported' {
        $r = Get-Answer -Result @((New-ErrorRecord -Message 'a warning of the remote side'), [PSCustomObject]@{ Sites = @(1) })
        $r.Error | Should -Be ''
        @($r.Answer.Sites).Count | Should -Be 1
    }

    It 'keeps the answer and reports the Error that the remote side wrote in it' {
        $r = Get-Answer -Result ([PSCustomObject]@{ Sites = @(); Error = 'IIS is not installed' })
        $r.Error | Should -Be 'IIS is not installed'
        $null -ne $r.Answer | Should -BeTrue
    }
}

Describe 'Get-SPSRemoteAnswer: no answer' {
    It 'says what the remote side reported when it handed back an error record' {
        $r = Get-Answer -Result (New-ErrorRecord -Message 'The term Get-Website is not recognized')
        $r.Answer | Should -BeNullOrEmpty
        $r.Error | Should -Match 'Get-Website'
    }

    It 'says there is no answer for nothing, and for an object that does not have the property (<Name>)' -ForEach @(
        @{ Name = 'nothing'; Result = $null }
        @{ Name = 'an empty list'; Result = @() }
        @{ Name = 'another object'; Result = [PSCustomObject]@{ Something = 1 } }
        @{ Name = 'a text'; Result = 'hello' }
    ) {
        $r = Get-Answer -Result $Result
        $r.Answer | Should -BeNullOrEmpty
        $r.Error | Should -Be 'no answer'
    }

    It 'takes the first error record when there are several, and never throws (<Name>)' -ForEach @(
        @{ Name = 'two error records'; Result = @([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('first'), 'E1', 'NotSpecified', $null), [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('second'), 'E2', 'NotSpecified', $null)) }
        @{ Name = 'an error record and a null'; Result = @($null, [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('first'), 'E1', 'NotSpecified', $null)) }
    ) {
        { Get-Answer -Result $Result } | Should -Not -Throw
        (Get-Answer -Result $Result).Error | Should -Be 'first'
    }

    It 'looks for the property that it is asked for' {
        $result = [PSCustomObject]@{ Expected = @(); Error = '' }
        (Get-Answer -Result $result -Property 'Expected').Error | Should -Be ''
        (Get-Answer -Result $result -Property 'Sites').Error | Should -Be 'no answer'
    }
}
