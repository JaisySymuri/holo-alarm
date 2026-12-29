---
name: verify-holo-alarm
description: Verify the Holo Alarm Flutter app after a change, before saying it works or committing. Runs the analyzer, the unit tests and live Holodex API checks, installs and launches the app on the connected Android phone, then lists the checks the user has to do on the phone (test alarm, tap opens YouTube, live detection). Use after any code change to this project, when asked to "verify", "test it", "check it works", or before a commit or push.
---

# Verify Holo Alarm

## Run

From the project root:

```bash
bash .claude/skills/verify-holo-alarm/scripts/verify.sh
```

- Add `--no-device` to skip building and installing (docs-only or test-only changes).
- Install takes about 2 minutes. Run it with a timeout of at least 600000 ms.
- **Before it reaches step 4, tell the user to unlock the phone and be ready to tap
  Install.** The Xiaomi/HyperOS test phone asks for confirmation on every USB install.
  If nobody taps it, the install fails with `INSTALL_FAILED_USER_RESTRICTED`.

The API key comes from `$HOLODEX_API_KEY` or `HOLODEX_API_KEY=...` in `./.env`
(gitignored). The script never prints it. Don't print it yourself, and never pass it
anywhere except Holodex and `--dart-define`.

## What it checks

1. `flutter analyze`: errors and warnings fail. Info notices (the `material.dart`
   deprecation) are counted but don't fail.
2. `flutter test`: all tests must pass.
3. Live Holodex API: the app's exact `/live` query returns a list that isn't cut off at
   its limit (200), `/videos/{id}` reports `live` with a `start_actual` for a started stream (the live ring depends on both), and an unknown id
   gives HTTP 404, which the live check depends on.
4. Phone: builds a debug APK with the key, `adb install -r`, launches the app, and checks
   after 10 s that the process is alive and logcat has no `E/flutter` or fatal exception.

It exits with a non-zero code if anything failed.

## Reporting

- Show the user the script's actual output (the step results and the summary), not just
  "it passed".
- Say plainly what was **skipped** (no phone connected, nothing live right now, no key)
  and what is **not verified**.
- Then give the user the on-phone checklist the script prints, plus any check specific
  to what changed (for example "the button is no longer under the navigation bar").
  The script can't see the screen, hear the alarm, or tap notifications.
- Don't say the feature works until the user confirms the on-phone checks that cover it.
- Never edit tests or expected values just to make this pass.

## Notes

- Swiping the app away ends a `flutter run` session ("Lost connection to device"). That
  is normal and doesn't cancel alarms on this phone.
- Changing the alarm sound asset needs a reinstall. Hot reload isn't enough, because the
  alarm plugin plays the sound natively from the installed app.
