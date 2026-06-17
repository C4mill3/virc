# bash completion for virc — Vir-Connect
# Completes VM names, connector names and options.

# libvirt URI from global.toml (falls back to qemu:///system), so the VM
# list matches what virc itself would see.
_virc_uri() {
    local conf="${HOME}/.config/virc/global.toml" uri=""
    if [[ -f "$conf" ]] && command -v yq >/dev/null 2>&1; then
        uri=$(yq -p toml -o yaml -r '.settings.libvirt_uri // ""' "$conf" 2>/dev/null)
    fi
    printf '%s\n' "${uri:-qemu:///system}"
}

_virc_vms() {
    command -v virsh >/dev/null 2>&1 || return
    LIBVIRT_DEFAULT_URI="$(_virc_uri)" virsh list --all --name 2>/dev/null | sed '/^$/d'
}

# Connector names from global.toml, plus any defined only in the given VM's
# own config so per-VM connectors complete too.
_virc_connectors() {
    local vm="$1" conf="${HOME}/.config/virc/global.toml"
    command -v yq >/dev/null 2>&1 || return
    [[ -f "$conf" ]] && yq -p toml -o yaml -r '.connectors | keys | .[]' "$conf" 2>/dev/null
    if [[ -n "$vm" ]]; then
        local vmconf="${HOME}/.config/virc/${vm}_vm.toml"
        [[ -f "$vmconf" ]] && yq -p toml -o yaml -r '.connectors | keys | .[]?' "$vmconf" 2>/dev/null
    fi
}

_virc() {
    local cur prev
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"

    case "$prev" in
        -c|--connector)
            COMPREPLY=( $(compgen -W "$(_virc_connectors)" -- "$cur") )
            return ;;
    esac

    if [[ "$cur" == --connector=* ]]; then
        COMPREPLY=( $(compgen -W "$(_virc_connectors)" -- "${cur#--connector=}") )
        return
    fi

    if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "-c --connector -h --help --uninstall" -- "$cur") )
        return
    fi

    # Collect positional args seen so far (skipping options and the value of
    # -c/--connector) to decide whether we're completing a VM or a connector.
    local i w skip=0
    local -a pos=()
    for (( i=1; i < COMP_CWORD; i++ )); do
        w="${COMP_WORDS[i]}"
        if (( skip )); then skip=0; continue; fi
        case "$w" in
            -c|--connector) skip=1 ;;
            -*) ;;
            *) pos+=("$w") ;;
        esac
    done

    if (( ${#pos[@]} == 0 )); then
        COMPREPLY=( $(compgen -W "$(_virc_vms)" -- "$cur") )
    elif (( ${#pos[@]} == 1 )); then
        COMPREPLY=( $(compgen -W "$(_virc_connectors "${pos[0]}")" -- "$cur") )
    fi
}

complete -F _virc virc
