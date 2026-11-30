# HyprQuickFrame-Plus

My fork of HyprQuickFrame, a Quickshell screenshot tool for Hyprland. It adds multi-monitor capture, Google Lens, local OCR, and actions you can combine.

![License](https://img.shields.io/badge/License-MIT-blue.svg)
![Wayland](https://img.shields.io/badge/Wayland-Native-green.svg)
![Quickshell](https://img.shields.io/badge/Built%20With-Quickshell-cba6f7.svg)
![Hyprland](https://img.shields.io/badge/Desktop-Hyprland-blue.svg)
![Nix](https://img.shields.io/badge/Nix-Flake-blue.svg)

## What this fork adds

- **Multi-monitor capture:** all monitors as one stitched image, or one image per monitor (`a` and `Shift+A`). Region drags can cross monitor edges.
- **Google Lens:** opens the screenshot in Lens in your browser. Nothing uploads by itself. You paste it yourself.
- **OCR:** copies the text from a screenshot. Maths comes out as LaTeX, code as code blocks. Runs on a local model (Ollama, `deepseek-ocr:3b` by default) or any OpenAI-compatible server.
- **Combinable actions:** Edit, Temp, Share, Lens and OCR can all be on at once.
- **Hover tips:** a name and key appear after 1 second over icon buttons. A description follows after 2 seconds.

The original HyprQuickFrame features still work: region and window capture, satty or gradia for editing, and KDE Connect sharing.

## Shortcuts

- `r`: region mode
- `w`: window mode
- `s`: full screen (one monitor)
- `a`: all monitors, combined into one image
- `Shift+a`: all monitors, one image per monitor
- `e`: toggle Edit
- `t`: toggle Temp
- `k`: toggle KDE Share
- `l`: toggle Google Lens
- `o`: toggle OCR
- `Esc` / `q`: quit

Every option is also on the bar at the bottom. An active action shows as a coloured pill. Click the pill to turn it off.

In region mode, a drag can start on one monitor and end on another. Parts of the rectangle that no monitor covers come out empty.

## How a capture runs

Every capture goes through the same steps:

1. **Capture** into a private temp directory (`mktemp -d` under `$XDG_RUNTIME_DIR`, or `/tmp` if that is unset). It is deleted on exit.
2. **Edit** (optional) in satty. Copy or press Enter to keep the result, or `Ctrl+S` to save. Closing satty without either drops that image.
3. **Clipboard:** the image is copied.
4. **Save** to `~/Pictures/Screenshots`, unless Temp is on.
5. **Share** to your phone over KDE Connect. If no device answers, the notification says so.
6. **Lens** opens your browser with the image on the clipboard. Press `Ctrl+V` on the Lens page.
7. **OCR** replaces the clipboard image with the text and shows a preview. It runs last, so Share still gets the image. If Lens is also on, the text replaces the image only after you paste, or after 60 seconds.
8. One notification lists what happened.

With Share, Lens or OCR on, a plain click in region mode does nothing. A stray click can't send the whole screen.

`Shift+a` captures all monitors at the same instant, then opens each one in the editor in turn. Clipboard, Lens and OCR use the focused monitor's image. Share sends every monitor's image.

gradia is used only for Edit on its own (or with `Shift+a`). It starts detached, so the app can't wait for its result. If Temp, Share, Lens or OCR is also on, Edit uses satty.

### Privacy

- **Lens** uploads nothing itself. The image goes to Google only when you paste it on the Lens page. Lens ties results to the browser session that uploaded the image, so a link from another uploader just gives "Expired visual search".
- **OCR** sends the screenshot only to the endpoint you set. The default is Ollama on `localhost`, so nothing leaves the machine.
- **Temp** keeps nothing in `~/Pictures`. Lens and OCR still work with Temp. The image stays in the temp directory until they finish.

## Requirements

1. [Quickshell](https://github.com/outfoxxed/quickshell) (or `noctalia-qs` on Fedora)
2. `grim`
3. `imagemagick`
4. `wl-clipboard`
5. `libnotify`
6. `satty` or `gradia` (optional, for Edit)
7. `kdeconnect` (optional, for Share)
8. `xdg-utils` (optional, for Lens)
9. `python3` and a vision model (optional, for OCR). For the default, install [Ollama](https://ollama.com) 0.13 or newer, then run `ollama pull deepseek-ocr:3b`.

## Installation

### Arch Linux

```bash
sudo pacman -S grim imagemagick wl-clipboard libnotify satty
```

### Fedora

```bash
sudo dnf install grim ImageMagick wl-clipboard libnotify satty
```

### Manual

```bash
git clone https://github.com/gravesxe/hyprquickframe-plus ~/.config/quickshell/HyprQuickFrame
quickshell -c HyprQuickFrame -n      # Fedora: noctalia-qs -c HyprQuickFrame -n
```

### Nix

The repo has a `flake.nix`. It wraps Quickshell and all runtime tools.

Run it directly:

```bash
nix run github:gravesxe/hyprquickframe-plus
```

Or add it as a flake input:

```nix
inputs.hyprquickframe.url = "github:gravesxe/hyprquickframe-plus";
```

Then add `inputs.hyprquickframe.packages.${pkgs.system}.default` to your packages.

## Hyprland keybinds

Add these to `hyprland.lua`:

```lua
-- Opens HyprQuickFrame. Choose Edit, Save or Copy on the fly
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd("quickshell -c HyprQuickFrame -n"))

-- Pre-selects window mode (options: region, window)
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd("env HQF_MODE=window quickshell -c HyprQuickFrame -n"))

-- Pre-selects Temp (clipboard only)
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("env HQF_ACTION=temp quickshell -c HyprQuickFrame -n"))

-- Edit in satty, copy, keep nothing on disk
hl.bind(mainMod .. " + SHIFT + E", hl.dsp.exec_cmd("env HQF_ACTION=edit,temp quickshell -c HyprQuickFrame -n"))
```

Or in `hyprland.conf`:

```ini
bind = SUPER SHIFT, S, exec, quickshell -c HyprQuickFrame -n
bind = SUPER SHIFT, W, exec, env HQF_MODE=window quickshell -c HyprQuickFrame -n
bind = SUPER SHIFT, C, exec, env HQF_ACTION=temp quickshell -c HyprQuickFrame -n
bind = SUPER SHIFT, E, exec, env HQF_ACTION=edit,temp quickshell -c HyprQuickFrame -n
```

`HQF_ACTION` takes any mix of `edit`, `temp`, `share`, `lens` and `ocr`, split by commas, `+` or spaces. Example: `HQF_ACTION=temp,ocr` copies text and saves nothing.

## Configuration

Copy the default `theme.toml` to `~/.config/hyprquickframe/theme.toml` to change it. Changes apply straight away.

The app looks for `theme.toml` in this order:

1. `~/.config/hyprquickframe/theme.toml` (recommended)
2. `~/.config/quickshell/HyprQuickFrame/theme.toml`
3. The install directory

```toml
# Turn animations on or off
animations = true
# Edit tool for the Edit action: "satty" or "gradia"
annotationTool = "satty"
```

### OCR

```toml
[ocr]
# "ollama", or "openai" for any OpenAI-compatible server (llama.cpp, LM Studio, vLLM, OpenRouter...)
provider = "ollama"
# Empty = http://localhost:11434 (ollama) or http://localhost:8080/v1 (openai)
endpoint = ""
model = "deepseek-ocr:3b"
# "auto" picks a prompt that suits the model
prompt = "auto"
# openai only: NAME of the env var that holds the API key
apiKeyEnv = ""
timeout = 120
```

Models:

- **`deepseek-ocr:3b`** (default): small, fast, good at LaTeX. It only follows its own fixed prompts, so code comes out as plain lines and it sometimes adds headings that aren't there.
- **A general vision model** such as `qwen2.5vl` or `gemma3`: with `prompt = "auto"` it asks for plain text only, code in fenced blocks, maths as LaTeX and tables as Markdown. Slower and heavier, but the formatting is better.

Output is cleaned on every model. Maths becomes `$...$` / `$$...$$`, an outer code fence is stripped, and runaway repeated lines are cut. To test a model without opening the overlay:

```bash
HQF_OCR_MODEL=qwen2.5vl:7b python3 scripts/ocr.py some-image.png
```

### Environment variables

- `HQF_MODE`: start in a mode (`region`, `window`, `screen`, `allCombined`, `allSeparate`)
- `HQF_ACTION`: pre-set actions (see above)
- `HQF_OCR_PROVIDER`, `HQF_OCR_MODEL`, `HQF_OCR_ENDPOINT`, `HQF_OCR_PROMPT`, `HQF_OCR_API_KEY_ENV`, `HQF_OCR_TIMEOUT`: override the `[ocr]` settings in `theme.toml`
- `QS_DISABLE_DMABUF=1`: fixes a blank overlay on Nvidia Vulkan (see Troubleshooting)

## Noctalia theme sync

The overlay can follow your wallpaper colours through [Noctalia](https://github.com/Ronin-CK/Noctalia).

1. Make the sync script executable:
    ```bash
    chmod +x /path/to/HyprQuickFrame/scripts/sync_theme.py
    ```
2. Add it to the `wallpaperChange` hook in `~/.config/noctalia/settings.json`:
    ```json
    "hooks": {
        "enabled": true,
        "wallpaperChange": "python3 /path/to/HyprQuickFrame/scripts/sync_theme.py"
    }
    ```
3. Optional: to let the toggle buttons follow the theme, delete or comment out the `background` key under `[toggle]` in `theme.toml`.

## Troubleshooting

### Grey or blank overlay on Nvidia

This happens with the Vulkan renderer (`WLR_RENDERER=vulkan`, `QSG_RHI_BACKEND=vulkan`). It is a DMABUF modifier problem in Quickshell on Nvidia. Launch with `QS_DISABLE_DMABUF=1`:

```lua
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd("env QS_DISABLE_DMABUF=1 quickshell -c HyprQuickFrame -n"))
```

```ini
bind = SUPER SHIFT, S, exec, env QS_DISABLE_DMABUF=1 quickshell -c HyprQuickFrame -n
```

## License and credits

MIT License. See [LICENSE](LICENSE).

- **HyprQuickshot** © 2025 JamDon2: the original project this grew from.
- **HyprQuickFrame** © 2026 Chandra Kant (Ronin-CK): the base this fork builds on, including the Quickshell UI and editor mode.
- **HyprQuickFrame+ additions** © 2026 gravesxe: multi-monitor capture, Lens, OCR, combinable actions and hover tips.
