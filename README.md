# Holo Alarm

An Android app that shows the upcoming Hololive stream schedule from [Holodex](https://holodex.net) and rings a **short alarm** when a stream you picked is about to start. Tap the alarm notification and the stream opens in the **YouTube app**.

Built with Flutter. Android only.

## Features

- **Schedule**: shows "Live now" and "Upcoming" Hololive streams from the Holodex API, filtered by topic (singing, Marshmallow, announce, talk, News_Show and Anniversary by default). Settings → **Add topics…** shows the topics with streams right now, a searchable list of all Holodex topics, and lets you type any topic id.
- **Per-stream alarm switch**: turn on the alarm for the streams you care about.
- **Auto-alarm topics**: pick topics (for example `singing`) in Settings and every stream in them gets its alarm switched on by itself. The app checks Holodex every hour at xx:10, so a stream that went live without a schedule rings then. Switch an alarm off and it stays off.
- **Short alarm**: the sound and vibration last 2 seconds by default (adjustable from 1 to 15 s). It rings even when the phone is locked, on silent, or the app has been closed.
- **Your own sound**: pick any audio file (mp3, m4a, ogg, wav, flac…). Silence at the start is skipped and the sound is cut to the ring length.
- **Light on the API**: one Holodex request per refresh, live checks that stop after 60 minutes at most, and automatic back-off if Holodex says it's busy (HTTP 429).
- **Tap to watch**: tapping the notification while it rings stops it and opens the stream on YouTube. After the ring ends, the app shows a "just started — Watch" button for 30 minutes.
- **Rings twice**: once at the scheduled time ("⏰ … starts now") and again when the stream **actually goes live** ("🔴 … is LIVE now"). From the scheduled time on, the app asks Holodex every minute, for up to 60 minutes, until the stream has started. If the stream goes live early, you get just the one ring.
- **Ignores waiting rooms**: Holodex sometimes marks a stream `live` before it starts. The app treats a stream as started only when it also has a `start_actual` time. Until then it stays under Upcoming as "Waiting room".
- **Keeps up with schedule changes**: a background refresh every ~15 minutes moves an alarm if the start time changes.

## Requirements

- Flutter (stable channel) with Android SDK 37 installed (`compileSdk = 37`)
- An Android phone (minSdk is Flutter's default)
- A **Holodex API key** to build the app with: log in at [holodex.net](https://holodex.net) → account icon (top right) → Account Settings → API Key. Copy `.env.example` to `.env` and paste it there (the verify skill reads it). For a published build, use a key dedicated to the app (see [docs/SECURITY.md](docs/SECURITY.md)).

## Getting started

```bash
git clone https://github.com/JaisySymuri/holo-alarm.git
cd holo-alarm
flutter pub get
```

Connect your phone with USB debugging on, then run:

```bash
flutter run --dart-define=HOLODEX_API_KEY=your_key_here
```

The key passed with `--dart-define` is the app's **built-in key**: Holodex asked apps to use one key for all their users. Users don't need a key of their own. Settings has an optional "own key" field that overrides the built-in one, for builds without a key or when the shared key is rate-limited.

To build an APK you can install by hand:

```bash
flutter build apk --release --dart-define=HOLODEX_API_KEY=your_key_here
# → build/app/outputs/flutter-apk/app-release.apk
```

> The release build is signed with the debug key (Flutter's default). That's fine for installing on your own phone, but not for the Play Store.
>
> **Note:** a key passed with `--dart-define` is compiled into the APK and can be extracted from it. That's expected for the app key, so use a dedicated key, never your personal one.

## First-run setup on the phone

1. When the red **"Alarms may not ring"** card appears, tap **Fix** and allow: notifications, *Alarms & reminders*, and unrestricted battery use.
2. Go to **Settings → Test alarm in 10 s**, lock the phone, and check that it rings. Tap the notification while it rings: YouTube should open.
3. Go to **Settings → Test live detection**, close the app and lock the phone. Within a few seconds it should ring "🔴 … is LIVE now" for a stream that is live right now.

**Xiaomi / HyperOS / MIUI** (and other phones that close background apps aggressively, see [dontkillmyapp.com](https://dontkillmyapp.com)):

- App info → **Autostart** on
- App info → Battery saver → **No restrictions**
- Installing with `flutter run` over USB needs *Developer options → Install via USB* turned on, and you have to accept the install popup on the phone.

## How it works

| Part | File |
| --- | --- |
| Holodex client (`/api/v2/live`, `org=Hololive`, one request; topics filtered in the app) | [lib/services/holodex_api.dart](lib/services/holodex_api.dart) |
| Turning alarms on and off, and keeping them in sync with schedule changes | [lib/services/alarm_service.dart](lib/services/alarm_service.dart) |
| Background refresh with WorkManager (every 15 min) | [lib/services/background_sync.dart](lib/services/background_sync.dart) |
| Checking whether a stream is live yet (exact alarms, every minute after the scheduled time) | [lib/services/live_check.dart](lib/services/live_check.dart) |
| Auto-alarm topics and the hourly xx:10 scan | [lib/services/auto_alarm.dart](lib/services/auto_alarm.dart) |
| Opening YouTube when the notification is tapped | [lib/services/launch_handler.dart](lib/services/launch_handler.dart), [MainActivity.kt](android/app/src/main/kotlin/dev/holoalarm/holo_alarm/MainActivity.kt) |
| Picking a sound and cutting it to the ring length | [lib/services/sound_service.dart](lib/services/sound_service.dart), [AudioTrimmer.kt](android/app/src/main/kotlin/dev/holoalarm/holo_alarm/AudioTrimmer.kt) |
| Saved settings and watched streams | [lib/services/settings_store.dart](lib/services/settings_store.dart) |

- The "is it live yet?" check is woken at exact times by an alarm-clock alarm from [`android_alarm_manager_plus`](https://pub.dev/packages/android_alarm_manager_plus), which hands the request to an urgent WorkManager job that needs network (an app woken in the background can't reliably reach the network on HyperOS; such a job can). The job calls `GET /api/v2/videos/{id}` and schedules the next check one minute later until the stream has started (status `live` **and** a `start_actual`), is `past` or `missing`, or 60 minutes have passed.
- Alarms use the [`alarm`](https://pub.dev/packages/alarm) plugin, which schedules them with Android's `AlarmManager.setAlarmClock`. Android rings them even if the app isn't running.
- The ring is short because the alarm plays a short file **once** without looping, and vibration stops when the sound ends. `AudioTrimmer.kt` uses Android's MediaCodec to decode the chosen sound and saves the first *N* seconds of actual sound as a WAV.
- Tapping a ringing alarm launches `MainActivity` with the plugin's `RING` action and the alarm id. The Flutter side reads the alarm id over a method channel, stops the alarm, and opens the stream's URL.

## Known limitations

- **"Next alarm" shows live checks.** The live checks and the xx:10 scan are alarm-clock alarms, so they don't get delayed. While a stream is being checked, the lock screen and status bar may show the next check time (it changes every minute, for at most 60 minutes). With auto-alarm topics set, they may show xx:10.
- **"LIVE now" can be a few minutes late on HyperOS if you swiped the app away shortly before.** HyperOS can cut the app's network for a minute or two then (seen once: a stream that started at 19:00:09 rang at 19:02:30). The app retries after 15 s, 15 s and 30 s, then every minute; retries run as a short foreground service with a brief silent "Checking if … is live" notification. The "starts now" ring isn't affected.
- **Android 11 and older:** the urgent job that does the live check needs a foreground notification there, which the WorkManager plugin doesn't provide, so live checks may fail. Only tested on Android 16.
- The app stops checking 60 minutes after the scheduled time. A stream that starts later than that only gets the scheduled ring.
- Placeholders (events that aren't YouTube streams) only get the scheduled ring.
- Tapping the notification **after** the ring has ended opens the app (with a "Watch" button), not YouTube directly. The plugin's notification after the ring ends doesn't include the alarm id.
- Android only. iOS limits background audio and alarm sounds too much for this approach.

## Tests

```bash
flutter test
```

## Privacy

Holo Alarm collects no personal data: no accounts, ads, analytics or tracking. See the [privacy policy](https://jaisysymuri.github.io/holo-alarm/privacy/) (source: [docs/PRIVACY.md](docs/PRIVACY.md)).

## License

[MIT](LICENSE)

## Credits and Holodex API notice

Schedule data from [Holodex](https://holodex.net) ([API docs](https://docs.holodex.net/)). The app shows this credit on the schedule screen and in Settings → About.

The Holodex API is used under the [Holodex API license](https://docs.holodex.net/#section/LICENSE). It's provided by Holodex "as is", without warranties of any kind.

This is a fan project, not affiliated with Holodex, Hololive or COVER Corp.
