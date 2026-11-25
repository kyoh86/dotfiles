autoload -Uz add-zsh-hook

typeset -g _NVIM_PROXY_IMPORTED_GUISE_PID=""

function _nvim_proxy_post {
    local route="$1" url="${NVIM_PROXY_URL:-}" port="${NVIM_PROXY_GO_PORT:-}"
    local -a transport=(--location)
    local dir="${XDG_RUNTIME_DIR:-/tmp}/nvim-proxy-$EUID"
    if [[ -z "$port" && "$url" == http://127.0.0.1:<1-65535> ]]; then
        local service_port="${url##*:}"
        [[ ! -S "$dir/$service_port.http.sock" ]] || port="$service_port"
    fi
    if [[ -n "$port" ]]; then
        [[ "$port" == <1-65535> && "$port" != 0* ]] || return 1
        local -A info
        zmodload -F zsh/stat b:zstat && zstat -L -H info -- "$dir" 2>/dev/null || return 1
        (( info[uid] == EUID && (info[mode] & 8#170777) == 8#40700 )) || return 1
        transport=(--noproxy '*' --unix-socket "$dir/$port.http.sock")
        url="http://localhost"
    fi
    [[ -n "$url" && -n "${NVIM_PID:-}" ]] || return 1
    curl -q -fsS --max-time 1 "${transport[@]}" \
        -H "X-Nvim-Pid: ${NVIM_PID}" -H "content-type: application/json" \
        --data-binary @- "${url%/}/$route" 2>/dev/null
}

function nvim_proxy_import_env {
    _nvim_proxy_import_env "$@"
}

function _nvim_proxy_import_env {
    local exports
    exports="$(_nvim_proxy_env_exports "$@")" || return 1
    eval "$exports"
}

function _nvim_proxy_env_exports {
    local require_all=false
    if [[ "$1" == "--require-all" ]]; then
        require_all=true
        shift
    fi
    if (( $# == 0 )); then
        return 1
    fi
    if [[ -z "${NVIM_PROXY_GO_PORT:-${NVIM_PROXY_URL:-}}" || -z "${NVIM_PID:-}" ]]; then
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        return 1
    fi

    local name payload ret
    for name in "$@"; do
        case "$name" in
            ""|[0-9]*|*[!A-Za-z0-9_]* )
                return 1
                ;;
        esac
    done

    payload="$(printf '%s\n' "$@" | jq -R . | jq -s '{names: .}')"
    ret="$(printf '%s' "$payload" | _nvim_proxy_post env)" || return 1

    printf '%s' "$ret" | jq -er --argjson requested "$payload" --argjson require_all "$require_all" '
        (.env // {}) as $env
        | select(($require_all | not) or all($requested.names[]; ($env[.] // "") != ""))
        | $requested.names[] as $name
        | select($env[$name] != null)
        | "export \($name)=\($env[$name] | @sh)"
    ' 2>/dev/null
}

function _nvim_proxy_sync_guise_env {
    # A shell started inside Neovim already has the correct parent.
    if [[ -n "$GUISE_ADDRESS" && -z "$_NVIM_PROXY_IMPORTED_GUISE_PID" ]]; then
        [[ -z "$EDITOR" ]] || export REACT_EDITOR="$EDITOR"
        return
    fi
    if [[ -n "$GUISE_ADDRESS" && "$_NVIM_PROXY_IMPORTED_GUISE_PID" == "$NVIM_PID" ]]; then
        return
    fi

    _nvim_proxy_import_env --require-all GUISE_ADDRESS EDITOR VISUAL || return 0
    export REACT_EDITOR="$EDITOR"
    _NVIM_PROXY_IMPORTED_GUISE_PID="$NVIM_PID"
}

add-zsh-hook precmd _nvim_proxy_sync_guise_env
_nvim_proxy_sync_guise_env
