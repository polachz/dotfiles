# Native helper lookup works independently of interactive/login startup mode.
set -l bw_backend "$HOME/.local/share/dotfiles/bw-session/session"
if not set -q fish_trace; and test -x "$bw_backend"
    set -l bw_start_key (command "$bw_backend" read 2>/dev/null)
    if test $status -eq 0; and test (count $bw_start_key) -eq 1
        set -gx BW_SESSION "$bw_start_key"
    end
end
