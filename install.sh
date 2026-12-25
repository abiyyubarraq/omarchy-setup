#!/usr/bin/env bash
# omarchy-setup — recreate a curated Omarchy desktop + dev setup on a fresh machine.
# Run it on a freshly installed Omarchy system:
#     git clone <this repo> ~/omarchy-setup && cd ~/omarchy-setup && ./install.sh
#
# It is safe to re-run (idempotent). It asks for your password once (sudo).
# Nothing here is destructive except the optional "remove bloat" step, which asks first.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
say() { printf "\n\033[1;36m==> %s\033[0m\n" "$*"; }
ok()  { printf "   \033[32m✓\033[0m %s\n" "$*"; }
warn(){ printf "   \033[33m!\033[0m %s\n" "$*"; }

# Copy a file; if a different version is already there, back it up first.
put() {
  local src="$1" dst="$2"
  [[ -d "$dst" ]] && dst="${dst%/}/$(basename "$src")"
  cmp -s "$src" "$dst" && return 0
  if [[ -e "$dst" ]]; then
    local bak="$dst.bak.$(date +%s)"
    cp -p "$dst" "$bak" || return 1
    warn "replaced $dst (old version: $bak)"
  fi
  cp "$src" "$dst"
}

if ! command -v omarchy >/dev/null 2>&1; then
  warn "This does not look like an Omarchy system. Continue anyway? (Ctrl+C to stop)"; sleep 3
fi

# ---------------------------------------------------------------------------
say "1/12  Official packages (pacman)"
# CLI tools + apps. Edit this list to taste.
sudo pacman -S --needed --noconfirm \
  atuin yazi git-delta glow duf dust yq \
  ripgrep fd jq fzf zoxide eza bat tldr lazygit lazydocker btop \
  7zip unzip wl-clipboard \
  firefox vlc mpv \
  snapshot gnome-text-editor \
  git-lfs nautilus-python \
  && ok "pacman packages installed"
git lfs install >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
say "2/12  AUR packages (optional: browsers, VS Code, gcloud)"
if command -v yay >/dev/null 2>&1; then
  read -rp "   Install google-chrome, brave-bin, visual-studio-code-bin? [y/N] " a
  [[ "$a" =~ ^[yY]$ ]] && yay -S --needed --noconfirm google-chrome brave-bin visual-studio-code-bin && ok "AUR browsers/editor installed"
else
  warn "yay not found; skipping AUR apps"
fi

# ---------------------------------------------------------------------------
say "3/12  Language runtimes (mise)"
if command -v mise >/dev/null 2>&1; then
  mise use -g node@24 bun deno python@3.13 go@1.26 java@25 uv oh-my-posh 2>&1 | tail -1
  mise reshim 2>/dev/null
  ok "mise tools installed (node, bun, deno, python, go, java, uv, oh-my-posh)"
else
  warn "mise not found; skipping runtimes"
fi

# ---------------------------------------------------------------------------
say "4/12  ble.sh (command suggestions + colors in bash)"
if [[ ! -f ~/.local/share/blesh/ble.sh ]]; then
  tmp="$(mktemp -d)"
  if git clone -q --recursive --depth 1 --shallow-submodules https://github.com/akinomyoga/ble.sh.git "$tmp/ble.sh"; then
    make -C "$tmp/ble.sh" install PREFIX=~/.local >/dev/null 2>&1 && ok "ble.sh installed"
  else
    warn "could not fetch ble.sh (network); skip"
  fi
  rm -rf "$tmp"
else
  ok "ble.sh already installed"
fi

# ---------------------------------------------------------------------------
say "5/12  Prompt theme (Oh My Posh, atomic)"
mkdir -p ~/.config/oh-my-posh
put "$HERE/config/atomic.omp.json" ~/.config/oh-my-posh/atomic.omp.json && ok "atomic theme installed"

# ---------------------------------------------------------------------------
say "6/12  Shell additions (~/.bashrc)"
MARK="# ---- omarchy-setup additions (START) ----"
if grep -qF "$MARK" ~/.bashrc 2>/dev/null; then
  ok "shell additions already present"
elif grep -qE '^[^#]*(blesh/ble\.sh|oh-my-posh init|atuin init)' ~/.bashrc 2>/dev/null; then
  warn "~/.bashrc already sets up ble.sh, oh-my-posh or atuin by hand; not adding it twice"
else
  cp ~/.bashrc ~/.bashrc.bak.$(date +%s) 2>/dev/null
  printf "\n" >> ~/.bashrc
  cat "$HERE/config/bashrc-additions.sh" >> ~/.bashrc
  ok "appended shell setup (ble.sh, oh-my-posh, atuin, yazi)"
fi

# ---------------------------------------------------------------------------
say "7/12  git: delta diffs + sane defaults"
git config --global core.pager "delta"
git config --global interactive.diffFilter "delta --color-only"
git config --global delta.navigate true
git config --global delta.line-numbers true
git config --global merge.conflictStyle "zdiff3"
git config --global core.autocrlf input
ok "git configured for delta"

# ---------------------------------------------------------------------------
say "8/12  Launcher scripts (~/.local/bin)"
mkdir -p ~/.local/bin
for f in "$HERE"/bin/*; do put "$f" ~/.local/bin/; done
chmod +x ~/.local/bin/omarchy-terminal-tmp ~/.local/bin/cli-tools ~/.local/bin/wifi-login ~/.local/bin/notes-ai ~/.local/bin/omarchy-lid-suspend ~/.local/bin/read-aloud ~/.local/bin/bar-status ~/.local/bin/wifi-password
put "$HERE/config/cli-tools.md" ~/.config/omarchy/cli-tools.md
ok "installed: omarchy-terminal-tmp, cli-tools, wifi-login, notes-ai, read-aloud, bar-status, wifi-password"

# ---------------------------------------------------------------------------
say "9/12  Files (Nautilus) right-click: Open in Terminal + Copy Path"
mkdir -p ~/.local/share/nautilus-python/extensions
for f in "$HERE"/nautilus/*.py; do put "$f" ~/.local/share/nautilus-python/extensions/; done
ok "nautilus extensions installed (restart Files)"

# ---------------------------------------------------------------------------
say "10/12  Launcher menu entries (Activity, CLI Tools, WiFi Login, Notes AI)"
EXT=~/.config/omarchy/extensions/omarchy-menu.jsonc
mkdir -p "$(dirname "$EXT")"
[[ -f "$EXT" ]] || printf '{\n}\n' > "$EXT"
if python3 - "$EXT" "$HERE/config/menu-entries.jsonc" <<'PY'
import sys, re, json, shutil, time
ext, add = sys.argv[1], sys.argv[2]
STRING = r'"(?:\\.|[^"\\])*"'
def load(path):
    keep_strings = lambda m: m[0] if m[0][0] == '"' else ""
    text = re.sub(STRING + r'|//[^\n]*|/\*.*?\*/', keep_strings, open(path).read(), flags=re.S)
    text = re.sub(STRING + r'|,(?=\s*[}\]])', keep_strings, text)
    return json.loads(text.strip() or "{}")
try: cur = load(ext)
except ValueError as e: sys.exit(f"   {ext}: {e}")
new = load(add)
if any(cur.get(k) != v for k, v in new.items()):
    shutil.copy2(ext, f"{ext}.bak.{int(time.time())}")
    cur.update(new)
    open(ext, "w").write(json.dumps(cur, ensure_ascii=False, indent=2) + "\n")
PY
then
  omarchy menu refresh 2>/dev/null || true
  ok "menu entries added"
else
  warn "could not read the launcher menu file; left it unchanged"
fi

# ---------------------------------------------------------------------------
say "11/12  Keybindings + window rules (~/.config/hypr)"
BIND=~/.config/hypr/bindings.lua
if [[ -f "$BIND" ]] && ! grep -qE "omarchy-setup keybinding customizations|^[^-]*omarchy-terminal-tmp" "$BIND"; then
  cp "$BIND" "$BIND.bak.$(date +%s)"
  printf "\n" >> "$BIND"
  cat "$HERE/config/hypr-bindings.lua" >> "$BIND"
  hyprctl reload >/dev/null 2>&1 || true
  ok "keybindings added (OSK, F-swap, Super+Enter→tmp, Super+N note, lid suspend)"
else
  ok "keybindings already present or bindings.lua missing"
fi

# Browsers driven by Claude Code (Playwright / Chrome DevTools MCP) open on workspace 5
put "$HERE/config/hypr-automation-browsers.lua" ~/.config/hypr/automation-browsers.lua
HYPR=~/.config/hypr/hyprland.lua
if [[ -f "$HYPR" ]] && ! grep -qF 'require("hypr.automation-browsers")' "$HYPR"; then
  cp "$HYPR" "$HYPR.bak.$(date +%s)"
  printf '\nrequire("hypr.automation-browsers")\n' >> "$HYPR"
fi
hyprctl reload >/dev/null 2>&1 || true
ok "automation browsers open on workspace 5 (your own browser is not moved)"

# ---------------------------------------------------------------------------
say "12/12  Default apps"
command -v google-chrome-stable >/dev/null && { env -u BROWSER xdg-settings set default-web-browser google-chrome.desktop 2>/dev/null; ok "Chrome = default browser"; }
[[ -f /usr/share/applications/com.microsoft.VSCode.desktop ]] && xdg-mime default com.microsoft.VSCode.desktop text/markdown && ok ".md opens in VS Code"
xdg-mime default org.gnome.TextEditor.desktop text/plain 2>/dev/null && ok ".txt opens in Text Editor"

# ---------------------------------------------------------------------------
say "13/13  Optional: deep sleep (laptop) — fan truly off when the lid closes"
if grep -qw deep /sys/power/mem_sleep 2>/dev/null; then
  read -rp "   Your laptop supports deep (S3) sleep. Use it instead of s2idle? [y/N] " a
  if [[ "$a" =~ ^[yY]$ ]]; then
    echo 'w /sys/power/mem_sleep - - - - deep' | sudo tee /etc/tmpfiles.d/deep-sleep.conf >/dev/null
    sudo systemd-tmpfiles --create /etc/tmpfiles.d/deep-sleep.conf 2>/dev/null
    ok "deep sleep enabled (test: close lid; if it will not wake, delete /etc/tmpfiles.d/deep-sleep.conf)"
  fi
else
  warn "this machine only offers s2idle; skipping deep sleep"
fi

# ---------------------------------------------------------------------------
say "14/14  Optional: silence broken USB ports (they can block sleep and Bluetooth)"
# A port that fails to enumerate keeps the USB hub busy forever: suspend fails with
# "Device or resource busy" and udev can hang at boot, so btusb loads hours late.
# early_stop makes the kernel give up on that port after one failed round.
# A udev rule can't set it: udev's own usb1 worker is the one that gets stuck.
# The initramfs early hook sets it before the disk password prompt, so the slow
# retry round in progress ends early; the service is a fallback after switch-root.
mapfile -t bad_ports < <(journalctl -b -k --no-pager 2>/dev/null \
  | grep -oE 'usb[0-9]+-port[0-9]+: unable to enumerate USB device' \
  | cut -d: -f1 | sort | uniq -c | awk '$1 >= 3 {print $2}')
if (( ${#bad_ports[@]} )); then
  read -rp "   These USB ports keep failing: ${bad_ports[*]}. Silence them? [y/N] " a
  if [[ "$a" =~ ^[yY]$ ]]; then
    paths=()
    for p in "${bad_ports[@]}"; do
      bus=${p%%-port*}; hub="${bus#usb}-0:1.0"
      paths+=("/sys/bus/usb/devices/$bus/$hub/$p/early_stop")
    done

    unit=/etc/systemd/system/silence-broken-usb-ports.service
    {
      printf '%s\n' "[Unit]" "Description=Stop retrying broken USB ports (they block suspend and udev)" \
        "DefaultDependencies=no" "Before=systemd-udevd.service systemd-udev-trigger.service sysinit.target" \
        "" "[Service]" "Type=oneshot"
      for f in "${paths[@]}"; do echo "ExecStart=/bin/sh -c 'echo 1 > $f'"; done
      printf '%s\n' "" "[Install]" "WantedBy=sysinit.target"
    } | sudo tee "$unit" >/dev/null
    sudo rm -f /etc/udev/rules.d/90-broken-usb-ports.rules
    sudo systemctl daemon-reload
    sudo systemctl enable --now silence-broken-usb-ports.service >/dev/null 2>&1

    sudo mkdir -p /etc/initcpio/install /etc/initcpio/hooks
    printf '%s\n' '#!/bin/bash' '' 'build() {' '    add_runscript' '}' '' 'help() {' \
      '    echo "Sets early_stop on broken USB ports at the start of boot."' '}' \
      | sudo tee /etc/initcpio/install/silence-usb-ports >/dev/null
    {
      printf '%s\n' '#!/usr/bin/ash' '' 'run_earlyhook() {'
      for f in "${paths[@]}"; do echo "    echo 1 > $f 2>/dev/null"; done
      echo '}'
    } | sudo tee /etc/initcpio/hooks/silence-usb-ports >/dev/null
    echo '[[ " ${HOOKS[*]} " == *" silence-usb-ports "* ]] || HOOKS=("${HOOKS[0]}" silence-usb-ports "${HOOKS[@]:1}")' \
      | sudo tee /etc/mkinitcpio.conf.d/zz-silence-usb-ports.conf >/dev/null
    sudo limine-mkinitcpio >/dev/null 2>&1 || sudo mkinitcpio -P >/dev/null
    ok "silenced ${bad_ports[*]} (undo: see README, 'Sleep only locks the screen')"
  fi
else
  ok "no broken USB ports found"
fi

# ---------------------------------------------------------------------------
say "15/15  Optional: read aloud (text to speech) + bar buttons"
# Kokoro (local) reads English, edge-tts (online) reads Indonesian. Super+Alt+R toggles.
# Bar buttons left of the clock: dictation, on-screen keyboard, read aloud.
read -rp "   Install read aloud (downloads ~350 MB voice model) and the bar buttons? [y/N] " a
if [[ "$a" =~ ^[yY]$ ]]; then
  RA=~/.local/share/read-aloud
  mkdir -p "$RA" ~/.config/read-aloud
  put "$HERE/read-aloud/read_aloud.py" "$RA/"
  [[ -f ~/.config/read-aloud/config.toml ]] || cp "$HERE/read-aloud/config.toml" ~/.config/read-aloud/
  if command -v uv >/dev/null 2>&1; then
    [[ -x "$RA/.venv/bin/python" ]] || uv venv -q --python 3.13 "$RA/.venv"
    uv pip install -q --python "$RA/.venv/bin/python" kokoro-onnx soundfile edge-tts && ok "python packages installed"
  else
    warn "uv not found (step 3 installs it with mise); skipping the python packages"
  fi
  base=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
  for f in kokoro-v1.0.onnx voices-v1.0.bin; do
    [[ -s "$RA/$f" ]] || curl -fL --progress-bar -o "$RA/$f" "$base/$f" || warn "could not download $f"
  done
  ok "Kokoro voice model ready"

  BIND=~/.config/hypr/bindings.lua
  if [[ -f "$BIND" ]] && ! grep -q "read-aloud" "$BIND"; then
    cp "$BIND" "$BIND.bak.$(date +%s)"
    printf '\n-- Read the selected text aloud (press again to stop)\no.bind("SUPER + ALT + R", "Read selection aloud", os.getenv("HOME") .. "/.local/bin/read-aloud")\n' >> "$BIND"
    hyprctl reload >/dev/null 2>&1 || true
  fi
  ok "Super+Alt+R = read selected text aloud"

  SHELLCFG=~/.config/omarchy/shell.json
  [[ -f "$SHELLCFG" ]] || cp "${OMARCHY_PATH:-/usr/share/omarchy}/config/omarchy/shell.json" "$SHELLCFG" 2>/dev/null
  if [[ -f "$SHELLCFG" ]]; then
    cp "$SHELLCFG" "$SHELLCFG.bak.$(date +%s)"
    python3 - "$SHELLCFG" <<'PY'
import json, sys
path = sys.argv[1]
cfg = json.load(open(path))
section = cfg.setdefault("bar", {}).setdefault("layout", {}).setdefault("centerBegin", [])
buttons = [
    {"id": "dictation", "type": "command", "exec": "~/.local/bin/bar-status dictation", "interval": 2,
     "onClick": "omarchy-dictation toggle"},
    {"id": "osk", "type": "command", "exec": "~/.local/bin/bar-status keyboard", "interval": 3,
     "onClick": "pkill wvkbd-mobintl || PATH=~/.local/bin:$PATH wvkbd-mobintl -L 300"},
    {"id": "readaloud", "type": "command", "exec": "~/.local/bin/bar-status tts", "interval": 2,
     "onClick": "~/.local/bin/read-aloud", "onRightClick": "~/.local/bin/read-aloud stop"},
]
ids = {b["id"] for b in buttons}
section[:] = buttons + [m for m in section if m.get("id") not in ids]
json.dump(cfg, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
    ok "bar buttons added (dictation · on-screen keyboard · read aloud)"
  else
    warn "no shell.json found; skipping the bar buttons"
  fi
fi

# ---------------------------------------------------------------------------
say "16/16  Wi-Fi panel: right-click a saved network → Show password / Forget"
# Clone the stock Wi-Fi panel and apply our patch, so a new machine gets the
# current Omarchy panel plus the menu. If Omarchy changed the panel and the
# patch no longer fits, keep the stock panel.
PLUGIN=~/.config/omarchy/plugins/$USER.network
if [[ -d "$PLUGIN" ]] && grep -q "toggleRowMenu" "$PLUGIN/Panel.qml" 2>/dev/null; then
  ok "Wi-Fi menu already installed"
elif [[ -d "$PLUGIN" ]]; then
  warn "$PLUGIN already exists (your own changes?); skipping"
elif omarchy plugin clone omarchy.network >/dev/null 2>&1; then
  if patch -s -p1 -d "$PLUGIN" < "$HERE/config/network-panel.patch"; then
    ok "Wi-Fi menu installed (right-click a saved network, or press m on it)"
  else
    sed -i "s/\"$USER.network\"/\"omarchy.network\"/" ~/.config/omarchy/shell.json
    rm -rf "$PLUGIN"
    warn "the patch does not fit this Omarchy version; kept the stock Wi-Fi panel"
  fi
else
  warn "could not clone omarchy.network; skipping"
fi

# ---------------------------------------------------------------------------
say "17/17  herdr (terminal workspace manager) settings"
if command -v herdr >/dev/null 2>&1; then
  mkdir -p ~/.config/herdr
  if ! cmp -s "$HERE/config/herdr/config.toml" ~/.config/herdr/config.toml; then
    [[ -f ~/.config/herdr/config.toml ]] && cp ~/.config/herdr/config.toml ~/.config/herdr/config.toml.bak.$(date +%s)
    cp "$HERE/config/herdr/config.toml" ~/.config/herdr/config.toml
    herdr server reload-config >/dev/null 2>&1 || true
  fi
  ok "herdr config installed (Alt+Enter left free for new lines in Claude Code)"
  for agent in claude opencode; do
    command -v "$agent" >/dev/null 2>&1 && herdr integration install "$agent" >/dev/null 2>&1 \
      && ok "herdr integration: $agent"
  done
else
  warn "herdr not found; skipping"
fi

# ---------------------------------------------------------------------------
say "Done!"
cat <<'EOF'
   Open a NEW terminal (Super+Enter) to load the prompt, suggestions and history.
   Restart Files to get the right-click menu items.
   Optional on-screen keyboard: yay -S wvkbd  (then Super+Ctrl+Shift+K)

   What you got:
     • Tools: atuin, yazi, delta, glow, duf, dust, yq, + the usual (rg, fd, fzf, eza, bat, lazygit…)
     • Prompt: Oh My Posh (atomic) + ble.sh suggestions
     • Keys: Super+N note, Super+Enter→~/tmp, lid-close sleep, Super+Ctrl+Shift+K on-screen keyboard
     • Windows: Claude Code's automation browsers open on workspace 5
     • Launcher: Activity, CLI Tools (cheat sheet), WiFi Login, Notes AI
     • Files: right-click Open in Terminal + Copy Path
     • herdr: your keybindings and UI settings
     • Wi-Fi panel: right-click a saved network → Show password / Forget
     • Read aloud (if chosen): select text → Super+Alt+R · bar buttons for dictation, keyboard, read aloud
EOF
