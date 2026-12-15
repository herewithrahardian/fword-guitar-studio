#!/usr/bin/env bash
# Runs on the emulator in CI: the instrumented UI tour on the debug build, then a smoke test of the
# shrunk (R8) release build driven by UiAutomator: generate → save → restart → song still in the library.
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=ci-out; mkdir -p "$OUT/screens"
APP=app.fword.studio
status=0
adb logcat -c || true

echo "== UI tour (debug build)"
adb install -r -g app/build/outputs/apk/debug/app-debug.apk
adb install -r -g app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell am instrument -w -r $APP.test/androidx.test.runner.AndroidJUnitRunner | tee "$OUT/ui-tour.txt"
grep -q "^OK (" "$OUT/ui-tour.txt" || status=1
adb pull /sdcard/Android/data/$APP/files/screens/. "$OUT/screens/" || true

echo "== Release smoke test (R8 build)"
adb uninstall $APP.test || true
adb uninstall $APP || true
adb install -r app/build/outputs/apk/release/app-release.apk
# Each step must succeed; the first failure stops the smoke test (set -e does not apply inside `if`).
step() { echo "+ $*"; "$@" || { echo "step failed: $*"; return 1; }; }
smoke() {
  step adb shell am start -W -n $APP/app.fword.android.MainActivity || return 1
  step python3 ci/uia.py tap id:tab_Generate || return 1
  step python3 ci/uia.py tap id:generateButton || return 1
  step python3 ci/uia.py wait id:playButton 60 || return 1
  step python3 ci/uia.py tap id:playButton || return 1
  sleep 2
  step python3 ci/uia.py tap id:playButton || return 1
  step python3 ci/uia.py tap id:songMenu || return 1
  # Menu items live in a popup window, where test tags are not exposed as resource ids: tap by text.
  step python3 ci/uia.py tap "text:Save to Library" || return 1
  sleep 1
  adb exec-out screencap -p > "$OUT/screens/r1-release-studio.png"
  step adb shell am force-stop $APP || return 1
  step adb shell am start -W -n $APP/app.fword.android.MainActivity || return 1
  step python3 ci/uia.py tap id:tab_Library || return 1
  step python3 ci/uia.py wait "desc:Song actions" 20 || return 1
  adb exec-out screencap -p > "$OUT/screens/r2-release-library-after-restart.png"
  step python3 ci/uia.py tap "desc:Song actions" || return 1
  step python3 ci/uia.py tap "text:Open in Studio" || return 1
  step python3 ci/uia.py wait id:playButton 20 || return 1
  adb exec-out screencap -p > "$OUT/screens/r3-release-reopened.png"
}
if smoke > "$OUT/release-smoke.txt" 2>&1; then echo "release smoke: OK" | tee -a "$OUT/release-smoke.txt"; else echo "release smoke: FAILED" | tee -a "$OUT/release-smoke.txt"; status=1; fi
cat "$OUT/release-smoke.txt"

adb logcat -d > "$OUT/logcat.txt" || true
if grep -E "FATAL EXCEPTION|AndroidRuntime: Process: $APP" "$OUT/logcat.txt"; then echo "crash found in logcat"; status=1; fi
echo "$status" > "$OUT/emulator-status"
exit 0
