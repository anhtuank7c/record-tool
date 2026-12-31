#!/usr/bin/env bash
#
# record-setup.sh — install & set up a quick ffmpeg-based audio/video recorder.
#
# After running this you can simply type:
#     record audio            # record the microphone
#     record video            # record the screen (+ mic), or a webcam with --webcam
#
# Safe to re-run (idempotent): it only installs missing packages and refreshes
# the `record` command in ~/.local/bin.
#
set -euo pipefail

BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
REC_CMD="$BIN_DIR/record"
REC_VERSION="0.1.0"

c_grn=$'\033[32m'; c_ylw=$'\033[33m'; c_red=$'\033[31m'; c_dim=$'\033[2m'; c_rst=$'\033[0m'
say()  { printf '%s==>%s %s\n' "$c_grn" "$c_rst" "$*"; }
warn() { printf '%s[!]%s %s\n'  "$c_ylw" "$c_rst" "$*"; }
err()  { printf '%s[x]%s %s\n'  "$c_red" "$c_rst" "$*" >&2; }

# ---------------------------------------------------------------------------
# 1. Dependencies (idempotent)
# ---------------------------------------------------------------------------
# Required: recording cannot work without these.
# Optional: only improve --list-devices / webcam naming; setup still succeeds.
have() { command -v "$1" >/dev/null 2>&1; }

# ---- package manager detection (Debian/Ubuntu apt, Fedora/RHEL/Rocky/Alma dnf) ----
PM=""; PM_CMD=""
if   command -v apt-get >/dev/null 2>&1; then PM=apt; PM_CMD="apt-get"
elif command -v dnf     >/dev/null 2>&1; then PM=dnf; PM_CMD="dnf"
elif command -v yum     >/dev/null 2>&1; then PM=dnf; PM_CMD="yum"
fi

pkg() {  # map a logical dependency -> this distro's package name ('' = none)
    local k="$1"
    if [ "$PM" = dnf ]; then
        case "$k" in
            ffmpeg) echo ffmpeg;;           gdbus) echo glib2;;
            pactl)  echo pulseaudio-utils;; v4l2-ctl) echo v4l-utils;;
            mpv)    echo mpv;;              xdotool) echo xdotool;;
            wf-recorder) echo wf-recorder;; python3) echo python3;;
            python3-gi) echo python3-gobject;; gtk3) echo gtk3;;
            appindicator) echo libayatana-appindicator-gtk3;;
            gst-tools) echo gstreamer1;;    gst-pipewire) echo pipewire-gstreamer;;
            gst-good) echo gstreamer1-plugins-good;;
            gst-ugly) echo gstreamer1-plugins-ugly;;
            gst-libav) echo gstreamer1-libav;;
        esac
    else  # apt / default: Debian/Ubuntu names
        case "$k" in
            ffmpeg) echo ffmpeg;;           gdbus) echo libglib2.0-bin;;
            pactl)  echo pulseaudio-utils;; v4l2-ctl) echo v4l-utils;;
            mpv)    echo mpv;;              xdotool) echo xdotool;;
            wf-recorder) echo wf-recorder;; python3) echo python3;;
            python3-gi) echo python3-gi;;   gtk3) echo gir1.2-gtk-3.0;;
            appindicator) echo gir1.2-ayatanaappindicator3-0.1;;
            gst-tools) echo gstreamer1.0-tools;; gst-pipewire) echo gstreamer1.0-pipewire;;
            gst-good) echo gstreamer1.0-plugins-good;;
            gst-ugly) echo gstreamer1.0-plugins-ugly;;
            gst-libav) echo gstreamer1.0-libav;;
        esac
    fi
}
add() {  # add <array-var-name> <logical-pkg> : append the mapped name if non-empty
    local -n _dst="$1"; local n; n="$(pkg "$2")"; [ -n "$n" ] && _dst+=("$n")
}

REQ_PKGS=()
have ffmpeg || add REQ_PKGS ffmpeg
# gdbus only needed for GNOME/Wayland screen capture:
if [ "${XDG_SESSION_TYPE:-}" = wayland ] && ! have gdbus; then add REQ_PKGS gdbus; fi

OPT_PKGS=()
have pactl       || add OPT_PKGS pactl        # list/select audio sources
have v4l2-ctl    || add OPT_PKGS v4l2-ctl     # webcam names/formats
have mpv         || add OPT_PKGS mpv          # live facecam window
have xdotool     || add OPT_PKGS xdotool      # keyboard move/snap of the facecam
have wf-recorder || add OPT_PKGS wf-recorder  # wlroots screen capture

# GNOME on Wayland captures via org.gnome.Mutter.ScreenCast -> PipeWire -> GStreamer
# (needs python3-gi + gstreamer); the top-panel Stop icon needs GTK3. Added if missing.
gst_has() { command -v gst-inspect-1.0 >/dev/null 2>&1 && gst-inspect-1.0 "$1" >/dev/null 2>&1; }
if [ "${XDG_SESSION_TYPE:-}" = wayland ] && printf '%s' "${XDG_CURRENT_DESKTOP:-}" | grep -qi gnome; then
    have python3 || add OPT_PKGS python3
    python3 -c 'import gi' 2>/dev/null                 || add OPT_PKGS python3-gi
    have gst-launch-1.0                                || add OPT_PKGS gst-tools
    gst_has pipewiresrc || add OPT_PKGS gst-pipewire
    gst_has videorate   || add OPT_PKGS gst-good
    gst_has x264enc     || add OPT_PKGS gst-ugly
    gst_has avenc_aac   || add OPT_PKGS gst-libav   # mic encode in-pipeline
    python3 -c 'import gi; gi.require_version("Gtk","3.0")' 2>/dev/null || add OPT_PKGS gtk3
    # top-panel Stop icon (AppIndicator/StatusNotifierItem); either Ayatana or legacy binding is fine
    python3 -c 'import gi; gi.require_version("AyatanaAppIndicator3","0.1")' 2>/dev/null \
      || python3 -c 'import gi; gi.require_version("AppIndicator3","0.1")' 2>/dev/null \
      || add OPT_PKGS appindicator
fi

dedupe() { printf '%s\n' "$@" | sort -u | tr '\n' ' '; }

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

pm_install() {  # pm_install <pkg...> ; returns nonzero on failure
    case "$PM" in
        apt) $SUDO apt-get update -y && $SUDO apt-get install -y "$@" ;;
        dnf) $SUDO "$PM_CMD" install -y "$@" ;;
        *)   err "No supported package manager found (need apt-get or dnf)."; return 1 ;;
    esac
}

# Fedora/RHEL: ffmpeg, mpv, x264 & libav are in RPM Fusion (RHEL/Rocky/Alma also need EPEL).
rpmfusion_hint() {
    [ "$PM" = dnf ] || return 0
    local fed el; fed="$(rpm -E %fedora 2>/dev/null)"; el="$(rpm -E %rhel 2>/dev/null)"
    warn "On Fedora/RHEL, ffmpeg / mpv / x264 / libav come from the RPM Fusion repo."
    if [ -n "$fed" ] && [ "$fed" != '%fedora' ]; then
        warn "Enable it (Fedora ${fed}), then re-run this installer:"
        warn "    sudo dnf install -y https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fed}.noarch.rpm"
    elif [ -n "$el" ] && [ "$el" != '%rhel' ]; then
        warn "Enable EPEL + RPM Fusion (EL ${el}), then re-run this installer:"
        warn "    sudo dnf install -y epel-release"
        warn "    sudo dnf install -y https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-${el}.noarch.rpm"
    else
        warn "    See https://rpmfusion.org/Configuration , then re-run this installer."
    fi
}

[ -n "$PM" ] || warn "No apt-get or dnf found — install deps manually (ffmpeg required; mpv/xdotool/gstreamer/python3-gi optional)."

if ((${#REQ_PKGS[@]})); then
    read -ra REQ_PKGS <<<"$(dedupe "${REQ_PKGS[@]}")"
    say "Installing required packages: ${REQ_PKGS[*]}"
    [ "$PM" = dnf ] && rpmfusion_hint
    if ! pm_install "${REQ_PKGS[@]}"; then
        err "Could not install required packages: ${REQ_PKGS[*]}"
        err "Install them yourself, e.g.:  sudo ${PM_CMD:-apt-get} install -y ${REQ_PKGS[*]}"
        [ "$PM" = dnf ] && rpmfusion_hint
        err "(If sudo needs a password, run this script as:  ! bash record-setup.sh )"
        exit 1
    fi
else
    say "Required packages (ffmpeg${XDG_SESSION_TYPE:+, gdbus}) already present."
fi

if ((${#OPT_PKGS[@]})); then
    read -ra OPT_PKGS <<<"$(dedupe "${OPT_PKGS[@]}")"
    say "Installing optional helpers: ${OPT_PKGS[*]}"
    if ! pm_install "${OPT_PKGS[@]}"; then
        warn "Skipped some optional helpers (${OPT_PKGS[*]}) — couldn't install them."
        warn "Recording still works. Install them later with:"
        warn "    sudo ${PM_CMD:-apt-get} install -y ${OPT_PKGS[*]}"
        [ "$PM" = dnf ] && rpmfusion_hint
    fi
else
    say "Optional helpers already present."
fi

# ---------------------------------------------------------------------------
# 2. Install the `record` command
# ---------------------------------------------------------------------------
mkdir -p "$BIN_DIR"
say "Writing $REC_CMD"

cat > "$REC_CMD" <<'RECORD_SCRIPT_EOF'
#!/usr/bin/env bash
#
# record — quick audio/video recorder built on ffmpeg.
#
#   record audio  [options]      record the microphone
#   record video  [options]      record the screen (default) or a webcam
#
# Screen capture: GNOME/Wayland uses org.gnome.Mutter.ScreenCast -> PipeWire ->
# GStreamer (continuous frames) via a small python helper; wlroots uses
# wf-recorder; X11 uses ffmpeg x11grab. Webcam and audio always use ffmpeg.
#
set -euo pipefail

PROG="record"
VERSION="0.1.0"
SELF="$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo "$0")"
MUTTER_HELPER="${XDG_DATA_HOME:-$HOME/.local/share}/record/mutter-screencast.py"
MOVE_HELPER="${XDG_DATA_HOME:-$HOME/.local/share}/record/facecam-move.sh"
TRAY_HELPER="${XDG_DATA_HOME:-$HOME/.local/share}/record/tray.py"

# ---------- defaults ----------
REC_DIR="${RECORD_DIR:-$HOME/Recordings}"
mode=""
vsource="screen"                 # screen | webcam
webcam_dev="${RECORD_WEBCAM:-/dev/video0}"
webcam_window="${RECORD_WEBCAM_WINDOW:-yes}"  # webcam: yes = live draggable window (record it in place); no = raw full-frame feed
output=""
format=""                        # resolved per-mode below
quality="high"                   # low | medium | high
compression=""                   # numeric: video=CRF(0-51), audio=kbps. Overrides quality.
duration=""                      # SEC or [hh:]mm:ss
fps="30"
resolution=""                    # WxH, e.g. 1280x720
ratio=""                         # W:H,  e.g. 16:9
audio_enabled="yes"              # include mic in video
audio_device="${RECORD_AUDIO_SRC:-default}"
overwrite="no"
open_after="no"
pip_pos="br"                     # facecam corner: br | bl | tr | tl
pip_width="480"                  # facecam width in pixels (height auto); default opening size
pip_width_set="no"               # yes once --pip-width is given (overrides the level-7 opening size)
pip_margin="24"                  # facecam margin from the edge, in pixels
cam_zoom="1"                     # digital zoom on the webcam (1=none, e.g. 1.5, 2)
cam_mirror="no"                  # mirror (hflip) the facecam preview + recording

# ---------- studio background (post-process screen / screencam into a framed look) ----------
studio="no"                      # --studio: pad + round + shadow the recording on a backdrop
studio_bg="indigo"               # --bg: preset name | #rrggbb / 0xrrggbb color | image file
studio_pad=""                    # --padding px (default: width/16)
studio_radius=""                 # --radius px  (default: width/60)
studio_shadow="yes"              # --no-shadow turns the drop shadow off

# ---------- background / state ----------
RECORD_BG="${RECORD_BG:-0}"      # 1 when running as the detached recorder
RSTOP=0                          # set by signal/stop to end a wait
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/record"
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/record"
PRESET_DIR="$CFG_DIR/presets"
DEV_CONF="$CFG_DIR/devices.conf"   # saved default mic/webcam (set-mic / set-cam)
PID_FILE="$STATE_DIR/active.pid"
START_FILE="$STATE_DIR/active.start"  # kernel start-time of PID_FILE's pid (guards against PID reuse)
META_FILE="$STATE_DIR/active.meta"
STOP_FILE="$STATE_DIR/active.stop"
IND_FILE="$STATE_DIR/active.ind"
LOG_FILE="$STATE_DIR/active.log"
RESULT_FILE="$STATE_DIR/last.output"
CAM_PID_FILE="$STATE_DIR/cam.pid"   # live facecam preview window pid
STOP_WATCH=""                    # the stop-flag path the runner watches

c_grn=$'\033[32m'; c_ylw=$'\033[33m'; c_red=$'\033[31m'; c_dim=$'\033[2m'; c_rst=$'\033[0m'
say()  { printf '%s==>%s %s\n' "$c_grn" "$c_rst" "$*"; }
warn() { printf '%s[!]%s %s\n'  "$c_ylw" "$c_rst" "$*"; }
die()  { printf '%s[x]%s %s\n'  "$c_red" "$c_rst" "$*" >&2; exit 1; }

usage() {
cat <<__HELP__
${PROG} v${VERSION} — quick ffmpeg recorder

USAGE  (every mode records in the BACKGROUND and frees your terminal; only ONE at a time)
  ${PROG} audio [options]        Record the microphone only
  ${PROG} screen [options]       Record the screen only (no webcam)
  ${PROG} cam [options]          Record the webcam only (a live preview window to frame up)
  ${PROG} screencam [options]    Record the screen + the webcam together (= screen + cam)

  Stop any of them the same way:  ${PROG} stop  (or click the ⏹ icon in the top panel).
  Add  -F / --foreground  to stay in the terminal instead (then Enter or Ctrl+C stops).

CONTROL
  ${PROG} stop                   Stop the running recording (any mode)
  ${PROG} status                 Show the active recording (mode, output, elapsed)
  ${PROG} start <mode> [options] Same as '${PROG} <mode>' (explicit background start)
  ${PROG} start --preset NAME    Start from a saved preset (+ optional overrides)
  ${PROG} presets                List saved presets
  ${PROG} save-preset NAME <mode> [options]   Save a reusable setup
  ${PROG} delete-preset NAME     Remove a preset

DEVICES (choose & remember which mic / webcam to use)
  ${PROG} devices                List mics & webcams with pick numbers
  ${PROG} set-cam N              Remember webcam #N as the default
  ${PROG} set-mic N              Remember mic #N as the default
  ${PROG} set-cam default        Forget the saved webcam (set-mic default: the mic)
    Saved in $CFG_DIR/devices.conf. A webcam is stored by its stable
    /dev/v4l/by-id path so it survives reboots and replugs. Precedence:
    --webcam/--audio-device flag > RECORD_WEBCAM/RECORD_AUDIO_SRC env > saved default.

COMMON OPTIONS
  -o, --output FILE        Output file (default: ~/Recordings/<type>-<timestamp>.<ext>)
  -f, --format FMT         Container/codec:
                             audio: mp3(def) m4a opus ogg flac wav
                             video: mp4(def) mkv mov webm
  -q, --quality LEVEL      low | medium | high   (default: high)
  -c, --compression N      Fine control, overrides --quality:
                             video -> x264/x265/vp9 CRF (0=best .. 51=worst)
                             audio -> bitrate in kbps (e.g. 320)
  -t, --duration TIME      Stop after TIME (seconds, or [hh:]mm:ss)
      --open               Open the file when done
  -y, --yes                Overwrite output without asking
      --list-devices       Show audio sources and webcams, then exit
  -h, --help               This help

VIDEO OPTIONS (screen / cam / screencam)
      --fps N              Frames per second (default: 30)
  -r, --resolution WxH     Output/capture size, e.g. 1280x720
      --ratio W:H          Force aspect ratio by cropping, e.g. 16:9
      --no-audio           Do not record the microphone
      --audio-device NAME  PulseAudio/PipeWire source (default: system default)
      --no-window, --raw   'cam' only: record with no preview window at all.
      --device /dev/videoN Which camera to use (or --webcam=/dev/videoN)
      --mirror             Selfie-mirror (the preview; the file stays un-mirrored)
      --zoom N             Digital zoom into the camera centre (1=none, 1.5, 2, ...)

CAM (webcam only)
  Records the CAMERA itself — only the webcam ever ends up in the file, never the
  screen, no matter where you put the preview window. A live preview opens in an
  ordinary window (move/resize it with your window manager); it shares the camera with
  the recorder, so it is a view only — it does not shape the file. `--pip-width PX`
  sets the preview window's width (default 480). Needs XVideo for the preview; without
  it (or with --no-window) the webcam is recorded with no preview.

SCREENCAM WINDOW (the live, movable webcam window used by 'screencam')
  Opens a LIVE webcam window you drag over the screen you're recording; it is captured
  in place (what you see is what you get). The webcam cannot be turned off in
  'screencam' (that's what screencam IS — use 'screen' to record the screen alone).
      --pip POS            Starting corner for the window: br(def) bl tr tl
      --pip-width PX       Opening width in px (else opens at size level 7)
      --pip-margin PX      Starting gap from the screen edge (default: 24)
    (Borderless & on-top via mpv — drag its body, or use the keyboard.
     Hotkeys (while the webcam window is focused):
       Ctrl+1 .. Ctrl+9    resize (9 width steps; opens at level 7 = 1920px).
                           Levels follow standard monitor widths (1024..3840);
                           override with RECORD_CAM_SIZES / RECORD_CAM_LEVEL.
       Arrow keys          nudge the window (step: RECORD_CAM_STEP, default 40px).
       Home / PgUp         snap to top-left / top-right corner.
       End  / PgDn         snap to bottom-left / bottom-right corner.
       Ctrl+0              centre the window.    (corner/move needs xdotool)
     Needs mpv + xdotool.)

STUDIO BACKGROUND (screen / screencam) — a framed look on a backdrop, applied
after recording (padding + rounded corners + drop shadow, like CleanShot studio).
      --studio             Frame the recording on a backdrop when it finishes
      --bg VALUE           Backdrop: a preset (indigo[def] slate sunset ocean
                           forest grape rose mono), a #rrggbb colour, or an image
                           file. Implies --studio.
      --padding PX         Gap around the content (default: width/16)
      --radius PX          Corner radius (default: width/60)
      --no-shadow          Turn the drop shadow off
  Restyle an existing video (any file, not just recordings):
      ${PROG} studio <input> [output] [--bg .. --padding .. --radius .. --no-shadow]

EXAMPLES
  ${PROG} audio                           # mic, in the background; ${PROG} stop to finish
  ${PROG} audio -f wav -o notes.wav -t 30
  ${PROG} audio -f mp3 -c 320
  ${PROG} screen                          # screen only, no webcam
  ${PROG} screen -q medium -r 1920x1080 --fps 60
  ${PROG} screen -f mkv -c 18 --ratio 16:9
  ${PROG} cam                             # the webcam only (live preview window; file is camera-only)
  ${PROG} cam --no-window -r 1280x720     # no preview window; record the camera
  ${PROG} cam --mirror --zoom 1.5         # selfie preview, digital zoom
  ${PROG} screen -t 00:01:30 --open       # auto-stop after 90s, then open the file
  ${PROG} screen -F                       # stay in the terminal (Enter/Ctrl+C to stop)
  ${PROG} devices                         # list mics & cams with pick numbers
  ${PROG} set-cam 1                        # remember webcam #1 as the default
  ${PROG} set-mic 1                        # remember mic #1 as the default
  ${PROG} screencam                       # screen + webcam window + mic
  ${PROG} screencam --pip tl --pip-width 360
  ${PROG} screen --studio                 # screen, framed on a backdrop when it finishes
  ${PROG} screen --bg sunset              # studio look with the 'sunset' gradient
  ${PROG} screencam --bg ~/wall.jpg       # backdrop from your own image
  ${PROG} studio clip.mp4 --bg ocean      # restyle an existing video -> clip-studio.mp4

  # control (any mode)
  ${PROG} status                          # what's recording now
  ${PROG} stop                            # finish & save (or click the ⏹ top-panel icon)

  # reusable preset
  ${PROG} save-preset studio screencam --zoom 1.5 --pip tl -q high
  ${PROG} start --preset studio
  ${PROG} stop

NOTES (screen capture) — the backend is auto-detected per session:
  * GNOME on Wayland: captures via org.gnome.Mutter.ScreenCast -> PipeWire ->
    GStreamer (the same path OBS uses) at a true constant frame rate, with the
    mic encoded in the same pipeline so audio/video stay in sync. This replaces
    the old GNOME Shell screencast, which froze to a single frame on some setups
    (notably NVIDIA + Wayland). Needs python3-gi + gstreamer (pipewire/x264/libav).
    Encodes with NVENC on the GPU when available (else CPU x264); force either
    with  RECORD_VENC=nvenc|x264.
  * wlroots (Sway, Hyprland, Wayfire, river): uses 'wf-recorder' — a true
    constant-frame-rate capture, audio muxed in the same pass.
  * Xorg/X11 session: uses ffmpeg x11grab (fixed frame rate, whole screen).
  * KDE Plasma (Wayland): no built-in path — wf-recorder is wlroots-only and
    can't capture KWin. Use a portal recorder (OBS, gpu-screen-recorder).
    Audio and webcam recording still work.
  * Override detection with  RECORD_SCREEN_BACKEND=gnome|wlroots|x11
    and pick a monitor on wlroots with  RECORD_OUTPUT=<output-name> (e.g. eDP-1).
  * Tip: for the smoothest motion, keep something moving (the webcam window in
    'screencam' does this). Fully static regions are held as a still frame.

Env overrides: RECORD_DIR, RECORD_WEBCAM, RECORD_WEBCAM_FMT, RECORD_AUDIO_SRC,
               RECORD_WEBCAM_WINDOW (cam: yes[def] show live preview window / no = none),
               RECORD_NOTIFY (1 = also show desktop notifications on start/stop),
               RECORD_SCREEN_BACKEND, RECORD_OUTPUT, RECORD_VENC, RECORD_CAM_VO,
               RECORD_CAM_SIZES (facecam Ctrl+1..9 level widths, up to 9),
               RECORD_CAM_LEVEL (facecam opening size level 1-9; default 7),
               RECORD_CAM_STEP (facecam arrow-key move step in px; default 40),
               RECORD_COUNTDOWN (get-ready seconds before capture; 0 = off, default 3)
Stop any recording with:  ${PROG} stop  (or the ⏹ top-panel icon). With -F/--foreground,
Enter or Ctrl+C in the terminal stops it instead. Only one recording runs at a time.
__HELP__
}

# ---------------- device enumeration + saved defaults (mic / webcam) --------
# With several cameras or mics, /dev/videoN numbers can shuffle across reboots
# and replugs, so a saved webcam default is stored as its stable /dev/v4l/by-id
# path when one exists. Precedence at record time:
#   command-line flag  >  env var (RECORD_WEBCAM/RECORD_AUDIO_SRC)  >  saved
#   default (set-cam/set-mic)  >  built-in (/dev/video0, system mic).
_cam_list() {  # emit one line per webcam:  <dev>\t<stable-path-or-dev>\t<name>
    local devs=() d l byid name
    while IFS= read -r d; do devs+=("$d"); done < <(
        for d in /dev/video*; do [ -e "$d" ] && echo "$d"; done | sort -V)
    for d in "${devs[@]}"; do
        byid=""
        if [ -d /dev/v4l/by-id ]; then
            for l in /dev/v4l/by-id/*; do
                [ -e "$l" ] || continue
                [ "$(readlink -f "$l")" = "$(readlink -f "$d")" ] && { byid="$l"; break; }
            done
        fi
        name=""
        command -v v4l2-ctl >/dev/null 2>&1 && \
            name=$(v4l2-ctl -d "$d" --info 2>/dev/null | awk -F': ' '/Card type/{print $2; exit}')
        printf '%s\t%s\t%s\n' "$d" "${byid:-$d}" "${name:-}"
    done
}

_mic_list() {  # emit one PulseAudio/PipeWire source name per line
    command -v pactl >/dev/null 2>&1 || return 0
    pactl list short sources 2>/dev/null | awk '{print $2}'
}

_dev_conf_get() {  # _dev_conf_get <cam|mic> -> saved value (possibly empty)
    [ -f "$DEV_CONF" ] || return 0
    sed -n "s/^$1=//p" "$DEV_CONF" 2>/dev/null | tail -n1
}

_dev_conf_set() {  # _dev_conf_set <key> <value>
    mkdir -p "$CFG_DIR"
    local tmp; tmp="$(mktemp "${TMPDIR:-/tmp}/record-dev.XXXXXX")"
    { [ -f "$DEV_CONF" ] && grep -v "^$1=" "$DEV_CONF" 2>/dev/null; true; } >"$tmp"
    printf '%s=%s\n' "$1" "$2" >>"$tmp"
    mv "$tmp" "$DEV_CONF"
}

_dev_conf_unset() {  # _dev_conf_unset <key>
    [ -f "$DEV_CONF" ] || return 0
    local tmp; tmp="$(mktemp "${TMPDIR:-/tmp}/record-dev.XXXXXX")"
    { grep -v "^$1=" "$DEV_CONF" 2>/dev/null; true; } >"$tmp"
    mv "$tmp" "$DEV_CONF"
}

load_saved_devices() {  # apply saved defaults, unless env/flags already chose
    local cam mic
    cam="$(_dev_conf_get cam)"; mic="$(_dev_conf_get mic)"
    [ -z "${RECORD_WEBCAM+x}" ]    && [ -n "$cam" ] && webcam_dev="$cam"
    [ -z "${RECORD_AUDIO_SRC+x}" ] && [ -n "$mic" ] && audio_device="$mic"
    return 0   # never let a false condition above make this (the last cmd) fail under 'set -e'
}

list_devices() {  # 'record devices'  (also 'record --list-devices')
    local cur_cam cur_mic i dev byid name mark
    cur_cam="$(_dev_conf_get cam)"; cur_mic="$(_dev_conf_get mic)"
    echo "Webcams   (remember one with:  $PROG set-cam N):"
    i=0
    while IFS=$'\t' read -r dev byid name; do
        i=$((i+1)); mark=""
        { [ -n "$cur_cam" ] && { [ "$cur_cam" = "$dev" ] || [ "$cur_cam" = "$byid" ]; }; } \
            && mark="   ${c_grn}<- default${c_rst}"
        printf "  %d) %-12s %s%s%s%s\n" "$i" "$dev" "$c_dim" "${name:-}" "$c_rst" "$mark"
        [ "$byid" != "$dev" ] && printf "       %sstable: %s%s\n" "$c_dim" "$byid" "$c_rst"
    done < <(_cam_list)
    [ "$i" = 0 ] && echo "  (none found)"
    echo
    echo "Microphones / audio sources   (remember one with:  $PROG set-mic N):"
    if command -v pactl >/dev/null 2>&1; then
        i=0
        while IFS= read -r name; do
            [ -n "$name" ] || continue
            i=$((i+1)); mark=""
            [ -n "$cur_mic" ] && [ "$cur_mic" = "$name" ] && mark="   ${c_grn}<- default${c_rst}"
            printf "  %d) %s%s\n" "$i" "$name" "$mark"
        done < <(_mic_list)
        [ "$i" = 0 ] && echo "  (none found)"
    else
        echo "  (pactl not available; the system 'default' source will be used)"
    fi
    echo
    echo "  Current defaults:  webcam = ${cur_cam:-/dev/video0 (built-in)}"
    echo "                     mic    = ${cur_mic:-default (system source)}"
    echo "  Clear one with:    $PROG set-cam default   |   $PROG set-mic default"
    echo "  Override just once with  --webcam=…  /  --audio-device NAME  on any command."
}

cmd_set_cam() {
    local sel="${1:-}"
    [ -n "$sel" ] || die "Usage: $PROG set-cam <number | /dev/videoN | path | default>"
    case "$sel" in
        default|none|clear|off) _dev_conf_unset cam; say "Cleared the saved webcam (back to /dev/video0)."; return 0;;
    esac
    local dev byid name target=""
    if [[ "$sel" =~ ^[0-9]+$ ]]; then
        local i=0
        while IFS=$'\t' read -r dev byid name; do
            i=$((i+1)); [ "$i" = "$sel" ] && { target="$byid"; break; }
        done < <(_cam_list)
        [ -n "$target" ] || die "No webcam #$sel. See:  $PROG devices"
    else
        [ -e "$sel" ] || die "No such device: $sel  (see:  $PROG devices)"
        target="$sel"
    fi
    _dev_conf_set cam "$target"
    say "Saved default webcam: $target"
    echo "    Used by:  $PROG screencam  and  $PROG video --webcam   (override with --webcam=…)."
}

cmd_set_mic() {
    local sel="${1:-}"
    [ -n "$sel" ] || die "Usage: $PROG set-mic <number | source-name | default>"
    case "$sel" in
        default|none|clear|off) _dev_conf_unset mic; say "Cleared the saved mic (back to the system default)."; return 0;;
    esac
    local target=""
    if [[ "$sel" =~ ^[0-9]+$ ]]; then
        local i=0 name
        while IFS= read -r name; do
            [ -n "$name" ] || continue
            i=$((i+1)); [ "$i" = "$sel" ] && { target="$name"; break; }
        done < <(_mic_list)
        [ -n "$target" ] || die "No mic #$sel. See:  $PROG devices"
    else
        target="$sel"
    fi
    _dev_conf_set mic "$target"
    say "Saved default mic: $target"
    echo "    Used by every recording with audio (override with --audio-device NAME, or --no-audio)."
}

to_seconds() {
    local t="$1"
    case "$t" in
        *:*:*) local h m s; IFS=: read -r h m s <<<"$t"; echo $((10#$h*3600 + 10#$m*60 + 10#$s));;
        *:*)   local m s;   IFS=: read -r m s   <<<"$t"; echo $((10#$m*60 + 10#$s));;
        *)     echo "$((10#$t))";;
    esac
}

# ============================ background control ============================
notify() {  # notify <summary> <body> [icon] ; opt-in (RECORD_NOTIFY=1) — the tray icon is the default UI
    [ "${RECORD_NOTIFY:-0}" = 1 ] || return 0
    command -v notify-send >/dev/null 2>&1 && \
        notify-send -a "record" -i "${3:-media-record}" "$1" "${2:-}" >/dev/null 2>&1 || true
}

_proc_starttime() {  # kernel start-time (clock ticks since boot) of pid $1, else empty
    # start-time = field 22 of /proc/<pid>/stat. comm (field 2) can contain spaces
    # and ')', so strip through the last ') ' then take field 20 of the rest.
    local st; st=$(cat "/proc/$1/stat" 2>/dev/null) || return 0
    [ -n "$st" ] || return 0
    local rest="${st##*) }"
    awk '{print $20}' <<<"$rest"
}

is_active() {  # true if a background recording is running
    [ -f "$PID_FILE" ] || return 1
    local p; p=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$p" ] || return 1
    kill -0 "$p" 2>/dev/null || return 1
    # Guard against PID reuse: an unrelated process may now hold the recorded pid.
    # Require its kernel start-time to match the one we stored when the pid was ours.
    local want cur
    want=$(cat "$START_FILE" 2>/dev/null || true)
    [ -n "$want" ] || return 0            # no token (e.g. a pre-upgrade run) -> best effort
    cur=$(_proc_starttime "$p")
    [ -z "$cur" ] || [ "$cur" = "$want" ] # can't read /proc now -> assume still ours
}

start_indicator() {  # start_indicator <mode> ; clickable top-panel tray icon with a Stop action
    notify "Recording started" "$1 — stop with:  record stop"
    # A StatusNotifierItem (AppIndicator) shows a ⏹ icon in the top panel; its menu's
    # "Stop recording" writes the stop-flag the runner watches. Needs python3-gi +
    # Ayatana AppIndicator typelib (+ a host, e.g. Ubuntu's AppIndicators extension).
    command -v python3 >/dev/null 2>&1 || return 0
    [ -f "$TRAY_HELPER" ] || return 0
    local started; started=$(sed -n 's/^started=//p' "$META_FILE" 2>/dev/null)
    python3 "$TRAY_HELPER" "$1" "$STOP_FILE" "$PID_FILE" "${started:-0}" </dev/null >/dev/null 2>&1 &
    echo $! >"$IND_FILE"
    return 0
}

stop_indicator() {
    [ -f "$IND_FILE" ] && { kill "$(cat "$IND_FILE")" 2>/dev/null || true; rm -f "$IND_FILE"; }
    return 0                      # never nonzero: runner_cleanup runs under 'set -e'
}

cleanup_preview() {  # close the live facecam window if one is open
    [ -f "$CAM_PID_FILE" ] && { kill "$(cat "$CAM_PID_FILE")" 2>/dev/null || true; rm -f "$CAM_PID_FILE"; }
    return 0                      # never nonzero: runner_cleanup runs under 'set -e'
}

runner_cleanup() {  # EXIT trap for ANY recording: tear down + drop the active-state files
    # Must always reach the rm below, so a `record stop` (or the next run) sees a clean
    # slate. Guarded against 'set -e' aborting partway: each step can't fail the function.
    cleanup_preview || true
    stop_indicator  || true
    local out; out=$(cat "$RESULT_FILE" 2>/dev/null || true)
    if [ -n "$out" ] && [ -s "$out" ]; then
        notify "Recording saved" "$out" media-record
    else
        notify "Recording stopped" "No output was produced." dialog-warning
    fi
    rm -f "$PID_FILE" "$START_FILE" "$STOP_FILE" "$META_FILE" || true
}

startup_countdown() {  # brief "get ready" countdown while the capture pipeline warms up
    # The GNOME/PipeWire handshake (and the facecam window) take ~1-2s to go live, so
    # the first moments after launch would otherwise be lost. Counting down here lets
    # that warmup finish before the user starts. Set RECORD_COUNTDOWN=0 to disable.
    local n="${RECORD_COUNTDOWN:-3}"
    case "$n" in ''|*[!0-9]*) return 0;; esac
    [ "$n" -gt 0 ] || return 0
    [ -t 2 ] || return 0                     # only when stderr is a real terminal
    local i
    for ((i=n; i>=1; i--)); do
        [ "$RSTOP" = 1 ] && break
        printf '\r\033[K  Get ready… %d ' "$i" >&2
        sleep 1
    done
    printf '\r\033[K' >&2
}

run_capture() {  # run argv in `ff`; stop on child exit / duration / stop-flag / Enter / Ctrl+C
    # Always run the capture as a child and stop it ourselves, because some
    # backends (the GNOME helper, wf-recorder) don't self-terminate on --duration.
    "${ff[@]}" </dev/null &
    local ffpid=$!
    trap 'RSTOP=1' INT TERM
    [ "$RECORD_BG" != 1 ] && startup_countdown   # foreground; bg counts down in cmd_start

    local secs=""
    [ -n "$duration" ] && { secs=$(to_seconds "$duration"); say "Will stop after ${secs}s."; }
    if   [ "$RECORD_BG" = 1 ]; then say "Recording in background. Stop with:  $PROG stop"
    elif [ -z "$duration" ];   then say "Recording... stop with:  $PROG stop   (or press Enter / Ctrl+C here)"
    fi

    # Wait for the FIRST of: the capture process ending on its own (a crash, or the
    # user clicking the desktop's own Stop button, which closes the screencast), an
    # explicit stop (stop-flag / Enter / Ctrl+C), or the duration elapsing. Watching
    # the child is what lets us tear down the facecam when the capture dies externally.
    local self_ended=0
    SECONDS=0
    while :; do
        kill -0 "$ffpid" 2>/dev/null || { self_ended=1; break; }
        [ "$RSTOP" = 1 ] && break
        { [ -n "$STOP_WATCH" ] && [ -f "$STOP_WATCH" ]; } && break
        [ -n "$secs" ] && [ "$SECONDS" -ge "$secs" ] && break
        if [ "$RECORD_BG" != 1 ] && [ -z "$duration" ] && [ -t 0 ]; then
            read -r -t 1 _ && break || true   # Enter stops; the 1s timeout is the poll tick
        else
            sleep 0.4
        fi
    done

    trap - INT TERM
    [ "$self_ended" = 0 ] && { kill -INT "$ffpid" 2>/dev/null || true; }  # we stop it -> clean finalise
    wait "$ffpid" 2>/dev/null || true
}

_valid_preset_name() {  # reject path separators / leading dot so a name can't escape PRESET_DIR
    case "$1" in */*|.*|'') return 1;; *) return 0;; esac
}

load_preset() {  # echo the saved args (one per line) for preset $1
    _valid_preset_name "$1" || die "Invalid preset name '$1' (no '/' or leading '.')."
    local f="$PRESET_DIR/$1.conf"
    [ -f "$f" ] || die "No preset named '$1'. See: $PROG presets"
    cat "$f"
}

cmd_start() {
    local -a rargs=()
    if [ "${1:-}" = "--preset" ] || [ "${1:-}" = "-p" ]; then
        [ -n "${2:-}" ] || die "Usage: $PROG start --preset NAME [extra options]"
        local pname="$2"; shift 2
        _valid_preset_name "$pname" || die "Invalid preset name '$pname' (no '/' or leading '.')."
        [ -f "$PRESET_DIR/$pname.conf" ] || die "No preset named '$pname'. See: $PROG presets"
        mapfile -t rargs < <(load_preset "$pname")
        rargs+=("$@")                       # allow overrides after the preset
    else
        rargs=("$@")
    fi
    [ "${#rargs[@]}" -gt 0 ] || die "Usage: $PROG <audio|screen|cam|screencam> [options]   (or start --preset NAME)"
    case "${rargs[0]}" in audio|screen|cam|video|screencam) :;; *) die "needs a mode first: audio, screen, cam or screencam";; esac
    is_active && die "A recording is already running (pid $(cat "$PID_FILE")). Stop it first: $PROG stop"
    mkdir -p "$STATE_DIR"
    rm -f "$STOP_FILE" "$RESULT_FILE" "$PID_FILE" "$START_FILE"
    # the detached runner writes its own PID_FILE/META once it starts
    setsid env RECORD_BG=1 bash "$SELF" __run "${rargs[@]}" >"$LOG_FILE" 2>&1 < /dev/null &
    local i=0
    while [ "$i" -lt 30 ] && ! is_active; do sleep 0.1; i=$((i+1)); done
    if is_active; then
        # The runner is warming up the capture now; count down so it's live before the
        # user starts, then confirm. (RECORD_COUNTDOWN=0 skips straight to the message.)
        startup_countdown
        say "Recording in background (pid $(cat "$PID_FILE")): ${rargs[*]}"
        case "${rargs[0]}" in
            cam|video) echo "    A live webcam preview window opens — it's NOT part of the file (only the camera is recorded)." ;;
            screencam) echo "    A webcam window will open — size it (Ctrl+1..9) & place it; it's recorded in place over the screen." ;;
        esac
        echo "    Stop with:   $PROG stop   (or click the ⏹ icon in the top panel)"
        echo "    Status:      $PROG status"
    else
        warn "Recorder failed to start. Last log lines:"; tail -n 8 "$LOG_FILE" 2>/dev/null >&2
        return 1
    fi
}

cmd_stop() {
    is_active || { warn "No active background recording."; return 0; }
    local p; p=$(cat "$PID_FILE")
    say "Stopping recording (pid $p)…"
    : >"$STOP_FILE"                         # graceful stop signal the runner watches
    local waited=0
    while kill -0 "$p" 2>/dev/null; do
        sleep 0.5; waited=$((waited+1))
        if [ "$waited" -ge 40 ]; then       # 20s: likely still encoding/compositing
            say "Still finalizing (encoding)… you'll get a notification when it's saved."
            return 0
        fi
    done
    local out; out=$(cat "$RESULT_FILE" 2>/dev/null)
    if [ -n "$out" ] && [ -s "$out" ]; then
        local size; size=$(du -h "$out" 2>/dev/null | cut -f1)
        say "Saved: $out  (${size:-?})"
    else
        warn "Recording stopped, but no output was found (see $LOG_FILE)."
    fi
}

cmd_status() {
    if is_active; then
        local p; p=$(cat "$PID_FILE")
        local m started elapsed out
        m=$(sed -n 's/^mode=//p'   "$META_FILE" 2>/dev/null)
        out=$(sed -n 's/^output=//p' "$META_FILE" 2>/dev/null)
        started=$(sed -n 's/^started=//p' "$META_FILE" 2>/dev/null)
        [ -n "$started" ] && elapsed=$(( $(date +%s) - started ))
        local desc
        case "$m" in
            audio)     desc="audio (mic)";;
            screen)    desc="screen only";;
            cam|video) desc="webcam only";;
            screencam) desc="screen + webcam";;
            *)         desc="$m";;
        esac
        say "Recording ACTIVE (pid $p)"
        echo "    mode:    ${m:-?}  —  ${desc}"
        echo "    output:  ${out:-?}"
        [ -n "${elapsed:-}" ] && echo "    elapsed: ${elapsed}s"
        echo "    stop:    $PROG stop   (or click the ⏹ top-panel icon)"
    else
        say "No active recording."
        local out; out=$(cat "$RESULT_FILE" 2>/dev/null)
        [ -n "$out" ] && echo "    last file: $out"
    fi
}

cmd_presets() {
    mkdir -p "$PRESET_DIR"
    local any=no
    say "Saved presets ($PRESET_DIR):"
    for f in "$PRESET_DIR"/*.conf; do
        [ -e "$f" ] || continue
        any=yes
        local n; n=$(basename "$f" .conf)
        printf "  %-16s %s\n" "$n" "$(tr '\n' ' ' <"$f")"
    done
    if [ "$any" = no ]; then echo "  (none yet — create one with: $PROG save-preset NAME <mode> [options])"; fi
    return 0   # last cmd must not fail: 'presets' runs under 'set -e' before the dispatch's exit 0
}

cmd_save_preset() {
    local name="${1:-}"; shift || true
    [ -n "$name" ] || die "Usage: $PROG save-preset NAME <mode> [options]"
    _valid_preset_name "$name" || die "Invalid preset name '$name' (no '/' or leading '.')."
    case "${1:-}" in audio|screen|cam|video|screencam) :;; *) die "A preset must start with a mode: audio, screen, cam or screencam";; esac
    mkdir -p "$PRESET_DIR"
    printf '%s\n' "$@" >"$PRESET_DIR/$name.conf"
    say "Saved preset '$name': $*"
    echo "    Use it:  $PROG start --preset $name"
}

cmd_delete_preset() {
    local name="${1:-}"
    [ -n "$name" ] || die "Usage: $PROG delete-preset NAME"
    _valid_preset_name "$name" || die "Invalid preset name '$name' (no '/' or leading '.')."
    local f="$PRESET_DIR/$name.conf"
    [ -f "$f" ] || die "No preset named '$name'."
    rm -f "$f"; say "Deleted preset '$name'."
}

# ---------------- studio background (CleanShot-style framed look) ----------------
# Post-processing only: the recording is captured normally, then padded, given
# rounded corners + a drop shadow, and composited onto a backdrop. Kept out of the
# live capture path on purpose (per-pixel rounding + blur would risk dropped frames).
_studio_bg_preset() {  # name -> "c0 c1" gradient stops, or nonzero if not a preset
    case "$1" in
        indigo) echo "0x0b1020 0x5b21b6";;  slate)  echo "0x0f172a 0x475569";;
        sunset) echo "0xff7e5f 0xfeb47b";;  ocean)  echo "0x2193b0 0x6dd5ed";;
        forest) echo "0x134e5e 0x71b280";;  grape)  echo "0x41295a 0x2f0743";;
        rose)   echo "0x642b73 0xc6426e";;  mono)   echo "0x111111 0x444444";;
        *) return 1;;
    esac
}

apply_studio() {  # apply_studio <infile> <outfile> ; uses studio_* / fps / vcodec / v_crf / format
    local in="$1" out="$2"
    command -v ffmpeg  >/dev/null 2>&1 || { warn "studio: ffmpeg not found."; return 1; }
    command -v ffprobe >/dev/null 2>&1 || { warn "studio: ffprobe not found."; return 1; }
    local W H
    read -r W H < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height \
                    -of csv=p=0 "$in" 2>/dev/null | tr ',' ' ')
    [ -n "${W:-}" ] && [ -n "${H:-}" ] || { warn "studio: can't read video size of $in."; return 1; }
    local P="${studio_pad:-$((W/16))}" R="${studio_radius:-$((W/60))}"
    local iw=$((W-2*P)) ih=$((H-2*P)) cw ch
    [ "$iw" -lt 2 ] && iw=2; [ "$ih" -lt 2 ] && ih=2
    if [ $((W*ih)) -le $((iw*H)) ]; then ch=$ih; cw=$((W*ih/H)); else cw=$iw; ch=$((H*iw/W)); fi
    cw=$((cw-cw%2)); ch=$((ch-ch%2)); [ "$cw" -lt 2 ] && cw=2; [ "$ch" -lt 2 ] && ch=2
    local ox=$(((W-cw)/2)) oy=$(((H-ch)/2))

    # backdrop input: gradient preset | image file | solid colour
    local -a bgin; local pair c0 c1
    if pair=$(_studio_bg_preset "$studio_bg"); then
        read -r c0 c1 <<<"$pair"
        bgin=(-f lavfi -i "gradients=s=${W}x${H}:c0=${c0}:c1=${c1}:x0=0:y0=0:x1=${W}:y1=${H}")
    elif [ -f "$studio_bg" ]; then
        bgin=(-i "$studio_bg")
    else
        local col="$studio_bg"; case "$col" in \#*) col="0x${col#\#}";; esac
        bgin=(-f lavfi -i "color=c=${col}:s=${W}x${H}")
    fi

    # rounded-corner alpha mask: built once (single frame), reused every video frame
    local mask; mask="$(mktemp --suffix=.png "${TMPDIR:-/tmp}/record-studio-mask.XXXXXX")"
    if ! ffmpeg -hide_banner -loglevel error -f lavfi -i "color=c=black:s=${cw}x${ch}" \
          -vf "format=gray,geq=lum='if(gt(abs(W/2-X),W/2-${R})*gt(abs(H/2-Y),H/2-${R}),if(lte(hypot(abs(W/2-X)-(W/2-${R}),abs(H/2-Y)-(H/2-${R})),${R}),255,0),255)'" \
          -frames:v 1 -y "$mask" </dev/null >/dev/null 2>&1; then
        warn "studio: couldn't build the corner mask."; rm -f "$mask"; return 1
    fi

    # self-contained encoder args (video_encode_args/container_args are defined later in the file)
    local vargs cargs
    case "${vcodec:-libx264}" in
        libvpx-vp9) vargs="-c:v libvpx-vp9 -b:v 0 -crf ${v_crf:-20} -row-mt 1 -pix_fmt yuv420p";;
        *)          vargs="-c:v ${vcodec:-libx264} -preset veryfast -crf ${v_crf:-20} -pix_fmt yuv420p";;
    esac
    case "${format:-mp4}" in mp4|mov) cargs="-movflags +faststart";; *) cargs="";; esac

    local fc bgfit="scale=$W:$H:force_original_aspect_ratio=increase,crop=$W:$H,setsar=1"
    if [ "$studio_shadow" = yes ]; then
        fc="[0:v]scale=$cw:$ch,format=rgba[c];[c][2:v]alphamerge[rc];[rc]split[fg][s];"
        fc+="[s]colorchannelmixer=rr=0:gg=0:bb=0:aa=0.5,gblur=sigma=12[sh];"
        fc+="[1:v]$bgfit[bgz];[bgz][sh]overlay=$ox:$((oy+22)):shortest=1[bgs];"
        fc+="[bgs][fg]overlay=$ox:$oy:shortest=1[outv]"
    else
        fc="[0:v]scale=$cw:$ch,format=rgba[c];[c][2:v]alphamerge[fg];"
        fc+="[1:v]$bgfit[bgz];[bgz][fg]overlay=$ox:$oy:shortest=1[outv]"
    fi

    say "Applying studio background (bg=$studio_bg, pad=$P, radius=$R, shadow=$studio_shadow)…"
    # shellcheck disable=SC2086
    if ffmpeg -hide_banner -loglevel error -y -i "$in" "${bgin[@]}" -i "$mask" \
         -filter_complex "$fc" -map "[outv]" -map 0:a? $vargs -r "$fps" -c:a copy $cargs "$out" </dev/null; then
        rm -f "$mask"; return 0
    fi
    rm -f "$mask"; warn "studio: compositing failed."; return 1
}

maybe_studio() {  # run the studio pass in place on $output, for screen/screencam with --studio
    [ "$studio" = yes ] || return 0
    [ -s "$output" ] || return 0
    local tmp; tmp="$(mktemp --suffix=".$ext" "${TMPDIR:-/tmp}/record-studio.XXXXXX")"
    if apply_studio "$output" "$tmp" && [ -s "$tmp" ]; then
        mv -f "$tmp" "$output"
    else
        rm -f "$tmp"; warn "Studio pass failed; kept the plain recording ($output)."
    fi
    return 0
}

cmd_studio() {  # record studio <input> [output] [--bg .. --padding .. --radius .. --no-shadow]
    local input="" out=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --bg|--background) studio_bg="$2"; shift 2;;
            --padding|--pad)   [[ "$2" =~ ^[0-9]+$ ]] || die "--padding must be a number (pixels)."; studio_pad="$2"; shift 2;;
            --radius)          [[ "$2" =~ ^[0-9]+$ ]] || die "--radius must be a number (pixels)."; studio_radius="$2"; shift 2;;
            --shadow)          studio_shadow="yes"; shift;;
            --no-shadow)       studio_shadow="no"; shift;;
            -h|--help)         usage; exit 0;;
            -*)                die "Unknown studio option: $1";;
            *) if [ -z "$input" ]; then input="$1"; elif [ -z "$out" ]; then out="$1"; else die "studio: too many arguments ('$1')."; fi; shift;;
        esac
    done
    [ -n "$input" ] || die "Usage: $PROG studio <input-video> [output] [--bg NAME|#hex|image] [--padding PX] [--radius PX] [--no-shadow]"
    [ -f "$input" ] || die "No such file: $input"
    command -v ffprobe >/dev/null 2>&1 || die "studio needs ffprobe (install ffmpeg)."
    if [ -z "$out" ]; then
        local d b e; d="$(dirname "$input")"; b="$(basename "$input")"; e="${b##*.}"; b="${b%.*}"
        out="$d/${b}-studio.${e}"
    fi
    # derive encode settings apply_studio reads from globals
    fps="$(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 "$input" 2>/dev/null \
           | awk -F/ 'NR==1{ if ($2>0) printf "%d",$1/$2; else printf "%s",$1 }')"
    { [ -n "$fps" ] && [ "$fps" -gt 0 ] 2>/dev/null; } || fps=30
    format="${out##*.}"; format="${format,,}"
    case "$format" in mp4|mov|mkv) vcodec="libx264";; webm) vcodec="libvpx-vp9";; *) format="mp4"; vcodec="libx264"; out="${out%.*}.mp4";; esac
    v_crf=20
    apply_studio "$input" "$out" || die "Studio pass failed."
    [ -s "$out" ] || die "No output produced."
    local size; size=$(du -h "$out" 2>/dev/null | cut -f1)
    say "Saved: $out  (${size:-?})"
}

# ---------- top-level command dispatch ----------
case "${1:-}" in
    start)                   shift; cmd_start "$@"; exit $?;;
    stop)                    shift; cmd_stop; exit $?;;
    status)                  shift; cmd_status; exit $?;;
    presets|list-presets)    shift; cmd_presets; exit 0;;
    save-preset)             shift; cmd_save_preset "$@"; exit $?;;
    delete-preset|rm-preset) shift; cmd_delete_preset "$@"; exit $?;;
    devices|list-devices)    shift; list_devices; exit 0;;
    set-cam|set-camera|set-webcam) shift; cmd_set_cam "$@"; exit $?;;
    set-mic|set-microphone|set-audio) shift; cmd_set_mic "$@"; exit $?;;
    studio)                  shift; cmd_studio "$@"; exit $?;;
    __run)                   shift; RECORD_BG=1; STOP_WATCH="$STOP_FILE";;  # fall through to record
esac

# ---------- parse args ----------
[ $# -eq 0 ] && { usage; exit 0; }
case "${1:-}" in
    audio|screen|cam|video|screencam)
        mode="$1"; [ "$mode" = video ] && mode=cam    # 'video' is a back-compat alias for 'cam'
        # Detach by default (free the terminal, like 'record start') UNLESS we are already the
        # detached runner (__run), or the user asked to stay in the foreground with -F/--foreground.
        if [ "$RECORD_BG" != 1 ]; then
            _fg=no
            for _a in "$@"; do case "$_a" in -F|--foreground) _fg=yes;; esac; done
            [ "$_fg" = no ] && { cmd_start "$@"; exit $?; }
        fi
        shift ;;
    -h|--help)   usage; exit 0;;
    --list-devices) list_devices; exit 0;;
    *) die "First argument must be 'audio', 'screen', 'cam' or 'screencam' (got '${1}'). Try: $PROG --help";;
esac

load_saved_devices   # fill in saved default mic/webcam; flags below still override

while [ $# -gt 0 ]; do
    case "$1" in
        -o|--output)        output="$2"; shift 2;;
        -f|--format)        format="${2,,}"; shift 2;;
        -q|--quality)       quality="${2,,}"; shift 2;;
        -c|--compression)   compression="$2"; shift 2;;
        -t|--duration)      [[ "$2" =~ ^[0-9]+(:[0-9]+){0,2}$ ]] || die "--duration must be SEC or [hh:]mm:ss (got '$2')."; duration="$2"; shift 2;;
        -r|--resolution)    resolution="${2,,}"; shift 2;;
        --ratio)            ratio="$2"; shift 2;;
        --fps)              fps="$2"; shift 2;;
        --screen)           vsource="screen"; shift;;
        --webcam)           vsource="webcam"; shift;;
        --webcam=*)         vsource="webcam"; webcam_dev="${1#*=}"; shift;;
        --device)           webcam_dev="$2"; vsource="webcam"; shift 2;;
        --window)           webcam_window="yes"; shift;;
        --no-window|--raw)  webcam_window="no"; shift;;
        --no-audio)         audio_enabled="no"; shift;;
        --audio|--with-audio) audio_enabled="yes"; shift;;
        --audio-device)     audio_device="$2"; shift 2;;
        --facecam|--webcam-overlay) mode="screencam"; shift;;
        --pip)              pip_pos="${2,,}"; shift 2;;
        --pip-width)        pip_width="$2"; pip_width_set="yes"; shift 2;;
        --pip-margin)       pip_margin="$2"; shift 2;;
        --zoom|--cam-zoom)  cam_zoom="$2"; shift 2;;
        --mirror)           cam_mirror="yes"; shift;;
        --no-mirror)        cam_mirror="no"; shift;;
        --studio)           studio="yes"; shift;;
        --no-studio)        studio="no"; shift;;
        --bg|--background)  studio_bg="$2"; studio="yes"; shift 2;;
        --padding|--pad)    [[ "$2" =~ ^[0-9]+$ ]] || die "--padding must be a number (pixels)."; studio_pad="$2"; studio="yes"; shift 2;;
        --radius)           [[ "$2" =~ ^[0-9]+$ ]] || die "--radius must be a number (pixels)."; studio_radius="$2"; studio="yes"; shift 2;;
        --shadow)           studio_shadow="yes"; shift;;
        --no-shadow)        studio_shadow="no"; shift;;
        --overlay|--no-overlay|--overlay-all) shift;;   # removed feature; accepted & ignored
        --open)             open_after="yes"; shift;;
        -F|--foreground)    shift;;   # routing handled above; stay in the terminal (Enter/Ctrl+C to stop)
        -y|--yes)           overwrite="yes"; shift;;
        --list-devices)     list_devices; exit 0;;
        -h|--help)          usage; exit 0;;
        *) die "Unknown option: $1 (try: $PROG --help)";;
    esac
done

# The mode fixes what gets recorded (stray --screen/--webcam flags are ignored):
#   audio      = mic only
#   screen     = the display only, no webcam
#   cam        = the webcam device only (never the screen)
#   screencam  = the display + a live webcam window (= screen + cam; webcam always on)
case "$mode" in
    screen)    vsource="screen" ;;
    cam)       vsource="webcam" ;;
    screencam) vsource="screen" ;;   # screencam has its own branch; the facecam is separate
esac

command -v ffmpeg >/dev/null 2>&1 || die "ffmpeg not found. Re-run record-setup.sh."

# validate zoom (number >= 1) and build the centered-crop filter it implies
cam_zoom="${cam_zoom/,/.}"   # accept a comma-typed decimal in comma locales
[[ "$cam_zoom" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "--zoom must be a number (e.g. 1.5, 2)."
LC_ALL=C awk "BEGIN{exit !($cam_zoom >= 1)}" || die "--zoom must be 1 or greater."
zoom_crop=""
LC_ALL=C awk "BEGIN{exit !($cam_zoom > 1)}" && zoom_crop="crop=iw/${cam_zoom}:ih/${cam_zoom}"

# ---------- resolve format + codecs ----------
if [ -z "$format" ]; then
    [ "$mode" = audio ] && format="mp3" || format="mp4"
fi

vcodec=""; acodec=""; ext="$format"
if [ "$mode" = audio ]; then
    case "$format" in
        mp3)  acodec="libmp3lame";;
        m4a)  acodec="aac";;
        opus) acodec="libopus";;
        ogg)  acodec="libvorbis";;
        flac) acodec="flac";;
        wav)  acodec="pcm_s16le";;
        *) die "Unsupported audio format '$format'. Use: mp3 m4a opus ogg flac wav";;
    esac
else
    case "$format" in
        mp4|mov) vcodec="libx264"; acodec="aac";;
        mkv)     vcodec="libx264"; acodec="aac";;
        webm)    vcodec="libvpx-vp9"; acodec="libopus";;
        *) die "Unsupported video format '$format'. Use: mp4 mkv mov webm";;
    esac
fi

# ---------- quality maps ----------
# video CRF
case "$quality" in
    low)    v_crf=30; a_kbps=128;;
    medium) v_crf=26; a_kbps=192;;
    high)   v_crf=20; a_kbps=256;;
    *) die "Invalid --quality '$quality' (use low|medium|high)";;
esac
if [ -n "$compression" ]; then
    [[ "$compression" =~ ^[0-9]+$ ]] || die "--compression must be a number."
    if [ "$mode" = audio ]; then a_kbps="$compression"; else v_crf="$compression"; fi
fi

# ---------- output path ----------
mkdir -p "$REC_DIR"
if [ -z "$output" ]; then
    ts=$(date +%Y%m%d-%H%M%S)
    output="$REC_DIR/${mode}-${ts}.${ext}"
else
    case "$output" in /*|./*|../*) :;; *) : ;; esac
fi
if [ -e "$output" ] && [ "$overwrite" != yes ]; then
    printf "Output '%s' exists. Overwrite? [y/N] " "$output"
    read -r ans || true
    case "$ans" in y|Y|yes) :;; *) die "Aborted.";; esac
fi
mkdir -p "$(dirname "$output")"

# ---------- helpers for video filters ----------
build_vf() {
    local vf=()
    if [ -n "$ratio" ]; then
        local rw rh
        IFS=: read -r rw rh <<<"${ratio/\//:}"
        [ -n "$rw" ] && [ -n "$rh" ] || die "--ratio must look like 16:9"
        vf+=("crop='min(iw,ih*${rw}/${rh})':'min(ih,iw*${rh}/${rw})'")
    fi
    if [ -n "$resolution" ]; then
        local rw rh; IFS=x read -r rw rh <<<"$resolution"
        [ -n "$rw" ] && [ -n "$rh" ] || die "--resolution must look like 1280x720"
        vf+=("scale=${rw}:${rh}:flags=lanczos")
    fi
    local IFS=,; echo "${vf[*]}"
}

video_encode_args() {
    # emit video encoder args honoring codec + crf
    if [ "$vcodec" = "libvpx-vp9" ]; then
        printf '%s' "-c:v libvpx-vp9 -b:v 0 -crf $v_crf -row-mt 1 -pix_fmt yuv420p"
    else
        printf '%s' "-c:v $vcodec -preset veryfast -crf $v_crf -pix_fmt yuv420p"
    fi
}

container_args() {
    case "$format" in
        mp4|mov) printf '%s' "-movflags +faststart";;
        *) printf '';;
    esac
}

audio_encode_args() {
    if [ "$acodec" = "flac" ] || [ "$acodec" = "pcm_s16le" ]; then
        printf '%s' "-c:a $acodec"
    else
        printf '%s' "-c:a $acodec -b:a ${a_kbps}k"
    fi
}

finish() {
    [ "$RECORD_BG" = 1 ] && mkdir -p "$STATE_DIR" && echo "$output" >"$RESULT_FILE"
    if [ -s "$output" ]; then
        local size; size=$(du -h "$output" | cut -f1)
        say "Saved: $output  (${size})"
        if [ "$open_after" = yes ] && [ "$RECORD_BG" != 1 ] && command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$output" >/dev/null 2>&1 &
        fi
    else
        [ "$RECORD_BG" = 1 ] && { warn "No output produced ($output)."; return 0; }
        die "No output produced ($output)."
    fi
}

detect_screen_backend() {   # -> gnome | wlroots | kde | x11 | unknown
    local st="${XDG_SESSION_TYPE:-}" de="${XDG_CURRENT_DESKTOP:-}"; de="${de,,}"
    if [ "$st" = wayland ]; then
        if command -v gdbus >/dev/null 2>&1 && gdbus introspect --session \
             --dest org.gnome.Mutter.ScreenCast \
             --object-path /org/gnome/Mutter/ScreenCast >/dev/null 2>&1; then
            echo gnome; return; fi
        case "$de" in *gnome*) echo gnome; return;; esac
        case "$de" in
            *sway*|*hyprland*|*wayfire*|*river*|*labwc*|*wlroots*) echo wlroots; return;;
            *kde*|*plasma*) echo kde; return;;
        esac
        local c
        for c in sway Hyprland wayfire river labwc; do
            pgrep -x "$c" >/dev/null 2>&1 && { echo wlroots; return; }
        done
        pgrep -x kwin_wayland >/dev/null 2>&1 && { echo kde; return; }
        echo unknown; return
    fi
    [ -n "${DISPLAY:-}" ] && { echo x11; return; }
    echo unknown
}

# SCREEN_AREA="X,Y,WxH" restricts capture to a screen rectangle (used by 'video --webcam'
# to record just the live webcam window). Unset = whole monitor. Sets gx gy gw gh.
_area_parts() {   # echo "gx gy gw gh" from SCREEN_AREA, or nothing if unset/bad
    local a="${SCREEN_AREA:-}"; [ -n "$a" ] || return 1
    a="${a%%@*}"                     # drop any @rootW,rootH suffix (GNOME-only mapping hint)
    local x="${a%%,*}" r="${a#*,}"; local y="${r%%,*}" wh="${r##*,}"
    local w="${wh%x*}" h="${wh#*x}"
    [[ "$x" =~ ^-?[0-9]+$ && "$y" =~ ^-?[0-9]+$ && "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || return 1
    echo "$x $y $w $h"
}

do_screen_record() {  # capture the whole screen (+mic) to $output; blocks until stop
    if [ -n "${SCREEN_AREA:-}" ]; then say "Recording screen region $SCREEN_AREA -> $format  (audio: $audio_enabled)"
    else say "Recording screen -> $format  (audio: $audio_enabled)"; fi
    local backend="${RECORD_SCREEN_BACKEND:-$(detect_screen_backend)}"
    case "$backend" in
        gnome)   _screen_gnome ;;
        wlroots) _screen_wfrecorder ;;
        x11)     _screen_x11 ;;
        kde)     die "KDE Plasma (Wayland): wf-recorder can't capture KWin — it is wlroots-only
(Sway, Hyprland, Wayfire, river). KDE records through xdg-desktop-portal, so use a
portal recorder such as OBS Studio (install the obs-studio package) or gpu-screen-recorder.
Audio-only and webcam recording still work here. If your KDE session really does
provide wlr-screencopy, force it with:  RECORD_SCREEN_BACKEND=wlroots" ;;
        *) die "No screen-capture backend for this session (type='${XDG_SESSION_TYPE:-?}',
desktop='${XDG_CURRENT_DESKTOP:-?}'). Force one with RECORD_SCREEN_BACKEND=gnome|wlroots|x11,
or log in to an Xorg session." ;;
    esac
}

_screen_gnome() {   # GNOME Wayland: org.gnome.Mutter.ScreenCast -> PipeWire -> GStreamer
    # The old org.gnome.Shell.Screencast delivers only ONE frame on some setups
    # (notably NVIDIA + Wayland), freezing the whole clip. The Mutter.ScreenCast
    # path (the same one OBS uses) delivers continuous frames. A small python
    # helper keeps the D-Bus session alive while GStreamer encodes H.264 (+ AAC
    # mic, captured in the same pipeline so audio/video stay in sync).
    command -v python3 >/dev/null 2>&1 || die "python3 needed for GNOME screen capture. Re-run record-setup.sh."
    python3 -c 'import gi' 2>/dev/null  || die "python3-gi missing — re-run record-setup.sh to install it."
    command -v gst-launch-1.0 >/dev/null 2>&1 || die "GStreamer missing — re-run record-setup.sh to install the GStreamer packages."
    gst-inspect-1.0 pipewiresrc >/dev/null 2>&1 || die "GStreamer pipewiresrc missing — re-run record-setup.sh to install it."
    gst-inspect-1.0 x264enc     >/dev/null 2>&1 || die "GStreamer x264enc missing — re-run record-setup.sh to install it."
    [ -f "$MUTTER_HELPER" ] || die "screencast helper missing ($MUTTER_HELPER). Re-run record-setup.sh."

    local tmp_video; tmp_video="$(mktemp --suffix=.mkv "${TMPDIR:-/tmp}/record-screen.XXXXXX")"; rm -f "$tmp_video"
    local conn="${RECORD_OUTPUT:-}"              # '' = primary monitor, or a connector e.g. HDMI-1
    local cur=1                                  # record the mouse cursor…
    if [ -n "${SCREEN_AREA:-}" ]; then conn="area:${SCREEN_AREA}"; cur=0; fi  # …but not over a webcam window
    local a_arg="-"; [ "$audio_enabled" = yes ] && a_arg="$audio_device"

    # Video encoder: NVENC on the GPU when it actually works, else CPU x264.
    # Override with RECORD_VENC=nvenc|x264.
    local venc="${RECORD_VENC:-}"
    if [ -z "$venc" ]; then
        # functional probe (NVENC needs a real GPU + a minimum frame size)
        if ffmpeg -hide_banner -f lavfi -i color=c=black:s=256x256:d=0.1:r=30 \
             -pix_fmt yuv420p -c:v h264_nvenc -f null - >/dev/null 2>&1; then venc=nvenc; else venc=x264; fi
    fi

    say "Recording screen (GNOME → Mutter/PipeWire, ${fps} fps, ${venc})…"
    # run_capture stops the helper with SIGINT (foreground: Ctrl+C), which cleanly
    # finalises the file via GStreamer's EOS.
    ff=(python3 "$MUTTER_HELPER" "$conn" "$fps" "$cur" "$v_crf" "$tmp_video" "$a_arg" "$venc")
    run_capture

    [ -s "$tmp_video" ] || die "GNOME screen capture produced no data.
If this persists, the GNOME/driver combo may block Mutter.ScreenCast — try OBS, or
force another backend:  RECORD_SCREEN_BACKEND=x11"

    if [ -z "$vf_chain" ] && { [ "$format" = mp4 ] || [ "$format" = mkv ] || [ "$format" = mov ]; }; then
        say "Finalising $format (no re-encode)…"
        local a_map=(); [ "$audio_enabled" = yes ] && a_map=(-map 0:a? -c:a copy)
        # shellcheck disable=SC2046
        ffmpeg -hide_banner -loglevel warning -y -i "$tmp_video" \
            -map 0:v -c:v copy "${a_map[@]}" $(container_args) "$output" || true
    else
        say "Encoding to $format…"
        local a_map=(); [ "$audio_enabled" = yes ] && a_map=(-map 0:a? $(audio_encode_args))
        # shellcheck disable=SC2046
        ffmpeg -hide_banner -loglevel warning -stats -y -i "$tmp_video" \
            -map 0:v "${vf_args[@]}" $(video_encode_args) -r "$fps" \
            "${a_map[@]}" $(container_args) "$output" || true
    fi
    rm -f "$tmp_video"
}

_screen_wfrecorder() {   # wlroots (Sway/Hyprland/Wayfire/river): true constant-FPS capture
    command -v wf-recorder >/dev/null 2>&1 \
        || die "wf-recorder not found (needed for Sway/Hyprland/wlroots).
Install wf-recorder (re-run record-setup.sh, or use your package manager)."
    local vcodec="libx264" extra=(-p preset=veryfast)
    [ "$format" = webm ] && { vcodec="libvpx-vp9"; extra=(); }
    # wf-recorder can't scale/crop; for --ratio/-r capture to a temp file then transcode
    local target="$output" tmp="" need_tx=no
    if [ -n "$vf_chain" ]; then
        need_tx=yes
        tmp="$(mktemp --suffix=.mkv "${TMPDIR:-/tmp}/record-screen.XXXXXX")"
        target="$tmp"
    fi
    local aflag=()
    if [ "$audio_enabled" = yes ]; then
        if [ -n "$audio_device" ] && [ "$audio_device" != default ]; then
            aflag=(-a "$audio_device"); else aflag=(-a); fi
    fi
    local oflag=(); [ -n "${RECORD_OUTPUT:-}" ] && oflag=(-o "$RECORD_OUTPUT")  # pick a monitor
    local gflag=() parts
    if parts="$(_area_parts)"; then                 # capture just the webcam window region
        read -r gx gy gw gh <<<"$parts"; gflag=(-g "${gx},${gy} ${gw}x${gh}"); oflag=()
    fi
    ff=(wf-recorder -f "$target" -r "$fps" -x yuv420p -c "$vcodec" -p crf="$v_crf"
        "${extra[@]}" "${gflag[@]}" "${oflag[@]}" "${aflag[@]}")
    run_capture   # on stop, SIGINT makes wf-recorder finalise the file
    [ -s "$target" ] || die "wf-recorder produced no data — is this really a wlroots session?
(override with RECORD_SCREEN_BACKEND=gnome|wlroots|x11)."
    if [ "$need_tx" = yes ]; then
        say "Encoding to $format ..."
        local a_map=()
        [ "$audio_enabled" = yes ] && a_map=(-map 0:a? $(audio_encode_args))
        # shellcheck disable=SC2046
        ffmpeg -hide_banner -loglevel warning -stats -y -i "$tmp" \
            -map 0:v "${vf_args[@]}" $(video_encode_args) -r "$fps" \
            "${a_map[@]}" $(container_args) "$output" || true
        rm -f "$tmp"
    fi
}

_screen_x11() {   # Xorg session: ffmpeg x11grab, already constant frame rate
        local display="${DISPLAY:-:0}" size=""
        command -v xrandr >/dev/null 2>&1 && size=$(xrandr 2>/dev/null | awk '/\*/{print $1; exit}')
        local cap_size=(); [ -n "$size" ] && cap_size=(-video_size "$size")
        local mouse=() parts
        if parts="$(_area_parts)"; then                 # capture just the webcam window region
            read -r gx gy gw gh <<<"$parts"
            cap_size=(-video_size "${gw}x${gh}"); display="${display}+${gx},${gy}"; mouse=(-draw_mouse 0)
        fi
        local dur_args=(); [ -n "$duration" ] && dur_args=(-t "$duration")
        local a_in=() a_map=()
        if [ "$audio_enabled" = yes ]; then
            a_in=(-f pulse -thread_queue_size 1024 -i "$audio_device")
            a_map=(-map 1:a $(audio_encode_args))
        fi
        # shellcheck disable=SC2046
        ff=(ffmpeg -hide_banner -loglevel warning -stats
            -f x11grab -thread_queue_size 1024 -framerate "$fps" "${mouse[@]}" "${cap_size[@]}" -i "$display"
            "${a_in[@]}" "${dur_args[@]}"
            -map 0:v "${vf_args[@]}" $(video_encode_args) -r "$fps"
            "${a_map[@]}" $(container_args) -y "$output")
        run_capture
}

start_cam_preview() {  # open a live, draggable, on-top webcam window (recorded in place)
    local cam_cap="${RECORD_WEBCAM_SIZE:-1280x720}" cam_fmt="${RECORD_WEBCAM_FMT:-mjpeg}"
    mkdir -p "$STATE_DIR"

    # --- facecam size ladder (Ctrl+1..9) + opening size ---
    # 9 levels of window width. Default follows standard monitor widths; override the whole
    # ladder with RECORD_CAM_SIZES="w1,w2,.." (up to 9, mapped to Ctrl+1..N). The window OPENS
    # at level RECORD_CAM_LEVEL (default 7 = 1920px), unless --pip-width was given explicitly.
    local cam_w="${cam_cap%x*}"; [[ "$cam_w" =~ ^[0-9]+$ ]] || cam_w=1280
    local -a widths=()
    if [ -n "${RECORD_CAM_SIZES:-}" ]; then
        IFS=, read -r -a widths <<<"$RECORD_CAM_SIZES"
    else
        widths=(1024 1280 1366 1440 1600 1680 1920 2560 3840)   # standard monitor widths
    fi
    local init_w="$pip_width"
    if [ "${pip_width_set:-no}" != yes ]; then
        local lvl="${RECORD_CAM_LEVEL:-7}"
        case "$lvl" in ''|*[!0-9]*) lvl=7;; esac
        [ "$lvl" -lt 1 ] && lvl=1
        [ "$lvl" -gt "${#widths[@]}" ] && lvl="${#widths[@]}"
        [[ "${widths[lvl-1]:-}" =~ ^[0-9]+$ ]] && init_w="${widths[lvl-1]}"
    fi

    local geo
    case "$pip_pos" in
        br) geo="${init_w}-${pip_margin}-${pip_margin}";;
        bl) geo="${init_w}+${pip_margin}-${pip_margin}";;
        tr) geo="${init_w}-${pip_margin}+${pip_margin}";;
        tl) geo="${init_w}+${pip_margin}+${pip_margin}";;
    esac
    if command -v mpv >/dev/null 2>&1; then
        local vf=""
        [ -n "$zoom_crop" ] && vf="$zoom_crop"
        [ "$cam_mirror" = yes ] && vf="${vf:+$vf,}hflip"
        local vfopt=(); [ -n "$vf" ] && vfopt=(--vf="$vf")
        # Resize hotkeys: Ctrl+1 .. Ctrl+9 step the facecam across the size ladder built above.
        # Ctrl+<n> is free of GNOME/Ubuntu bindings (Super+number is the dock, Alt+number switches
        # Ptyxis terminal tabs, Ctrl+Super / Shift+Super are the dock too). window-scale is relative
        # to the camera's native width, so each level's target pixels -> scale (LC_ALL=C: comma-locale safe).
        local icf="$STATE_DIR/facecam-input.conf" inopt=()
        if : >"$icf" 2>/dev/null; then
            local n=0 w
            for w in "${widths[@]}"; do
                n=$((n+1)); [ "$n" -gt 9 ] && break
                [[ "$w" =~ ^[0-9]+$ ]] || continue
                printf 'ctrl+%d set window-scale %s\n' "$n" \
                    "$(LC_ALL=C awk "BEGIN{printf \"%.4f\", $w/$cam_w}")" >>"$icf"
            done
            # Move hotkeys (keyboard positioning, via xdotool on XWayland):
            #   arrows   = nudge the window by a step;  Home/PgUp/End/PgDn = snap to a corner.
            if [ -f "$MOVE_HELPER" ] && command -v xdotool >/dev/null 2>&1; then
                {
                    printf 'LEFT  run "%s" left\n'  "$MOVE_HELPER"
                    printf 'RIGHT run "%s" right\n' "$MOVE_HELPER"
                    printf 'UP    run "%s" up\n'    "$MOVE_HELPER"
                    printf 'DOWN  run "%s" down\n'  "$MOVE_HELPER"
                    printf 'HOME  run "%s" tl\n'    "$MOVE_HELPER"
                    printf 'PGUP  run "%s" tr\n'    "$MOVE_HELPER"
                    printf 'END   run "%s" bl\n'    "$MOVE_HELPER"
                    printf 'PGDWN run "%s" br\n'    "$MOVE_HELPER"
                    printf 'ctrl+0 run "%s" center\n' "$MOVE_HELPER"
                } >>"$icf"
            fi
            inopt=(--input-conf="$icf")
        fi
        # force XWayland (env -u WAYLAND_DISPLAY) so --ontop is honoured; GNOME still records it.
        # Use the software X11 VO (not the default Vulkan gpu-next) and no hwdec: the preview is
        # tiny, so CPU cost is trivial, and this keeps it off the GPU the screen encoder (NVENC)
        # is busy with — the Vulkan VO could stall its render loop under that load and freeze the
        # facecam to a single frame while the screen kept recording. --vo overridable via RECORD_CAM_VO.
        env -u WAYLAND_DISPLAY mpv \
            --no-border --ontop --on-all-workspaces --window-dragging=yes \
            --no-osc --really-quiet --no-input-terminal --cursor-autohide=no \
            --title="facecam — drag me" --geometry="$geo" --no-audio \
            --vo="${RECORD_CAM_VO:-x11}" --hwdec=no --profile=low-latency \
            "${inopt[@]}" \
            --demuxer-lavf-o=input_format="$cam_fmt",video_size="$cam_cap" \
            "${vfopt[@]}" "av://v4l2:$webcam_dev" </dev/null >/dev/null 2>&1 &
        echo $! >"$CAM_PID_FILE"
    elif command -v ffplay >/dev/null 2>&1; then
        local vfopt=(); [ -n "$zoom_crop" ] && vfopt=(-vf "$zoom_crop")
        [ "$cam_mirror" = yes ] && vfopt=(-vf "${zoom_crop:+$zoom_crop,}hflip")
        env -u WAYLAND_DISPLAY ffplay -hide_banner -loglevel error \
            -f v4l2 -input_format "$cam_fmt" -video_size "$cam_cap" \
            -window_title "facecam (drag me)" -x "$init_w" -alwaysontop \
            "${vfopt[@]}" -i "$webcam_dev" </dev/null >/dev/null 2>&1 &
        echo $! >"$CAM_PID_FILE"
        warn "Using ffplay preview (has a title bar; drag by it). Install mpv for a borderless window."
    else
        die "The live facecam needs 'mpv' (best) or 'ffplay'. Install mpv, then re-run record-setup.sh."
    fi
}

# ---- active-recording bookkeeping (EVERY recording, foreground or background) ----
# Registering the pid + stop-flag for foreground runs too — not just those launched
# with 'record start' — is what makes ONE `record stop` end ANY recording (audio,
# video or screencam), from any terminal, the same way. Foreground runs still also
# stop on Enter / Ctrl+C in their own terminal; this just adds the unified path.
mkdir -p "$STATE_DIR"
if [ "$RECORD_BG" != 1 ]; then
    # Don't clobber an already-running recording; clear any stale stop-flag.
    if is_active && [ "$(cat "$PID_FILE" 2>/dev/null)" != "$$" ]; then
        die "A recording is already running (pid $(cat "$PID_FILE")). Stop it first: $PROG stop"
    fi
    rm -f "$STOP_FILE"
fi
STOP_WATCH="$STOP_FILE"
_proc_starttime "$$" >"$START_FILE"   # write the token BEFORE the pid so is_active never sees a pid without it
echo $$ >"$PID_FILE"
{ echo "mode=$mode"; echo "output=$output"; echo "started=$(date +%s)"; } >"$META_FILE"
echo "$output" >"$RESULT_FILE"
trap 'RSTOP=1' INT TERM
trap runner_cleanup EXIT      # removes pid/stop/meta + closes preview on any exit
start_indicator "$mode"

# ===========================================================================
# AUDIO
# ===========================================================================
if [ "$mode" = audio ]; then
    say "Recording audio from source '$audio_device' -> $format"
    dur_args=(); [ -n "$duration" ] && dur_args=(-t "$duration")
    # shellcheck disable=SC2046
    ff=(ffmpeg -hide_banner -loglevel warning -stats
        -f pulse -thread_queue_size 1024 -i "$audio_device"
        "${dur_args[@]}" -ac 2 $(audio_encode_args) -y "$output")
    run_capture
    finish
    exit 0
fi

# ===========================================================================
# VIDEO
# ===========================================================================
vf_chain="$(build_vf)"
vf_args=(); [ -n "$vf_chain" ] && vf_args=(-vf "$vf_chain")

# -------- screencam: screen recording with a LIVE, draggable webcam window --------
if [ "$mode" = screencam ]; then
    [ -e "$webcam_dev" ] || die "Webcam '$webcam_dev' not found. Try: $PROG --list-devices"
    case "$pip_pos" in br|bl|tr|tl) :;; *) die "--pip must be br, bl, tr or tl";; esac
    [[ "$pip_width"  =~ ^[0-9]+$ ]] || die "--pip-width must be a number (pixels)."
    [[ "$pip_margin" =~ ^[0-9]+$ ]] || die "--pip-margin must be a number (pixels)."

    say "Opening live facecam — drag it anywhere; it is recorded exactly where you place it."
    start_cam_preview
    sleep 1                      # let the window appear before capture begins

    do_screen_record             # captures the whole screen (facecam window included) + mic

    cleanup_preview              # close the window promptly; runner_cleanup (EXIT) is the backstop
    maybe_studio                 # --studio: frame the recording on a backdrop (in place)
    finish
    exit 0
fi

# -------- webcam (records the CAMERA itself; the screen is never included) --------
if [ "$vsource" = webcam ]; then
    [ -e "$webcam_dev" ] || die "Webcam '$webcam_dev' not found. Try: $PROG --list-devices"

    cam_size="${resolution:-1280x720}"      # capture + base output size
    cam_fmt="${RECORD_WEBCAM_FMT:-mjpeg}"    # MJPEG -> smooth fps; set RECORD_WEBCAM_FMT=yuyv422 for raw
    # Filters applied to the FILE: optional digital zoom (rescaled back), then aspect-ratio crop.
    cam_vf_list=()
    [ -n "$zoom_crop" ] && cam_vf_list+=("$zoom_crop" "scale=${cam_size%x*}:-2")
    if [ -n "$ratio" ]; then
        rw=${ratio%%[:/]*}; rh=${ratio##*[:/]}
        cam_vf_list+=("crop='min(iw,ih*${rw}/${rh})':'min(ih,iw*${rh}/${rw})'")
    fi
    cam_vf_args=()
    ((${#cam_vf_list[@]})) && cam_vf_args=(-vf "$(IFS=,; echo "${cam_vf_list[*]}")")

    # Live preview WITHOUT opening the camera twice: tee this same ffmpeg's video to an
    # on-screen XVideo window. A webcam feeds only one program at a time, so a separate
    # mpv preview can't run beside the recorder — and because we capture the camera DEVICE
    # (not a screen region), your desktop can never leak into the file, however you move the
    # window. The preview is probed first, so a host without XVideo just records headless.
    # --no-window / --raw skips the preview entirely.
    xv_out=()
    if [ "$webcam_window" = yes ]; then
        if [ -n "${DISPLAY:-}" ] && ffmpeg -hide_banner -loglevel error -f lavfi \
             -i color=c=black:s=32x32:d=0.05 -pix_fmt yuv420p -f xv "record-xv-probe" </dev/null >/dev/null 2>&1; then
            [[ "$pip_width" =~ ^[0-9]+$ ]] || pip_width=480
            pvw=$(( pip_width - pip_width % 2 )); [ "$pvw" -lt 2 ] && pvw=480
            pv_list=("${cam_vf_list[@]}")
            [ "$cam_mirror" = yes ] && pv_list+=("hflip")      # selfie mirror in the preview only
            pv_list+=("scale=${pvw}:-2" "format=yuv420p")      # size the window; xv needs yuv420p
            xv_out=(-map 0:v -vf "$(IFS=,; echo "${pv_list[*]}")" -f xv "record — webcam (move/resize me)")
            say "Live webcam preview window — move/resize it freely; it is NOT part of the recording."
        else
            warn "No XVideo preview on this display — recording the webcam without a preview window."
        fi
    fi

    say "Recording webcam $webcam_dev (${cam_size}, ${cam_fmt}) -> $format  (audio: $audio_enabled)"
    dur_args=(); [ -n "$duration" ] && dur_args=(-t "$duration")
    a_in=(); a_map=()
    if [ "$audio_enabled" = yes ]; then
        a_in=(-f pulse -thread_queue_size 1024 -i "$audio_device")
        a_map=(-map 1:a $(audio_encode_args))
    fi
    # shellcheck disable=SC2046
    # Two outputs share ONE camera open: the file (encoded) + the XV preview window (if any).
    ff=(ffmpeg -hide_banner -loglevel warning -stats
        -f v4l2 -thread_queue_size 1024 -input_format "$cam_fmt" -framerate "$fps" -video_size "$cam_size" -i "$webcam_dev"
        "${a_in[@]}" "${dur_args[@]}"
        -map 0:v "${cam_vf_args[@]}" $(video_encode_args) -r "$fps"
        "${a_map[@]}" $(container_args) -y "$output"
        "${xv_out[@]}")
    run_capture
    finish
    exit 0
fi

# -------- screen (no facecam) --------
do_screen_record
maybe_studio                     # --studio: frame the recording on a backdrop (in place)
finish
exit 0
RECORD_SCRIPT_EOF

chmod +x "$REC_CMD"

# ---------------------------------------------------------------------------
# 2b. Install the GNOME/Mutter screencast helper (continuous-frame capture)
# ---------------------------------------------------------------------------
HELPER_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/record"
mkdir -p "$HELPER_DIR"
say "Writing $HELPER_DIR/mutter-screencast.py"
cat > "$HELPER_DIR/mutter-screencast.py" <<'PY'
#!/usr/bin/env python3
# Capture a GNOME/Mutter monitor via org.gnome.Mutter.ScreenCast -> PipeWire -> GStreamer.
# This path delivers continuous frames; the old org.gnome.Shell.Screencast yields only 1
# frame on some setups (notably NVIDIA + Wayland), freezing the whole recording.
# Usage: mutter-screencast.py <connector|''|area:X,Y,WxH> <fps> <cursor 0|1> <crf> <output.mkv> [audio] [venc]
#   connector: '' = primary monitor, a connector name (e.g. HDMI-1), or 'area:X,Y,WxH'
#              to record a fixed screen rectangle (used to capture just the webcam window).
#   audio: '-' (none), 'default' (system mic), or a PulseAudio source name.
#   venc:  'x264' (GStreamer x264enc, default) or 'nvenc' (raw -> ffmpeg h264_nvenc, GPU).
import gi, sys, signal, subprocess, re
gi.require_version('Gio', '2.0'); gi.require_version('GLib', '2.0')
from gi.repository import Gio, GLib

if len(sys.argv) < 6:
    sys.exit("usage: mutter-screencast.py <connector> <fps> <cursor> <crf> <output> [audio] [venc]")
connector = sys.argv[1]
fps, cursor, crf, out = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
audio = sys.argv[6] if len(sys.argv) > 6 else '-'
venc = sys.argv[7] if len(sys.argv) > 7 else 'x264'

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
SC = 'org.gnome.Mutter.ScreenCast'

def call(obj, iface, method, params):
    return bus.call_sync(SC, obj, iface, method, params, None,
                         Gio.DBusCallFlags.NONE, -1, None)

sess = call('/org/gnome/Mutter/ScreenCast', SC, 'CreateSession',
            GLib.Variant('(a{sv})', ({},))).unpack()[0]
props = {'cursor-mode': GLib.Variant('u', 1 if cursor else 0)}

force_w = force_h = 0   # area mode forces an even output size (fractional scaling can make it odd)
# area:X,Y,WxH is in XWayland pixels (what xdotool reports); an optional @rootW,rootH lets us
# map it to Mutter's *logical* pixels (RecordArea's coordinate space), which differ whenever the
# monitor is fractionally scaled. The captured stream then comes out at logical*scale physical px.
m = re.match(r'area:(-?\d+),(-?\d+),(\d+)x(\d+)(?:@(\d+),(\d+))?$', connector)
if m:                                  # record a fixed screen rectangle (the webcam window)
    ax, ay, aw, ah = (int(g) for g in m.groups()[:4])
    xwl_w = int(m.group(5)) if m.group(5) else 0
    xwl_h = int(m.group(6)) if m.group(6) else 0
    sc = 1.0
    try:
        st = bus.call_sync('org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
             'org.gnome.Mutter.DisplayConfig', 'GetCurrentState', None, None,
             Gio.DBusCallFlags.NONE, -1, None).unpack()
        monitors, logical = st[1], st[2]
        cur = {}
        for mon in monitors:
            for mode in mon[1]:
                isc = mode[6].get('is-current')
                if (isc.unpack() if hasattr(isc, 'unpack') else isc):
                    cur[mon[0][0]] = (mode[1], mode[2])
        rects = []; tot_w = tot_h = 0
        for lm in logical:
            lx, ly, lsc, mons = lm[0], lm[1], lm[2], lm[5]
            pm = cur.get(mons[0][0])
            if not pm:
                continue
            lw = int(round(pm[0] / lsc)); lh = int(round(pm[1] / lsc))
            rects.append((lx, ly, lw, lh, lsc))
            tot_w = max(tot_w, lx + lw); tot_h = max(tot_h, ly + lh)
        if xwl_w and xwl_h and tot_w and tot_h:        # XWayland px -> logical px
            f = (xwl_w / float(tot_w) + xwl_h / float(tot_h)) / 2.0
            if f > 0:
                ax = int(round(ax / f)); ay = int(round(ay / f))
                aw = int(round(aw / f)); ah = int(round(ah / f))
        hit = [r for r in rects if r[0] <= ax < r[0] + r[2] and r[1] <= ay < r[1] + r[3]]
        sc = (hit[0][4] if hit else (rects[0][4] if rects else 1.0))
    except Exception as e:
        sys.stderr.write("area scale map failed (%s); using raw coords\n" % e)
    aw = max(2, aw - aw % 2); ah = max(2, ah - ah % 2)
    force_w = max(2, int(round(aw * sc)) & ~1)
    force_h = max(2, int(round(ah * sc)) & ~1)
    stream = call(sess, SC + '.Session', 'RecordArea',
                  GLib.Variant('(iiiia{sv})', (ax, ay, aw, ah, props))).unpack()[0]
    sys.stderr.write("recording area logical %dx%d+%d+%d -> output %dx%d (scale %.3g)\n"
                     % (aw, ah, ax, ay, force_w, force_h, sc))
else:
    if not connector:                  # auto: primary logical monitor, else first monitor
        try:
            st = bus.call_sync('org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
                 'org.gnome.Mutter.DisplayConfig', 'GetCurrentState', None, None,
                 Gio.DBusCallFlags.NONE, -1, None).unpack()
            monitors, logical = st[1], st[2]
            for lm in logical:
                if lm[4]:              # primary flag
                    connector = lm[5][0][0]; break
            if not connector and monitors:
                connector = monitors[0][0][0]
        except Exception as e:
            sys.stderr.write("connector autodetect failed: %s\n" % e)
    if not connector:
        sys.exit("no monitor connector found")
    stream = call(sess, SC + '.Session', 'RecordMonitor',
                  GLib.Variant('(sa{sv})', (connector, props))).unpack()[0]

loop = GLib.MainLoop(); holder = {}
def on_added(c, se, p, i, s, params):
    holder['n'] = params.unpack()[0]; loop.quit()
bus.signal_subscribe(SC, SC + '.Stream', 'PipeWireStreamAdded', stream, None,
                     Gio.DBusSignalFlags.NONE, on_added)
call(sess, SC + '.Session', 'Start', None)
GLib.timeout_add_seconds(8, lambda: (loop.quit(), False)[1])
loop.run()

node = holder.get('n')
if node is None:
    try: call(sess, SC + '.Session', 'Stop', None)
    except Exception: pass
    sys.exit("ScreenCast session produced no PipeWire stream")
sys.stderr.write("stream node %d\n" % node)

if force_w and force_h:     # area mode: scale to an even size so x264/NVENC accept it
    vid = ['pipewiresrc', 'path=%d' % node, 'do-timestamp=true', '!',
           'videoconvert', '!', 'videoscale', '!', 'videorate', '!',
           'video/x-raw,format=I420,framerate=%d/1,width=%d,height=%d' % (fps, force_w, force_h),
           '!', 'queue']
else:
    vid = ['pipewiresrc', 'path=%d' % node, 'do-timestamp=true', '!',
           'videoconvert', '!', 'videorate', '!',
           'video/x-raw,format=I420,framerate=%d/1' % fps, '!', 'queue']
aud = None
if audio and audio != '-':
    src = ['pulsesrc'] if audio == 'default' else ['pulsesrc', 'device=%s' % audio]
    aud = src + ['!', 'audioconvert', '!', 'audioresample', '!',
                 'avenc_aac', 'bitrate=160000', '!', 'aacparse', '!', 'queue']

procs = []
if venc == 'nvenc':
    # GStreamer muxes RAW video (+AAC) to stdout; ffmpeg NVENC-encodes on the GPU.
    g = ['gst-launch-1.0', '-q', '-e', 'matroskamux', 'name=mux', '!', 'fdsink', 'fd=1']
    g += vid + ['!', 'mux.'] + (aud + ['!', 'mux.'] if aud else [])
    gst = subprocess.Popen(g, stdout=subprocess.PIPE)
    # Tuned for size efficiency: B-frames (with B as reference), spatial+temporal
    # AQ and a lookahead let NVENC spend far fewer bits at the same visual quality,
    # so a +3 CQ offset over the CPU x264 scale yields ~20-30% smaller files with
    # no visible loss. preset p6 keeps it comfortably real-time, even at 4K60.
    ff = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-i', 'pipe:0',
          '-map', '0:v', '-c:v', 'h264_nvenc', '-preset', 'p6', '-tune', 'hq',
          '-rc', 'vbr', '-cq', str(crf + 3), '-b:v', '0',
          '-bf', '3', '-b_ref_mode', 'middle', '-rc-lookahead', '20',
          '-spatial-aq', '1', '-temporal-aq', '1', '-pix_fmt', 'yuv420p']
    if aud: ff += ['-map', '0:a?', '-c:a', 'copy']
    ff += [out]
    enc = subprocess.Popen(ff, stdin=gst.stdout)
    gst.stdout.close()
    procs = [gst, enc]
    first = gst                            # SIGINT gst -> EOS -> ffmpeg finalises
else:
    # GStreamer x264enc straight to the file (no GPU needed).
    g = ['gst-launch-1.0', '-q', '-e', 'matroskamux', 'name=mux', '!',
         'filesink', 'location=%s' % out]
    g += vid + ['!', 'x264enc', 'speed-preset=veryfast', 'pass=qual',
                'quantizer=%d' % crf, 'key-int-max=%d' % (fps * 2), '!', 'mux.']
    g += (aud + ['!', 'mux.'] if aud else [])
    gst = subprocess.Popen(g)
    procs = [gst]
    first = gst

done = {'v': False}
def stop(signum, frame):
    if done['v']: return
    done['v'] = True
    try: first.send_signal(signal.SIGINT)   # gst -e: clean EOS + finalize
    except Exception: pass
signal.signal(signal.SIGINT, stop)
signal.signal(signal.SIGTERM, stop)
for p in procs:
    p.wait()
try: call(sess, SC + '.Session', 'Stop', None)
except Exception: pass
PY
chmod +x "$HELPER_DIR/mutter-screencast.py"

# ---------------------------------------------------------------------------
# 2c-ii. Install the facecam move/snap helper (keyboard positioning via xdotool)
# ---------------------------------------------------------------------------
say "Writing $HELPER_DIR/facecam-move.sh"
cat > "$HELPER_DIR/facecam-move.sh" <<'MV'
#!/usr/bin/env bash
# facecam-move.sh — move the facecam window from the keyboard, via xdotool (XWayland).
# Bound by 'record' in the facecam mpv input.conf:
#   arrows -> nudge by RECORD_CAM_STEP px;  tl/tr/bl/br -> snap to a corner;  center.
# No-ops quietly if xdotool is unavailable or the window can't be found.
# Note: on multi-monitor XWayland this treats the whole X screen as one area.
set -u
command -v xdotool >/dev/null 2>&1 || exit 0
where="${1:-}"; [ -n "$where" ] || exit 0
STEP="${RECORD_CAM_STEP:-40}"
MARGIN="${RECORD_CAM_MARGIN:-24}"
wid=$(xdotool search --onlyvisible --name 'facecam' 2>/dev/null | head -n1) || exit 0
[ -n "${wid:-}" ] || exit 0
read -r SW SH < <(xdotool getdisplaygeometry 2>/dev/null) || exit 0
[ -n "${SW:-}" ] && [ -n "${SH:-}" ] || exit 0
X=0; Y=0; WIDTH=0; HEIGHT=0
# Parse xdotool --shell output without eval: take only the four geometry fields,
# and only when numeric (the case guard limits the printf -v target to these names).
while IFS='=' read -r _k _v; do
    case "$_k" in
        X|Y|WIDTH|HEIGHT) [[ "$_v" =~ ^-?[0-9]+$ ]] && printf -v "$_k" '%s' "$_v";;
    esac
done < <(xdotool getwindowgeometry --shell "$wid" 2>/dev/null)
nx="$X"; ny="$Y"
case "$where" in
    tl)     nx=$MARGIN;             ny=$MARGIN;;
    tr)     nx=$((SW-WIDTH-MARGIN)); ny=$MARGIN;;
    bl)     nx=$MARGIN;             ny=$((SH-HEIGHT-MARGIN));;
    br)     nx=$((SW-WIDTH-MARGIN)); ny=$((SH-HEIGHT-MARGIN));;
    center) nx=$(((SW-WIDTH)/2));    ny=$(((SH-HEIGHT)/2));;
    left)   nx=$((X-STEP));;
    right)  nx=$((X+STEP));;
    up)     ny=$((Y-STEP));;
    down)   ny=$((Y+STEP));;
    *) exit 0;;
esac
max_x=$((SW-WIDTH)); max_y=$((SH-HEIGHT))
[ "$max_x" -lt 0 ] && max_x=0; [ "$max_y" -lt 0 ] && max_y=0
[ "$nx" -lt 0 ] && nx=0; [ "$nx" -gt "$max_x" ] && nx="$max_x"
[ "$ny" -lt 0 ] && ny=0; [ "$ny" -gt "$max_y" ] && ny="$max_y"
xdotool windowmove "$wid" "$nx" "$ny"
MV
chmod +x "$HELPER_DIR/facecam-move.sh"

# ---------------------------------------------------------------------------
# 2c2. Top-panel tray indicator with a Stop action (StatusNotifierItem/AppIndicator).
# ---------------------------------------------------------------------------
say "Writing $HELPER_DIR/tray.py"
cat > "$HELPER_DIR/tray.py" <<'PY'
#!/usr/bin/env python3
# A clickable top-panel recording indicator. Shows a ⏹ icon whose menu stops the
# recording by writing the stop-flag file the 'record' runner watches. Uses the
# Ayatana AppIndicator (a StatusNotifierItem); on GNOME it needs an SNI host such as
# the "AppIndicator and KStatusNotifierItem Support" extension (Ubuntu ships one).
# Usage: tray.py <mode> <stop_file> <pid_file> <started_epoch>
import sys, os, time, signal
import gi
gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, GLib
_IND = None
for _ns in ('AyatanaAppIndicator3', 'AppIndicator3'):
    try:
        gi.require_version(_ns, '0.1')
        _IND = __import__('gi.repository', fromlist=[_ns]).__dict__[_ns]
        break
    except Exception:
        continue

mode      = sys.argv[1] if len(sys.argv) > 1 else 'recording'
stop_file = sys.argv[2] if len(sys.argv) > 2 else ''
pid_file  = sys.argv[3] if len(sys.argv) > 3 else ''
started   = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4].isdigit() else 0

DESC = {'audio': 'audio (mic)', 'screen': 'screen only',
        'video': 'webcam only', 'screencam': 'screen + webcam'}.get(mode, mode)

def do_stop(*_):
    if stop_file:
        try: open(stop_file, 'w').close()
        except Exception: pass
    Gtk.main_quit()

menu = Gtk.Menu()
hdr = Gtk.MenuItem.new_with_label('● Recording %s' % DESC); hdr.set_sensitive(False); menu.append(hdr)
elapsed = Gtk.MenuItem.new_with_label('elapsed 00:00'); elapsed.set_sensitive(False); menu.append(elapsed)
menu.append(Gtk.SeparatorMenuItem())
stop_item = Gtk.MenuItem.new_with_label('\u23f9  Stop recording'); stop_item.connect('activate', do_stop); menu.append(stop_item)
menu.show_all()

if _IND is not None:
    ind = _IND.Indicator.new('record-tool', 'media-record', _IND.IndicatorCategory.APPLICATION_STATUS)
    ind.set_status(_IND.IndicatorStatus.ACTIVE)
    ind.set_title('Recording (%s)' % DESC)
    try: ind.set_label('REC', 'REC')
    except Exception: pass
    ind.set_menu(menu)
    try: ind.set_secondary_activate_target(stop_item)   # middle-click = stop
    except Exception: pass
else:
    # No AppIndicator binding: fall back to a tiny always-on-top Stop button window.
    win = Gtk.Window(title='record'); win.set_keep_above(True); win.set_decorated(True)
    win.set_resizable(False); win.connect('destroy', do_stop)
    btn = Gtk.Button(label='\u23f9  Stop recording (%s)' % DESC); btn.connect('clicked', do_stop)
    win.add(btn); win.show_all()

def tick():
    if started:
        s = int(time.time()) - started
        elapsed.set_label('elapsed %02d:%02d' % (s // 60, s % 60))
    if pid_file:                 # exit on our own if the recorder is gone
        try:
            with open(pid_file) as f: p = int((f.read() or '0').strip())
            os.kill(p, 0)
        except Exception:
            Gtk.main_quit(); return False
    if stop_file and os.path.exists(stop_file):
        Gtk.main_quit(); return False
    return True
GLib.timeout_add_seconds(1, tick)
signal.signal(signal.SIGTERM, lambda *a: Gtk.main_quit())
signal.signal(signal.SIGINT,  lambda *a: Gtk.main_quit())
Gtk.main()
PY
chmod +x "$HELPER_DIR/tray.py"

# ---------------------------------------------------------------------------
# 3. Ensure ~/.local/bin is on PATH
# ---------------------------------------------------------------------------
case ":$PATH:" in
    *":$BIN_DIR:"*) say "$BIN_DIR already on PATH." ;;
    *)
        line="export PATH=\"\$HOME/.local/bin:\$PATH\""
        for rc in "$HOME/.bashrc" "$HOME/.profile"; do
            [ -f "$rc" ] || continue
            if ! grep -qF "$BIN_DIR" "$rc" 2>/dev/null; then
                { echo ""; echo "# added by record-setup.sh"; echo "$line"; } >> "$rc"
                say "Added $BIN_DIR to PATH in $rc"
            fi
        done
        warn "Open a new terminal (or 'source ~/.bashrc') for 'record' to be found."
        ;;
esac

# ---------------------------------------------------------------------------
# 4. Done
# ---------------------------------------------------------------------------
mkdir -p "${RECORD_DIR:-$HOME/Recordings}"
say "Installed 'record' v${REC_VERSION}."
echo
echo "Try:  (each runs in the background; stop with 'record stop' or the ⏹ top-panel icon)"
echo "    record audio                          # mic only"
echo "    record screen                         # the screen only (no webcam)"
echo "    record cam                            # the webcam only (live preview window)"
echo "    record screencam                      # the screen + webcam window + mic"
echo "    record devices                        # list mics/cams; set-cam N / set-mic N to remember one"
echo "    record status   /   record stop"
echo "    record save-preset NAME <mode> [opts] # reusable preset"
echo "    record --help"
