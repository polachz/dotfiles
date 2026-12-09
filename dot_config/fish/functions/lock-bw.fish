function lock-bw --description 'Lock Bitwarden and clear local/global session state'
    if set -q fish_trace
        echo 'Disable shell tracing before locking.' >&2
        return 1
    end
    if test (count $argv) -ne 0
        echo 'Usage: lock-bw' >&2
        return 2
    end
    set -l bw_backend "$HOME/.local/share/dotfiles/bw-session/session"
    command bw lock
    set -l bw_lock_rc $status
    command "$bw_backend" clear
    set -l bw_clear_rc $status
    set -eg BW_SESSION
    if test $bw_lock_rc -ne 0
        return $bw_lock_rc
    end
    return $bw_clear_rc
end
