<!-- lang:uk -->
# Політика конфіденційності Fiveam

Чинна з: 21.12.2026

Fiveam («застосунок») — планувальник дня, звичок і розкладу. Ця політика
пояснює, які дані застосунок обробляє і навіщо. Застосунок розробляє і
підтримує автор проєкту Fiveam; контакти — у розділі 12.

### 1. Дані на вашому пристрої
План дня, завдання, звички, налаштування, категорії та історія фокус-сесій
зберігаються на вашому пристрої. Резервні копії та експорт в Obsidian — це
файли на вашому пристрої; застосунок їх нікуди не надсилає.

### 2. Вхід через Google і синхронізація
На Android і Windows вхід необовʼязковий. Веб-версія працює лише після входу
через Google. Після входу застосунок отримує вашу адресу email та
ідентифікатор акаунта. План, завдання, звички, налаштування, категорії,
посилання на пари, власні пари та бали за фокус зберігаються в хмарній
базі Supabase, щоб бути однаковими на всіх ваших пристроях. Доступ до цих
записів має лише ваш акаунт (правила доступу на рівні рядків бази). Список
фокус-сесій лишається тільки на пристрої. Минулі записи можуть переноситися
в архів: у тій самій базі та у сховищі Cloudflare R2, окремо для кожного
акаунта. Дані передаються зашифровано (HTTPS).

### 3. Google Календар (за бажанням)
Якщо ви підключаєте Google Календар, застосунок читає ваші події, щоб показати
їх у плані, і створює або змінює події для пунктів плану, які ви вирішили
синхронізувати. Токени доступу зберігаються лише на вашому пристрої.
Використання і передача даних, отриманих з Google API, відповідає Google API
Services User Data Policy, зокрема вимогам Limited Use.

### 4. Швидке додавання через ШІ (за бажанням)
Швидке додавання працює з вашим власним ключем Groq, Google Gemini
або OpenAI. Ключ зберігається лише на вашому пристрої. Перед першим надсиланням застосунок
питає вашої згоди. Після згоди запис голосу або текст іде напряму до
обраного сервісу; ми його не отримуємо і не зберігаємо. Сервіс обробляє дані
за власними правилами. Без згоди текст розбирається на пристрої.

### 5. Розклад КПІ
Для розкладу пар застосунок завантажує публічні дані з api.campus.kpi.ua або
schedule.kpi.ua за номером вашої групи. У браузері цей запит іде через сайт
Fiveam. Жодних особистих даних не передається.

### 6. Перевірка оновлень
Застосунок запитує з нашого сервера номер останньої версії. Ваші записи при
цьому не передаються.

### 7. Дозволи на Android
- Мікрофон — лише під час голосового швидкого додавання.
- Сповіщення — нагадування про звички і дедлайни.
- Календар пристрою — лише якщо ви обрали синхронізацію з календарем телефона.
- Показ поверх інших застосунків і статистика використання — лише для
  режиму Deep Work: екран-блокування, поки ви поза застосунком, і перевірка,
  чи відкрита дозволена програма. Для вибору дозволених програм застосунок
  читає список встановлених програм. Ці дані не залишають пристрій.

### 8. Відгуки та список помилок
Застосунок не збирає аналітику й не містить трекерів. Ми не продаємо дані і
не показуємо рекламу. Список останніх помилок зберігається лише на пристрої.
Лист про помилку чи ідею ви надсилаєте самі, поштою або в Telegram; до листа
про помилку застосунок додає список останніх помилок, і ви бачите його перед
надсиланням.

### 9. Видалення акаунта і даних
- Дані на пристрої: видаліть застосунок або очистіть його дані в
  налаштуваннях Android («Сховище» → «Очистити дані»). На Windows — видаліть
  застосунок; у браузері — очистіть дані сайту.
- Акаунт і всі хмарні дані: Налаштування → Резервна копія (до версії 1.2:
  Синхронізація) → «Видалити акаунт
  і хмарні дані». Сервер одразу видаляє акаунт і всі записи плану, завдань,
  звичок, налаштувань, архіву й балів за фокус.
- Без доступу до застосунку: напишіть на arsenholo9@gmail.com з адреси вашого
  Google-акаунта. Ми видалимо акаунт і всі його записи протягом 30 днів.
  Інструкція: https://appfiveam.pages.dev/delete-account

### 10. Скільки ми зберігаємо дані
- Хмарні записи зберігаються, поки існує ваш акаунт.
- Позначки про видалені записи (без їхнього змісту) зберігаються не довше
  400 днів, щоб видалення дійшло до всіх ваших пристроїв.
- IP-адреса під час реєстрації зберігається 2 дні (захист від масових
  реєстрацій). Якщо акаунт заблоковано за зловживання, email і причина
  блокування можуть зберігатися, а IP-адреса стирається через 30 днів.
- Лічильник обсягу хмарних даних акаунта не містить ваших записів.

### 11. Діти
Застосунок не призначений для дітей до 13 років.

### 12. Контакти
email: arsenholo9@gmail.com
telegram: @yuuub1

<!-- lang:en -->
# Fiveam Privacy Policy

Effective date: 21.12.2026

Fiveam ("the app") is a day, habit and schedule planner. This policy explains
what data the app handles and why. The app is developed and maintained by
the author of the Fiveam project; contacts are in section 12.

### 1. Data on your device
Your plan, tasks, habits, settings, categories and focus history are stored
on your device. Backups and the Obsidian export are files on your device; the
app does not send them anywhere.

### 2. Google sign-in and sync
On Android and Windows, signing in is optional. The web version works only
after Google sign-in. When you sign in, the app receives your email address
and account ID. Your plan, tasks, habits, settings, categories, class links,
your own classes and focus points are stored in a Supabase cloud database so
they match on all your devices. Only your account can access these records
(row-level security). The list of focus sessions stays on the device only.
Past records may move to an archive: in the same database and in Cloudflare R2
storage, separately for each account. Data is encrypted in
transit (HTTPS).

### 3. Google Calendar (optional)
If you connect Google Calendar, the app reads your events to show them in the
plan and creates or updates events for plan items you choose to sync. Access
tokens stay on your device. Fiveam's use and transfer to any other app of
information received from Google APIs will adhere to the Google API Services
User Data Policy, including the Limited Use requirements.

### 4. AI quick add (optional)
Quick add works with your own Groq, Google Gemini or OpenAI key. The key
is stored only on your device. Before the first request the app asks for your consent.
After that, the voice recording or text goes straight to the chosen service;
we do not receive or store it. The service processes it under its own terms.
Without consent, the text is parsed on the device.

### 5. KPI schedule
The app downloads public schedule data from api.campus.kpi.ua or
schedule.kpi.ua for your group number. In the browser this request goes through
the Fiveam site. No personal data is sent.

### 6. Update check
The app asks our server for the number of the latest version. None of your
records are sent.

### 7. Android permissions
- Microphone — only during voice quick add.
- Notifications — reminders for habits and deadlines.
- Device calendar — only if you choose phone calendar sync.
- Display over other apps and usage access — only for Deep Work: the lock
  screen while you are outside the app, and the check that an allowed app is
  open. To pick allowed apps the app reads the list of installed apps. This
  data never leaves the device.

### 8. Feedback and the error list
The app has no analytics and no trackers. We do not sell data or show ads.
The list of recent errors stays on your device. You send a bug report or an
idea yourself, by email or Telegram; a bug report includes the list of recent
errors, and you see it before you send it.

### 9. Deleting your account and data
- Data on the device: uninstall the app or clear its data in Android settings
  (Storage → Clear data). On Windows, uninstall the app; in a browser, clear
  the site data.
- Account and all cloud data: Settings → Backup (Sync before version
  1.2) → "Delete account and cloud
  data". The server deletes the account and all plan, task, habit, settings,
  archive and focus point records at once.
- Without access to the app: email arsenholo9@gmail.com from your Google
  account address. We delete the account and all its records within 30 days.
  Instructions: https://appfiveam.pages.dev/delete-account

### 10. How long we keep data
- Cloud records are kept while your account exists.
- Delete markers (without the record content) are kept for up to 400 days so a
  deletion reaches all your devices.
- The IP address at sign-up is kept for 2 days (protection against mass
  sign-ups). If an account is blocked for abuse, its email and the reason may
  be kept, and the IP address is erased after 30 days.
- The account's cloud size counter holds none of your records.

### 11. Children
The app is not directed at children under 13.

### 12. Contact
email: arsenholo9@gmail.com
telegram: @yuuub1
