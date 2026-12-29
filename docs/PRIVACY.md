---
title: Privacy Policy
permalink: /privacy/
---

# Privacy Policy for Holo Alarm

**Effective date:** 27 December 2026

Holo Alarm is a free, open-source Android app that shows the Hololive stream schedule and rings an alarm when a stream you picked starts. This policy explains what the app does with data. In short: **Holo Alarm does not collect, store on any server, sell or share any personal data.** It has no accounts, no ads, no analytics and no crash reporting.

## Data stored on your phone

The app keeps the following only on your phone, in storage that other apps can't read:

- Your settings: chosen topics, ring length, and an optional Holodex API key if you enter your own
- The streams you turned alarms on for (video id, title, channel, start time)
- A copy of an alarm sound file, if you choose one
- A cached copy of the Holodex topic list, refreshed at most once a week

None of this is sent to the developer or anyone else. You can delete it at any time by clearing the app's data (Android Settings → Apps → Holo Alarm → Storage → Clear data) or by uninstalling the app.

## Services the app connects to

To work, the app makes requests to these third parties. Like any internet request, they can see your IP address and the request itself. Their own privacy policies apply.

- **Holodex** (holodex.net) provides the stream schedule. The app sends requests with the app's API key, or yours if you entered one. It sends no information about you.
- **YouTube / Google** (i.ytimg.com and image links returned by Holodex) provide stream thumbnails and channel pictures. See the [Google Privacy Policy](https://policies.google.com/privacy).
- When you tap a stream or an alarm notification, the stream opens in the **YouTube app or your browser**. What happens there is covered by that app's own policy.

The app doesn't send data anywhere else.

## Permissions

Every permission is there so alarms ring reliably. The app asks you directly for the first three:

- **Notifications** to show the alarm
- **Alarms & reminders** (exact alarms) to ring on time
- **Ignore battery optimization** so alarms and schedule updates aren't stopped in the background

The app or its alarm and background-work libraries also declare:

- **Internet** and **network state** to load the schedule, and to wait for a connection before background updates
- **Vibration, wake lock, start at boot, foreground service** (media playback and short tasks) to ring and vibrate while the phone is locked, to check for a few seconds whether a stream has started, and to keep alarms after a restart
- **Full-screen notifications** and **Do Not Disturb access**, declared by the alarm library. The app doesn't use full-screen alarms and never asks for Do Not Disturb access.
- **Read storage**, declared by a library. It has no effect on Android 13 and newer. To use your own alarm sound, you pick one file in Android's file picker. The app copies only that file into its own storage and reads nothing else.

## Children

The app doesn't collect personal data from anyone, including children.

## Changes to this policy

If this policy changes, the new version will be published at this address with a new effective date. The full history is visible in the project's public repository.

## Contact

Questions or concerns:

- Email: [bestsymuri@gmail.com](mailto:bestsymuri@gmail.com)
- Or open an issue at [github.com/JaisySymuri/holo-alarm/issues](https://github.com/JaisySymuri/holo-alarm/issues)

Holo Alarm is a fan project, not affiliated with Holodex, Hololive or COVER Corp.
