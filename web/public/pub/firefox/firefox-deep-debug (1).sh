#!/usr/bin/env bash
# Firefox graphics capture for LinuxWASM's Debian guest.
# Read-only system checks; launches Firefox with a disposable profile.
set -Eeuo pipefail
umask 077

STAMP="$(date -u +%Y%m%d-%H%M%S)"
OUT="${HOME}/firefox-deep-debug-${STAMP}"
PROFILE="/tmp/firefox-deep-profile-${STAMP}"
mkdir -p "$OUT" "$PROFILE"
REPORT="$OUT/report.txt"
CONSOLELOG="$OUT/firefox-console.log"
# Firefox's built-in Graphics preset (from aboutLogging.mjs), plus GTK/GL
# context diagnostics seen in this user's Wayland logs.
GFX_MODULES='timestamp,sync,webrender::*:5,webrender_bindings::*:5,webrender_types::*:5,gfx2d:5,WebRenderBridgeParent:5,DcompSurface:5,apz.displayport:5,layout:5,dl.content:5,dl.parent:5,nsRefreshDriver:5,fontlist:5,fontinit:5,textrun:5,textrunui:5,textperf:5,printing:5,Widget:5,GLContext:5,Compositor:5,Layers:5,GPUProcess:5'

# Prefer the Nightly the user has been testing; otherwise use the installed Firefox.
if [[ -x "$HOME/apps/firefox-nightly-test/firefox/firefox" ]]; then
  FIREFOX="$HOME/apps/firefox-nightly-test/firefox/firefox"
  BUILD="Mozilla Nightly (user download)"
elif [[ -x /usr/lib/firefox-esr/firefox-esr ]]; then
  FIREFOX=/usr/lib/firefox-esr/firefox-esr
  BUILD="Debian Firefox ESR"
elif command -v firefox >/dev/null 2>&1; then
  FIREFOX="$(command -v firefox)"
  BUILD="system Firefox launcher"
else
  echo "ERROR: Could not find Firefox or the Nightly installation." >&2
  exit 1
fi

section() { printf '\n\n========== %s ==========\n' "$1" >> "$REPORT"; }
run() {
  local label="$1"; shift
  section "$label"
  printf '$' >> "$REPORT"; printf ' %q' "$@" >> "$REPORT"; printf '\n' >> "$REPORT"
  "$@" >> "$REPORT" 2>&1 || printf '[exit=%s]\n' "$?" >> "$REPORT"
}

{
  echo "Firefox Linux graphics deep-debug capture"
  echo "UTC time: $(date -u +%FT%TZ)"
  echo "Selected build: $BUILD"
  echo "Firefox executable: $FIREFOX"
  echo "Output directory: $OUT"
  echo "Temporary profile: $PROFILE"
  echo "This script does not change system packages, Mesa, VirGL, Vulkan, or your normal Firefox profile."
} > "$REPORT"

run "KERNEL AND ARCHITECTURE" uname -a
run "OS RELEASE" cat /etc/os-release
run "USER AND GROUPS" id
run "KERNEL COMMAND LINE" cat /proc/cmdline
run "GRAPHICS ENVIRONMENT" bash -c 'env | sort | grep -E "^(DISPLAY|WAYLAND_DISPLAY|XDG_|GDK_|GTK_|MOZ_|MESA_|LIBGL_|GALLIUM_|EGL_|DRI_|VK_|LD_LIBRARY_PATH)" || true'
run "DEVICE NODES" bash -c 'ls -la /dev/dri 2>&1; for d in /dev/dri/card* /dev/dri/render*; do [ -e "$d" ] || continue; echo "--- $d"; stat -c "type=%F mode=%a owner=%U group=%G major_minor=%t:%T" "$d"; done'
run "DRM DRIVER LINKS" bash -c 'for d in /sys/class/drm/card*/device/driver /sys/class/drm/renderD*/device/driver; do [ -e "$d" ] && echo "$d -> $(readlink -f "$d")"; done'
run "RUNTIME SOCKETS" bash -c 'printf "XDG_RUNTIME_DIR=%s\\n" "${XDG_RUNTIME_DIR-}"; [ -n "${XDG_RUNTIME_DIR-}" ] && ls -la "$XDG_RUNTIME_DIR" || true'
run "FIREFOX VERSION" "$FIREFOX" --version
run "FIREFOX FILE TYPE" file "$FIREFOX"
run "FIREFOX REAL PATH" readlink -f "$FIREFOX"
run "FIREFOX INSTALL DIRECTORY" bash -c 'd="$(dirname "$1")"; ls -la "$d" | head -n 100' _ "$FIREFOX"
run "INSTALLED GRAPHICS PACKAGES" bash -c 'dpkg-query -W -f="${binary:Package}\\t${Version}\\n" "firefox*" "mesa*" "libegl*" "libgl*" "libgbm*" "libwayland*" "xwayland" 2>/dev/null || true'
run "LOADER LIBRARIES" bash -c 'ldconfig -p 2>/dev/null | grep -E "lib(EGL|GLX|GL|GLES|gbm|vulkan|wayland-client)\\.so" || true'
run "NIGHTLY ELF DEPENDENCIES (IF PRESENT)" bash -c 'd="$(dirname "$1")"; for f in "$1" "$d/firefox-bin"; do [ -e "$f" ] || continue; echo "--- $f"; file "$f"; if file "$f" | grep -q ELF; then ldd "$f" 2>&1; fi; done' _ "$FIREFOX"
run "WAYLAND EGL" bash -c 'command -v eglinfo >/dev/null && eglinfo -B -p wayland 2>&1 | tail -n 65 || echo "eglinfo not installed"'
run "X11 EGL" bash -c 'command -v eglinfo >/dev/null && eglinfo -B -p x11 2>&1 | tail -n 65 || echo "eglinfo not installed"'
run "SURFACELESS EGL" bash -c 'command -v eglinfo >/dev/null && eglinfo -B -p surfaceless 2>&1 | tail -n 65 || echo "eglinfo not installed"'
run "GLX RENDERER" bash -c 'command -v glxinfo >/dev/null && glxinfo -B 2>&1 | tail -n 65 || echo "glxinfo not installed"'
run "VULKAN SUMMARY" bash -c 'command -v vulkaninfo >/dev/null && vulkaninfo --summary 2>&1 | tail -n 65 || echo "vulkaninfo not installed"'
run "WAYLAND COMPOSITOR LOG" bash -c 'f="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/wlandr.log"; if [ -f "$f" ]; then cat "$f"; else echo "No wlandr.log at $f"; fi'
run "OPTIONAL TRACE TOOL" bash -c 'command -v strace || echo "strace not installed (not required)"'
section "LOGGING CONFIGURATION"
printf "MOZ_LOG=%s\n" "$GFX_MODULES" >> "$REPORT"

# Write defaults explicitly, but don't force a backend or alter the renderer.
# Firefox's own graphics diagnostics will report whether it chooses EGL/GLX,
# Wayland/XWayland, WebRender or software fallback.
cat > "$PROFILE/user.js" <<'PREFS'
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.aboutConfig.showWarning", false);
PREFS

section "FIREFOX PROCESS STATE BEFORE TEST"
ps -eo pid,ppid,stat,comm,args | grep -E '[f]irefox|[w]ebrender|[g]pu-process' >> "$REPORT" || true

cat <<PROMPT

============================================================
CONTROLLED FIREFOX GRAPHICS CAPTURE
============================================================
Build: $BUILD
Executable: $FIREFOX
Fresh profile: $PROFILE
Logs folder: $OUT

The launch uses Firefox's official Graphics logging preset modules plus
GTK/GL context and process diagnostics. Logs are verbose and synchronously
written to the terminal.

Important: sandboxed Firefox child processes cannot write to MOZ_LOG_FILE.
This script captures terminal output instead, so GPU/content child-process
messages are not silently lost. It logs only graphics-related modules to
keep the capture focused.

A fresh profile is used. Your normal Firefox profile is untouched.
No experimental graphics preference or GL version override is applied.

Firefox will open about:support. Wait until the grey/transparent
problem appears, leave it visible for about 10 seconds, then return
to THIS terminal and press Enter. Do not use Alt+F4.
============================================================
PROMPT

# The MOZ_LOG list uses Firefox's actual Graphics preset modules.
# sync flushes each message so child-process output is retained on capture.
export MOZ_LOG="$GFX_MODULES"
# Use terminal output rather than MOZ_LOG_FILE so sandboxed child messages are captured.
unset MOZ_LOG_FILE NSPR_LOG_MODULES NSPR_LOG_FILE || true

# Remove only prior Firefox override variables, not the session's Wayland/X11
# environment. This tests the browser's default backend selection.
unset MOZ_WEBRENDER MOZ_ACCELERATED MOZ_X11_EGL MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE || true

"$FIREFOX" --MOZ_LOG="$MOZ_LOG" --no-remote --profile "$PROFILE" about:support > "$CONSOLELOG" 2>&1 &
FIREFOX_PID=$!
echo "Firefox launcher PID: $FIREFOX_PID"
sleep 5

section "LIVE FIREFOX PROCESSES (DURING TEST)"
ps -eo pid,ppid,stat,comm,args | grep -E '[f]irefox|[w]ebrender|[g]pu-process' >> "$REPORT" || true
section "LIVE FIREFOX GRAPHICS LIBRARIES AND DRI FILE DESCRIPTORS"
for pid in $(pgrep -x firefox 2>/dev/null || true); do
  echo "--- PID $pid"
  if [ -r "/proc/$pid/maps" ]; then
    grep -Ei 'lib(EGL|GLX|GL|GLES|gbm)|mesa|virgl|swrast|llvmpipe|angle|vulkan|wayland' "/proc/$pid/maps" | sort -u | head -n 100 || true
  fi
  if [ -d "/proc/$pid/fd" ]; then
    ls -l "/proc/$pid/fd" 2>/dev/null | grep -Ei '/dev/dri|wayland|X11' || true
  fi
done >> "$REPORT" 2>&1 || true

# Wait for the user to reproduce the display failure.
read -r -t 30 -p "When the faulty window is visible, wait about 10 seconds, then press Enter here (auto-stops after 30 seconds)... " _ || true

# Gracefully stop only the Firefox instance using this diagnostic profile.
# Profile path contains only safe characters and is unique to this run.
for pid in $(pgrep -f -- "$PROFILE" 2>/dev/null || true); do
  [[ "$pid" == "$$" ]] && continue
  kill -TERM "$pid" 2>/dev/null || true
done
kill -TERM "$FIREFOX_PID" 2>/dev/null || true
sleep 2
for pid in $(pgrep -f -- "$PROFILE" 2>/dev/null || true); do
  [[ "$pid" == "$$" ]] && continue
  kill -KILL "$pid" 2>/dev/null || true
done

section "FIREFOX CONSOLE (MOZ_LOG + STDERR + CHILD PROCESS OUTPUT)"
cat "$CONSOLELOG" >> "$REPORT" 2>/dev/null || true
section "FIREFOX PROCESS STATE AFTER TEST"
ps -eo pid,ppid,stat,comm,args | grep -E '[f]irefox|[w]ebrender|[g]pu-process' >> "$REPORT" || true

section "MOZ LOG FILE INVENTORY"
find "$OUT" -maxdepth 1 -type f -printf '%f\t%s bytes\n' | sort >> "$REPORT"
section "GRAPHICS-RELATED LOG EXCERPTS"
grep -Ei 'EGL|GLX|GLContext|WebRender|Compositor|GPUProcess|GPU process|ANGLE|virgl|shader|context|failed|failure|error|unsupported|blocklist|webrender::' "$CONSOLELOG" | tail -n 1200 >> "$REPORT" || true

# A compact log-only file, for quick review without the system inventory.
grep -Ei 'EGL|GLX|GLContext|WebRender|Compositor|GPUProcess|GPU process|ANGLE|virgl|shader|context|failed|failure|error|unsupported|blocklist|webrender::' "$CONSOLELOG" | tail -n 2000 > "$OUT/graphics-excerpts.txt" || true

# Do not include the temporary browser profile in the archive.
rm -rf "$PROFILE"
ARCHIVE="$OUT.tar.gz"
tar -czf "$ARCHIVE" -C "$HOME" "$(basename "$OUT")"

echo
echo "Capture finished. Results are saved here:"
echo "  $OUT"
echo "Archive to share:"
echo "  $ARCHIVE"
echo
echo "Captured console log:"
ls -lh "$CONSOLELOG" 2>/dev/null || true
echo
echo "Please share the archive $ARCHIVE. It contains diagnostic logs and system details,
not your normal Firefox profile. Logs may contain local paths and graphics/device details."
