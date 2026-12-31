# record

A quick, no-fuss screen / audio / webcam recorder for Linux, built on `ffmpeg`.
One script installs a small `record` command that captures the screen, the
microphone, a webcam, or the screen **with** a live draggable webcam window —
each in the background, stoppable from anywhere with `record stop` or a top‑panel
⏹ icon.

```
record audio          # microphone only
record screen         # the display only
record cam            # the webcam only (live preview window)
record screencam      # screen + a movable webcam window + mic
record stop           # finish & save (any mode)
```

## Supported distributions

| Family | Package manager | Examples |
|---|---|---|
| **Debian** | `apt` | Debian, Ubuntu, Linux Mint, Pop!_OS |
| **RHEL** | `dnf` / `yum` | Fedora, RHEL, Rocky Linux, AlmaLinux |

The `record` command itself is distro‑agnostic; only the installer's
dependency step is package‑manager specific. Other distros can still use it by
installing the dependencies manually (at minimum `ffmpeg`).

> ⚠️ **Testing status:** so far this has only been tested on **Ubuntu 26.04 LTS**.
> The RHEL/`dnf` path is written but **untested** — I don't have a Fedora/RHEL
> box to verify it on. If you run it on Fedora, RHEL, Rocky, Alma, or any other
> distro, I'd love your feedback: please
> [open an issue](https://github.com/anhtuank7c/record-tool/issues) with what
> worked, what broke, and your distro/desktop/session (X11 vs Wayland). More
> testers and reports are exactly what this project needs to mature. 🙏

## Install

**Quick install (curl):**

```bash
curl -fsSL https://raw.githubusercontent.com/anhtuank7c/record-tool/main/record-setup.sh | bash
```

> Piping a script straight into `bash` runs it immediately. If you'd rather read
> it first (recommended), download then run:
>
> ```bash
> curl -fsSL -o record-setup.sh https://raw.githubusercontent.com/anhtuank7c/record-tool/main/record-setup.sh
> less record-setup.sh    # inspect
> bash record-setup.sh
> ```

**From a clone:**

```bash
git clone https://github.com/anhtuank7c/record-tool.git
cd record-tool
bash record-setup.sh
```

The installer is **idempotent** — it only installs missing packages and
(re)writes the `record` command into `~/.local/bin` plus its helpers in
`~/.local/share/record/`. Only `ffmpeg` is strictly required; everything else
is optional and only unlocks extra features. It uses `sudo` solely to install
packages. Re-run it any time to upgrade in place.

> **Fedora / RHEL:** `ffmpeg`, `mpv`, `x264` and `libav` live in the
> [RPM Fusion](https://rpmfusion.org/Configuration) repository (RHEL/Rocky/Alma
> also need EPEL). The installer does **not** enable third‑party repos for you —
> if a dependency is missing it prints the exact `dnf` commands to enable them,
> then re‑run the installer.

## Usage

Every mode records in the **background** and frees your terminal; only one
recording runs at a time. Add `-F` / `--foreground` to stay attached (then
Enter or Ctrl+C stops).

### Modes
| Command | Records |
|---|---|
| `record audio` | the microphone |
| `record screen` | the display only (no webcam) |
| `record cam` | the webcam device only (a live preview window to frame up; the file is camera‑only) |
| `record screencam` | the display **plus** a live, draggable webcam window, composited in place |

### Control
```bash
record stop                     # stop the running recording (any mode)
record status                   # mode, output, elapsed
record start <mode> [options]   # explicit background start
```

### Presets
```bash
record save-preset studio screencam --zoom 1.5 --pip tl -q high
record start --preset studio
record presets
record delete-preset studio
```

### Devices (pick & remember a mic / webcam)
```bash
record devices          # list mics & webcams with pick numbers
record set-cam 1        # remember webcam #1 as default (stored by stable /dev/v4l/by-id path)
record set-mic 1        # remember mic #1 as default
record set-cam default  # forget the saved webcam
```

### Common options
```
-o, --output FILE        output file (default: ~/Recordings/<type>-<timestamp>.<ext>)
-f, --format FMT         audio: mp3(def) m4a opus ogg flac wav
                         video: mp4(def) mkv mov webm
-q, --quality LEVEL      low | medium | high   (default: high)
-c, --compression N      video CRF (0..51) or audio kbps — overrides --quality
-t, --duration TIME      stop after TIME (seconds, or [hh:]mm:ss)
    --fps N              frames per second (default: 30)
-r, --resolution WxH     output/capture size, e.g. 1280x720
    --ratio W:H          force aspect ratio by cropping, e.g. 16:9
    --no-audio           don't record the mic
    --audio-device NAME  PulseAudio/PipeWire source
    --zoom N             digital zoom into the camera centre (1 = none)
    --mirror             selfie‑mirror the preview (the file stays un‑mirrored)
    --pip POS            webcam window start corner: br bl tr tl
    --pip-width PX       webcam window width
    --open               open the file when done
-y, --yes                overwrite output without asking
-h, --help               full help
```

### Examples
```bash
record audio -f wav -o notes.wav -t 30
record screen -q medium -r 1920x1080 --fps 60
record screen -t 00:01:30 --open
record cam --mirror --zoom 1.5
record screencam --pip tl --pip-width 360
```

## Screen-capture backends (auto-detected)

| Session | Backend |
|---|---|
| **GNOME / Wayland** | `org.gnome.Mutter.ScreenCast` → PipeWire → GStreamer (the path OBS uses; continuous frames, NVENC on the GPU when available) |
| **wlroots** (Sway, Hyprland, Wayfire, river) | `wf-recorder` |
| **Xorg / X11** | `ffmpeg x11grab` |
| **KDE Plasma (Wayland)** | not supported directly — use a portal recorder (OBS, gpu‑screen‑recorder) |

Override with `RECORD_SCREEN_BACKEND=gnome|wlroots|x11`, the video encoder with
`RECORD_VENC=nvenc|x264`, and the wlroots monitor with `RECORD_OUTPUT=<name>`.

> The old `org.gnome.Shell.Screencast` froze to a single frame on some setups
> (notably NVIDIA + Wayland); the Mutter path here avoids that.

## Requirements

- **Required:** `ffmpeg`
- **Optional:** `pactl` (list/select audio), `v4l-utils` (webcam names), `mpv`
  (facecam window), `xdotool` (keyboard move/snap of the facecam), `wf-recorder`
  (wlroots capture), and on GNOME/Wayland `python3-gi` + GStreamer
  (`pipewire`/`x264`/`libav`) for screen capture and an AppIndicator typelib for
  the top‑panel ⏹ icon.

## Environment overrides

`RECORD_DIR`, `RECORD_WEBCAM`, `RECORD_WEBCAM_FMT`, `RECORD_AUDIO_SRC`,
`RECORD_NOTIFY` (1 = desktop notifications on start/stop), `RECORD_SCREEN_BACKEND`,
`RECORD_OUTPUT`, `RECORD_VENC`, `RECORD_CAM_SIZES` / `RECORD_CAM_LEVEL` /
`RECORD_CAM_STEP` (facecam window sizing & keyboard move), `RECORD_COUNTDOWN`
(get‑ready seconds before capture; 0 = off, default 3).

## Uninstall

The installer doesn't add system services or autostart entries, so removing it
is just deleting a few files under your home directory.

```bash
# 1. stop any running recording first
record stop 2>/dev/null || true

# 2. remove the command, its helpers, config (presets + saved devices) and state
rm -f  ~/.local/bin/record
rm -rf ~/.local/share/record ~/.config/record ~/.local/state/record
```

**3. (optional) remove the PATH line the installer may have added.** If
`~/.local/bin` wasn't already on your `PATH`, the installer appended this block
to `~/.bashrc` and `~/.profile` — open each file and delete it if present:

```bash
# added by record-setup.sh
export PATH="$HOME/.local/bin:$PATH"
```

### What is left behind (on purpose)

- **Your recordings** in `~/Recordings/` are **not** touched. Delete them
  yourself if you want: `rm -rf ~/Recordings`.
- **Installed packages** (`ffmpeg`, `mpv`, `xdotool`, `wf-recorder`,
  `python3-gi`, GStreamer, `v4l-utils`, `pulseaudio-utils`, the AppIndicator
  typelib) are left in place, since other programs may use them. Remove any you
  no longer need with your package manager, e.g.
  `sudo apt remove ffmpeg mpv` (Debian) or `sudo dnf remove ffmpeg mpv` (RHEL).

> If you installed with custom locations (`BIN_DIR`, `RECORD_DIR`, or the
> `XDG_*` variables), adjust the paths above to match.

## License

[MIT](LICENSE)
