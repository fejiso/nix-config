# Keybinds Reference

Complete reference of all custom keybindings configured across this repo (Linux/Niri, macOS/OmniWM, keyboard-driven pointers, multiplexers, terminals, shells, editors, and CLI tools).

---

## 1. Shared Scrolling-Tiling WM Bindings (Niri & OmniWM)

Defined once in `flake-modules/wm-bindings.nix` and rendered to:
- **Linux (Niri):** `flake-modules/home-modules/niri.nix`
- **macOS (OmniWM via `skhd` + `omniwmctl`):** `flake-modules/darwin-modules/omniwm.nix`

### Modifier Mapping

| Abstract | Linux (Niri) | macOS (OmniWM / `skhd`) |
|---|---|---|
| `Mod` | `Super` (`Mod`) | `Option` (`alt`, configurable via `services.omniwm.modMods`) |
| `Ctrl` | `Ctrl` | `Control` (`ctrl`) |
| `Shift` | `Shift` | `Shift` (`shift`) |
| `Alt` | `Alt` | `Command` (`cmd`) |

### Apps & Keyboard Pointer

| Keybind | Action | Linux (Niri) | macOS (OmniWM / `skhd`) |
|---|---|---|---|
| `Mod + T` / `Mod + Return` | Open terminal | `ghostty` | `open -na Ghostty` |
| `Mod + Q` | Close focused window | `close-window` (`repeat=false`) | `omniwmctl command close-focused-window` |
| `Mod + G` | Keyboard pointer (grid/search) | `wl-kbptr` (tile → bisect) | `Shortcat` (or `Homerow`) |
| `Mod + Shift + G` | Keyboard pointer (UI auto-detect) | `wl-kbptr` OpenCV detect + click | `Shortcat` (or `Homerow`) |

### Columns (Horizontal Strip)

| Keybind | Action |
|---|---|
| `Mod + H` / `Mod + Left` / `Mod + Shift + ;` | Focus column left |
| `Mod + L` / `Mod + Right` / `Mod + Shift + /` | Focus column right |
| `Mod + Home` / `Mod + End` | Focus first / last column |
| `Mod + Ctrl + H` / `Mod + Ctrl + Left` / `Mod + Ctrl + Shift + ;` | Move column left |
| `Mod + Ctrl + L` / `Mod + Ctrl + Right` / `Mod + Ctrl + Shift + /` | Move column right |
| `Mod + Ctrl + Home` / `Mod + Ctrl + End` | Move column to first / last |

### Workspaces (Vertical Strip)

| Keybind | Action |
|---|---|
| `Mod + J` / `Mod + Down` / `Mod + U` / `Mod + PageDown` | Focus workspace down / next |
| `Mod + K` / `Mod + Up` / `Mod + I` / `Mod + PageUp` | Focus workspace up / prev |
| `Mod + Ctrl + J` / `Mod + Ctrl + Down` / `Mod + Ctrl + U` / `Mod + Ctrl + PageDown` | Move column to workspace down |
| `Mod + Ctrl + K` / `Mod + Ctrl + Up` / `Mod + Ctrl + I` / `Mod + Ctrl + PageUp` | Move column to workspace up |
| `Mod + 1` … `Mod + 9` | Focus workspace `1`–`9` |
| `Mod + Ctrl + 1` … `Mod + Ctrl + 9` | Move column to workspace `1`–`9` |

### Monitors

| Keybind | Action |
|---|---|
| `Mod + Shift + H/J/K/L` (or Arrows) | Focus monitor left / down / up / right |
| `Mod + \`` / `Mod + Shift + \`` | Focus next / previous monitor (layout-agnostic) |
| `Mod + Shift + Ctrl + H/J/K/L` (or Arrows) | Move column to monitor left / down / up / right |
| `Mod + Ctrl + \`` / `Mod + Shift + Ctrl + \`` | Move column to next / previous monitor |
| `Mod + Alt + H/J/K/L` (or Arrows) | Move workspace to monitor directionally *(Niri)* |
| `Mod + Alt + \`` / `Mod + Alt + Shift + \`` | Move workspace to next / previous monitor *(Niri)* |

### Sizing, Stacking, Floating & Overview

| Keybind | Action |
|---|---|
| `Mod + R` | Cycle preset column widths (`1/3`, `1/2`, `2/3` in Niri) |
| `Mod + Minus` / `Mod + Equal` | Shrink / grow column width (`-10%` / `+10%`) |
| `Mod + F` | Maximize column *(Niri)* / OmniWM fullscreen *(macOS)* |
| `Mod + Shift + F` | Fullscreen window *(Niri)* / native macOS fullscreen |
| `Mod + C` | Center focused column |
| `Mod + [` | Consume or expel window left *(Niri)* / consume into column *(OmniWM)* |
| `Mod + ]` | Consume or expel window right *(Niri)* / expel from column *(OmniWM)* |
| `Mod + .` | Expel window from column |
| `Mod + Alt + W` | Toggle column tabbed display |
| `Mod + V` | Toggle floating window |
| `Mod + O` | Toggle Overview (`repeat=false`) |

---

## 2. Niri-Only Bindings (Linux)

Configured in `flake-modules/home-modules/niri.nix`.

### Keyboard Layout (XKB)

| Keybind | Action |
|---|---|
| `Left Alt + Left Shift` | Toggle keyboard layout (`us (altgr-intl)` ↔ `ru`) |
| `Right Alt` | Level-3 shift (`lv3:ralt_switch`, dead keys / international chars) |

### Noctalia Shell & Session

| Keybind | Action |
|---|---|
| `Mod + Space` / `Mod + D` / `Mod + P` | Toggle Noctalia app launcher |
| `Mod + S` | Toggle Noctalia control center |
| `Mod + ,` | Toggle Noctalia settings |
| `Mod + Shift + Q` / `Mod + Ctrl + Q` / `Ctrl + Alt + Delete` | Lock session (`noctalia msg session lock`) |
| `Mod + Shift + P` | Power off monitors |
| `Mod + Shift + E` | Quit Niri |
| `Mod + ?` | Show Niri hotkey overlay |
| `Mod + Escape` | Toggle keyboard shortcuts inhibit (for VMs / remote desktop) |

### Media, Volume & Brightness

| Keybind | Action |
|---|---|
| `XF86AudioRaiseVolume` / `XF86AudioLowerVolume` / `XF86AudioMute` | Noctalia volume up / down / mute *(works when locked)* |
| `XF86AudioMicMute` | Toggle default audio source mute (`wpctl`) *(works when locked)* |
| `XF86AudioPlay` / `Stop` / `Prev` / `Next` | Media playback control (`playerctl`) *(works when locked)* |
| `XF86MonBrightnessUp` / `Down` | Noctalia brightness up / down *(works when locked)* |
| `Mod + TouchpadScrollDown` / `Up` | Volume `+2%` / `-2%` (`wpctl`) |

### Extra Window, Height, Scroll & Screenshot Controls

| Keybind | Action |
|---|---|
| `Mod + Tab` / `Mod + Shift + Tab` | Focus window or workspace up / down |
| `Mod + Shift + U` / `Mod + Shift + PageDown` | Reorder workspace down |
| `Mod + Shift + I` / `Mod + Shift + PageUp` | Reorder workspace up |
| `Mod + Shift + R` / `Mod + Ctrl + R` | Cycle preset window heights / reset window height |
| `Mod + Shift + Minus` / `Mod + Shift + Equal` | Shrink / grow window height (`-10%` / `+10%`) |
| `Mod + Ctrl + F` | Expand column to available width |
| `Mod + Ctrl + C` | Center visible columns |
| `Mod + WheelScrollDown` / `Up` | Focus workspace down / up (150ms cooldown) |
| `Mod + Ctrl + WheelScrollDown` / `Up` | Move column to workspace down / up (150ms cooldown) |
| `Mod + WheelScrollRight` / `Left` (or `Mod + Shift + WheelScrollDown` / `Up`) | Focus column right / left |
| `Mod + Ctrl + WheelScrollRight` / `Left` (or `Mod + Ctrl + Shift + WheelScrollDown` / `Up`) | Move column right / left |
| `Print` / `Ctrl + Alt + Print` | Interactive area screenshot |
| `Ctrl + Print` | Full screen screenshot |
| `Alt + Print` | Focused window screenshot |

---

## 3. Keyboard-Driven Mouse Pointers

### `wl-kbptr` (Linux / Niri)

Configured in `flake-modules/home-modules/wl-kbptr.nix`.

| Keybind | Action |
|---|---|
| `Mod + G` | Launch Tile → Bisect mode (home-row-first labels `asdfghjkl...`) |
| `Mod + Shift + G` | Launch OpenCV auto-detect mode (`floating,click`, labels clickable UI elements) |
| *(inside overlay)* Type label | Narrow tile / select detected UI element |
| *(inside overlay)* `Return` / `Space` / click keys | Click at target |
| *(inside overlay)* `Backspace` | Step back one level (works across modes) |
| *(inside overlay)* `Escape` | Cancel without clicking |

### `Shortcat` (macOS — `work-laptop`)

Configured in `flake-modules/darwin-modules/omniwm.nix` (swap to `Homerow` via `services.omniwm.pointerApp = "homerow"`).

| Keybind | Action |
|---|---|
| `Option + G` *(or `Cmd + Shift + Space`)* | Open Shortcat overlay |
| Type visible button/link text | Filter matching Accessibility elements |
| `Enter` / `Ctrl + Enter` / `Cmd + Enter` | Left-click / right-click / double-click selected match |
| Hold `Option` | Display direct jump-hint letters |
| `Escape` | Dismiss overlay |

---

## 4. Terminal Multiplexers

### Zellij (`flake-modules/home-modules/zellij.nix`)

Custom overrides on top of Zellij defaults:

| Keybind | Mode | Action |
|---|---|---|
| `Ctrl + Q` | All except Locked | **Detach** *(remapped from Quit so serialized sessions are never purged)* |
| `Ctrl + O`, then `Q` | Session | **Quit** Zellij explicitly |
| `Ctrl + Y` | All except Tab/Locked | Switch to **Tab** mode *(freed `Ctrl + T` for Fish fzf)* |
| `Ctrl + Y` | Tab | Return to Normal mode |
| `Ctrl + J` | All except Move/Locked | Switch to **Move** mode *(freed `Ctrl + H` for `Ctrl+Backspace`)* |
| `Alt + Arrows` | Normal | *Unbound* (passed through to Fish; use `Alt + h/j/k/l` in Zellij) |

### tmux (`flake-modules/home/terminal.nix`)

| Keybind | Action |
|---|---|
| `Ctrl + A` | Prefix *(replaces `Ctrl + B`; `Ctrl + A` twice sends literal `Ctrl + A`)* |
| `Prefix` then `\|` | Split pane horizontally |
| `Prefix` then `-` | Split pane vertically |
| `Prefix` then `r` | Reload `~/.tmux.conf` |

---

## 5. Terminal Emulators

### Ghostty (`flake-modules/home-modules/ghostty.nix`, Linux) & WezTerm (`flake-modules/home-modules/wezterm.nix`, Linux)

| Keybind | Action |
|---|---|
| `Ctrl + Shift + C` | Copy to clipboard + primary selection |
| `Ctrl + Shift + V` | Paste from clipboard |
| `Shift + Enter` | Send CSI u newline (`\x1b[13;2u`, multiline input in agents/Tidal) |
| `Alt + Enter` | Send `Esc + CR` (`\r`, TidalCycles block eval) |
| `Ctrl + F11` | Toggle fullscreen |

---

## 6. Shells & CLI Tools

### Fish (`flake-modules/home-modules/fish.nix`) & Atuin (`flake-modules/home/shell.nix`)

| Keybind | Action |
|---|---|
| `Ctrl + T` | Fuzzy-open file path into command line (`fzf` + `bat` preview) |
| `Alt + Backspace` | Delete word backward (`backward-kill-word`) |
| `Alt + .` / `Alt + K` | Search previous argument token (`history-token-search-backward`) |
| `Alt + J` | Search next argument token (`history-token-search-forward`) |
| `Ctrl + R` | Atuin synced history search |
| `Up` | Atuin history search (filtered to current session) |

### broot (`flake-modules/home/tools.nix`)

| Shortcut | Action |
|---|---|
| `:e` (`edit`) | Open file at line in `$EDITOR` (stay in broot) |
| `:gd` (`git_diff`) | Run `git diff` on selected file |

---

## 7. Editors & Music

### Neovim — TidalCycles (`flake-modules/home/development.nix`)

*(Standard LazyVim keybindings apply globally; custom Tidal mappings below.)*

| Keybind | Mode | Action |
|---|---|---|
| `Shift + Enter` | Insert, Normal | Send current line to Tidal |
| `Shift + Enter` | Visual | Send visual selection to Tidal |
| `Alt + Enter` | Insert, Normal, Visual | Send paragraph/block to Tidal |
| `<leader> + Enter` | Normal | Send Treesitter node to Tidal |
| `<leader> d` | Normal | Send silence |
| `<leader> d s` | Normal | Silence nearest preceding `d<N>` stream |
| `<leader> Esc` | Normal | Send hush (silence all streams) |

### IdeaVim (`flake-modules/home-modules/ideavim.nix`)

- Sources `~/helix.vim/helix.idea.vim` (Helix-style modal bindings inside IntelliJ IDEA).

### ncmpcpp / MPD (`flake-modules/home-modules/mpd.nix`)

| Keybind | Action |
|---|---|
| `j` / `k` | Scroll down / up |
| `J` / `K` | Select item and scroll down / up |
| `h` / `l` | Previous / next column |
| `g` / `G` | Jump to top / bottom |
| `n` / `N` | Next / previous search match |

---

## 8. Sway (Legacy Linux WM)

Configured in `flake-modules/home-modules/sway.nix` (disabled on Niri hosts).

| Keybind | Action |
|---|---|
| `Super + Return` | Open WezTerm |
| `Super + Shift + Q` | Kill window |
| `Super + P` | Launch `bemenu-run` |
| `Super + H/J/K/L` (or Arrows) | Focus left / down / up / right |
| `Super + Shift + H/J/K/L` (or Arrows) | Move window left / down / up / right |
| `Super + 1..0` / `Super + Shift + 1..0` | Switch to / move to workspace `1`–`10` |
| `Super + B` / `V` / `S` / `W` / `E` | Split H / V / stacking / tabbed / toggle split |
| `Super + F` / `Super + Shift + Space` / `Super + Space` | Fullscreen / toggle floating / focus tiling↔floating |
| `Super + Tab` / `Super + A` | Next workspace on output / focus parent |
| `Super + Shift + -` / `Super + -` | Move to / show scratchpad |
| `Super + R` | Resize mode (`h/j/k/l` or Arrows ±10px; `Return`/`Esc` exits) |
| `Super + Shift + C` / `Super + Shift + E` | Reload Sway / Exit Sway |
