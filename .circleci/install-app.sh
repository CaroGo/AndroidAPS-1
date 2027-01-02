#!/usr/bin/env bash
# Installs the app and its instrumented tests on one emulator, and checks that the tests can be started there.
#
#   install-app.sh <emulator>
#
# Two reasons this used to fail silently. `adb install` prints "Failure [...]" and still exits 0, and in a one-line
# for loop only the LAST command sets the step status - so a failed install on 5554 or 5556 was swallowed whole. The
# symptom appeared 15 minutes later as a shard reporting "Unable to find instrumentation info", which points nowhere
# near the cause. So check the output text, and then assert the postcondition the shards actually depend on.
#
# A booted emulator (sys.boot_completed) can still refuse an install while the box is loaded: build 42449 failed here in
# 5 s with no output, as set -e ended the step on adb's exit code before the echo. So adb's answer is always printed,
# and an install is tried again once the package manager answers.
set -u

DEV=$1
PKG=info.nightscout.androidaps

install() {
  for try in 1 2 3; do
    out=$(adb -s "$DEV" install -r -d "$1" 2>&1) || true
    echo "$DEV: $out"
    case "$out" in *Success*) return 0 ;; esac
    echo "$DEV: install try $try failed, waiting for its package manager"
    for _ in $(seq 1 30); do adb -s "$DEV" shell pm path android > /dev/null 2>&1 && break; sleep 2; done
  done
  return 1
}

for apk in app/build/outputs/apk/full/debug/app-full-debug.apk \
  app/build/outputs/apk/androidTest/full/debug/app-full-debug-androidTest.apk; do
  install "$apk" || { echo "INSTALL FAILED on $DEV: $apk"; exit 1; }
done
adb -s "$DEV" shell pm list instrumentation | grep -q "$PKG.test/app.aaps.runners.AapsTestRunner" \
  || { echo "INSTRUMENTATION MISSING on $DEV after a reported-successful install"; exit 1; }
