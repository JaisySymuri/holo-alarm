# Security

Holo Alarm is an Android app with no backend of its own. What needs protecting: the **Holodex API key**, the user's phone (permissions, links the app opens), and the **public repo**.

## The Holodex API key

Holodex asked for **one app key for all users**, so release builds have it built in.

| Where | Risk | Rule |
| --- | --- | --- |
| Built into the APK (`--dart-define=HOLODEX_API_KEY=…` at build time) | Anyone with the APK can extract it | Use a **dedicated app key**, not a personal one, so it can be replaced without breaking anything else |
| Settings: optional "own key" (SharedPreferences) | Plain text in app-private storage | Overrides the built-in key for that user; never sent anywhere but Holodex |
| `./.env` (`HOLODEX_API_KEY=…`) | Local file used for builds and the verify skill | Must stay gitignored (`.env`, `*.env` in `.gitignore`) |

- Never commit the key, print it in logs or tool output, or put it in docs, issues or commit messages.
- Send it only to `holodex.net` (the `X-APIKEY` header) and `--dart-define`.
- Before every commit, check that the staged files don't contain the key. The commit flow runs `git grep --cached -F "$KEY"` without printing the key.
- If the app key is abused or leaks: create a new one on holodex.net → account icon → Account Settings, update `.env`, and ship a new build.

## Being a good API citizen

All users share one key and its rate limit (`x-ratelimit-limit: 80`), and Holodex's terms forbid use that "adversely impacts" their systems. So:

- One `/live` request per refresh (topics are filtered in the app); no refetch within 2 min of reopening.
- Background sync: at most every ~15 min, only while an alarm is set.
- Auto-alarm topics: one `/live` request per hour at xx:10 (0–59 s jitter), only while auto-alarm topics are set; none when the list is empty.
- Topic picker: `/topics` (undocumented, ~80 KB) at most once a week, cached on the phone; schedule topics come from the existing `/live` response.
- Live checks: once a minute per watched stream, 60 min at most, with 0–30 s jitter; stop after the live ring. After a request that failed (no network, not a 429): retries after 15 s, 15 s and 30 s, then every minute; retries run as a short foreground service.
- HTTP 429: back off until Holodex's reset time. The sync pauses and live checks slow to ≥5 min.
- Check any new polling or endpoint against this section first.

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
- Never read URLs, file paths or commands from an incoming intent. All other components stay `exported="false"`.

## Permissions

Each permission is there for alarms that ring reliably. The full list, including those added by libraries, is explained in [PRIVACY.md](PRIVACY.md#permissions). Adding a permission means updating that list.

## Data on the phone

Watched streams, settings, and sound files the user picked are copied into app-private storage. The app collects no personal data and sends nothing about the user anywhere. [PRIVACY.md](PRIVACY.md) is the privacy policy that Holodex's API terms and Google Play require. Keep it true whenever data handling, network hosts or permissions change.

## Attribution

Holodex's API license asks for visible credit with a link, plus a source-code notice of their license and "as is" disclaimer. Keep all three: "Schedule data from Holodex" on the schedule screen and in Settings → About, and the notice in `lib/services/holodex_api.dart` and the README.

## Signing

Release builds currently use the debug key. That's fine for sideloading, not for distribution. Keystores and `key.properties` must never be committed (both are in `android/.gitignore`).
