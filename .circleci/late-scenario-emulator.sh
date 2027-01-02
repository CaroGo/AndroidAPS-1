#!/usr/bin/env bash
# Starts one more emulator for the scenarios when app shard A is done, and runs scenario-worker.sh on it.
#
#   late-scenario-emulator.sh <number>      6 is citest6 on port 5566, 7 is citest7 on port 5568
#
# The start of the job is its busiest part: six emulators, the installs and the heavy screen tests of the shards. In
# CircleCI 43633 (2027-01-02) eight emulators ran from the start. The load was 30 in the minutes of shard A, where six
# emulators give 11 to 16, and two screen tests ran out of time. So these emulators start later, one after the other,
# and only when the load is low.
#
# They only make the job shorter. When one does not start, the other emulators do its work and the job does not fail.
# A line in the scenario summary of the Collect step tells it.
set -u

N=$1
PORT=$((5554 + 2 * N))
DEV=emulator-$PORT
LOG=/tmp/late-emulator-$N.log
CORES=$(nproc 2>/dev/null || echo 8)
export ANDROID_SDK_ROOT=/usr/lib/android-sdk
export ANDROID_HOME=/usr/lib/android-sdk

# Its own 3 cores, see "Launch six emulators" in config.yml. With fewer than 24 cores it runs unpinned.
PIN=""
if command -v taskset > /dev/null && [ "$CORES" -ge 24 ]; then
  first=$((CORES - 3 * (N + 1)))
  PIN="taskset -c $first-$((first + 2))"
fi

give_up() {
  mkdir -p /tmp/scenarios
  echo "$DEV: $1, the other emulators do its work" | tee -a /tmp/scenarios/summary
  tail -n 40 "$LOG" 2>/dev/null
  kill "$EMULATOR" 2>/dev/null
  flock -u 9
  exit 0
}

# One after the other. All waits print a line now and then: CircleCI stops a step after 10 minutes with no output.
exec 9> /tmp/late-emulator.lock
until flock -w 60 9; do echo "$DEV: waiting until the other late emulator has started"; done

# At most 2400 s, as the non-app step waits for shard A.
for i in $(seq 1 480); do
  load=$(cut -d. -f1 /proc/loadavg)
  [ -f /tmp/rc-A ] && [ "$load" -lt $((CORES / 2)) ] && break
  [ $((i % 12)) = 0 ] && echo "$DEV: waiting for the end of shard A and a low load: $((i * 5)) s, load $load"
  sleep 5
done

echo "$DEV: starting at $(date +%T), load $(cut -d' ' -f1-3 /proc/loadavg)"
# 9>&-: the emulator must not keep the lock.
$PIN emulator -avd "citest$N" -port "$PORT" -delay-adb -verbose -no-window -gpu swiftshader_indirect -no-snapshot \
  -noaudio -no-boot-anim > "$LOG" 2>&1 9>&- &
EMULATOR=$!

booted=""
for i in $(seq 1 150); do
  [ "$(timeout 20 adb -s "$DEV" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && booted=1 && break
  kill -0 "$EMULATOR" 2>/dev/null || give_up "the emulator ended before it was ready"
  [ $((i % 30)) = 0 ] && echo "$DEV: booting"
  sleep 2
done
[ -n "$booted" ] || give_up "the emulator did not boot"
bash .circleci/install-app.sh "$DEV" || give_up "the install failed"
echo "$DEV: ready at $(date +%T)"
flock -u 9
exec 9>&-

bash .circleci/scenario-worker.sh "$DEV"

# The list is empty. An emulator that still runs would hold this step open.
timeout 30 adb -s "$DEV" emu kill || kill "$EMULATOR" 2>/dev/null
exit 0
