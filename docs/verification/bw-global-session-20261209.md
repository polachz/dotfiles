# Global Bitwarden session acceptance — 2026-12-09

## Scope and design

Based on dotfiles main e1e923d. This implements the operator-approved plaintext
local-file compromise. No bw wrapper, PATH shadowing, daemon, Agent Access,
real-vault unlock or harness configuration change is part of this feature.
Default unlock remains shell-local; global persistence is explicit. Application
restart must inherit the loaded environment; GUI restart from a desktop launcher
alone is not guaranteed to do so.

## Tests performed

- macOS: helpers/test-bitwarden-session.py: 15 unittest cases passed. Actual
  bash, zsh and fish subprocesses cover local/global unlock, all three accepted
  flag spellings, fresh-shell import, promotion of a valid session, lock and
  simulated lock failure, corrupt/oversized/insecure files, symlink refusal,
  tracing refusal and unchanged bw/PATH selection. Fake CLI and credentials only.
- Native Windows dev VM: helpers/test-bitwarden-session.ps1 ran under PowerShell
  7 against an isolated temporary fake bw.cmd. All 28 assertions passed, including
  protected owner-only Windows ACLs and a fresh PowerShell process import.
- Native Linux lab01: isolated sh helper test passed write/read, directory 0700,
  file 0600, rejection of a chmod-0644 file, clearing to {}, and rejection of
  shared non-sticky ancestry before opening a FIFO. This is a helper
  acceptance, not a claim that bash/zsh/fish were all run on Linux.
- Source syntax: sh -n, fish -n and chezmoi-rendered bash/zsh syntax checks passed.
- Native PowerShell caught an option-binding difference for a parameter passed
  via a variable; parsing was corrected and the full native set passed afterward.
- Windows/Linux tests created and cleaned only their own temporary directories.
  No VM lifecycle, driver, checkpoint, WinDbg or actual Bitwarden state changed.

Actual-vault unlock/lock was deliberately not run by the agent. Operators can
exercise the documented interactive flow after deployment. Runtime session
files are excluded from chezmoi and were not populated by deployment.

## PR #1 review follow-up

All three CodeRabbit findings were reproduced or confirmed against the source:

- PowerShell `lock-bw` now records CLI and cleanup exceptions independently,
  always clears its environment and attempts persistence cleanup, and throws an
  aggregate exception if both fail. Native Windows tests verify both messages
  and both inner exceptions, plus the cleanup-only failure case.
- POSIX lock tests set a fixture key and check the exit code and environment in
  the same shell that executes `lock-bw`, for CLI exit codes 0 and 7 in bash,
  zsh and fish. The persisted empty state is checked independently.
- The POSIX helper validates ancestry from root downward, resolves protected
  aliases to a validated physical path and rejects shared non-sticky parents
  before inspecting or opening session data. Tests cover read/write/clear,
  an unsafe FIFO, a safe protected alias, and a private directory below `/tmp`.
  Native Linux acceptance covers the Linux stat implementation; macOS tests
  also cover its sticky-bit handling.

Review acceptance used only fixture CLI commands and credentials. No actual
vault was unlocked, queried or locked.

## Source hashes for accepted functional code

- `.chezmoitemplates/bitwarden-cli-functions`: `bd0ce86afa1c7c5026323536635723b074f77faa6aad4b12f5a79765f9fa4478`
- `dot_config/fish/functions/unlock-bw.fish`: `c51a60808dbb9b20191da71a2d865a54d01756366d2a78daaf5316f6c3803e5c`
- `dot_config/fish/functions/lock-bw.fish`: `ac82a445ec8ecc92b3be9c09c2e0627560693ce8f42315321167537e37c1da8f`
- `dot_config/fish/conf.d/81-bitwarden.fish`: `5ad61d146d69d86761f75ac49a504b1ccfeea0ae79259d17022356ca3f8c0ada`
- `private_dot_local/share/dotfiles/bw-session/executable_session`: `aee4209525c3227eb4361b58670dbbe727d938d317468155424c8cf9f6f8a444`
- `Documents/PowerShell/dotfiles.d/81-bitwarden.ps1`: `1cae3ed9b3ff501167b4b08ba2140fcd168018c24ba56dafd87de9c93b614b71`
