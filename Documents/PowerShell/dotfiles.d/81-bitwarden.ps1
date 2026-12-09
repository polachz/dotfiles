# Keep global state local to this machine; never add its file to chezmoi.
function global:Get-DotfilesBwSessionPath {
    if ($env:DOTFILES_BW_SESSION_FILE) { return $env:DOTFILES_BW_SESSION_FILE }
    if ($IsWindows) { return (Join-Path $env:LOCALAPPDATA 'bw-session/session.json') }
    $stateRoot = if ($env:XDG_STATE_HOME) { $env:XDG_STATE_HOME } else { Join-Path $HOME '.local/state' }
    return (Join-Path $stateRoot 'bw-session/session.json')
}
function global:Test-DotfilesBwPrivatePath {
    param([string]$LiteralPath)
    $entry = Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Refusing linked Bitwarden session storage.' }
    if ($IsWindows) {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl = Get-Acl -LiteralPath $LiteralPath -ErrorAction Stop
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -ne $sid) { throw 'Bitwarden session storage has another owner.' }
        foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference -ne $sid) {
                throw 'Bitwarden session storage is not private to the current account.'
            }
        }
    } else {
        $mode = [IO.File]::GetUnixFileMode($LiteralPath)
        if (([int]$mode -band 63) -ne 0) { throw 'Bitwarden session storage is not private.' }
    }
}
function global:Set-DotfilesBwPrivatePath {
    param([string]$LiteralPath, [switch]$Directory)
    if ($IsWindows) {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl = if ($Directory) { [Security.AccessControl.DirectorySecurity]::new() } else { [Security.AccessControl.FileSecurity]::new() }
        $acl.SetOwner($sid)
        $acl.SetAccessRuleProtection($true, $false)
        $inherit = if ($Directory) { [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit' } else { [Security.AccessControl.InheritanceFlags]::None }
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            $sid, 'FullControl', $inherit, [Security.AccessControl.PropagationFlags]::None, 'Allow'))
        Set-Acl -LiteralPath $LiteralPath -AclObject $acl -ErrorAction Stop
    } else {
        [IO.File]::SetUnixFileMode($LiteralPath, [IO.UnixFileMode]$(if ($Directory) {448} else {384}))
    }
}
function global:Read-DotfilesBwSession {
    [System.Diagnostics.DebuggerHidden()]
    param()
    $file = Get-DotfilesBwSessionPath
    if (-not [IO.Path]::IsPathFullyQualified($file)) { throw 'Bitwarden session path must be absolute.' }
    if (-not (Test-Path -LiteralPath $file)) { return }
    Test-DotfilesBwPrivatePath (Split-Path -Parent $file)
    Test-DotfilesBwPrivatePath $file
    $entry = Get-Item -LiteralPath $file -Force -ErrorAction Stop
    if ($entry.PSIsContainer -or $entry.Length -gt 8192) { throw 'Invalid Bitwarden session storage.' }
    $document = [IO.File]::ReadAllText($file).TrimEnd("`r", "`n")
    if ($document -eq '{}') { return }
    if ($document -cnotmatch '\A\{"BW_SESSION":"([A-Za-z0-9+/=_-]+)"\}\z') { throw 'Invalid Bitwarden session file.' }
    return $Matches[1]
}
function global:Write-DotfilesBwSession {
    [System.Diagnostics.DebuggerHidden()]
    param([AllowEmptyString()][string]$Session = '')
    if ($Session -and ($Session.Length -gt 4096 -or $Session -cnotmatch '\A[A-Za-z0-9+/=_-]+\z')) { throw 'Invalid Bitwarden session response.' }
    $file = Get-DotfilesBwSessionPath
    if (-not [IO.Path]::IsPathFullyQualified($file)) { throw 'Bitwarden session path must be absolute.' }
    $directory = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $directory)) {
        $null = [IO.Directory]::CreateDirectory($directory)
        Set-DotfilesBwPrivatePath $directory -Directory
    }
    Test-DotfilesBwPrivatePath $directory
    if (Test-Path -LiteralPath $file) { Test-DotfilesBwPrivatePath $file }
    $temporary = Join-Path $directory ('.session.' + [guid]::NewGuid().ToString('N'))
    try {
        # Establish the ACL/mode on the empty file before writing a session.
        $stream = [IO.File]::Open($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $stream.Dispose()
        Set-DotfilesBwPrivatePath $temporary
        $document = if ($Session) { '{"BW_SESSION":"' + $Session + '"}' } else { '{}' }
        [IO.File]::WriteAllText($temporary, $document + "`n", [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temporary, $file, $true)
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}
# Global definitions also survive a profile reload from inside ch update.
function global:unlock-bw {
    [System.Diagnostics.DebuggerHidden()]
    param([Alias('g','global')][switch]$GlobalSession,
          [Parameter(ValueFromRemainingArguments)][string[]]$Remaining)
    if ($Remaining.Count -eq 1 -and $Remaining[0] -in @('-g','-global','--global','global')) { $GlobalSession = $true }
    elseif ($Remaining.Count) { throw 'Usage: unlock-bw [-g|--global]' }
    $bw = Get-Command bw -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $bw) { throw 'Bitwarden CLI (bw) is required.' }
    $PSNativeCommandUseErrorActionPreference = $false
    $previousKey = $env:BW_SESSION
    $bwKey = $null
    if ($previousKey) {
        & $bw unlock --check *> $null
        if ($LASTEXITCODE -eq 0) { $bwKey = $previousKey }
    }
    if (-not $bwKey) {
        & $bw login --check > $null
        if ($LASTEXITCODE -ne 0) { throw 'Check your Bitwarden CLI login with bw login.' }
        $bwKey = & $bw unlock --raw
        if ($LASTEXITCODE -ne 0) { throw "Bitwarden CLI unlock failed (exit code $LASTEXITCODE)." }
        if ($bwKey -isnot [string] -or $bwKey -cnotmatch '\A[A-Za-z0-9+/=_-]+\z') { throw 'Invalid Bitwarden session response.' }
    }
    $accepted = $false
    try {
        $env:BW_SESSION = $bwKey
        & $bw unlock --check *> $null
        if ($LASTEXITCODE -ne 0) { throw 'Bitwarden CLI did not accept the new session key.' }
        if ($GlobalSession) { Write-DotfilesBwSession -Session $bwKey }
        $accepted = $true
    } finally {
        if (-not $accepted) { $env:BW_SESSION = $previousKey }
    }
}
function global:lock-bw {
    $PSNativeCommandUseErrorActionPreference = $false
    $failures = [Collections.Generic.List[Exception]]::new()
    try {
        $bw = Get-Command bw -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $bw) { throw 'Bitwarden CLI (bw) is required.' }
        & $bw lock
        if ($LASTEXITCODE -ne 0) { throw "Bitwarden CLI lock failed (exit code $LASTEXITCODE)." }
    } catch {
        $failures.Add($_.Exception)
    } finally {
        $env:BW_SESSION = $null
        try { Write-DotfilesBwSession }
        catch { $failures.Add($_.Exception) }
    }
    if ($failures.Count -gt 1) {
        throw [AggregateException]::new('Bitwarden CLI lock and session cleanup both failed.', $failures.ToArray())
    }
    if ($failures.Count -eq 1) { throw $failures[0] }
}
# Startup is offline and silent; malformed/insecure state is never evaluated.
try {
    $dotfilesBwStartKey = Read-DotfilesBwSession
    if ($dotfilesBwStartKey) { $env:BW_SESSION = $dotfilesBwStartKey }
} catch { } finally { Remove-Variable dotfilesBwStartKey -ErrorAction SilentlyContinue }
