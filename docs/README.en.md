<p align="center">
  <img src="images/icon.png" width="96" height="96" alt="Fiveam icon">
</p>

<h1 align="center">Fiveam</h1>

<p align="center">
  <b>Day planner and habit tracker for Android, Windows, and the web.</b><br>
  The day starts at 5 AM, not at midnight.
</p>

<p align="center">
  <a href="https://github.com/yuuub11/Fiveam/releases/latest"><b>Download</b></a> · <a href="https://appfiveam.pages.dev">Open in browser</a> · <a href="https://github.com/yuuub11/Fiveam/wiki/Home-EN">Help</a> · <a href="../README.md">Українська</a>
</p>

<p align="center">
  <a href="https://github.com/yuuub11/Fiveam/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/yuuub11/Fiveam/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/yuuub11/Fiveam/releases/latest"><img alt="Platforms: Android, Windows, Web" src="https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20Web-5B8DEF"></a>
  <a href="https://github.com/yuuub11/Fiveam/blob/main/LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-2EA44F"></a>
</p>

<p align="center">
  <img src="images/feature-graphic.png" width="720" alt="Fiveam on a phone: day plan with classes, focus session, and workout">
</p>

Day plan, habits, class schedule, and a focus timer in one app. It works without an account and without the internet. To see the same data on your phone and your computer, sign in with Google. No ads, no subscriptions.

## What it does

- Plans your day: time blocks, tasks for today, tomorrow, and the week, weekly and monthly goals, reminders.
- Tracks habits: streaks and levels, a weekly grid, a heat map, monthly stats.
- Shows your group's class schedule, exams, and deadlines. The Zoom or Meet link sits next to each class.
- Keeps you focused: a Deep Work timer. On Android it can also lock other apps until the session ends.
- Turns voice or text into entries: "gym at 3 pm" becomes an event, "2 L of water every day" a habit. Needs your Groq, Gemini or OpenAI key.
- Syncs with Google Calendar both ways.

## What it looks like

The screenshots show the Ukrainian interface. You can switch to English in Settings → Language.

| Day plan | Tasks | Habits | Week |
|:---:|:---:|:---:|:---:|
| <img src="images/uk-01-plan.png" width="200" alt="Day plan"> | <img src="images/uk-02-tasks.png" width="200" alt="Task list"> | <img src="images/uk-04-habits.png" width="200" alt="Habit tracker"> | <img src="images/uk-05-habits-week.png" width="200" alt="Weekly habit grid"> |
| **Class schedule** | **Deep Work** | **Analytics** | **Settings** |
| <img src="images/uk-03-kpi.png" width="200" alt="Class schedule"> | <img src="images/uk-06-deep-work.png" width="200" alt="Deep Work timer"> | <img src="images/uk-07-analytics.png" width="200" alt="Monthly analytics"> | <img src="images/uk-08-settings.png" width="200" alt="Settings"> |

## Download

All files are under **Assets** on the [latest release](https://github.com/yuuub11/Fiveam/releases/latest).

| Platform | File |
|---|---|
| Android | `Fiveam-v…-android.apk` |
| Windows 10/11 x64 | `…-windows-x64-setup.exe`, `…-x64-portable.zip` |
| Windows 10/11 ARM64 | `…-windows-arm64-setup.exe`, `…-arm64-portable.zip` |
| Web | [appfiveam.pages.dev](https://appfiveam.pages.dev) |

A new version installs over the old one, and your data stays where it was.

<details>
<summary><b>How to install on Android</b></summary>

Fiveam isn't on Google Play yet, so you'll need to install the APK yourself.

1. Download `Fiveam-v…-android.apk` to your phone.
2. Open the file from the notification or from My Files → Downloads.
3. Allow installs from this source.
4. Tap Install.
5. If Google Play Protect shows a warning, tap More details → Install anyway.

On Samsung phones with One UI 6 or later, Auto Blocker (Settings → Security and privacy) can stop the install. Turn it off while you install, then turn it back on.

For reminders to arrive on time, allow notifications and set Fiveam's battery usage to Unrestricted.

</details>

<details>
<summary><b>How to install on Windows</b></summary>

1. Run `…-setup.exe`.
2. If SmartScreen shows a blue window, click More info → Run anyway. Windows does this for apps without a paid certificate.

For the portable version, unzip it and run `fiveam.exe`.

</details>

## FAQ

<details>
<summary><b>Why does the day start at 5 AM?</b></summary>

So a habit you check off at 1 AM counts for the evening before, not the next day. You can change the hour in settings.

</details>

<details>
<summary><b>Does the class schedule work for my university?</b></summary>

For now it only loads schedules for KPI (Igor Sikorsky Kyiv Polytechnic Institute) groups. If you study somewhere else, leave the group empty and everything else works as usual.

</details>

<details>
<summary><b>When do I need the internet?</b></summary>

For sync, Google Calendar, quick add, and downloading the schedule. Everything else works offline.

</details>

<details>
<summary><b>Is there a version for iPhone or Mac?</b></summary>

Not yet. You can use the web version, but it has no reminders.

</details>

## Privacy

<details>
<summary><b>More</b></summary>

Until you sign in, your plan, habits, and tasks never leave your device. After you sign in, they're stored in Supabase, and each account can only see its own records. Older months are compressed into an archive in Cloudflare R2. Quick add phrases go straight to Groq or Gemini with your key, and we never see them.

Documents: the [privacy policy](privacy.md) and the [data deletion guide](delete-account.md).

</details>

## Feedback

Found a bug? Open a [GitHub issue](https://github.com/yuuub11/Fiveam/issues/new/choose). Questions and ideas go to [Discussions](https://github.com/yuuub11/Fiveam/discussions). Report security problems privately as described in [SECURITY.md](../.github/SECURITY.md).
