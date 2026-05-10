# virc — Vir-Connect

Pick a libvirt VM from an `fzf` menu and connect to it (SSH, RDP, VNC, …).

## Install

```sh
./install.sh
```

Installs `virc` to `~/.local/bin/` and seeds config templates into `~/.config/virc/`. Existing configs are never overwritten.

Requires `virsh`, `fzf`, `yq` (`go-yq` package).

## Usage

Run `virc`. Pick a VM, then pick an action:

- **Connect (…)** — connect with the chosen connector (SSH/RDP/VNC).
- **Start and Connect (…)** — start the VM, wait for it to be reachable, connect.
- **Start / Stop**
- **Edit Config** — open the per-VM config in `$editor`.

You can preselect from the CLI:

```sh
virc win11                 # skip the VM picker
virc win11 ssh             # skip both menus, connect with ssh
virc -c ssh                # pick a VM, auto-connect with ssh
virc win11 -c xfreerdp     # same as 'virc win11 xfreerdp'
```

Other commands:

- `virc --help`
- `virc --uninstall` — delete `~/.config/virc` and the `virc` binary.

## Config

All files live in `~/.config/virc/`.

- `global.toml` — global `[settings]` and the master `[connectors.*]` table.
- `default.toml`, `default_linux.toml`, `default_win.toml` — templates copied to `<vmname>_vm.toml` on first selection (chosen by the OS reported in the VM's libosinfo URL).
- `<vmname>_vm.toml` — per-VM overrides.

Per-VM files can override anything from `global.toml`:

- `[credentials]` — `user`, `password`.
- `[settings]` — override any global setting (`boot_timeout`, `connector_priority`, …).
- `[connectors.<name>]` — per-key merge: set just the fields you want to change, the rest are inherited from global.

## Roadmap

- Clone a VM and autofill its config
