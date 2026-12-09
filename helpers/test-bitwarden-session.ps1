# Run with pwsh -NoProfile -File ... -SourcePath <81-bitwarden.ps1>.
# Only fake credentials and a private temporary profile are used.
param([Parameter(Mandatory)][string]$SourcePath)
$ErrorActionPreference = 'Stop'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('dotfiles-bw-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
$oldPath = $env:PATH
$oldSession = $env:BW_SESSION
$oldState = $env:DOTFILES_BW_SESSION_FILE
$checks = 0
function Assert-Test([bool]$Condition, [string]$Label) {
    if (-not $Condition) { throw "Assertion failed: $Label" }
    $script:checks++
}
try {
    $shell = (Get-Command pwsh -CommandType Application).Source
    $fakeBin = Join-Path $testRoot 'bin'
    $null = New-Item -ItemType Directory -Path $fakeBin
    $fake = @'
$parts = $args -join ' '
Add-Content -LiteralPath $env:DOTFILES_BW_TEST_LOG -Value $parts
switch ($parts) {
    'login --check' { exit 0 }
    'unlock --raw' { Write-Output $env:DOTFILES_BW_TEST_KEY; exit 0 }
    'unlock --check' { if ($env:BW_SESSION -eq $env:DOTFILES_BW_TEST_KEY) { exit 0 }; exit 1 }
    'lock' { if ($env:DOTFILES_BW_TEST_LOCK_EXIT) { exit ([int]$env:DOTFILES_BW_TEST_LOCK_EXIT) }; exit 0 }
    default { exit 2 }
}
'@
    $fakePath = Join-Path $fakeBin 'fake-bw.ps1'
    [IO.File]::WriteAllText($fakePath,$fake)
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $fakeBin 'bw.cmd'),('@"' + $shell + '" -NoLogo -NoProfile -File "' + $fakePath + '" %*'))
    } else {
        throw 'This harness intentionally requires Windows to exercise native ACL handling.'
    }
    $env:PATH = $fakeBin + [IO.Path]::PathSeparator + $oldPath
    $env:DOTFILES_BW_TEST_KEY = 'FixtureSessionKey1234567890+/=='
    $env:DOTFILES_BW_TEST_LOG = Join-Path $testRoot 'calls.log'
    $env:DOTFILES_BW_SESSION_FILE = Join-Path $testRoot 'state/session.json'
    $env:BW_SESSION = $null
    $null = . $SourcePath
    $resolved = (Get-Command bw -CommandType Application).Source
    Assert-Test ($resolved -eq (Join-Path $fakeBin 'bw.cmd')) 'only fake CLI selected'
    Assert-Test (-not (Test-Path $env:DOTFILES_BW_TEST_LOG)) 'startup is offline'
    Assert-Test (-not (Test-Path $env:DOTFILES_BW_SESSION_FILE)) 'startup does not create state'
    $null = unlock-bw
    Assert-Test ($env:BW_SESSION -eq $env:DOTFILES_BW_TEST_KEY) 'local unlock'
    Assert-Test (-not (Test-Path $env:DOTFILES_BW_SESSION_FILE)) 'local unlock does not persist'
    $null = unlock-bw -g
    Assert-Test ((Read-DotfilesBwSession) -eq $env:DOTFILES_BW_TEST_KEY) 'promote existing session'
    foreach ($option in @('-g','--global','global')) {
        $env:BW_SESSION = $null
        $null = unlock-bw $option
        Assert-Test ((Read-DotfilesBwSession) -eq $env:DOTFILES_BW_TEST_KEY) "global spelling $option"
    }
    $acl = Get-Acl -LiteralPath $env:DOTFILES_BW_SESSION_FILE
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    Assert-Test ($acl.AreAccessRulesProtected) 'file ACL inheritance disabled'
    Assert-Test ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -eq $sid) 'file owner'
    Assert-Test (@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object {
        $_.AccessControlType -eq 'Allow' -and $_.IdentityReference -ne $sid
    }).Count -eq 0) 'no other account allowed'
    $env:BW_SESSION = $null
    $env:DOTFILES_BW_TEST_SOURCE = (Resolve-Path $SourcePath).Path
    & $shell -NoProfile -Command '. $env:DOTFILES_BW_TEST_SOURCE; if ($env:BW_SESSION -eq $env:DOTFILES_BW_TEST_KEY) {exit 0}; exit 1'
    Assert-Test ($LASTEXITCODE -eq 0) 'fresh PowerShell session imports key'
    $null = lock-bw
    Assert-Test (-not $env:BW_SESSION) 'lock clears current environment'
    Assert-Test (([IO.File]::ReadAllText($env:DOTFILES_BW_SESSION_FILE)).Trim() -eq '{}') 'lock clears shared file'
    $env:DOTFILES_BW_TEST_LOCK_EXIT = '7'
    $null = unlock-bw -g
    $failed = $false
    try { $null = lock-bw } catch { $failed = $true }
    Assert-Test $failed 'lock CLI failure reported'
    Assert-Test (-not $env:BW_SESSION) 'failed lock still clears local key'
    Assert-Test (([IO.File]::ReadAllText($env:DOTFILES_BW_SESSION_FILE)).Trim() -eq '{}') 'failed lock still removes persisted key'
    $env:DOTFILES_BW_TEST_LOCK_EXIT = $null
    $originalWriter = (Get-Item Function:\Write-DotfilesBwSession).ScriptBlock
    try {
        function global:Write-DotfilesBwSession { throw 'Fixture cleanup failure.' }
        foreach ($lockExit in @('0','7')) {
            $env:DOTFILES_BW_TEST_LOCK_EXIT = $lockExit
            $env:BW_SESSION = $env:DOTFILES_BW_TEST_KEY
            $failure = $null
            try { $null = lock-bw } catch { $failure = $_.Exception }
            Assert-Test ($null -ne $failure) 'cleanup failure is reported'
            Assert-Test (-not $env:BW_SESSION) 'cleanup failure still clears environment'
            Assert-Test ($failure.Message.Contains('Fixture cleanup failure.')) 'cleanup error preserved'
            if ($lockExit -eq '7') {
                Assert-Test ($failure.Message.Contains('exit code 7')) 'CLI error preserved alongside cleanup error'
                Assert-Test ($failure.InnerExceptions.Count -eq 2) 'both failures captured structurally'
            }
        }
    } finally {
        Set-Item Function:\global:Write-DotfilesBwSession -Value $originalWriter
        $env:DOTFILES_BW_TEST_LOCK_EXIT = $null
    }
    [IO.File]::WriteAllText($env:DOTFILES_BW_SESSION_FILE,'{"BW_SESSION":"$(bad)"}')
    $failed = $false
    try { $null = Read-DotfilesBwSession } catch { $failed = $true }
    Assert-Test $failed 'malformed file rejected as data'
    Write-DotfilesBwSession -Session $env:DOTFILES_BW_TEST_KEY
    $fileAcl = Get-Acl $env:DOTFILES_BW_SESSION_FILE
    $everyone = [Security.Principal.SecurityIdentifier]::new('S-1-1-0')
    $fileAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($everyone,'Read','Allow'))
    Set-Acl $env:DOTFILES_BW_SESSION_FILE $fileAcl
    $failed = $false
    try { $null = Read-DotfilesBwSession } catch { $failed = $true }
    Assert-Test $failed 'insecure ACL rejected'
    @{checks=$checks;status='passed';vault_used=$false;platform='Windows'} | ConvertTo-Json -Compress
} catch {
    @{status='failed';message=$_.Exception.Message;line=$_.InvocationInfo.ScriptLineNumber}|ConvertTo-Json -Compress
    exit 1
} finally {
    $env:PATH = $oldPath
    $env:BW_SESSION = $oldSession
    $env:DOTFILES_BW_SESSION_FILE = $oldState
    foreach ($name in @('DOTFILES_BW_TEST_KEY','DOTFILES_BW_TEST_LOG','DOTFILES_BW_TEST_SOURCE','DOTFILES_BW_TEST_LOCK_EXIT')) {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}
