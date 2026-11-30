# HyprQuickFrame-Plus

An enhanced fork of HyprQuickFrame with multi-monitor support, Google Lens integration, OCR, and combo actions.
Built with Quickshell. The overlay uses shader-based dimming, bouncy animations, and window snapping.

![License](https://img.shields.io/badge/License-MIT-blue.svg)
![Wayland](https://img.shields.io/badge/Wayland-Native-green.svg)
![Quickshell](https://img.shields.io/badge/Built%20With-Quickshell-cba6f7.svg)
![Hyprland](https://img.shields.io/badge/Desktop-Hyprland-blue.svg)
![Nix](https://img.shields.io/badge/Nix-Flake-blue.svg)

## Features

- **Capture:** Region (drag to select, even across monitors), Window (hover to select), one monitor, or all monitors (one combined image, or one image per monitor).
- **Actions that combine freely:** Edit, Temp (clipboard only, nothing kept on disk), Share, Google Lens and OCR. Turn on any mix from the bar or with keys.
- **KDE Connect:** Push screenshots directly to your phone.
- **Editor Support:** Integrates with `satty` or `gradia` for immediate post-capture annotation.
- **Google Lens:** Search a screenshot in your browser.
- **OCR:** Copy the text in a screenshot, with maths as LaTeX and code as code blocks, using a local model (Ollama `deepseek-ocr:3b` by default) or any OpenAI-compatible server.

## About this fork

**HyprQuickFrame+** extends the original HyprQuickFrame with:

- **Multi-Monitor Capture:** Capture all monitors combined into one image, or one image per monitor. Regions can be dragged across monitor boundaries.
- **Google Lens:** Search screenshots directly using Google Lens without uploading automatically. Privacy-first: images stay local until you explicitly paste them.
- **OCR (Optical Character Recognition):** Extract text from screenshots with math as LaTeX, code as code blocks. Uses local models (Ollama default) or OpenAI-compatible servers.
- **Combinable Actions:** Mix Edit, Temp, Share, Lens, and OCR freely. Each combination behaves as its parts do.
- **Hover Tips:** Material You-style tooltips appear over unnamed buttons after 1 second (name + key) and expand after 2 seconds (description).

All new actions are keyboard-driven and can be pre-selected via environment variables.

## Demo

<details>
<summary>Click to watch the demo</summary>
<video src="https://github.com/user-attachments/assets/1c15ba34-3571-4f62-8dc2-4d1997ce41e2" controls="controls"> </video>
<video src="https://github.com/user-attachments/assets/904066a7-3a67-4795-8353-0461219386a7" controls="controls"> </video>
</details>

## Shortcuts

<<<<<<< HEAD
* `r`: Region Mode
* `w`: Window Mode
* `s`: Full Screen Capture
* `a`: All monitors, combined into one image
* `shift + a`: All monitors, one image per monitor
* `e`: Toggle Edit Mode
* `t`: Toggle Temp Mode
* `k`: Toggle KDE Share
* `l`: Toggle Google Lens
* `o`: Toggle OCR (extract text)
* `esc/q`: Quit
=======
- `r`: Region Mode
- `w`: Window Mode
- `s`: Full Screen Capture
- `a`: All monitors, combined into one image
- `Shift+A`: All monitors, one image per monitor
- `e`: Toggle Edit Mode
- `t`: Toggle Temp Mode
- `k`: Toggle KDE Share
- `l`: Toggle Google Lens
- `o`: Toggle OCR (extract text)
- `Esc,q`: Quit
>>>>>>> 42cd627 (readme humanisation)

Every option is also in the bar at the bottom of the screen. A turned-on action pops out of the bar as a coloured pill; click the pill to turn it off. Hover a named tab to see its key. Hover an icon-only button or pill: after 1 second its name and key appear above it, and after 2 seconds the tooltip grows to explain what it does.

In region mode you can start a drag on one monitor and end it on another. The screenshot covers the whole rectangle. Parts of the rectangle that no monitor covers (for example beside a vertical monitor) come out empty.

Edit, Temp, Share, Lens and OCR combine freely. Every capture runs through the same steps:

1. **Capture** into a private throwaway directory (`mktemp -d` under `$XDG_RUNTIME_DIR`, or `/tmp` if that is unset). It is deleted when HyprQuickFrame exits.
2. **Edit** (optional) in `satty`. Press `Enter` or use the copy button to copy, or `Ctrl+S` to save. Either one counts as the result. If you close satty without copying or saving, that image is dropped and nothing below happens for it.
3. **Clipboard**: the image is copied.
4. **Save** to `~/Pictures/Screenshots`, unless Temp is on. The post-save hook runs only when a file was actually written.
5. **Share** to your phone with KDE Connect. If no device is reachable, the notification says so.
6. **Google Lens** opens in your browser with the image on the clipboard. Press `Ctrl+V` on the Lens page to search. (With OCR also on, the OCR text replaces the image on the clipboard only after you have pasted, or after 60 seconds.)
7. **OCR**: the text in the image replaces the image on the clipboard, and a notification shows a preview. It runs last, so Share still sends the image.
8. One notification lists what actually happened (saved, copied, shared, Lens).

With Share, Lens or OCR on, a click without a drag in region mode is ignored, so a stray click can't send your whole screen. Otherwise, a click captures the monitor under the pointer.

`Shift+A` captures every monitor at the same moment, then opens each one in the editor in turn. With Temp on, the images stay in the throwaway directory. Clipboard, Lens and OCR get the focused monitor's image. Share sends every monitor's image.

`annotationTool = "gradia"` is used only for Edit on its own, or Edit with `Shift+A`. gradia is started detached, so HyprQuickFrame can't wait for its result. With Temp, Share, Lens or OCR also on, Edit uses `satty`.

### Privacy

- **Lens** uploads nothing by itself. It opens `lens.google.com` in your browser, and the image goes to Google only when you paste it there. It isn't uploaded automatically because Lens ties results to the browser session that uploaded the image, so a link from any other uploader only shows "Expired visual search".
- **OCR** sends the screenshot only to the model endpoint you configure. The default is Ollama on `localhost`, so nothing leaves your machine.
- **Temp** keeps nothing in `~/Pictures`. Lens and OCR still work with Temp; the image lives in the throwaway directory until they finish.

## Requirements

1. **[Quickshell](https://github.com/outfoxxed/quickshell)** (or `noctalia-qs` on Fedora)
2. `grim` (Screen capture)
3. `imagemagick` (Image processing)
4. `wl-clipboard` (Clipboard support)
5. `satty` or `gradia` (Optional: for Editor Mode)
6. `kdeconnect` (Optional: for Share Mode)
7. `libnotify` (For notifications)
8. `xdg-utils` (Optional: for Google Lens)
9. `python3` and a vision model (Optional: for OCR). For the default, install [Ollama](https://ollama.com) 0.13 or newer and run `ollama pull deepseek-ocr:3b`.

## Installation

### 1. Install system dependencies

**Arch Linux:**

```bash
sudo pacman -S grim imagemagick wl-clipboard libnotify satty # Add satty or gradia depending on preference
```

**Fedora:**

```bash
sudo dnf install grim ImageMagick wl-clipboard libnotify satty # Add satty or gradia depending on preference
```

### 2. Install Quickshell

**Arch Linux:**

```bash
yay -S quickshell-git
```

### 3. Install HyprQuickFrame

**AUR (Recommended):** Maintainer: [knownasnaffy](https://github.com/knownasnaffy)

```bash
yay -S hyprquickframe-git
```

**Manual:**

1. Clone Repository

```bash
git clone https://github.com/gravesxe/hyprquickframe-plus ~/.config/quickshell/HyprQuickFrame
```

2. Basic Test

```bash
# On Arch Linux:
quickshell -c HyprQuickFrame -n

# On Fedora:
noctalia-qs -c HyprQuickFrame -n
```

## Nix installation

This project includes a `flake.nix` for easy installation.

**Run directly:**

```bash
nix run github:gravesxe/hyprquickframe-plus
```

**Install in configuration:**
Add to your inputs:

```nix
inputs.HyprQuickFrame.url = "github:Ronin-CK/HyprQuickFrame";
inputs.HyprQuickFrame.inputs.nixpkgs.follows = "nixpkgs";
```

Then add to your packages:

```nix
environment.systemPackages = [ inputs.HyprQuickFrame.packages.${pkgs.system}.default ];
```

## Configuration (Hyprland)

Add the following keybinding to your `hyprland.lua`:

```ini
-- Opens HyprQuickFrame - Decided on-the-fly whether to Edit, Save, or Copy
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd("quickshell -c HyprQuickFrame -n"))

-- Pre-selects the "window" mode (options: region, window)
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd("env HQF_MODE=window quickshell -c HyprQuickFrame -n"))

-- Pre-selects the "temp" action (options: temp, edit, share) natively
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("env HQF_ACTION=temp quickshell -c HyprQuickFrame -n"))

-- Actions can be combined with commas: edit in satty, copy, keep nothing on disk
hl.bind(mainMod .. " + SHIFT + E", hl.dsp.exec_cmd("env HQF_ACTION=edit,temp quickshell -c HyprQuickFrame -n"))
```

Or, if you are using the older `hyprland.conf` file:

```ini
# Opens HyprQuickFrame - Decided on-the-fly whether to Edit, Save, or Copy
bind = SUPER SHIFT, S, exec, quickshell -c HyprQuickFrame -n

# Pre-selects the "window" mode (options: region, window)
bind = SUPER SHIFT, W, exec, env HQF_MODE=window quickshell -c HyprQuickFrame -n

# Pre-selects the "temp" action (options: temp, edit, share) natively
bind = SUPER SHIFT, C, exec, env HQF_ACTION=temp quickshell -c HyprQuickFrame -n

# Actions can be combined with commas: edit in satty, copy, keep nothing on disk
bind = SUPER SHIFT, E, exec, env HQF_ACTION=edit,temp quickshell -c HyprQuickFrame -n
```

`HQF_ACTION` accepts any combination of `edit`, `temp`, `share`, `lens` and `ocr`, separated by commas, `+` or spaces (for example `HQF_ACTION=edit,temp,share` or `HQF_ACTION=temp,ocr` to grab text without saving anything).

## Theme configuration

Copy the default `theme.toml` to `~/.config/hyprquickframe/theme.toml` to customize. Changes apply instantly!

The application checks for `theme.toml` in this order:

1. `~/.config/hyprquickframe/theme.toml` (Recommended)
2. `~/.config/quickshell/HyprQuickFrame/theme.toml`
3. `[Install Directory]/theme.toml`

### Global options

Configure animations and your preferred annotation tool inside `theme.toml`:

```toml
# Enable or disable animations (default: true)
animations = true
# Tool to use for the "edit" screenshot action (e.g., "satty" or "gradia")
annotationTool = "satty"
```

### OCR

The `[ocr]` section picks the model. It can use any vision model.

```toml
[ocr]
# "ollama" or "openai" (any OpenAI-compatible server: llama.cpp, LM Studio, vLLM, OpenRouter, ...)
provider = "ollama"
# Empty = http://localhost:11434 (ollama) or http://localhost:8080/v1 (openai)
endpoint = ""
model = "deepseek-ocr:3b"
# "auto" picks the right prompt for the model
prompt = "auto"
# openai only: the NAME of the env var that holds your API key
apiKeyEnv = ""
timeout = 120
```

How the models compare:

- **`deepseek-ocr:3b` (default):** small and fast, and reads maths into LaTeX well. It only understands its own fixed prompts, so it doesn't follow formatting rules: code comes out as plain lines, not code blocks, and it sometimes adds a heading that isn't there.
- **A general vision model** (for example `qwen2.5vl` or `gemma3`): with `prompt = "auto"` it gets a built-in prompt that asks for:
    - only the text, with no commentary;
    - monospaced text (code, terminal output) in fenced code blocks;
    - maths as LaTeX;
    - tables as Markdown.

    It is slower and needs more memory, but the formatting is better.

On every model, the output is cleaned up: maths is written as `$...$` / `$$...$$`, a wrapping code fence is removed, and repeated runaway lines are cut. You can test a model without opening the overlay:

```bash
HQF_OCR_MODEL=qwen2.5vl:7b python3 scripts/ocr.py some-image.png
```

## Noctalia Support

HyprQuickFrame can automatically sync its colors with your wallpaper using [Noctalia](https://github.com/Ronin-CK/Noctalia).

### Setup

1. Make the sync script executable:
    ```bash
    chmod +x /path/to/HyprQuickFrame/scripts/sync_theme.py
    ```
2. Add it to your Noctalia `wallpaperChange` hook in `~/.config/noctalia/settings.json`:
    ```json
    "hooks": {
        "enabled": true,
        "wallpaperChange": "python3 /path/to/HyprQuickFrame/scripts/sync_theme.py"
    }
    ```
3. **Dynamic Toggle Colors (Optional):** To allow toggle buttons to sync dynamically, delete or comment out the `background` key under the `[toggle]` section in your `theme.toml`.

## Troubleshooting

### Gray screen / blank overlay on Nvidia

If you are using an Nvidia GPU with the Vulkan renderer (e.g. `WLR_RENDERER=vulkan` and `QSG_RHI_BACKEND=vulkan`) and the preview overlay displays as a completely gray or blank screen, this is a known issue with Quickshell's DMABUF modifier support on Nvidia.

To fix this, you must launch HyprQuickFrame with the `QS_DISABLE_DMABUF=1` environment variable.

You can modify your `hyprland.lua` bindings to include this variable:

```ini
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd("env QS_DISABLE_DMABUF=1 quickshell -c HyprQuickFrame -n"))
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd("env QS_DISABLE_DMABUF=1 HQF_MODE=window quickshell -c HyprQuickFrame -n"))
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("env QS_DISABLE_DMABUF=1 HQF_ACTION=temp quickshell -c HyprQuickFrame -n"))
```

Or, if you are using the older `hyprland.conf` file, include the following variables:

```ini
bind = SUPER SHIFT, S, exec, env QS_DISABLE_DMABUF=1 quickshell -c HyprQuickFrame -n
bind = SUPER SHIFT, W, exec, env QS_DISABLE_DMABUF=1 HQF_MODE=window quickshell -c HyprQuickFrame -n
bind = SUPER SHIFT, C, exec, env QS_DISABLE_DMABUF=1 HQF_ACTION=temp quickshell -c HyprQuickFrame -n
```

## License and attribution

This project is licensed under the **MIT License**.

- **Original Work:** [HyprQuickshot](https://github.com/JamDon2/hyprquickshot) © 2025 JamDon2.
- **Base Enhancements:** © 2026 Chandra Kant (Ronin-CK).
- **HyprQuickFrame+ Enhancements:** © 2026 gravesxe.

HyprQuickFrame began as a fork of HyprQuickshot. It was extended with a custom Quickshell UI and editor mode by Ronin-CK. HyprQuickFrame+ builds on that work with multi-monitor capture across monitors, cross-monitor region selection, Google Lens integration, local OCR, combinable actions, and Material You-style hover tips.
