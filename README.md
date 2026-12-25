# omarchy-setup

My curated [Omarchy](https://omarchy.org) desktop + developer setup, as a one-command install for a fresh machine.

It adds handy terminal tools, a nicer prompt, quality-of-life keybindings, launcher shortcuts, and file-manager tweaks — on top of a stock Omarchy install. Nothing personal or secret is included.

## Quick start

On a fresh Omarchy machine:

```bash
git clone https://github.com/abiyyubarraq/omarchy-setup.git ~/omarchy-setup
cd ~/omarchy-setup
./install.sh
```

It asks for your password once (sudo) and is safe to re-run. When it finishes, **open a new terminal** (`Super + Enter`) to load the new prompt, suggestions and history.

## What it sets up

| Area | What you get |
|---|---|
| **Terminal tools** | `atuin` (great `Ctrl+R` history), `yazi` (file manager + previews, run `y`), `delta` (pretty git diffs), `glow` (Markdown), `duf`/`dust` (disk), `yq`, plus `rg fd fzf eza bat lazygit lazydocker btop tldr` |
| **Prompt** | Oh My Posh (atomic theme) + `ble.sh` for inline command suggestions and colors |
| **Languages** | mise installs node, bun, deno, python, go, java, uv, oh-my-posh |
| **Keybindings** | `Super+N` quick note · `Super+Enter` opens terminal in `~/tmp` · close lid → sleep · `Super+Ctrl+Shift+K` on-screen keyboard · `Super+F`/`Super+Alt+F` swapped (full-width / full-screen) |
| **Launcher** (`Super+Space`) | **Activity** (btop), **CLI Tools** (a scrollable cheat sheet of every tool), **WiFi Login** (fixes captive-portal pages that don't show), **Notes AI** (opens Claude Code in your notes folder) |
| **Windows** | Browsers that Claude Code drives (Playwright MCP, Chrome DevTools MCP) open on workspace 5 without pulling your view there. Your own browser is not moved. Other windows can't steal focus either. |
| **Read aloud** (optional) | select any text → `Super+Alt+R` reads it aloud, press again to stop. English = Kokoro (local, private), Indonesian = edge-tts (online). Picks the language by itself |
| **Bar buttons** (optional) | left of the clock: dictation · on-screen keyboard · read aloud. Click to toggle, the icon lights up while it is on |
| **herdr** | tmux-like keys (`Ctrl+Space` prefix), sidebar collapsed, ask before close, system toasts + sound, `Alt+Enter` left free so Claude Code can add a new line. Also installs the herdr agent integration for Claude Code / opencode if they are installed |
| **Wi-Fi panel** | right-click a saved network (or press `m` on it) → **Show password** (click it to copy) and **Forget network**, also for the network you are on |
| **Files (Nautilus)** | right-click → **Open in Terminal** (foot) and **Copy Path** |
| **Defaults** | Chrome as browser, `.md` → VS Code, `.txt` → Text Editor (keeps unsaved text like Windows Notepad) |

## Layout

```
install.sh            one-command installer (idempotent)
config/
  hypr-bindings.lua   keybinding customizations (appended to your bindings.lua)
  hypr-automation-browsers.lua  automation browsers → workspace 5 (→ ~/.config/hypr/)
  herdr/config.toml   herdr settings (→ ~/.config/herdr/)
  network-panel.patch the Wi-Fi panel menu, applied to a clone of omarchy.network
  bashrc-additions.sh shell setup (appended to ~/.bashrc)
  atomic.omp.json     Oh My Posh theme
  cli-tools.md        the CLI cheat sheet
  menu-entries.jsonc  launcher entries
bin/                  launcher scripts → ~/.local/bin (incl. read-aloud, bar-status, wifi-password)
read-aloud/           read_aloud.py → ~/.local/share/read-aloud · config.toml → ~/.config/read-aloud
nautilus/             right-click extensions → Files
```

## Notes & manual steps

Some things can't be scripted and are up to you after install:

- **Logins** (per machine): `gh auth login`, `gcloud auth login`, browser sign-ins, VS Code Settings Sync.
- **On-screen keyboard**: `yay -S wvkbd` (if your network blocks SourceHut, build it from the GitHub mirror `github.com/jjsullivan5196/wvkbd`). Then `Super+Ctrl+Shift+K`.
- **Notes AI** opens Claude Code in `~/Documents/Notes` (set `NOTES_DIR` to change). It needs Claude Code installed and logged in: `curl -fsSL https://claude.ai/install.sh | bash`.
- **Laptop won't truly sleep on lid close** (fan stays on, battery drains): your laptop is using light `s2idle` sleep. If `cat /sys/power/mem_sleep` lists `deep`, the installer offers to switch to it (real suspend-to-RAM). Test that it wakes cleanly; revert by deleting `/etc/tmpfiles.d/deep-sleep.conf`.
- **Sleep only locks the screen / Bluetooth missing after boot**: a broken USB port that keeps failing (`journalctl -k | grep "unable to enumerate"`) keeps the USB system busy, so suspend fails with "Device or resource busy" and Bluetooth can load hours late. The installer finds such ports and offers to set `early_stop` on them (the kernel then gives up on that port). It adds an initramfs early hook (runs before the disk password prompt) plus a fallback service that runs before udev. A udev rule is too late: udev itself gets stuck on the port. To revert: `sudo systemctl disable silence-broken-usb-ports`, delete `/etc/systemd/system/silence-broken-usb-ports.service`, `/etc/initcpio/{install,hooks}/silence-usb-ports` and `/etc/mkinitcpio.conf.d/zz-silence-usb-ports.conf`, then run `sudo limine-mkinitcpio`.
- **Read aloud**: the optional step downloads the Kokoro model (~350 MB) into `~/.local/share/read-aloud`. Kokoro runs on the CPU: about 1.6–1.9× real time on an Intel laptop when the CPU is free, but it falls behind (gaps) while heavy jobs run. Then set `english_engine = "auto"` (or `"edge"`) in `~/.config/read-aloud/config.toml`. Indonesian always uses edge-tts, which sends the text to Microsoft. The Intel iGPU did not work (OpenVINO cannot run one Kokoro layer), so it stays on the CPU.
- **Bar buttons** need their apps: dictation uses Omarchy's dictation (`omarchy-dictation`, voxtype), the keyboard button needs `wvkbd` (see above). Remove a button by deleting its block (`dictation`, `osk`, `readaloud`) from `centerBegin` in `~/.config/omarchy/shell.json`.
- **Wi-Fi panel menu** lives in your own copy of the panel (`~/.config/omarchy/plugins/<user>.network`), so it will not get Omarchy's later fixes to that panel. To go back to the stock panel, change `<user>.network` to `omarchy.network` in `~/.config/omarchy/shell.json`.
- **Dual-boot clock** (if you also run Windows): `timedatectl set-local-rtc 1` so both OSes agree on the time.

## Undo

Every file the installer changes is backed up next to it (`*.bak.<timestamp>`), including scripts and themes it replaces: `~/.bashrc`, `~/.config/hypr/bindings.lua`, `~/.config/hypr/hyprland.lua`, `~/.config/omarchy/shell.json`, and the launcher menu. To drop read aloud, delete `~/.local/share/read-aloud`, `~/.config/read-aloud` and `~/.local/bin/read-aloud`. To drop the workspace-5 rule, delete the `require("hypr.automation-browsers")` line from `hyprland.lua`. Remove the appended blocks or restore a backup to revert.

## License

MIT — use freely.
