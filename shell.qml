/*
 * Copyright (c) 2026 Ronin-CK
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "components"

Scope {
    id: root

    property var hyprlandMonitor: Hyprland.focusedMonitor
    property string activeScreenName: hyprlandMonitor ? hyprlandMonitor.name : (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "")
    property string mode: ["region", "window"].indexOf(Quickshell.env("HQF_MODE")) !== -1 ? Quickshell.env("HQF_MODE") : "region"
    property var modes: ["lens", "edit", "region", "window", "temp", "share", "ocr"]
    // One-shot capture buttons shown in the ControlBar (after "window").
    property var actions: ["screen", "allCombined", "allSeparate"]
    // HQF_ACTION accepts one action or several separated by commas, "+" or
    // spaces, e.g. HQF_ACTION=edit,temp or HQF_ACTION="edit temp share".
    readonly property var envActions: String(Quickshell.env("HQF_ACTION") || "").toLowerCase().split(/[\s,+]+/).filter((a) => a.length > 0)
    property bool tempActive: envActions.indexOf("temp") !== -1
    property bool editActive: envActions.indexOf("edit") !== -1
    property bool shareActive: envActions.indexOf("share") !== -1
    property bool lensActive: envActions.indexOf("lens") !== -1
    property bool ocrActive: envActions.indexOf("ocr") !== -1
    property int connectivityStatus: 0
    property string lastSavedPath: ""
    property string lastTimestamp: ""
    // Mirrors ControlBar.targetMenuWidth: 100px per expanded tab, 44px per action + 20px divider.
    readonly property real targetMenuWidth: (modes.length - (editActive ? 1 : 0) - (tempActive ? 1 : 0) - (shareActive ? 1 : 0) - (lensActive ? 1 : 0) - (ocrActive ? 1 : 0)) * 100 +(actions.length > 0 ? actions.length * 44 + 20 : 0) + 8
    property var theme: themeObj
    property bool capturing: false
    property bool overlaysVisible: true

    function parseTOML(text) {
        let result = {
        };
        let section = "";
        const lines = text.split(/\r?\n/);
        for (let i = 0; i < lines.length; i++) {
            let line = lines[i].trim();
            if (!line || line.startsWith("#"))
                continue;

            const secMatch = line.match(/^\[(\w+)\]$/);
            if (secMatch) {
                section = secMatch[1];
                continue;
            }
            const quotedMatch = line.match(/^(\w+)\s*=\s*"([^"]*)"/);
            if (quotedMatch) {
                const rawKey = quotedMatch[1];
                const key = section ? section + rawKey.charAt(0).toUpperCase() + rawKey.slice(1) : rawKey;
                result[key] = quotedMatch[2];
                continue;
            }
            const unquotedMatch = line.match(/^(\w+)\s*=\s*([^\s#]+)/);
            if (unquotedMatch) {
                const rawKey = unquotedMatch[1];
                const key = section ? section + rawKey.charAt(0).toUpperCase() + rawKey.slice(1) : rawKey;
                let val = unquotedMatch[2];
                if (val === "true") {
                    val = true;
                } else if (val === "false") {
                    val = false;
                } else {
                    const num = parseFloat(val);
                    if (!isNaN(num))
                        val = num;

                }
                result[key] = val;
                continue;
            }
        }
        return result;
    }

    function shellEscape(s) {
        return "'" + s.replace(/'/g, "'\\''") + "'";
    }

    function allScreensRect() {
        const screens = Quickshell.screens;
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i];
            minX = Math.min(minX, s.x);
            minY = Math.min(minY, s.y);
            maxX = Math.max(maxX, s.x + s.width);
            maxY = Math.max(maxY, s.y + s.height);
        }
        return { x: minX, y: minY, width: maxX - minX, height: maxY - minY };
    }

    function grimGeometry(x, y, width, height, screenName) {
        // "*": x/y are already global layout coordinates (e.g. a selection
        // spanning several monitors), so no monitor offset is added.
        if (screenName === "*")
            return `${Math.round(x)},${Math.round(y)} ${Math.round(width)}x${Math.round(height)}`;

        let target = null;
        for (const m of Hyprland.monitors.values) {
            if (m.name === screenName) { target = m; break; }
        }
        if (!target) target = hyprlandMonitor;
        const mx = target.lastIpcObject.x;
        const my = target.lastIpcObject.y;
        return `${Math.round(x + mx)},${Math.round(y + my)} ${Math.round(width)}x${Math.round(height)}`;
    }

    function runPostSaveHook() {
        const hook = theme.postSaveHook;
        if (!hook || !root.lastSavedPath)
            return ;

        const filePath = root.lastSavedPath;
        const fileName = filePath.substring(filePath.lastIndexOf('/') + 1);
        const dirPath = filePath.substring(0, filePath.lastIndexOf('/'));
        let cmd = hook;
        cmd = cmd.replace(/%f/g, shellEscape(filePath));
        cmd = cmd.replace(/%n/g, shellEscape(fileName));
        cmd = cmd.replace(/%d/g, shellEscape(dirPath));
        cmd = cmd.replace(/%t/g, shellEscape(root.lastTimestamp));
        Quickshell.execDetached(["sh", "-c", cmd]);
    }

    function screenshotsDir() {
        const picturesBase = Quickshell.env("XDG_PICTURES_DIR") || (Quickshell.env("HOME") + "/Pictures");
        return picturesBase + "/Screenshots";
    }

    // gradia is launched detached (and may be a single-instance flatpak that
    // hands off to a running copy and returns at once), so nothing can wait
    // for its result. It is only used when no later step needs the edited
    // image: with temp, share, lens or ocr on, edit falls back to satty.
    function useGradia() {
        return root.editActive && theme.annotationTool === "gradia" && !root.tempActive && !root.shareActive && !root.lensActive && !root.ocrActive;
    }

    // The one capture pipeline, used by every capture source.
    // images: [{ grim, dest, focused }]
    //   grim:    grim source arguments, already shell-escaped ("-g '...'", "-o '...'")
    //   dest:    target file in ~/Pictures/Screenshots (ignored with temp)
    //   focused: the image that goes to the clipboard, Lens and OCR
    // Steps, per produced image:
    //   1 capture  into the scratch dir as "$hqf_dir/<i>.png" (every image first: one frozen moment)
    //   2 edit     satty, one image at a time; keeps what the user saved or copied, Escape drops the image
    //   3 copy     focused image to the clipboard
    //   4 save     copy to ~/Pictures/Screenshots, unless temp
    //   5 share    KDE Connect
    //   6 lens     focused image only
    //   7 ocr      focused image only (replaces the clipboard image with text)
    //   8 notify   one notification listing what actually happened
    // A step that finds no image does nothing. Steps are separate statements
    // (never chained with &&), so a failing step never skips the later ones.
    function buildPipeline(images, dir) {
        const gradia = useGradia();
        const multi = images.length > 1;
        let focus = 0;
        for (let i = 0; i < images.length; i++) {
            if (images[i].focused) {
                focus = i;
                break;
            }
        }
        const s = [root.ocrFn + root.lensFn + root.pipelineFns + root.scratchDirCmd, `hqf_focus=${focus}; hqf_pics=${shellEscape(dir)}; hqf_lens_hold=${root.lensActive && root.ocrActive ? 1 : ""}`];
        for (let i = 0; i < images.length; i++)
            s.push(`hqf_capture ${i} ${images[i].grim}`);
        s.push(`[ "$hqf_ncap" -gt 0 ] || exit 1`);
        if (root.editActive && !gradia) {
            for (let i = 0; i < images.length; i++)
                s.push(`hqf_edit ${i}`);
        }
        // gradia alone keeps its old behaviour: a single capture is not copied
        if (!gradia || multi)
            s.push(`hqf_copy ${focus}`);
        if (!root.tempActive) {
            for (let i = 0; i < images.length; i++)
                s.push(`hqf_save ${i} ${shellEscape(images[i].dest)}`);
        }
        if (root.shareActive) {
            for (let i = 0; i < images.length; i++)
                s.push(`hqf_share ${i}`);
            s.push("hqf_share_clipboard");
        }
        if (root.lensActive)
            s.push(`hqf_lens_image ${focus}`);
        if (root.ocrActive)
            s.push(`if hqf_has ${focus}; then hqf_ocr "$(hqf_path ${focus})"; fi`);
        if (gradia) {
            // gradia edits the saved file itself; no notification (old behaviour)
            for (let i = 0; i < images.length; i++) {
                const e = shellEscape(images[i].dest);
                if (multi)
                    s.push(`if [ -f ${e} ]; then gradia ${e} || flatpak run be.alexandervanhee.gradia ${e}; fi`);
                else
                    s.push(`if [ -f ${e} ]; then hyprctl dispatch exec -- "gradia ${e} || flatpak run be.alexandervanhee.gradia ${e}"; fi`);
            }
        } else {
            s.push("hqf_notify");
        }
        s.push("hqf_linger");
        s.push("exit 0");
        return s.join("\n");
    }

    function saveScreenshot(x, y, width, height, screenName) {
        if (root.capturing)
            return ;

        const dir = screenshotsDir();
        const timestamp = Qt.formatDateTime(new Date(), "yyyy-MM-dd_hh-mm-ss");
        const dest = `${dir}/screenshot-${timestamp}.png`;
        root.lastTimestamp = timestamp;
        root.lastSavedPath = root.tempActive ? "" : dest;
        runCapture(buildPipeline([{
            "grim": "-g " + shellEscape(grimGeometry(x, y, width, height, screenName)),
            "dest": dest,
            "focused": true
        }], dir));
    }

    function runCapture(cmd) {
        root._pendingCmd = cmd;
        root.capturing = true;
        captureDelayTimer.start();

        // Anything that may take a while: don't leave the frozen overlay up
        // meanwhile. grim has run by then (it starts at 100ms, this is 300ms).
        if (root.editActive || root.shareActive || root.lensActive || root.ocrActive)
            hideOverlaysTimer.start();
    }

    function captureAllCombined() {
        const r = allScreensRect();
        saveScreenshot(r.x, r.y, r.width, r.height, "*");
    }

    // One image per monitor, all captured before any editing starts. Edit
    // opens them one by one. With temp they stay in the scratch dir (shared
    // one by one); the clipboard, Lens and OCR get the focused monitor.
    function captureAllSeparate() {
        if (root.capturing)
            return ;

        const dir = screenshotsDir();
        const timestamp = Qt.formatDateTime(new Date(), "yyyy-MM-dd_hh-mm-ss");
        const screens = Quickshell.screens;
        const images = [];
        let focusedIndex = 0;
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i];
            if (s.name === root.activeScreenName)
                focusedIndex = i;

            // -o grabs the whole output at its own scale
            images.push({
                "grim": "-o " + shellEscape(s.name),
                "dest": `${dir}/screenshot-${timestamp}-${s.name}.png`,
                "focused": false
            });
        }
        if (images.length === 0)
            return ;

        images[focusedIndex].focused = true;
        root.lastTimestamp = timestamp;
        root.lastSavedPath = root.tempActive ? "" : images[focusedIndex].dest;
        runCapture(buildPipeline(images, dir));
    }

    // Private 0700 dir on tmpfs ($XDG_RUNTIME_DIR), removed when the script ends.
    readonly property string scratchDirCmd: "hqf_dir=$(mktemp -d \"${XDG_RUNTIME_DIR:-/tmp}/hyprquickframe.XXXXXX\") || exit 1; "
        + "trap 'rm -rf \"$hqf_dir\"' EXIT; trap 'exit 130' HUP INT TERM; "

    // hqf_lens FILE: put the image on the clipboard, open Google Lens in the
    // browser and ask the user to paste it (Ctrl+V).
    // Why not upload it ourselves: Lens ties the results to the session
    // cookie (NID) of whoever uploaded, so a results link from curl shows
    // "Expired visual search" in the user's browser. A local page that POSTs
    // the image doesn't work either: Google's consent cookie is SameSite=Lax,
    // so it isn't sent on that POST and EU/UK users land on the consent wall.
    // Pasting into the page uses the browser's own session, so it always works.
    // With OCR also on (hqf_lens_hold=1) the image is offered for one paste
    // only, and hqf_lens_wait lets OCR put its text on the clipboard after it.
    readonly property string lensFn: "hqf_lens_pid=; "
        + "hqf_lens() { "
        + "if [ -n \"$hqf_lens_hold\" ]; then "
        + "wl-copy --foreground --paste-once --type image/png < \"$1\" & hqf_lens_pid=$!; "
        + "else wl-copy --type image/png < \"$1\" || return 1; fi; "
        + "setsid -f xdg-open 'https://lens.google.com/' >/dev/null 2>&1 || return 1; "
        + "notify-send -a HyprQuickFrame -t 10000 'Google Lens' 'Press Ctrl+V in the Lens page to search your screenshot'; }; "
        // Wait (max 60s) until the Lens paste has happened
        + "hqf_lens_wait() { [ -n \"$hqf_lens_pid\" ] || return 0; hqf_n=0; "
        + "while kill -0 \"$hqf_lens_pid\" 2>/dev/null && [ $hqf_n -lt 120 ]; do sleep 0.5; hqf_n=$((hqf_n + 1)); done; "
        + "kill \"$hqf_lens_pid\" 2>/dev/null; hqf_lens_pid=; }; "

    // hqf_ocr FILE: OCR with a vision model (scripts/ocr.py, config from theme [ocr]),
    // put the text on the clipboard (replaces the image), notify with a preview.
    readonly property string ocrScript: decodeURIComponent(Qt.resolvedUrl("scripts/ocr.py").toString().replace(/^file:\/\//, ""))
    readonly property string ocrFn: "hqf_ocr() { "
        + "notify-send -a HyprQuickFrame -t 4000 'Extracting text…' " + shellEscape("OCR with " + (theme.ocrModel || "deepseek-ocr:3b")) + "; "
        + "hqf_o=$(HQF_OCR_PROVIDER=" + shellEscape(theme.ocrProvider) + " HQF_OCR_ENDPOINT=" + shellEscape(theme.ocrEndpoint)
        + " HQF_OCR_MODEL=" + shellEscape(theme.ocrModel) + " HQF_OCR_PROMPT=" + shellEscape(theme.ocrPrompt)
        + " HQF_OCR_API_KEY_ENV=" + shellEscape(theme.ocrApiKeyEnv) + " HQF_OCR_TIMEOUT=" + shellEscape(theme.ocrTimeout)
        + " python3 " + shellEscape(root.ocrScript) + " \"$1\" 2>&1); hqf_rc=$?; "
        + "if [ $hqf_rc -ne 0 ]; then notify-send -u critical -a HyprQuickFrame 'OCR failed' \"$hqf_o\"; "
        + "elif [ -z \"$hqf_o\" ]; then notify-send -a HyprQuickFrame 'No text found' 'Nothing was copied'; "
        + "else hqf_lens_wait; printf '%s' \"$hqf_o\" | wl-copy --type text/plain && hqf_ocr_ok=1; "
        + "notify-send -a HyprQuickFrame 'Text copied' \"$(printf '%s' \"$hqf_o\" | head -c 240)\"; fi; }; "

    // Pipeline steps (see buildPipeline). Each takes an image index; the
    // image is "$hqf_dir/<i>.png" and "$hqf_dir/<i>.out" holds where it was
    // saved. Results are collected in hqf_* variables for hqf_notify.
    // hqf_share shares the saved file when there is one; with temp it shares
    // from the scratch dir, and kdeconnectd reads the file asynchronously, so
    // hqf_linger waits a moment before the EXIT trap deletes the dir.
    readonly property string pipelineFns: `
hqf_ncap=0; hqf_nsaved=0; hqf_nshared=0; hqf_copied=; hqf_save_err=; hqf_dev=
hqf_share_nodev=; hqf_share_err=; hqf_shared_tmp=; hqf_lensed=; hqf_lens_err=
hqf_has() { [ -s "$hqf_dir/$1.png" ]; }
hqf_path() { if [ -s "$hqf_dir/$1.out" ]; then cat "$hqf_dir/$1.out"; else printf '%s' "$hqf_dir/$1.png"; fi; }
hqf_capture() {
    hqf_i=$1; shift
    if timeout 5 grim -l 1 "$@" "$hqf_dir/$hqf_i.png"; then hqf_ncap=$((hqf_ncap + 1)); else rm -f "$hqf_dir/$hqf_i.png"; return 1; fi
}
hqf_edit() {
    hqf_has "$1" || return 0
    hqf_f="$hqf_dir/$1.png"; hqf_s="$hqf_dir/$1.saved.png"
    HQF_COPY="$hqf_dir/$1.copied.png"; export HQF_COPY
    satty --filename "$hqf_f" --output-filename "$hqf_s" --early-exit --init-tool brush \\
        --actions-on-enter save-to-clipboard --copy-command 'tee "$HQF_COPY" | wl-copy --type image/png'
    if [ -s "$hqf_s" ] && { [ ! -s "$HQF_COPY" ] || [ "$hqf_s" -nt "$HQF_COPY" ]; }; then mv -f "$hqf_s" "$hqf_f"
    elif [ -s "$HQF_COPY" ]; then mv -f "$HQF_COPY" "$hqf_f"
    else rm -f "$hqf_f"; fi
    rm -f "$hqf_s" "$HQF_COPY"
}
hqf_copy() {
    hqf_has "$1" || return 0
    if wl-copy --type image/png < "$hqf_dir/$1.png"; then hqf_copied=1; fi
}
hqf_save() {
    hqf_has "$1" || return 0
    if mkdir -p "$(dirname -- "$2")" && cp -f "$hqf_dir/$1.png" "$2"; then
        printf '%s' "$2" > "$hqf_dir/$1.out"; hqf_nsaved=$((hqf_nsaved + 1))
    else hqf_save_err=1; fi
}
hqf_share() {
    hqf_has "$1" || return 0
    if [ -z "$hqf_dev" ]; then
        hqf_dev=$(timeout 5 kdeconnect-cli -a --id-only 2>/dev/null | head -n 1)
        [ -n "$hqf_dev" ] || hqf_dev=none
    fi
    if [ "$hqf_dev" = none ]; then hqf_share_nodev=1; return 0; fi
    hqf_p=$(hqf_path "$1")
    if timeout 10 kdeconnect-cli -d "$hqf_dev" --share "$hqf_p" >/dev/null 2>&1; then
        hqf_nshared=$((hqf_nshared + 1))
        case "$hqf_p" in "$hqf_dir"/*) hqf_shared_tmp=1 ;; esac
    else hqf_share_err=1; fi
}
hqf_share_clipboard() {
    [ "$hqf_nshared" -gt 0 ] || return 0
    sleep 0.2; timeout 5 kdeconnect-cli -d "$hqf_dev" --send-clipboard >/dev/null 2>&1
}
hqf_lens_image() {
    hqf_has "$1" || return 0
    if hqf_lens "$hqf_dir/$1.png"; then hqf_lensed=1; else hqf_lens_err=1; fi
}
hqf_note() { if [ -n "$hqf_body" ]; then hqf_body="$hqf_body
$1"; else hqf_body=$1; fi; }
hqf_notify() {
    hqf_title=; hqf_body=
    if [ "$hqf_nsaved" -gt 1 ]; then hqf_title="$hqf_nsaved Screenshots Saved"; hqf_note "Saved to $hqf_pics"
    elif [ "$hqf_nsaved" -eq 1 ]; then hqf_title="Screenshot Saved"; hqf_note "Saved to $hqf_pics"; fi
    if [ -n "$hqf_save_err" ]; then hqf_note "Could not save to $hqf_pics"; fi
    # OCR already showed its own "Text copied" preview, and the image is no
    # longer on the clipboard, so say nothing about the clipboard here
    if [ -n "$hqf_ocr_ok" ]; then :
    elif [ -n "$hqf_copied" ]; then
        if [ "$hqf_ncap" -gt 1 ]; then hqf_note "Focused monitor copied to clipboard"; else hqf_note "Copied to clipboard"; fi
        [ -n "$hqf_title" ] || hqf_title="Screenshot Copied"
    fi
    if [ "$hqf_nshared" -gt 1 ]; then hqf_note "$hqf_nshared sent to phone"
    elif [ "$hqf_nshared" -eq 1 ]; then hqf_note "Sent to phone"; fi
    if [ -n "$hqf_share_nodev" ]; then hqf_note "Not shared: no reachable KDE Connect device"; fi
    if [ -n "$hqf_share_err" ]; then hqf_note "Sharing to phone failed"; fi
    if [ -n "$hqf_lensed" ]; then hqf_note "Google Lens opened: press Ctrl+V there"; fi
    if [ -n "$hqf_lens_err" ]; then hqf_note "Could not open Google Lens"; fi
    [ -n "$hqf_body" ] || return 0
    [ -n "$hqf_title" ] || hqf_title="Screenshot"
    if [ -s "$hqf_dir/$hqf_focus.out" ]; then
        hqf_p=$(cat "$hqf_dir/$hqf_focus.out")
        notify-send -a HyprQuickFrame -i "$hqf_p" -h "string:image-path:$hqf_p" "$hqf_title" "$hqf_body"
    else notify-send -a HyprQuickFrame "$hqf_title" "$hqf_body"; fi
}
hqf_linger() { if [ -n "$hqf_shared_tmp" ]; then sleep 3; fi; }
`

    property string _pendingCmd: ""

    Timer {
        id: captureDelayTimer
        interval: 100
        repeat: false
        onTriggered: {
            screenshotProcess.command = ["sh", "-c", root._pendingCmd];
            screenshotProcess.running = true;
        }
    }

    Timer {
        id: hideOverlaysTimer
        interval: 300
        repeat: false
        onTriggered: root.overlaysVisible = false
    }

    Component.onCompleted: {
        connectivityProcess.running = true;
        readyWatchdog.start();
    }

    Timer {
        id: readyWatchdog
        interval: 4000
        repeat: false
        onTriggered: {
            for (const w of overlayVariants.instances) {
                if (w && w.isReady) return;
            }
            console.error("HyprQuickFrame: screencopy never produced a frame; exiting.");
            Qt.quit();
        }
    }

    Theme {
        id: themeObj
    }

    // Region selection shared by all monitors, in global layout coordinates,
    // so a single drag can span several monitors.
    RegionSelection {
        id: regionSelection

        globalAnimations: root.theme.animations
    }

    FileView {
        id: themeFile

        property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
        property string userPath1: configHome + "/hyprquickframe/theme.toml"
        property string userPath2: configHome + "/quickshell/HyprQuickFrame/theme.toml"
        property string defaultPath: Quickshell.shellDir.toString().replace(/^file:\/\//, "") + "/theme.toml"

        path: defaultPath
        Component.onCompleted: {
            themePathCheck.command = ["sh", "-c", `if [ -f "${userPath1}" ]; then echo "${userPath1}";
                 elif [ -f "${userPath2}" ]; then echo "${userPath2}";
                 else echo "${defaultPath}"; fi`];
            themePathCheck.running = true;
        }
        onTextChanged: {
            try {
                let rawText = (typeof text === 'function') ? text() : text;
                themeObj.source = root.parseTOML(rawText);
            } catch (e) {
                console.warn("Failed to parse theme.toml:", e);
            }
        }
    }

    Process {
        id: themePathCheck

        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                themeFile.path = this.text.trim();
                console.log("Theme loaded from:", themeFile.path);
            }
        }

    }

    Process {
        id: screenshotProcess

        running: false
        onExited: (code) => {
            if (code !== 0) {
                console.error("Screenshot pipeline failed with exit code:", code);
            } else if (root.theme.postSaveHook && root.lastSavedPath) {
                // Edit may end without a file (satty closed with Escape):
                // only run the hook if the screenshot was really written.
                savedFileCheck.command = ["test", "-f", root.lastSavedPath];
                savedFileCheck.running = true;
                return ;
            }
            Qt.quit();
        }

        stdout: StdioCollector {
            onStreamFinished: {
                if (this.text.trim())
                    console.log(this.text);

            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text.trim())
                    console.warn(this.text);

            }
        }

    }

    Process {
        id: savedFileCheck

        running: false
        onExited: (code) => {
            if (code === 0)
                root.runPostSaveHook();

            Qt.quit();
        }
    }

    Process {
        id: connectivityProcess

        command: ["sh", "-c", "timeout 5 kdeconnect-cli -l | grep 'reachable'"]
        onExited: (code) => {
            root.connectivityStatus = (code === 0 ? 1 : 2);
        }
    }

    Variants {
        id: overlayVariants
        model: Quickshell.screens

        FreezeScreen {
            id: overlay

            required property var modelData
            property bool isFocused: modelData.name === root.activeScreenName
            property var themeRef: root.theme
            property var hyprMonitor: {
                const monitors = Hyprland.monitors;
                const monitorsList = (typeof monitors.values === 'function') ? Array.from(monitors.values()) : (monitors.values || monitors);
                for (let i = 0; i < monitorsList.length; i++) {
                    const m = monitorsList[i];
                    if (m && m.name === modelData.name)
                        return m;
                }
                return null;
            }

            targetScreen: modelData
            visible: root.overlaysVisible
            Component.onCompleted: {
                if (isFocused)
                    cursorPosProcess.running = true;
            }

            Process {
                id: cursorPosProcess

                command: ["hyprctl", "cursorpos", "-j"]
                running: false

                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const pos = JSON.parse(this.text.trim());
                            const monitorPos = Qt.point(pos.x - modelData.x, pos.y - modelData.y);
                            regionSelection.pointerX = pos.x;
                            regionSelection.pointerY = pos.y;
                            windowSelector.mouseX = monitorPos.x;
                            windowSelector.mouseY = monitorPos.y;
                        } catch (e) {
                            console.warn("Failed to parse cursorpos:", e);
                        }
                    }
                }

            }

            Shortcut {
                sequences: ["Escape", "q"]
                onActivated: Qt.quit()
            }

            Shortcut {
                sequence: "r"
                enabled: !root.capturing
                onActivated: root.mode = "region"
            }

            Shortcut {
                sequence: "w"
                enabled: !root.capturing
                onActivated: root.mode = "window"
            }

            Shortcut {
                sequence: "s"
                enabled: !root.capturing
                onActivated: {
                    let targetMon = overlay.modelData;
                    if (root.activeScreenName && root.activeScreenName !== targetMon.name) {
                        const screens = Quickshell.screens;
                        for (let i = 0; i < screens.length; i++) {
                            if (screens[i].name === root.activeScreenName) {
                                targetMon = screens[i];
                                break;
                            }
                        }
                    }
                    root.saveScreenshot(0, 0, targetMon.width, targetMon.height, targetMon.name);
                }
            }

            Shortcut {
                sequence: "a"
                enabled: !root.capturing
                onActivated: root.captureAllCombined()
            }

            Shortcut {
                sequence: "Shift+A"
                enabled: !root.capturing
                onActivated: root.captureAllSeparate()
            }

            Shortcut {
                sequence: "e"
                enabled: !root.capturing
                onActivated: root.editActive = !root.editActive
            }

            Shortcut {
                sequence: "t"
                enabled: !root.capturing
                onActivated: root.tempActive = !root.tempActive
            }

            Shortcut {
                sequence: "k"
                enabled: !root.capturing
                onActivated: {
                    root.shareActive = !root.shareActive;
                    if (root.shareActive && !connectivityProcess.running && root.connectivityStatus !== 0)
                        connectivityProcess.running = true;

                }
            }

            Shortcut {
                sequence: "l"
                enabled: !root.capturing
                onActivated: root.lensActive = !root.lensActive
            }

            Shortcut {
                sequence: "o"
                enabled: !root.capturing
                onActivated: root.ocrActive = !root.ocrActive
            }

            RegionSelector {
                id: regionSelector

                visible: root.mode === "region" && overlay.isReady && !root.capturing
                anchors.fill: parent
                selection: regionSelection
                // Lens/share send the capture away (and ocr replaces the clipboard):
                // a stray click must not capture the whole monitor then
                requireDrag: root.lensActive || root.shareActive || root.ocrActive
                offsetX: overlay.modelData.x
                offsetY: overlay.modelData.y
                dimOpacity: overlay.themeRef.dimOpacity
                borderRadius: overlay.themeRef.borderRadius
                outlineThickness: overlay.themeRef.outlineThickness
                onRegionSelected: (x, y, width, height) => {
                    root.saveScreenshot(x, y, width, height, overlay.modelData.name);
                }
                onGlobalRegionSelected: (x, y, width, height) => {
                    root.saveScreenshot(x, y, width, height, "*");
                }
            }

            WindowSelector {
                id: windowSelector

                visible: root.mode === "window" && !root.capturing
                anchors.fill: parent
                monitor: overlay.hyprMonitor
                dimOpacity: overlay.themeRef.dimOpacity
                borderRadius: overlay.themeRef.borderRadius
                outlineThickness: overlay.themeRef.outlineThickness
                animateSelection: overlay.themeRef.animations
                onRegionSelected: (x, y, width, height) => {
                    root.saveScreenshot(x, y, width, height, overlay.modelData.name);
                }
            }

            ControlBar {
                id: segmentedControl

                visible: overlay.isFocused && overlay.isReady && !root.capturing
                modes: root.modes
                actions: root.actions
                mode: root.mode
                tempActive: root.tempActive
                editActive: root.editActive
                shareActive: root.shareActive
                lensActive: root.lensActive
                ocrActive: root.ocrActive
                theme: overlay.themeRef
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: overlay.themeRef ? overlay.themeRef.bottomMargin : 60
                onModeSelected: (m) => {
                    if (!root.capturing)
                        root.mode = m;

                }
                onTempToggled: {
                    if (!root.capturing)
                        root.tempActive = true;

                }
                onEditToggled: {
                    if (!root.capturing)
                        root.editActive = true;

                }
                onLensToggled: {
                    if (!root.capturing)
                        root.lensActive = true;

                }
                onOcrToggled: {
                    if (!root.capturing)
                        root.ocrActive = true;

                }
                onShareToggled: {
                    if (root.capturing)
                        return ;

                    root.shareActive = true;
                    if (!connectivityProcess.running && root.connectivityStatus !== 0)
                        connectivityProcess.running = true;

                }
                onActionTriggered: (action) => {
                    if (root.capturing)
                        return ;

                    if (action === "screen")
                        root.saveScreenshot(0, 0, overlay.modelData.width, overlay.modelData.height, overlay.modelData.name);
                    else if (action === "allCombined")
                        root.captureAllCombined();
                    else if (action === "allSeparate")
                        root.captureAllSeparate();
                }
            }

            QuickToggle {
                id: editToggleButton

                tipTheme: overlay.themeRef
                tipTitle: "Edit"
                tipKey: "E"
                tipText: "Each capture opens in " + (overlay.themeRef.annotationTool === "gradia" ? "gradia" : "satty") + " first. Copy or save there to keep it. Click to turn off."

                visible: overlay.isFocused && !root.capturing
                active: root.editActive
                icon: "" // "󰏫"
                imageSource: Qt.resolvedUrl("assets/icons/edit.svg")
                iconColor: overlay.themeRef.toggleEdit
                backgroundColor: overlay.themeRef.toggleBackground
                shadowColor: overlay.themeRef.toggleShadow
                borderColor: overlay.themeRef.barBorder
                borderWidth: 1
                targetX: (overlay.width - root.targetMenuWidth) / 2 - 15 - width
                targetY: segmentedControl.y + segmentedControl.height / 2
                sourceX: (overlay.width - root.targetMenuWidth) / 2 + segmentedControl.tabCenterX("edit") - width / 2
                onClicked: root.editActive = false
            }

            QuickToggle {
                id: lensToggleButton

                tipTheme: overlay.themeRef
                tipTitle: "Google Lens"
                tipKey: "L"
                tipText: "Opens Google Lens in your browser with the capture on the clipboard; press Ctrl+V there. Click to turn off."

                visible: overlay.isFocused && !root.capturing
                active: root.lensActive
                icon: ""
                imageSource: Qt.resolvedUrl("assets/icons/lens.svg")
                iconColor: overlay.themeRef.toggleLens
                backgroundColor: overlay.themeRef.toggleBackground
                shadowColor: overlay.themeRef.toggleShadow
                borderColor: overlay.themeRef.barBorder
                borderWidth: 1
                targetX: (overlay.width - root.targetMenuWidth) / 2 - 15 - width - (root.editActive ? 44 + 10 : 0)
                targetY: segmentedControl.y + segmentedControl.height / 2
                sourceX: (overlay.width - root.targetMenuWidth) / 2 + segmentedControl.tabCenterX("lens") - width / 2
                onClicked: root.lensActive = false
            }

            QuickToggle {
                id: tempToggleButton

                tipTheme: overlay.themeRef
                tipTitle: "Temp"
                tipKey: "T"
                tipText: "Copy only: nothing is kept in ~/Pictures. Click to turn off."

                visible: overlay.isFocused && !root.capturing
                active: root.tempActive
                icon: "" // "󰏫"
                imageSource: Qt.resolvedUrl("assets/icons/temp.svg")
                iconColor: overlay.themeRef.toggleTemp
                backgroundColor: overlay.themeRef.toggleBackground
                shadowColor: overlay.themeRef.toggleShadow
                borderColor: overlay.themeRef.barBorder
                borderWidth: 1
                targetX: (overlay.width + root.targetMenuWidth) / 2 + 15
                targetY: segmentedControl.y + segmentedControl.height / 2
                sourceX: (overlay.width - root.targetMenuWidth) / 2 + segmentedControl.tabCenterX("temp") - width / 2
                onClicked: root.tempActive = false
            }

            QuickToggle {
                id: shareToggleButton

                tipTheme: overlay.themeRef
                tipTitle: root.connectivityStatus === 1 ? "Share: phone connected" : (root.connectivityStatus === 2 ? "Share: no phone found" : "Share: looking for phone…")
                tipKey: "K"
                tipText: "Sends each capture to your phone with KDE Connect." + (root.connectivityStatus === 2 ? " No reachable device right now." : "") + " Click to turn off."

                visible: overlay.isFocused && !root.capturing
                active: root.shareActive
                icon: ""
                imageSource: root.connectivityStatus === 2 ? Qt.resolvedUrl("assets/icons/share-error.svg") : Qt.resolvedUrl("assets/icons/share.svg")
                iconColor: {
                    if (root.connectivityStatus === 1)
                        return overlay.themeRef.shareConnected;

                    if (root.connectivityStatus === 2)
                        return overlay.themeRef.shareErrorIcon;

                    return overlay.themeRef.sharePending;
                }
                backgroundColor: root.connectivityStatus === 2 ? overlay.themeRef.shareErrorBackground : overlay.themeRef.toggleBackground
                shadowColor: overlay.themeRef.toggleShadow
                borderColor: overlay.themeRef.barBorder
                borderWidth: 1
                pulse: root.connectivityStatus === 0
                targetX: (overlay.width + root.targetMenuWidth) / 2 + 15 + (root.tempActive ? 44 + 10 : 0)
                targetY: segmentedControl.y + segmentedControl.height / 2
                sourceX: (overlay.width - root.targetMenuWidth) / 2 + segmentedControl.tabCenterX("share") - width / 2
                onClicked: root.shareActive = false
            }

            QuickToggle {
                id: ocrToggleButton

                tipTheme: overlay.themeRef
                tipTitle: "OCR"
                tipKey: "O"
                tipText: "Copies the text in the capture to the clipboard (" + (overlay.themeRef.ocrModel || "deepseek-ocr:3b") + "). Click to turn off."

                visible: overlay.isFocused && !root.capturing
                active: root.ocrActive
                icon: ""
                imageSource: Qt.resolvedUrl("assets/icons/ocr.svg")
                iconColor: overlay.themeRef.toggleOcr
                backgroundColor: overlay.themeRef.toggleBackground
                shadowColor: overlay.themeRef.toggleShadow
                borderColor: overlay.themeRef.barBorder
                borderWidth: 1
                targetX: (overlay.width + root.targetMenuWidth) / 2 + 15 + (root.tempActive ? 44 + 10 : 0) + (root.shareActive ? 44 + 10 : 0)
                targetY: segmentedControl.y + segmentedControl.height / 2
                sourceX: (overlay.width - root.targetMenuWidth) / 2 + segmentedControl.tabCenterX("ocr") - width / 2
                onClicked: root.ocrActive = false
            }

            // Pointer tracking for the whole overlay. Attached to the window's
            // content item (the parent of everything), NOT a full-screen item on
            // top: on Qt 6 an item on top with a HoverHandler swallows hover, so
            // the bar's buttons would only notice the mouse on click.
            HoverHandler {
                parent: overlay.contentItem
                enabled: !root.capturing
                onPointChanged: {
                    root.activeScreenName = overlay.modelData.name;
                    if (root.mode === "region" && !regionSelector.pressed) {
                        // global, so every monitor's crosshair follows
                        regionSelection.pointerX = point.position.x + overlay.modelData.x;
                        regionSelection.pointerY = point.position.y + overlay.modelData.y;
                    }
                    if (root.mode === "window" && !windowSelector.pressed) {
                        windowSelector.mouseX = point.position.x;
                        windowSelector.mouseY = point.position.y;
                    }
                }
            }

        }

    }

}
