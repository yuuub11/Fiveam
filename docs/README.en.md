<p align="right"><a href="../README.md">Українська</a></p>

<p align="center">
  <img src="images/icon.png" width="88" height="88" alt="Fiveam icon">
</p>

<h1 align="center">The day ends when you go to sleep</h1>

<p align="center">
  Fiveam is a planner for students: classes, deadlines, habits and a focus timer.<br>
  A new day starts at 5 am here, not at midnight.
</p>

<p align="center">
  <a href="https://github.com/yuuub11/Fiveam/releases/latest"><img src="images/button-download-en.svg" width="340" alt="Download"></a><br>
  <a href="https://appfiveam.pages.dev"><img src="images/button-web-en.svg" width="340" alt="Open in the browser"></a>
</p>

<p align="center">Free, no ads, no subscriptions.</p>

<p align="center">
  <img src="images/uk-01-plan.png" width="200" alt="Day plan">
  <img src="images/uk-03-kpi.png" width="200" alt="Deadlines by subject">
  <img src="images/uk-04-habits.png" width="200" alt="Habits for today">
  <img src="images/uk-06-deep-work.png" width="200" alt="Focus timer">
</p>

<p align="center">The screenshots are in Ukrainian. The app has English too: Settings → Language.</p>

## Download

First time on GitHub? This page holds the code of the app, and you don't need it. The files are behind the blue button above: for a phone take the one ending in `android.apk`, for Windows `windows-x64-setup.exe`. Or open your device below, there's a direct link and the steps. No sign-up.

Your phone or Windows may show a scary warning. Fiveam isn't on Google Play yet, and the certificate for Windows costs money. The steps below say what to press.

<details>
<summary><b>Android</b></summary>

1. Download the [Android file](https://appfiveam.pages.dev/download/Fiveam-android.apk).
2. Open it from the notification or from the Downloads folder.
3. The phone asks if it may install apps from this source. Allow it.
4. Tap Install.
5. If Google Play Protect pops up, tap More details, then Install anyway.

On Samsung phones, Auto Blocker (Settings → Security and privacy) sometimes stops the install. Turn it off, install Fiveam, then turn it back on.

To get reminders on time, allow notifications and set Fiveam's battery usage to Unrestricted.

</details>

<details>
<summary><b>Windows</b></summary>

1. Download the [Windows file](https://appfiveam.pages.dev/download/Fiveam-windows-x64-setup.exe) and open it. Snapdragon laptops have [their own file](https://appfiveam.pages.dev/download/Fiveam-windows-arm64-setup.exe).
2. If a blue window appears, click More info, then Run anyway.
3. Go through the installer. Fiveam will be in the Start menu.

</details>

<details>
<summary><b>iPhone, Mac, Linux</b></summary>

There's no app for these yet. Open [Fiveam in the browser](https://appfiveam.pages.dev) and sign in with Google. You won't get reminders there.

</details>

New versions install over the old one, and your data stays.

## What's inside

The plan shows what comes after what today, with tasks for today, tomorrow and the week next to it. Reminders come before things start.

If you study at KPI (Igor Sikorsky Kyiv Polytechnic Institute), your class schedule loads by itself: classes, exams, Zoom links next to each class. You can add labs and deadlines to every subject.

Habits take one tap. There are streaks, a weekly grid and monthly stats.

When it's finally time to sit down and work, start Deep Work. On Android it also keeps you out of other apps until the session ends.

You can add things with a phrase, by text or voice. "Gym at 3 pm" becomes an event, "2 L of water every day" a habit. Text works offline without a key; voice input needs your own Groq, Gemini or OpenAI key, and the [help pages](https://github.com/yuuub11/Fiveam/wiki/Home-EN) say how to get one.

Fiveam also works with Google Calendar, and keeps the same data on your phone and computer if you sign in with Google.

## Questions people ask

<details>
<summary><b>Why start the day at 5 am?</b></summary>

Because at 1 am it's still today for most of us. Check off a habit before bed and it counts for this day, not the next one. You can change the hour in settings.

</details>

<details>
<summary><b>I'm not at KPI. Is it any use to me?</b></summary>

Yes, but the schedule won't load by itself. Leave the group empty and add your classes to the plan. The rest works the same.

</details>

<details>
<summary><b>Do I need an account or the internet?</b></summary>

Not on Android or Windows. The internet is for sync, Google Calendar, adding things with a phrase, and loading the class schedule. The browser version only works after you sign in with Google.

</details>

<details>
<summary><b>Who can see my data?</b></summary>

Without an account, your plan, habits and tasks stay on your device. After you sign in they're stored in Supabase, and each account sees only its own records. Older months are packed into an archive in Cloudflare R2. Quick add phrases go straight to Groq, Gemini or OpenAI with your key, and we never see them.

More: the [privacy policy](privacy.md) and [how to delete your data](delete-account.md).

</details>

## Something wrong?

Report a bug [here](https://github.com/yuuub11/Fiveam/issues/new/choose); you'll need a GitHub account. Ideas and questions go to [Discussions](https://github.com/yuuub11/Fiveam/discussions), and the [help pages](https://github.com/yuuub11/Fiveam/wiki/Home-EN) explain how things work.

<details>
<summary><b>If you know your way around GitHub</b></summary>

All files, portable versions and checksums are in the [latest release](https://github.com/yuuub11/Fiveam/releases/latest). The app is written in Flutter, the license is [MIT](../LICENSE), the Geist font has [its own](../THIRD_PARTY_NOTICES.md). Report security problems privately as described in [SECURITY.md](../.github/SECURITY.md).

</details>
