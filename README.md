<p align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="Іконка Fiveam">
</p>

<h1 align="center">Fiveam</h1>

<p align="center">
  <b>План дня і трекер звичок для Android, Windows і браузера.</b><br>
  Доба починається о 5:00, а не опівночі.
</p>

<p align="center">
  <a href="https://github.com/yuuub11/Fiveam/releases/latest"><b>Завантажити</b></a> · <a href="https://appfiveam.pages.dev">Відкрити в браузері</a> · <a href="https://github.com/yuuub11/Fiveam/wiki">Довідка</a> · <a href="docs/README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/yuuub11/Fiveam/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/yuuub11/Fiveam/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/yuuub11/Fiveam/releases/latest"><img alt="Платформи: Android, Windows, Web" src="https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20Web-5B8DEF"></a>
  <a href="https://github.com/yuuub11/Fiveam/blob/main/LICENSE"><img alt="Ліцензія MIT" src="https://img.shields.io/badge/license-MIT-2EA44F"></a>
</p>

<p align="center">
  <img src="docs/images/feature-graphic.png" width="720" alt="Fiveam на телефоні: план дня з парами, фокус-сесією і тренуванням">
</p>

План дня, звички, розклад пар і таймер фокусу в одному застосунку. Працює без акаунта й без інтернету. Щоб бачити ті самі дані на телефоні й комп'ютері, увійдіть через Google. Реклами й підписок немає.

## Що вміє

- Планує день: тайм-блоки, завдання на сьогодні, завтра й тиждень, цілі на тиждень і місяць, нагадування.
- Веде звички: серії й рівні, тижнева сітка, теплова карта, статистика за місяць.
- Показує розклад пар вашої групи, сесію й дедлайни. Посилання на Zoom чи Meet стоїть біля пари.
- Тримає фокус: таймер Deep Work. На Android він може ще й блокувати інші застосунки до кінця сесії.
- Робить записи з голосу чи тексту: «о 15:00 зал» стає подією, «2 л води щодня» звичкою. Потрібен ключ Groq, Gemini або OpenAI.
- Синхронізується з Google Календарем в обидва боки.

## Як це виглядає

| План дня | Завдання | Звички | Тиждень |
|:---:|:---:|:---:|:---:|
| <img src="docs/images/uk-01-plan.png" width="200" alt="План дня"> | <img src="docs/images/uk-02-tasks.png" width="200" alt="Список завдань"> | <img src="docs/images/uk-04-habits.png" width="200" alt="Трекер звичок"> | <img src="docs/images/uk-05-habits-week.png" width="200" alt="Тижнева сітка звичок"> |
| **Розклад пар** | **Deep Work** | **Аналітика** | **Налаштування** |
| <img src="docs/images/uk-03-kpi.png" width="200" alt="Розклад пар"> | <img src="docs/images/uk-06-deep-work.png" width="200" alt="Таймер Deep Work"> | <img src="docs/images/uk-07-analytics.png" width="200" alt="Аналітика за місяць"> | <img src="docs/images/uk-08-settings.png" width="200" alt="Налаштування"> |

## Завантажити

Усі файли лежать у розділі **Assets** [останнього релізу](https://github.com/yuuub11/Fiveam/releases/latest).

| Платформа | Файл |
|---|---|
| Android | `Fiveam-v…-android.apk` |
| Windows 10/11 x64 | `…-windows-x64-setup.exe`, `…-x64-portable.zip` |
| Windows 10/11 ARM64 | `…-windows-arm64-setup.exe`, `…-arm64-portable.zip` |
| Веб | [appfiveam.pages.dev](https://appfiveam.pages.dev) |

Нова версія ставиться поверх старої, і дані нікуди не зникають.

<details>
<summary><b>Як встановити на Android</b></summary>

У Google Play Fiveam поки немає, тому APK доведеться поставити вручну.

1. Завантажте `Fiveam-v…-android.apk` на телефон.
2. Відкрийте файл зі сповіщення або з «Мої файли» → «Завантаження».
3. Дозвольте встановлення з цього джерела.
4. Натисніть «Встановити».
5. Якщо Google Play Захист покаже попередження, виберіть «Докладніше» → «Усе одно встановити».

На Samsung з One UI 6 і новішим установку може блокувати «Автоблокувальник» (Налаштування → Безпека та конфіденційність). Вимкніть його на час установки, а потім увімкніть знову.

Щоб нагадування приходили вчасно, дозвольте сповіщення й поставте для Fiveam режим батареї «Без обмежень».

</details>

<details>
<summary><b>Як встановити на Windows</b></summary>

1. Запустіть `…-setup.exe`.
2. Якщо SmartScreen покаже синє вікно, натисніть «Докладніше» → «Усе одно запустити». Windows так реагує на програми без платного сертифіката.

Портативну версію досить розпакувати й запустити `fiveam.exe`.

</details>

## Часті питання

<details>
<summary><b>Чому доба починається о 5:00?</b></summary>

Щоб звичка, відмічена о першій ночі, зарахувалася за вечір, а не за наступний день. Годину можна змінити в налаштуваннях.

</details>

<details>
<summary><b>Розклад пар працює для мого університету?</b></summary>

Поки що розклад підтягується тільки для груп КПІ. Якщо ви не звідти, просто не вказуйте групу, а решта працюватиме як завжди.

</details>

<details>
<summary><b>Коли потрібен інтернет?</b></summary>

Для синхронізації, Google Календаря, швидкого додавання й завантаження розкладу. Решта працює офлайн.

</details>

<details>
<summary><b>Є версія для iPhone або Mac?</b></summary>

Поки ні. Можна відкрити веб-версію, але нагадувань у ній немає.

</details>

## Приватність

<details>
<summary><b>Докладніше</b></summary>

Поки ви не ввійшли в акаунт, план, звички й завдання не залишають пристрій. Після входу вони зберігаються в Supabase, і кожен акаунт бачить лише свої записи. Старі місяці стискаються в архів у Cloudflare R2. Фрази для швидкого додавання йдуть одразу в Groq або Gemini з вашим ключем, і ми їх не бачимо.

Документи: [політика конфіденційності](docs/privacy.md) і [видалення даних](docs/delete-account.md).

</details>

## Зворотний зв'язок

Знайшли помилку? Пишіть у [GitHub Issues](https://github.com/yuuub11/Fiveam/issues/new/choose). Питання й ідеї обговорюємо в [Discussions](https://github.com/yuuub11/Fiveam/discussions). Про вразливості повідомляйте приватно, як описано в [SECURITY.md](.github/SECURITY.md).
