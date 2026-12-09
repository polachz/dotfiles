function unlock-bw --description 'Unlock Bitwarden; --global shares this session locally'
    if set -q fish_trace
        echo 'Disable shell tracing before unlocking.' >&2
        return 1
    end
    set -l bw_global 0
    switch "$argv[1]"
        case -g --global global
            set bw_global 1
            set -e argv[1]
        case -h --help
            echo 'Usage: unlock-bw [-g|--global]'
            return 0
        case ''
        case '*'
            echo 'Usage: unlock-bw [-g|--global]' >&2
            return 2
    end
    if test (count $argv) -ne 0
        echo 'Usage: unlock-bw [-g|--global]' >&2
        return 2
    end
    set -l bw_backend "$HOME/.local/share/dotfiles/bw-session/session"
    set -l bw_key
    if test -n "$BW_SESSION"; and command bw unlock --check >/dev/null 2>&1
        set bw_key "$BW_SESSION"
    else
        if not command bw login --check >/dev/null
            echo 'Check your Bitwarden CLI login with bw login.' >&2
            return 1
        end
        set bw_key (command bw unlock --raw)
        or return $status
        if test (count $bw_key) -ne 1; or not string match -rq '^[A-Za-z0-9+/=_-]+$' -- "$bw_key"
            echo 'Invalid Bitwarden session response.' >&2
            return 1
        end
        begin
            set -lx BW_SESSION "$bw_key"
            if not command bw unlock --check >/dev/null 2>&1
                echo 'Bitwarden CLI did not accept the new session key.' >&2
                return 1
            end
        end
    end
    if test $bw_global -eq 1
        printf '%s\n' "$bw_key" | command "$bw_backend" write
        or return $status
    end
    set -gx BW_SESSION "$bw_key"
end
