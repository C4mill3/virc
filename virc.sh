#!/usr/bin/env bash
set -euo pipefail

# Configs may hold cleartext passwords, so refuse to run as root —
# any file we'd touch must stay owned by the invoking user.
if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    echo "${0##*/}: refusing to run as root" >&2
    exit 1
fi

CONFIG_DIR="${HOME}/.config/virc"
GLOBAL_CONF="${CONFIG_DIR}/global.toml"

GREEN=$'\033[32m'
RED=$'\033[31m'
CYAN=$'\033[36m'
DIM=$'\033[2m'
RESET=$'\033[0m'

### Helpers ###

is_vm_running() {
    local vm="$1"
    virsh domstate "$vm" 2>/dev/null | grep -q "running"
}

get_os_icon() {
    local os_url="$1"
    case "$os_url" in
        *microsoft.com*)   echo "󰖳" ;;
        *debian.org*)      echo "󰣚" ;;
        *archlinux.org*)   echo "󰣇" ;;
        *redhat.com*)      echo "󱄛" ;;
        *centos.org*)      echo "󱄚" ;;
        *ubuntu.com*)      echo "󰕈" ;;
        *fedora*)          echo "󰣛" ;;
        *linux*|*generic*) echo "" ;;
        *)                 echo "" ;;
    esac
}

get_os_url() {
    local vm="$1"
    virsh dumpxml "$vm" 2>/dev/null | grep -oP 'libosinfo:os id="\K[^"]+' || echo ""
}

# Map a libosinfo URL to a default_<family>.toml suffix.
get_os_family() {
    local os_url="$1"
    case "$os_url" in
        *microsoft.com*|*win*)                                      echo "win" ;;
        *archlinux*|*ubuntu*|*debian*|*fedora*|*centos*|*redhat*|*linux*) echo "linux" ;;
        *) echo "" ;;
    esac
}

### Config ###

# Read a TOML scalar from a file. Prints "" if missing.
toml_get() {
    local file="$1" path="$2"
    [[ -f "$file" ]] || { echo ""; return; }
    yq -p toml -o yaml -r "$path // \"\"" "$file" 2>/dev/null || echo ""
}

# Read a TOML array from a file as one value per line. Empty if missing.
toml_get_array() {
    local file="$1" path="$2"
    [[ -f "$file" ]] || return 0
    yq -p toml -o yaml -r "$path[]?" "$file" 2>/dev/null || true
}

# Resolve a [settings] scalar for a VM: per-VM override, else global.
# Works for any key — the script never hardcodes the list of settings.
setting_get() {
    local vm="$1" key="$2" conf val
    conf="$(vm_conf_path "$vm")"
    val="$(toml_get "$conf" ".settings.${key}")"
    [[ -n "$val" ]] && { echo "$val"; return; }
    toml_get "$GLOBAL_CONF" ".settings.${key}"
}

# Resolve a [settings] array for a VM: per-VM override (if present at
# all, even if empty), else global.
setting_get_array() {
    local vm="$1" key="$2" conf
    conf="$(vm_conf_path "$vm")"
    if [[ -f "$conf" ]] && yq -p toml -e ".settings.${key}" "$conf" >/dev/null 2>&1; then
        toml_get_array "$conf" ".settings.${key}"
        return
    fi
    toml_get_array "$GLOBAL_CONF" ".settings.${key}"
}

# Resolve a [connectors.<name>] field with per-key merge: per-VM override,
# else global. Lets a VM define [connectors.ssh] with only `command` and
# still inherit `binary` from global.toml.
connector_get() {
    local vm="$1" name="$2" field="$3" conf val
    conf="$(vm_conf_path "$vm")"
    val="$(toml_get "$conf" ".connectors.${name}.${field}")"
    [[ -n "$val" ]] && { echo "$val"; return; }
    toml_get "$GLOBAL_CONF" ".connectors.${name}.${field}"
}

vm_conf_path() {
    echo "${CONFIG_DIR}/${1}_vm.toml"
}

# If auto_create_config is true and no per-VM config exists, copy
# the most appropriate default template into place.
ensure_vm_config() {
    local vm="$1"
    local conf
    conf="$(vm_conf_path "$vm")"
    [[ -f "$conf" ]] && return 0

    local auto
    auto="$(toml_get "$GLOBAL_CONF" '.settings.auto_create_config')"
    [[ "$auto" == "true" ]] || return 0

    local family template
    family="$(get_os_family "$(get_os_url "$vm")")"
    template="${CONFIG_DIR}/default.toml"
    if [[ -n "$family" && -f "${CONFIG_DIR}/default_${family}.toml" ]]; then
        template="${CONFIG_DIR}/default_${family}.toml"
    fi

    [[ -f "$template" ]] || return 0
    install -m 0600 "$template" "$conf"
    echo "Created ${conf} (from $(basename "$template"))" >&2
}

# Enforce 0600 on every config file — they may contain cleartext
# credentials, so we treat them like an SSH private key regardless of
# how install.sh or the user originally set the mode.
harden_configs() {
    [[ -d "$CONFIG_DIR" ]] || return 0
    chmod 0700 "$CONFIG_DIR" 2>/dev/null || true
    find "$CONFIG_DIR" -maxdepth 1 -type f -name '*.toml' \
        -exec chmod 0600 {} + 2>/dev/null || true
}

### VM Selector ###

vm_select() {
    local running_lines=()
    local stopped_lines=()

    local all_vms
    all_vms=$(virsh list --all --name | sed '/^$/d')

    [[ -z "$all_vms" ]] && echo "No VMs found." >&2 && exit 1

    while IFS= read -r vm; do
        local os_url os_icon indicator
        os_url=$(get_os_url "$vm")
        os_icon=$(get_os_icon "$os_url")

        if is_vm_running "$vm"; then
            indicator="${GREEN}●"
            running_lines+=("${os_icon}  ${indicator} ${vm}${RESET}")
        else
            indicator="${RED}○"
            stopped_lines+=("${os_icon}  ${indicator} ${vm}${RESET}")
        fi
    done <<< "$all_vms"

    local menu=()
    menu+=("${running_lines[@]+"${running_lines[@]}"}")
    menu+=("${stopped_lines[@]+"${stopped_lines[@]}"}")

    local selected
    selected=$(printf "%s\n" "${menu[@]}" | fzf --ansi --height=~40% --prompt="VM / " --reverse)
    [[ -z "$selected" ]] && exit 0

    echo "$selected" | sed 's/^.\+ [●○] //'
}

### Actions ###

vm_start() {
    local vm="$1"
    virsh start "$vm"
}

vm_stop() {
    local vm="$1"
    virsh shutdown "$vm"
}

# Connectors configured for this VM, falling back to global priority.
vm_connectors() {
    local vm="$1"
    local arr=()
    mapfile -t arr < <(setting_get_array "$vm" connector_priority)
    (( ${#arr[@]} )) && printf '%s\n' "${arr[@]}"
}

# Discover an IPv4 for the VM, honouring interface_priority.
vm_get_ip() {
    local vm="$1" ip="" src=""

    local sources=()
    mapfile -t sources < <(setting_get_array "$vm" interface_priority)
    [[ ${#sources[@]} -eq 0 ]] && sources=("agent" "lease")

    for src in "${sources[@]}"; do
        case "$src" in
            agent)
                ip=$(virsh domifaddr "$vm" --source agent 2>/dev/null \
                     | awk '/ipv4/ {
                         split($4, a, "/"); ip = a[1]
                         if (ip ~ /^127\./)      next
                         if (ip ~ /^169\.254\./) next
                         print ip; exit
                       }')
                ;;
            lease)
                ip=$(vm_get_ip_from_leases "$vm")
                ;;
            *)
                ip=$(vm_get_ip_from_leases "$vm" "$src")
                ;;
        esac
        [[ -n "$ip" ]] && { echo "$ip"; return 0; }
    done
    return 1
}

# Pick the live DHCP lease for a VM by querying net-dhcp-leases per network and
# selecting the entry with the latest expiry that matches one of the VM's MACs.
# Optional second arg filters to a specific interface (Source column of domiflist).
vm_get_ip_from_leases() {
    local vm="$1" iface_filter="${2:-}"
    local macs nets
    macs=$(virsh domiflist "$vm" 2>/dev/null \
           | awk -v f="$iface_filter" 'NR>2 && $1!="" && (f=="" || $1==f || $3==f) {print $5}')
    [[ -z "$macs" ]] && return 1
    nets=$(virsh domiflist "$vm" 2>/dev/null \
           | awk -v f="$iface_filter" 'NR>2 && $2=="network" && (f=="" || $1==f || $3==f) {print $3}' | sort -u)
    [[ -z "$nets" ]] && return 1

    local net mac best=""
    while read -r net; do
        [[ -z "$net" ]] && continue
        while read -r mac; do
            [[ -z "$mac" ]] && continue
            best=$(virsh net-dhcp-leases "$net" 2>/dev/null \
                   | awk -v m="$mac" -v cur="$best" '
                       $0 ~ m && /ipv4/ {
                           ts = $1 " " $2
                           ip = $0
                           sub(/.*ipv4[[:space:]]+/, "", ip)
                           sub(/\/.*/, "", ip)
                           if (ts > newest) { newest = ts; newest_ip = ip }
                       }
                       END {
                           if (newest_ip == "") { print cur; exit }
                           if (cur == "") { print newest "\t" newest_ip; exit }
                           split(cur, a, "\t")
                           if (newest > a[1]) print newest "\t" newest_ip
                           else print cur
                       }')
        done <<< "$macs"
    done <<< "$nets"

    [[ -z "$best" ]] && return 1
    echo "${best#*$'\t'}"
}

# Block until the VM has an IP and (optionally) an open TCP port,
# up to boot_timeout seconds. Without a port we only verify an IP
# exists, which is unreliable when stale DHCP leases linger after a
# reboot — pass the connector's port to actually wait for the service.
vm_wait_reachable() {
    local vm="$1" port="${2:-}"
    local timeout poll
    timeout="$(setting_get "$vm" boot_timeout)"
    poll="$(setting_get "$vm" poll_interval)"
    [[ -n "$timeout" ]] || timeout=45
    [[ -n "$poll"    ]] || poll=2

    local deadline=$(( SECONDS + timeout ))
    local probe_due=0
    local ip="" last_ip=""
    while (( SECONDS < deadline )); do
        if (( SECONDS >= probe_due )); then
            if ip=$(vm_get_ip "$vm") && [[ -n "$ip" ]]; then
                last_ip="$ip"
                if [[ -z "$port" ]] || tcp_probe "$ip" "$port"; then
                    printf "\r\033[K" >&2
                    echo "$ip"; return 0
                fi
            fi
            probe_due=$(( SECONDS + poll ))
        fi
        printf "\r%s  Waiting for %s%s%s — %ds left%s\033[K" \
            "$DIM" "$vm" "${last_ip:+ at $last_ip}" "${port:+ on port $port}" \
            "$(( deadline - SECONDS ))" "$RESET" >&2
        sleep 1
    done
    printf "\r\033[K" >&2
    return 1
}

# Return 0 if a TCP connection to ip:port can be opened within ~1s.
tcp_probe() {
    local ip="$1" port="$2"
    timeout 1 bash -c "exec 3<>/dev/tcp/${ip}/${port}" 2>/dev/null
}

# Single-line, in-place countdown on stderr. Args: seconds, label.
countdown() {
    local seconds="$1" label="$2" i
    for (( i=seconds; i>0; i-- )); do
        printf "\r%s  %s — %ds%s\033[K" "$DIM" "$label" "$i" "$RESET" >&2
        sleep 1
    done
    printf "\r\033[K" >&2
}

# Run a named connector against a VM, expanding {vm}{ip}{user}{password}{port}.
vm_run_connector() {
    local vm="$1" connector="$2"
    local conf user password port binary cmd ip=""
    conf="$(vm_conf_path "$vm")"

    cmd="$(connector_get "$vm" "$connector" command)"
    if [[ -z "$cmd" ]]; then
        echo "${RED}No connector '${connector}' defined${RESET}" >&2
        return 1
    fi
    # Skip any leading `VAR=value` env assignments to find the real binary
    # (e.g. `KRB5_CONFIG=... xfreerdp3 ...`).
    binary="$cmd"
    while [[ "$binary" == *" "* && "${binary%% *}" == [A-Za-z_]*=* ]]; do
        binary="${binary#* }"
    done
    binary="${binary%% *}"
    if [[ -n "$binary" ]] && ! command -v "$binary" >/dev/null 2>&1; then
        echo "${RED}Connector binary '${binary}' not found in PATH${RESET}" >&2
        return 1
    fi

    user="$(toml_get     "$conf" '.credentials.user')"
    password="$(toml_get "$conf" '.credentials.password')"
    port="$(connector_get "$vm" "$connector" port)"

    # Only wait for network reachability when the command actually needs
    # one — connectors like virt-manager just need the domain to exist.
    if [[ "$cmd" == *"{ip}"* || "$cmd" == *"{port}"* ]]; then
        ip="$(vm_wait_reachable "$vm" "$port")" || {
            echo "${RED}Could not reach ${vm}:${port} within boot_timeout${RESET}" >&2
            return 1
        }
    fi

    cmd="${cmd//\{vm\}/$vm}"
    cmd="${cmd//\{ip\}/$ip}"
    cmd="${cmd//\{user\}/$user}"
    cmd="${cmd//\{password\}/$password}"
    cmd="${cmd//\{port\}/$port}"

    local retry_delay max_retry min_session
    retry_delay="$(connector_get "$vm" "$connector" retry_delay)"
    max_retry="$(connector_get   "$vm" "$connector" max_retry)"
    min_session="$(connector_get "$vm" "$connector" min_session)"
    [[ "$retry_delay" =~ ^[0-9]+$ ]] || retry_delay=0
    [[ "$max_retry"   =~ ^[0-9]+$ ]] || max_retry=0
    [[ "$min_session" =~ ^[0-9]+$ ]] || min_session=30

    # A run that lasted >= min_session is treated as a real session even
    # when the connector exits non-zero (e.g. user closing an RDP window).
    local attempt=0 rc=0 start elapsed
    while : ; do
        echo "${CYAN}\$ ${cmd}${RESET}"
        start=$SECONDS
        if eval "$cmd"; then
            return 0
        fi
        rc=$?
        elapsed=$(( SECONDS - start ))
        if (( elapsed >= min_session )); then
            return 0
        fi
        (( attempt >= max_retry )) && return "$rc"
        attempt=$(( attempt + 1 ))
        echo "${DIM}Connector '${connector}' failed (rc=${rc}, ${elapsed}s); retry ${attempt}/${max_retry}...${RESET}" >&2
        countdown "$retry_delay" "Retrying ${connector} (${attempt}/${max_retry})"
    done
}

vm_edit_config() {
    local vm="$1"
    local conf editor
    conf="$(vm_conf_path "$vm")"
    [[ -f "$conf" ]] || ensure_vm_config "$vm"
    editor="$(setting_get "$vm" editor)"
    [[ -n "$editor" ]] || editor="${EDITOR:-vi}"
    "$editor" "$conf"
}

### Options Menu ###

options_menu() {
    local vm="$1"
    local connectors=()
    mapfile -t connectors < <(vm_connectors "$vm")

    local menu=()
    local c
    if is_vm_running "$vm"; then
        for c in "${connectors[@]+"${connectors[@]}"}"; do
            menu+=("Connect (${c})")
        done
        menu+=("Stop")
    else
        for c in "${connectors[@]+"${connectors[@]}"}"; do
            menu+=("Start and Connect (${c})")
        done
        menu+=("Start")
    fi
    menu+=("Edit Config")

    local selected
    selected=$(printf "%s\n" "${menu[@]}" | fzf --ansi --height=~40% --prompt="${vm} / " --reverse)
    [[ -z "$selected" ]] && exit 0

    case "$selected" in
        "Connect ("*")")
            c="${selected#Connect (}"; c="${c%)}"
            vm_run_connector "$vm" "$c"
            ;;
        "Start and Connect ("*")")
            c="${selected#Start and Connect (}"; c="${c%)}"
            vm_start "$vm"
            vm_run_connector "$vm" "$c"
            ;;
        "Start")       vm_start "$vm" ;;
        "Stop")        vm_stop "$vm" ;;
        "Edit Config") vm_edit_config "$vm" ;;
    esac
}

### CLI ###

print_help() {
    cat <<EOF
${0##*/} — Vir-Connect

Usage:
  virc                       Interactive VM picker.
  virc <vm>                  Skip VM picker; show action menu for <vm>.
  virc <vm> <connector>      Connect to <vm> with <connector> (no menus).
  virc -c <connector>        Pick a VM, then auto-connect with <connector>.
  virc <vm> -c <connector>   Same as 'virc <vm> <connector>'.
  virc -h, --help            Show this help.
  virc --uninstall           Remove ~/.config/virc and the virc executable.

When a connector is preselected and the VM is stopped, virc asks for
confirmation before starting it.
EOF
}

# Wipe the config directory and remove the running script. Linux unlinks
# the inode immediately but lets the process keep running, so the
# subsequent echo still works.
uninstall() {
    local conf_dir="$CONFIG_DIR"
    local self
    self="$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")"

    echo "This will delete:"
    [[ -d "$conf_dir" ]] && echo "  - ${conf_dir}"
    [[ -f "$self"     ]] && echo "  - ${self}"
    local ans
    read -r -p "Continue? [y/N] " ans
    [[ "$ans" =~ ^[yY]$ ]] || { echo "Aborted."; exit 1; }

    [[ -d "$conf_dir" ]] && rm -rf -- "$conf_dir" && echo "Removed ${conf_dir}"
    [[ -f "$self"     ]] && rm -f  -- "$self"     && echo "Removed ${self}"
}

vm_exists() {
    virsh dominfo "$1" >/dev/null 2>&1
}

# Ask before booting a stopped VM when a connector is preselected.
# Returns 0 on y/Y, non-zero otherwise.
confirm_start() {
    local vm="$1" ans
    read -r -p "VM '${vm}' is stopped. Start it? [y/N] " ans
    [[ "$ans" =~ ^[yY]$ ]]
}

# Populates VM_ARG and CONNECTOR_ARG. Exits on --help/--uninstall or
# malformed input.
parse_args() {
    VM_ARG=""
    CONNECTOR_ARG=""
    local positional=()
    while (( $# )); do
        case "$1" in
            -h|--help)   print_help; exit 0 ;;
            --uninstall) uninstall;  exit 0 ;;
            -c|--connector)
                [[ -n "${2:-}" ]] || { echo "${0##*/}: $1 requires an argument" >&2; exit 2; }
                CONNECTOR_ARG="$2"; shift 2 ;;
            --connector=*) CONNECTOR_ARG="${1#*=}"; shift ;;
            --) shift; while (( $# )); do positional+=("$1"); shift; done ;;
            -*) echo "${0##*/}: unknown option '$1'" >&2; print_help >&2; exit 2 ;;
            *)  positional+=("$1"); shift ;;
        esac
    done

    case "${#positional[@]}" in
        0) ;;
        1) VM_ARG="${positional[0]}" ;;
        2) VM_ARG="${positional[0]}"
           if [[ -n "$CONNECTOR_ARG" && "$CONNECTOR_ARG" != "${positional[1]}" ]]; then
               echo "${0##*/}: connector specified twice ('${CONNECTOR_ARG}' vs '${positional[1]}')" >&2
               exit 2
           fi
           CONNECTOR_ARG="${positional[1]}" ;;
        *) echo "${0##*/}: too many arguments" >&2; print_help >&2; exit 2 ;;
    esac
}

### Main ###

main() {
    parse_args "$@"
    harden_configs

    local uri
    uri="$(toml_get "$GLOBAL_CONF" '.settings.libvirt_uri')"
    export LIBVIRT_DEFAULT_URI="${uri:-qemu:///system}"

    local vm="$VM_ARG"
    if [[ -z "$vm" ]]; then
        vm=$(vm_select)
        [[ -z "$vm" ]] && exit 0
    else
        vm_exists "$vm" || { echo "${0##*/}: no such VM: ${vm}" >&2; exit 1; }
    fi

    ensure_vm_config "$vm"

    if [[ -n "$CONNECTOR_ARG" ]]; then
        local cmd
        cmd="$(connector_get "$vm" "$CONNECTOR_ARG" command)"
        [[ -n "$cmd" ]] || { echo "${0##*/}: unknown connector: ${CONNECTOR_ARG}" >&2; exit 1; }

        if ! is_vm_running "$vm"; then
            confirm_start "$vm" || { echo "Aborted."; exit 0; }
            vm_start "$vm"
        fi
        vm_run_connector "$vm" "$CONNECTOR_ARG"
    else
        options_menu "$vm"
    fi
}

main "$@"
