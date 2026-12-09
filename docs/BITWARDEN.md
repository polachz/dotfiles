# Bitwarden CLI sessions

Setup, shell-local/global session behavior, and operational limits for the
dotfiles Bitwarden helpers. For the general command reference, see
[ALIASES.md](ALIASES.md#bitwarden-cli-session).

## Installation and login

On machines configured with `role: workstation`, a full `chezmoi apply`
installs `bw` if it is missing. It uses Homebrew on macOS, WinGet on Windows,
and the official Linux archive on x64 or arm64, including WSL2 and headless
workstations. This step works with an existing installation from any
source. Machines with `role: server` can use an existing `bw` installation.
Installation does not log in or unlock a vault.

## Commands

`unlock-bw` and `lock-bw` work in bash, zsh, fish, and PowerShell 7 on
Windows. Sign in once with `bw login` using the appropriate account and server.

```text
unlock-bw                 # current shell and its future children only
unlock-bw -g              # also persist this session for future shells
unlock-bw --global        # same opt-in global mode (PowerShell also accepts -Global)
lock-bw                   # lock CLI, clear current environment and persisted session
```

## Global session storage and lifecycle

Global mode deliberately writes the **plaintext session key to local disk**.
It is opt-in: plain `unlock-bw` never creates or updates the shared file. A valid
already-unlocked session can be promoted with `unlock-bw --global` without
unlocking again. The normal `bw` executable and `PATH` are not wrapped or changed.
There is no daemon, harness dependency, Python/jq requirement, or automatic
background vault unlock.

The shared file is compact JSON (`{"BW_SESSION":"..."}`), or `{}` when cleared:

- macOS/Linux: `${XDG_STATE_HOME:-$HOME/.local/state}/bw-session/session.json`.
- Windows: `%LOCALAPPDATA%\bw-session\session.json`.
- `DOTFILES_BW_SESSION_FILE` can explicitly select another absolute local path.

The file is runtime state, **not a chezmoi target**. Never `chezmoi add` it,
synchronize it, print it in an AI conversation, or include it in backups.
POSIX writes use a private directory (0700), private file (0600), and atomic
replacement. Every POSIX ancestor must be owned by root or the current user
and must not be writable by another user, except for trusted sticky directories
such as `/tmp`. Protected directory symlinks are resolved to a validated physical
path; the session file itself must not be a symlink. A custom path through a
shared non-sticky directory is rejected even if its final directory is private.
These checks trust root and the current account; they do not isolate processes
running under the same account. Windows uses a protected ACL for the current account and atomic
replacement. Readers reject insecure storage and parse data without `eval` or
`source`. Shell startup is offline and silently ignores absent/invalid state.
The file need not exist until the first global unlock or lock.

New bash/zsh sessions load it through the existing `81-bitwarden` rc fragment;
fish uses `conf.d/81-bitwarden.fish`; PowerShell 7 uses its dotfiles profile
fragment. These are normal shell startup hooks, not a guarantee for shells that
skip configuration (`zsh -f`, bash without rc loading, `pwsh -NoProfile`, etc.).
Already-running shells/applications/MCP processes do not acquire changed
environment automatically. Start a new terminal, then launch/relaunch GUI
applications and MCP from that environment. Merely reopening an application
from the Dock/Start menu does not guarantee it inherits a terminal's variables.
Startup never queries `bw` or verifies the key online; `bw` remains authoritative
about whether a loaded key is valid. A later independent unlock can invalidate
an older persisted key; publish the current session with `unlock-bw --global`.

`lock-bw` attempts both `bw lock` and removal of the persisted key, even when
one fails, and clears the current shell key. An error is reported when CLI
locking or file cleanup fails; PowerShell preserves both errors when both fail. Clearing the file does not unset other running
processes' environments: successful **`bw lock`** is what revokes the vault
session. There is no timeout/automatic expiry added by this feature.

## Updating the CLI

On Linux, run `update-tools` to upgrade the Bitwarden CLI installed by
dotfiles. It verifies the new release before switching the `~/.local/bin/bw`
link. An installation from another source stays under that source's control.
Run `update-tools --system` to also upgrade system packages through DNF or
APT with the package manager's usual confirmation. Desktop and font
downloads continue to update during `chezmoi apply`.

On macOS and Windows, use `brew upgrade bitwarden-cli` or
`winget upgrade --id Bitwarden.CLI --exact`, respectively.

## Verification

Regression checks with fake CLI/credentials only:

```sh
python3 helpers/test-bitwarden-session.py
```

On Windows (PowerShell 7), including native ACL checks:

```powershell
pwsh -NoProfile -File helpers/test-bitwarden-session.ps1 -SourcePath Documents/PowerShell/dotfiles.d/81-bitwarden.ps1
```

Recorded native acceptance: [global session verification](verification/bw-global-session-20261209.md).
