#!/usr/bin/env bash
#
# test/run-tests.sh — automated tests for record-setup.sh.
#
# Hardware-free and side-effect-free: it extracts the generated `record` command
# (and helper files) straight out of the installer's heredocs, runs them against
# an isolated sandbox (its own XDG_* dirs), and uses ffmpeg's synthetic lavfi
# sources instead of a real screen/mic/webcam. It never runs the package
# installer, never uses sudo, and never touches your real ~/.local or dotfiles.
#
# Usage:  bash test/run-tests.sh      (exit 0 = all passed)
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLER="$ROOT/record-setup.sh"
[ -f "$INSTALLER" ] || { echo "cannot find record-setup.sh at $INSTALLER" >&2; exit 2; }

c_g=$'\033[32m'; c_r=$'\033[31m'; c_y=$'\033[33m'; c_d=$'\033[2m'; c_0=$'\033[0m'
PASS=0; FAIL=0; SKIP=0
ok()      { PASS=$((PASS+1)); printf '  %s✓%s %s\n' "$c_g" "$c_0" "$1"; }
bad()     { FAIL=$((FAIL+1)); printf '  %s✗%s %s\n' "$c_r" "$c_0" "$1"; [ -n "${2:-}" ] && printf '      %s%s%s\n' "$c_d" "$2" "$c_0"; }
skip()    { SKIP=$((SKIP+1)); printf '  %s–%s %s %s(skipped: %s)%s\n' "$c_y" "$c_0" "$1" "$c_d" "${2:-}" "$c_0"; }
section() { printf '\n%s== %s ==%s\n' "$c_y" "$1" "$c_0"; }
have()    { command -v "$1" >/dev/null 2>&1; }

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/record-test.XXXXXX")"
trap 'rm -rf "$SANDBOX"' EXIT

# --- pull a file out of the installer's heredocs (literal match, no eval) ------
# extract <unique-substring-of-the-cat-line> <heredoc-delimiter>
extract() {
    awk -v name="$1" -v d="$2" '
        !f && index($0,name) && index($0,"<<") { f=1; next }
        f && $0==d { exit }
        f { print }
    ' "$INSTALLER"
}

REC="$SANDBOX/bin/record"
mkdir -p "$SANDBOX/bin"
extract 'REC_CMD'            'RECORD_SCRIPT_EOF' > "$REC"; chmod +x "$REC"

# isolate all state the command writes
export XDG_CONFIG_HOME="$SANDBOX/config" XDG_STATE_HOME="$SANDBOX/state" XDG_DATA_HOME="$SANDBOX/data"
export RECORD_DIR="$SANDBOX/rec" RECORD_NOTIFY=0
mkdir -p "$RECORD_DIR"
rec() { "$REC" "$@"; }

# ---------------------------------------------------------------------------
section "Static analysis"
bash -n "$INSTALLER" 2>/dev/null && ok "installer parses (bash -n)"      || bad "installer bash -n"
bash -n "$REC"       2>/dev/null && ok "generated record parses (bash -n)" || bad "record bash -n"

MV="$SANDBOX/facecam-move.sh"; extract 'facecam-move.sh' 'MV' > "$MV"
bash -n "$MV" 2>/dev/null && ok "facecam-move.sh parses" || bad "facecam-move.sh bash -n"

if have python3; then
    MUT="$SANDBOX/mutter-screencast.py"; extract 'mutter-screencast.py' 'PY' > "$MUT"
    TRY="$SANDBOX/tray.py";               extract 'tray.py'              'PY' > "$TRY"
    python3 -m py_compile "$MUT" 2>/dev/null && ok "mutter-screencast.py compiles" || bad "mutter-screencast.py py_compile"
    python3 -m py_compile "$TRY" 2>/dev/null && ok "tray.py compiles"               || bad "tray.py py_compile"
else
    skip "python helper compile" "python3 not installed"
fi

if have shellcheck; then
    # Enforced at error level (confirmed clean). Error-level findings fail the suite.
    if msg=$(shellcheck -S error -e SC1090,SC1091 "$INSTALLER" 2>&1); then
        ok "shellcheck clean (error level)"
    else
        bad "shellcheck error-level findings" "$(printf '%s' "$msg" | head -n 15)"
    fi
else
    skip "shellcheck" "not installed"
fi

v1=$(sed -n 's/^REC_VERSION="\([^"]*\)".*/\1/p' "$INSTALLER" | head -n1)
v2=$(sed -n 's/^VERSION="\([^"]*\)".*/\1/p'     "$REC"       | head -n1)
if [ -n "$v1" ] && [ "$v1" = "$v2" ]; then ok "version strings match ($v1)"; else bad "version mismatch" "installer=$v1 record=$v2"; fi

# ---------------------------------------------------------------------------
section "CLI basics & validation"
if out=$(rec --help 2>&1) && printf '%s' "$out" | grep -q 'studio'; then ok "--help works and documents studio"; else bad "--help / studio section"; fi
# --help must be silent on stderr: catches heredoc expansion leaks (e.g. backticks
# in the help text firing command substitution). help text goes to stdout only.
helperr=$(rec --help 2>&1 >/dev/null)
[ -z "$helperr" ] && ok "--help writes nothing to stderr" || bad "--help leaks to stderr" "$helperr"
rec devices        >/dev/null 2>&1 && ok "devices runs with no hardware"      || bad "devices errored"
rec frobnicate     >/dev/null 2>&1 && bad "unknown mode accepted"             || ok "unknown mode rejected"
rec screen -F --nope >/dev/null 2>&1 && bad "unknown option accepted"         || ok "unknown option rejected"
rec screen -F -t 'bad;x' >/dev/null 2>&1 && bad "bad --duration accepted"     || ok "bad --duration rejected"

# ---------------------------------------------------------------------------
section "Presets & path-traversal guard"
rec save-preset '../escape' screen >/dev/null 2>&1 && bad "preset name traversal accepted" || ok "preset name traversal rejected"
if rec save-preset demo screen -q high >/dev/null 2>&1 && rec presets 2>/dev/null | grep -q 'demo'; then ok "save-preset + list"; else bad "save-preset/list"; fi
if rec delete-preset demo >/dev/null 2>&1 && ! rec presets 2>/dev/null | grep -q 'demo'; then ok "delete-preset"; else bad "delete-preset"; fi

# ---------------------------------------------------------------------------
section "Studio pipeline (ffmpeg)"
if have ffmpeg && have ffprobe; then
    CLIP="$SANDBOX/clip.mp4"
    ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=s=640x360:rate=15:d=1 \
           -f lavfi -i sine=frequency=440:d=1 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -y "$CLIP" 2>/dev/null
    dims()  { ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$1" 2>/dev/null; }
    has_a() { [ "$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_type -of csv=p=0 "$1" 2>/dev/null)" = audio ]; }

    if rec studio "$CLIP" >/dev/null 2>&1 && [ -s "$SANDBOX/clip-studio.mp4" ] && [ "$(dims "$SANDBOX/clip-studio.mp4")" = "640,360" ]; then
        ok "default gradient: framed, dimensions preserved"
    else bad "studio default"; fi
    has_a "$SANDBOX/clip-studio.mp4" && ok "audio stream preserved" || bad "audio dropped by studio pass"

    pfail=""
    for p in indigo slate sunset ocean forest grape rose mono; do
        rec studio "$CLIP" "$SANDBOX/p-$p.mp4" --bg "$p" >/dev/null 2>&1 && [ -s "$SANDBOX/p-$p.mp4" ] || pfail="$pfail $p"
    done
    [ -z "$pfail" ] && ok "all 8 gradient presets render" || bad "preset(s) failed:$pfail"

    rec studio "$CLIP" "$SANDBOX/solid.mp4" --bg '#0d9488' --no-shadow >/dev/null 2>&1 && [ -s "$SANDBOX/solid.mp4" ] \
        && ok "solid colour + --no-shadow" || bad "solid/no-shadow"

    IMG="$SANDBOX/bg.png"
    ffmpeg -hide_banner -loglevel error -f lavfi -i "gradients=s=640x360:c0=0x222222:c1=0x888888" -frames:v 1 -y "$IMG" 2>/dev/null
    rec studio "$CLIP" "$SANDBOX/img.mp4" --bg "$IMG" >/dev/null 2>&1 && [ -s "$SANDBOX/img.mp4" ] \
        && ok "image backdrop" || bad "image backdrop"

    rec studio "$CLIP" "$SANDBOX/pr.mp4" --padding 40 --radius 10 >/dev/null 2>&1 && [ -s "$SANDBOX/pr.mp4" ] \
        && ok "--padding / --radius" || bad "padding/radius"

    rec studio "$SANDBOX/does-not-exist.mp4" >/dev/null 2>&1 && bad "missing input accepted" || ok "missing input rejected"
    rec studio "$CLIP" --padding abc         >/dev/null 2>&1 && bad "non-numeric --padding accepted" || ok "non-numeric --padding rejected"

    # ---- frame-level visual checks: is the backdrop actually drawn, and the
    #      recording actually composited? Use a solid-red clip on a teal backdrop
    #      (no shadow) so expected pixel colours are known and far apart. ----
    pixel() {  # pixel <image> <x> <y> -> "R G B"
        ffmpeg -hide_banner -loglevel error -i "$1" -vf "crop=1:1:$2:$3" \
            -f rawvideo -pix_fmt rgb24 - 2>/dev/null | od -An -tu1 | tr -s ' ' | sed 's/^ *//;s/ *$//'
    }
    near() {  # near "<r g b>" <R> <G> <B> <tol> -> 0 if within tol on every channel
        local a=($1) R=$2 G=$3 B=$4 tol=$5 dr dg db
        [ "${#a[@]}" -eq 3 ] || return 1
        dr=$((a[0]-R)); dg=$((a[1]-G)); db=$((a[2]-B))
        [ "${dr#-}" -le "$tol" ] && [ "${dg#-}" -le "$tol" ] && [ "${db#-}" -le "$tol" ]
    }
    VCLIP="$SANDBOX/red.mp4"
    ffmpeg -hide_banner -loglevel error -f lavfi -i color=c=red:s=640x360:rate=5:d=1 \
           -c:v libx264 -pix_fmt yuv420p -t 1 -y "$VCLIP" 2>/dev/null
    VOUT="$SANDBOX/red-studio.mp4"; VFR="$SANDBOX/red.png"
    rec studio "$VCLIP" "$VOUT" --bg '#0d9488' --no-shadow >/dev/null 2>&1   # teal = (13,148,136)
    ffmpeg -hide_banner -loglevel error -i "$VOUT" -frames:v 1 -y "$VFR" 2>/dev/null
    read -r VW VH < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$VOUT" 2>/dev/null | tr ',' ' ')
    TL=$(pixel "$VFR" 0 0); TR=$(pixel "$VFR" $((VW-1)) 0)
    BL=$(pixel "$VFR" 0 $((VH-1))); BR=$(pixel "$VFR" $((VW-1)) $((VH-1)))
    CTR=$(pixel "$VFR" $((VW/2)) $((VH/2)))
    if near "$TL" 13 148 136 30 && near "$TR" 13 148 136 30 && near "$BL" 13 148 136 30 && near "$BR" 13 148 136 30; then
        ok "backdrop colour rendered at all four corners"
    else
        bad "backdrop corners wrong" "tl=[$TL] tr=[$TR] bl=[$BL] br=[$BR] want ~13,148,136"
    fi
    if near "$CTR" 255 0 0 80; then
        ok "recorded content composited in the centre"
    else
        bad "centre is not the recording" "centre=[$CTR] want ~255,0,0 (red)"
    fi
else
    skip "studio pipeline" "ffmpeg/ffprobe not installed"
fi

# ---------------------------------------------------------------------------
section "Summary"
col=$([ "$FAIL" -gt 0 ] && printf '%s' "$c_r" || printf '%s' "$c_g")
printf '%s%d passed%s, %s%d failed%s, %s%d skipped%s\n\n' "$c_g" "$PASS" "$c_0" "$col" "$FAIL" "$c_0" "$c_y" "$SKIP" "$c_0"
[ "$FAIL" -eq 0 ]
