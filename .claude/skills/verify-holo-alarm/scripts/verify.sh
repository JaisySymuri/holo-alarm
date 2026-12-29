#!/usr/bin/env bash
# Verify Holo Alarm: static checks, unit tests, live Holodex API, and (optionally)
# install + launch on a connected Android phone.
#
# Usage (from the project root):
#   bash .claude/skills/verify-holo-alarm/scripts/verify.sh            # everything
#   bash .claude/skills/verify-holo-alarm/scripts/verify.sh --no-device  # skip install
#
# API key: $HOLODEX_API_KEY, else HOLODEX_API_KEY=... in ./.env (gitignored).
# The key is never printed.

set -u
PKG="dev.holoalarm.holo_alarm"
NO_DEVICE=0
[ "${1:-}" = "--no-device" ] && NO_DEVICE=1

FAILS=()
SKIPS=()
step() { printf '\n==== %s ====\n' "$1"; }
fail() { echo "FAIL: $1"; FAILS+=("$1"); }
skip() { echo "SKIP: $1"; SKIPS+=("$1"); }

cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" || exit 2
if [ ! -f pubspec.yaml ] || ! grep -q "^name: holo_alarm" pubspec.yaml; then
  echo "Run this from the Holo Alarm project."; exit 2
fi

# --- API key -------------------------------------------------------------
KEY="${HOLODEX_API_KEY:-}"
if [ -z "$KEY" ] && [ -f .env ]; then
  KEY=$(grep '^HOLODEX_API_KEY=' .env | head -1 | cut -d= -f2- | tr -d '\r"'"'"' ')
fi

# --- 1. Analyzer (errors and warnings fail; info notices are reported) -----
step "1. flutter analyze"
ANALYZE=$(flutter analyze 2>&1)
ERRS=$(printf '%s\n' "$ANALYZE" | grep -cE '^\s*(error|warning) - ')
INFOS=$(printf '%s\n' "$ANALYZE" | grep -cE '^\s*info - ')
printf '%s\n' "$ANALYZE" | grep -E '^\s*(error|warning) - '
echo "errors+warnings: $ERRS, info notices: $INFOS"
[ "$ERRS" -eq 0 ] || fail "analyzer reported $ERRS error(s)/warning(s)"

# --- 2. Unit tests -------------------------------------------------------
step "2. flutter test"
TEST_OUT=$(flutter test 2>&1)
printf '%s\n' "$TEST_OUT" | tail -1
printf '%s\n' "$TEST_OUT" | grep -q "All tests passed!" || {
  printf '%s\n' "$TEST_OUT" | grep -E "\[E\]|Expected|Actual" | head -20
  fail "unit tests failed"
}

# --- 3. Live Holodex API ------------------------------------------------
step "3. Holodex API (live)"
if [ -z "$KEY" ]; then
  skip "Holodex API checks: no HOLODEX_API_KEY in env or .env"
else
  # Exactly the query the app sends (one request per refresh; topics filtered in the app).
  LIVE_JSON=$(curl -s -m 20 -H "X-APIKEY: $KEY" \
    "https://holodex.net/api/v2/live?org=Hololive&status=new,upcoming,live&type=stream,placeholder&limit=200")
  SUMMARY=$(printf '%s' "$LIVE_JSON" | python -c "
import sys, json
try:
    d = json.load(sys.stdin)
except Exception:
    print('BAD'); sys.exit()
if not isinstance(d, list): print('BAD'); sys.exit()
# Started = live AND start_actual (the app ignores 'live' without it: a waiting room).
started = [v['id'] for v in d if v.get('status') == 'live' and v.get('start_actual')]
waiting = [v for v in d if v.get('status') == 'live' and not v.get('start_actual')]
print(len(d), len([v for v in d if v.get('status') != 'live']), started[0] if started else '-', len(waiting))
")
  if [ "$SUMMARY" = "BAD" ] || [ -z "$SUMMARY" ]; then
    fail "/live did not return a JSON list (bad key or Holodex down?)"
  else
    read -r TOTAL UPCOMING LIVE_ID WAITING <<<"$SUMMARY"
    echo "/live: $TOTAL streams ($UPCOMING upcoming/new, $WAITING waiting rooms), a started id: $LIVE_ID"
    [ "$TOTAL" -lt 200 ] || fail "/live returned the full limit (200): streams may be cut off, raise the limit in holodex_api.dart"
    if [ "$LIVE_ID" != "-" ]; then
      read -r STATUS ACTUAL <<<"$(curl -s -m 20 -H "X-APIKEY: $KEY" "https://holodex.net/api/v2/videos/$LIVE_ID" |
        python -c "import sys,json; d=json.load(sys.stdin); print(d.get('status'), d.get('start_actual') or '-')" 2>/dev/null)"
      echo "/videos/$LIVE_ID status: $STATUS, start_actual: $ACTUAL"
      [ "$STATUS" = "live" ] || fail "/videos/{id} did not report 'live' for a started stream"
      [ -n "$ACTUAL" ] && [ "$ACTUAL" != "-" ] ||
        fail "/videos/{id} has no start_actual for a started stream: the live ring depends on it"
    else
      skip "/videos/{id} live check: no stream has started right now"
    fi
    CODE=$(curl -s -o /dev/null -m 20 -w '%{http_code}' -H "X-APIKEY: $KEY" \
      "https://holodex.net/api/v2/videos/zzzzzzzzzzz")
    echo "/videos/<unknown id>: HTTP $CODE (app treats 404 as 'missing' and stops checking)"
    [ "$CODE" = "404" ] || fail "unknown video id returned HTTP $CODE, expected 404"
  fi
fi

# --- 4. Install + launch on the phone -----------------------------------
step "4. Install on phone"
ADB=$(command -v adb || echo "${LOCALAPPDATA:-}/Android/Sdk/platform-tools/adb")
DEVICE=$("$ADB" devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')
if [ "$NO_DEVICE" -eq 1 ]; then
  skip "install: --no-device"
elif [ -z "$DEVICE" ]; then
  skip "install: no Android device connected (USB debugging on?)"
elif [ -z "$KEY" ]; then
  skip "install: no API key, the app would show 'No Holodex API key'"
else
  echo "device: $DEVICE"
  BUILD=$(flutter build apk --debug --dart-define=HOLODEX_API_KEY="$KEY" 2>&1)
  if ! printf '%s\n' "$BUILD" | grep -q "Built build"; then
    printf '%s\n' "$BUILD" | grep -iE "error|FAILED|^e: " | grep -iv "apikey" | head -20
    fail "debug APK build failed"
  else
    printf '%s\n' "$BUILD" | grep "Built build"
    echo ">> Xiaomi/HyperOS: unlock the phone and tap Install on the popup now (~10 s)."
    INSTALL=$("$ADB" -s "$DEVICE" install -r build/app/outputs/flutter-apk/app-debug.apk 2>&1)
    echo "$INSTALL" | tail -1
    if ! echo "$INSTALL" | grep -q "^Success"; then
      fail "install failed (INSTALL_FAILED_USER_RESTRICTED = popup not accepted / Install via USB off)"
    else
      "$ADB" -s "$DEVICE" logcat -c
      "$ADB" -s "$DEVICE" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
      sleep 10
      PID=$("$ADB" -s "$DEVICE" shell pidof "$PKG" | tr -d '\r')
      CRASH=$("$ADB" -s "$DEVICE" logcat -d -v brief 2>/dev/null |
        grep -E "E/flutter|FATAL EXCEPTION|AndroidRuntime.*$PKG|Preparing alarm sound failed" | head -10)
      echo "app process: ${PID:-not running}"
      [ -n "$CRASH" ] && echo "$CRASH"
      [ -n "$PID" ] || fail "app is not running 10 s after launch"
      [ -z "$CRASH" ] || fail "errors in logcat after launch"
    fi
  fi
fi

# --- Summary ------------------------------------------------------------
step "Summary"
echo "failed:  ${#FAILS[@]}"; for f in "${FAILS[@]}"; do echo "  - $f"; done
echo "skipped: ${#SKIPS[@]}"; for s in "${SKIPS[@]}"; do echo "  - $s"; done
cat <<'EOF'

Still to check by hand on the phone (the script cannot see the screen):
  [ ] Schedule shows "Live now" / "Upcoming" with thumbnails, no error card
  [ ] Settings > Test alarm in 10 s, lock phone: short ring + vibration
  [ ] Tap the notification while it rings: YouTube opens
  [ ] Settings > Test live detection, swipe app away, lock phone:
      "... is LIVE now" rings; tapping it opens that stream
  [ ] Anything the change touched (layout, new setting, ...)
EOF
[ "${#FAILS[@]}" -eq 0 ]
