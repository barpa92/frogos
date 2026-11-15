#!/bin/sh
# Avvia Firefox (apk add firefox font-dejavu) sul compositore Wayland di Frog.
# Uso: sh /root/firefox.sh [URL]   -> registro in /root/ff.log
# Niente sandbox: Frog non ha seccomp ne namespace. Niente proxy Wayland di
# Firefox (con il proxy la connessione si chiude: da capire).
mkdir -p /root/ffprof
cat > /root/ffprof/user.js <<'U'
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("browser.aboutwelcome.enabled", false);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("toolkit.telemetry.reportingpolicy.firstRun", false);
user_pref("app.update.enabled", false);
user_pref("dom.ipc.processCount", 1);
user_pref("fission.autostart", false);
user_pref("network.process.enabled", false);
user_pref("gfx.webrender.software", true);
user_pref("layers.acceleration.disabled", true);
user_pref("media.hardware-video-decoding.enabled", false);
user_pref("extensions.pocket.enabled", false);
user_pref("browser.newtabpage.enabled", false);
U
export WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=/tmp MOZ_ENABLE_WAYLAND=1 GDK_BACKEND=wayland
export MOZ_DISABLE_CONTENT_SANDBOX=1 MOZ_DISABLE_RDD_SANDBOX=1 MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1
export MOZ_DISABLE_GMP_SANDBOX=1 MOZ_DISABLE_UTILITY_SANDBOX=1 MOZ_DISABLE_GPU_SANDBOX=1
export MOZ_DISABLE_WAYLAND_PROXY=1 NO_AT_BRIDGE=1 MOZ_CRASHREPORTER_DISABLE=1 LIBGL_ALWAYS_SOFTWARE=1
[ -s /etc/machine-id ] || head -c 16 /dev/urandom | md5sum | cut -c1-32 > /etc/machine-id
firefox --profile /root/ffprof --no-remote "$@" > /root/ff.log 2>&1 &
