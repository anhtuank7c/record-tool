# record

[![tests](https://github.com/anhtuank7c/record-tool/actions/workflows/test.yml/badge.svg)](https://github.com/anhtuank7c/record-tool/actions/workflows/test.yml)
[![release](https://img.shields.io/github/v/release/anhtuank7c/record-tool)](https://github.com/anhtuank7c/record-tool/releases/latest)
[![downloads](https://img.shields.io/github/downloads/anhtuank7c/record-tool/total)](https://github.com/anhtuank7c/record-tool/releases)

A small `ffmpeg`-based recorder for Linux. One script installs a `record`
command that captures the screen, the microphone, a webcam, or the screen with
a live movable webcam window. Recordings run in the background; stop them with
`record stop` or the top-panel ⏹ icon.

```
record audio          # microphone only
record screen         # the display only
record cam            # the webcam only (with a live preview window)
record screencam      # screen + a movable webcam window + mic
record stop           # stop and save (any mode)
```

## Supported distributions

| Family | Package manager | Examples |
|---|---|---|
| Debian | `apt` | Debian, Ubuntu, Mint, Pop!_OS |
| RHEL | `dnf` / `yum` | Fedora, RHEL, Rocky, AlmaLinux |

The `record` command is distro-agnostic; only the installer's dependency step
is package-manager specific. On other distros, install the dependencies
yourself (at minimum `ffmpeg`).

Tested on **Ubuntu 26.04 LTS only**. The RHEL/`dnf` path is written but
untested — reports from other distros are welcome via
[issues](https://github.com/anhtuank7c/record-tool/issues) (include your distro,
desktop, and X11 vs Wayland).

## Install

```bash
curl -fsSL https://github.com/anhtuank7c/record-tool/releases/latest/download/record-setup.sh | bash
```

This fetches the installer from the latest release. For the newest unreleased
changes, use the `main` copy instead:
`https://raw.githubusercontent.com/anhtuank7c/record-tool/main/record-setup.sh`.

Or clone and run, which lets you read the script first:

```bash
git clone https://github.com/anhtuank7c/record-tool.git
cd record-tool
bash record-setup.sh
```

The installer is idempotent: it installs only missing packages and writes the
`record` command to `~/.local/bin` plus helpers in `~/.local/share/record`.
Only `ffmpeg` is required; the rest are optional. It uses `sudo` only to install
packages. Re-run it to upgrade.

On Fedora/RHEL, `ffmpeg`, `mpv`, `x264`, and `libav` come from
[RPM Fusion](https://rpmfusion.org/Configuration) (RHEL/Rocky/Alma also need
EPEL). The installer does not enable third-party repos; if a dependency is
missing it prints the `dnf` commands to run, then re-run it.

## Usage

Each mode records in the background and frees the terminal; one recording runs
at a time. Use `-F` / `--foreground` to stay attached (Enter or Ctrl+C stops).

### Modes

| Command | Records |
|---|---|
| `record audio` | the microphone |
| `record screen` | the display (no webcam) |
| `record cam` | the webcam device (preview window to frame up; file is camera-only) |
| `record screencam` | the display plus a live, draggable webcam window |

### Control

```bash
record stop                     # stop (any mode)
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

### Devices

```bash
record devices          # list mics & webcams with pick numbers
record set-cam 1        # remember webcam #1 (stored by stable /dev/v4l/by-id path)
record set-mic 1        # remember mic #1
record set-cam default  # forget the saved webcam
```

### Options

```
-o, --output FILE     output file (default: ~/Recordings/<type>-<timestamp>.<ext>)
-f, --format FMT      audio: mp3(def) m4a opus ogg flac wav / video: mp4(def) mkv mov webm
-q, --quality LEVEL   low | medium | high (default: high)
-c, --compression N   video CRF (0..51) or audio kbps; overrides --quality
-t, --duration TIME   stop after TIME (seconds or [hh:]mm:ss)
    --fps N           frames per second (default: 30)
-r, --resolution WxH  capture/output size, e.g. 1280x720
    --ratio W:H       crop to aspect ratio, e.g. 16:9
    --no-audio        don't record the mic
    --audio-device N  PulseAudio/PipeWire source
    --zoom N          digital zoom into the camera centre (1 = none)
    --mirror          selfie-mirror the preview (file stays un-mirrored)
    --pip POS         webcam window corner: br bl tr tl
    --pip-width PX    webcam window width
    --open            open the file when done
-y, --yes             overwrite without asking
-h, --help            full help
```

### Examples

```bash
record audio -f wav -o notes.wav -t 30
record screen -q medium -r 1920x1080 --fps 60
record screen -t 00:01:30 --open
record cam --mirror --zoom 1.5
record screencam --pip tl --pip-width 360
```

## Studio background

A framed, CleanShot-style look for `screen` and `screencam`: the recording is
padded, given rounded corners and a soft drop shadow, and composited onto a
backdrop. It runs as a post-processing pass after capture (not live), so it
never affects the recording framerate and can be re-applied without
re-recording.

Add it to a recording:

```bash
record screen --studio                 # default backdrop (indigo gradient)
record screen --bg sunset              # a gradient preset (implies --studio)
record screencam --bg '#0d9488'        # a solid colour
record screencam --bg ~/wallpaper.jpg  # your own image, scaled to fill
record screen --studio --no-shadow --padding 120 --radius 32
```

Or restyle any existing video (not just recordings):

```bash
record studio input.mp4                 # -> input-studio.mp4
record studio input.mp4 out.mp4 --bg ocean
```

Options: `--bg VALUE` (a preset — `indigo` (default), `slate`, `sunset`,
`ocean`, `forest`, `grape`, `rose`, `mono` — or a `#rrggbb` colour, or an image
file), `--padding PX` (default: width/16), `--radius PX` (default: width/60),
`--no-shadow`. The pass re-encodes the video, so long or 4K clips take a little
time.

## Screen-capture backends

Auto-detected per session:

| Session | Backend |
|---|---|
| GNOME / Wayland | `org.gnome.Mutter.ScreenCast` → PipeWire → GStreamer (NVENC when available) |
| wlroots (Sway, Hyprland, Wayfire, river) | `wf-recorder` |
| Xorg / X11 | `ffmpeg x11grab` |
| KDE Plasma (Wayland) | not supported — use a portal recorder (OBS, gpu-screen-recorder) |

Override with `RECORD_SCREEN_BACKEND=gnome|wlroots|x11`, the encoder with
`RECORD_VENC=nvenc|x264`, and the wlroots monitor with `RECORD_OUTPUT=<name>`.

## Requirements

Required: `ffmpeg`.

Optional: `pactl` (audio source list), `v4l-utils` (webcam names), `mpv`
(facecam window), `xdotool` (keyboard move/snap of the facecam), `wf-recorder`
(wlroots capture). On GNOME/Wayland: `python3-gi` + GStreamer
(pipewire/x264/libav) for screen capture, and an AppIndicator typelib for the
⏹ icon.

## Environment overrides

`RECORD_DIR`, `RECORD_WEBCAM`, `RECORD_WEBCAM_FMT`, `RECORD_AUDIO_SRC`,
`RECORD_NOTIFY` (1 = desktop notifications), `RECORD_SCREEN_BACKEND`,
`RECORD_OUTPUT`, `RECORD_VENC`, `RECORD_CAM_SIZES` / `RECORD_CAM_LEVEL` /
`RECORD_CAM_STEP` (facecam sizing and move), `RECORD_COUNTDOWN` (get-ready
seconds; 0 = off, default 3).

## Development

Run the test suite (hardware-free: it exercises the generated `record` command
in an isolated sandbox using ffmpeg's synthetic sources — no screen, mic, or
webcam, no sudo, and it doesn't touch your real config):

```bash
bash test/run-tests.sh
```

It covers syntax of every generated file, the Python helpers, CLI validation,
preset handling, and the full studio pipeline (all backdrops, shadow, padding,
plus pixel-level checks that the backdrop and recording actually render).
Requires `ffmpeg`/`ffprobe`; `shellcheck` and `python3` checks run when present.

CI runs the suite on every push against **both package-manager families**
([Actions](../../actions)): Debian/`apt` on Ubuntu and RHEL/`dnf` in a Fedora
container (with `ffmpeg` from RPM Fusion). So the tool itself is exercised on
both; see the note under [Supported distributions](#supported-distributions)
for what remains hardware-tested only on Ubuntu.

## Uninstall

No system services or autostart entries are added, so uninstalling is just
deleting a few files:

```bash
record stop 2>/dev/null || true
rm -f  ~/.local/bin/record
rm -rf ~/.local/share/record ~/.config/record ~/.local/state/record
```

If `~/.local/bin` wasn't already on your `PATH`, the installer appended this to
`~/.bashrc` and `~/.profile`; remove it:

```bash
# added by record-setup.sh
export PATH="$HOME/.local/bin:$PATH"
```

Not removed: your recordings in `~/Recordings/`, and the installed packages
(other programs may use them — remove any you don't need with `apt`/`dnf`
yourself). Adjust the paths if you set `BIN_DIR`, `RECORD_DIR`, or `XDG_*`.

## License

[MIT](LICENSE)
