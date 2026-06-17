#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="${HOME}/.local/bin"
CONFIG_DIR="${HOME}/.config/virc"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

### Dependency check ###
echo "Dependency check:"
missing=0
for cmd in virsh fzf yq; do
    if command -v "$cmd" >/dev/null 2>&1; then
        echo "  ✓ $cmd"
    else
        echo "  ✗ $cmd  (missing)"
        missing=1
    fi
done
if (( missing )); then
    echo ""
    echo "Aborting: please install the missing dependencies and re-run."
    exit 1
fi
echo ""

mkdir -p "$BIN_DIR" "$CONFIG_DIR"
# Configs may hold cleartext passwords — treat the directory like ~/.ssh.
chmod 0700 "$CONFIG_DIR"

### Install script ###

cp "${SRC_DIR}/virc.sh" "${BIN_DIR}/virc"
# 0500 = read+execute for owner only; nobody else can run or modify it.
chmod 0500 "${BIN_DIR}/virc"
echo "Installed virc → ${BIN_DIR}/virc"

### Config templates ###
for tpl in global.toml default.toml default_win.toml default_linux.toml krb5-norealm.conf; do
    src="${SRC_DIR}/configs/${tpl}"
    dst="${CONFIG_DIR}/${tpl}"
    if [[ ! -f "$src" ]]; then
        echo "Missing template ${src} — skipping"
        continue
    fi
    if [[ ! -f "$dst" ]]; then
        install -m 0600 "$src" "$dst"
        echo "Created ${dst}"
    else
        chmod 0600 "$dst"
        echo "Skipped ${dst} (already exists, mode forced to 0600)"
    fi
done

### Shell completions ###
# bash: bash-completion auto-loads files named after the command from this dir.
BASH_COMP_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/bash-completion/completions"
if [[ -f "${SRC_DIR}/completions/virc.bash" ]]; then
    mkdir -p "$BASH_COMP_DIR"
    install -m 0644 "${SRC_DIR}/completions/virc.bash" "${BASH_COMP_DIR}/virc"
    echo "Installed bash completion → ${BASH_COMP_DIR}/virc"
fi

# zsh: drop _virc into a site-functions dir. It must be on $fpath (before
# compinit) for zsh to pick it up — we warn if ours isn't already there.
ZSH_COMP_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/zsh/site-functions"
if [[ -f "${SRC_DIR}/completions/_virc" ]]; then
    mkdir -p "$ZSH_COMP_DIR"
    install -m 0644 "${SRC_DIR}/completions/_virc" "${ZSH_COMP_DIR}/_virc"
    echo "Installed zsh completion → ${ZSH_COMP_DIR}/_virc"
    echo "  If completion doesn't kick in, add to ~/.zshrc before 'compinit':"
    echo "    fpath=(${ZSH_COMP_DIR} \$fpath)"
fi

# Path warning
case ":${PATH}:" in
    *":${BIN_DIR}:"*) ;;
    *) echo ""; echo "Note: ${BIN_DIR} is not in \$PATH." ;;
esac
