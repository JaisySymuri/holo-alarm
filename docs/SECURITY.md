# Security

Holo Alarm is a single-user Android app with no backend of its own. What needs protecting: the **Holodex API key**, the user's phone (permissions, links the app opens), and the **public repo**.

## The Holodex API key

The key can live in three places:

| Where | Risk | Rule |
| --- | --- | --- |
| `--dart-define=HOLODEX_API_KEY=…` | Compiled into the APK; anyone with the APK can extract it | Only for builds that stay on your own phone. Never share or publish such an APK |
| Settings screen (SharedPreferences) | Plain text in app-private storage | Fine for personal use; this is the way to go for any APK given to others |
| `./.env` (`HOLODEX_API_KEY=…`) | Local file used by the verify skill | Must stay gitignored (`.env`, `*.env` in `.gitignore`) |

- Never commit the key, print it in logs or tool output, or put it in docs, issues or commit messages.
- Send it only to `holodex.net` (the `X-APIKEY` header) and `--dart-define`.
- Before every commit, check that the staged files don't contain the key. The commit flow runs `git grep --cached -F "$KEY"` without printing the key.
- If the key ever leaks: create a new one on holodex.net → account icon → Account Settings, then update `.env` and the app's Settings.

## Network

The app only talks to:

- `holodex.net`: the API, over HTTPS
- `i.ytimg.com`, plus thumbnail and channel photo URLs returned by Holodex (images only)

There's no analytics, crash reporting or server of our own. Adding a new host needs a reason, written here.

## Opening links

- Links are opened in an external app (`url_launcher`, `externalApplication`).
- YouTube links are built by the app from the video id. Placeholder links come from Holodex and are **untrusted data**.
- **Rule:** open only `https://` links. Anything else (`intent:`, `file:`, `javascript:`…) is ignored.

## Exported entry point

`MainActivity` is exported, because launcher activities have to be, and it accepts the alarm plugin's `RING` action. Any app on the phone can send that action with an alarm id.

- The id is only used to look up a stream the user already watches. The URL comes from the app's own storage, **never from the intent**.
- An intent can at most stop one of our alarms or open a stream the user chose. Keep it that way: never read URLs, file paths or commands from an incoming intent.

All other components (alarm-manager services and receivers) stay `exported="false"`.

## Permissions

Each permission is there for alarms that ring reliably: notifications, exact alarms, full-screen intent, wake lock, boot completed, foreground service (media playback), vibrate, ignoring battery optimization, and internet. Don't add a permission without saying here what it's for.

## Data on the phone

Watched streams, settings, and sound files the user picked are copied into app-private storage. The app collects no personal data and sends nothing about the user anywhere.

## Signing

Release builds currently use the debug key. That's fine for sideloading, not for distribution. Keystores and `key.properties` must never be committed (both are in `android/.gitignore`).
