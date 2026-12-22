# Політика конфіденційності Fiveam / Fiveam Privacy Policy

Дата набрання чинності / Effective date: 18.12.2026

---

## Українською

Fiveam («застосунок») — планувальник дня, звичок і розкладу. Ця політика
пояснює, які дані застосунок обробляє і навіщо. Застосунок розробляє і
підтримує автор проєкту Fiveam; контакти — у розділі 11.

### 1. Дані на вашому пристрої
План дня, завдання, звички, налаштування та історія фокус-сесій зберігаються
на вашому пристрої. Без входу в акаунт вони нікуди не передаються.

### 2. Вхід через Google і синхронізація (за бажанням)
Якщо ви входите через Google, застосунок отримує вашу адресу email та
ідентифікатор акаунта. Ваші план, завдання, звички, налаштування й історія
фокус-сесій зберігаються в хмарній базі Supabase, щоб бути однаковими на всіх
ваших пристроях. Доступ до цих записів має лише ваш акаунт (правила доступу на
рівні рядків бази даних). Архів минулих пунктів плану й завдань може також
зберігатися у сховищі Cloudflare R2, окремо для кожного акаунта. Дані
передаються зашифровано (HTTPS).

### 3. Google Календар (за бажанням)
Якщо ви підключаєте Google Календар, застосунок читає ваші події, щоб показати
їх у плані, і створює або змінює події для пунктів плану, які ви вирішили
синхронізувати. Токени доступу зберігаються лише на вашому пристрої.
Використання і передача даних, отриманих з Google API, відповідає Google API
Services User Data Policy, зокрема вимогам Limited Use.

### 4. Голосове й текстове швидке додавання (за бажанням)
Коли ви використовуєте швидке додавання, запис голосу або текст надсилається
до сервісу розпізнавання (Groq, Google Gemini або OpenAI) через ваш власний ключ API,
який ви вводите в налаштуваннях. Ми не отримуємо і не зберігаємо ці записи;
їх обробляє обраний вами сервіс за його власними правилами.

### 5. Розклад КПІ
Для розкладу пар застосунок завантажує публічні дані з api.campus.kpi.ua за
номером вашої групи. Жодних особистих даних не передається.

### 6. Дозволи на Android
- Мікрофон — лише під час голосового швидкого додавання.
- Сповіщення — нагадування про звички і дедлайни.
- Календар пристрою — лише якщо ви обрали синхронізацію з календарем телефона.
- Показ поверх інших застосунків і статистика використання — лише для
  режиму Deep Work: екран-блокування, поки ви поза застосунком, і перевірка,
  чи відкрита дозволена програма. Для вибору дозволених програм застосунок
  читає список встановлених програм. Ці дані не залишають пристрій.

### 7. Чого ми не робимо
Застосунок не збирає аналітику й не містить трекерів. Ми не продаємо дані і
не показуємо рекламу. Список останніх помилок зберігається лише на пристрої;
він потрапляє до нас, тільки якщо ви самі надішлете лист про помилку.

### 8. Видалення акаунта і даних
- Дані на пристрої: видаліть застосунок або очистіть його дані в
  налаштуваннях Android («Сховище» → «Очистити дані»). На Windows — видаліть
  застосунок; у браузері — очистіть дані сайту.
- Акаунт і всі хмарні дані: Налаштування → Синхронізація → «Видалити акаунт
  і хмарні дані». Сервер одразу видаляє акаунт і всі записи плану, завдань,
  звичок, налаштувань, архіву й історії фокус-сесій.
- Без доступу до застосунку: напишіть на arsenholo9@gmail.com з адреси вашого
  Google-акаунта. Ми видалимо акаунт і всі його записи протягом 30 днів.
  Інструкція: https://appfiveam.pages.dev/delete-account

### 9. Скільки ми зберігаємо дані
- Хмарні записи зберігаються, поки існує ваш акаунт.
- Позначки про видалені записи (без їхнього змісту) зберігаються 90 днів,
  щоб видалення дійшло до всіх ваших пристроїв.
- IP-адреса під час реєстрації зберігається 2 дні (захист від масових
  реєстрацій). Якщо акаунт заблоковано за зловживання, email і причина
  блокування зберігаються, а IP-адреса стирається через 30 днів.
- Лічильник обсягу хмарних даних акаунта не містить ваших записів.

### 10. Діти
Застосунок не призначений для дітей до 13 років.

### 11. Контакти
email: arsenholo9@gmail.com
telegram: @yuuub1

---

## In English

Fiveam ("the app") is a day, habit and schedule planner. This policy explains
what data the app handles and why. The app is developed and maintained by
the author of the Fiveam project; contacts are in item 11.

1. **Data on your device.** Your plan, tasks, habits, settings and focus
   history are stored on your device. Without signing in they are not sent
   anywhere.
2. **Google sign-in and sync (optional).** If you sign in with Google, the app
   receives your email address and account ID. Your plan, tasks, habits,
   settings and focus history are stored in a Supabase cloud database so they
   match on all your devices. Only your account can access these records
   (row-level security). An archive of past plan items and tasks may also be
   kept in Cloudflare R2 storage, separately for each account. Data is
   encrypted in transit (HTTPS).
3. **Google Calendar (optional).** If you connect Google Calendar, the app
   reads your events to show them in the plan and creates or updates events for
   plan items you choose to sync. Access tokens stay on your device.
   Fiveam's use and transfer to any other app of information received from
   Google APIs will adhere to the Google API Services User Data Policy,
   including the Limited Use requirements.
4. **Voice and text quick add (optional).** Voice recordings or text you use
   for quick add are sent to a recognition service (Groq, Google Gemini or OpenAI) with
   your own API key entered in Settings. We do not receive or store them; the
   chosen service processes them under its own terms.
5. **KPI schedule.** The app downloads public schedule data from
   api.campus.kpi.ua for your group number. No personal data is sent.
6. **Android permissions.** Microphone (voice quick add only); notifications
   (reminders); device calendar (only if you choose phone
   calendar sync); display over other apps and usage access (Deep Work only:
   the lock screen and the allowed-apps check; to pick allowed apps the app
   reads the list of installed apps — this data never leaves the device).
7. **What we do not do.** The app has no analytics and no trackers. We do not
   sell data or show ads. The list of recent errors stays on your device and
   reaches us only if you send a bug report yourself.
8. **Deleting your account and data.** Data on the device: uninstall the app or
   clear its data in Android settings (Storage → Clear data); on Windows,
   uninstall the app; in a browser, clear the site data. Account and all
   cloud data: Settings → Sync → "Delete account and cloud data"; the server
   deletes the account and all plan, task, habit, settings, archive and focus
   records at once. Without access to the app: email arsenholo9@gmail.com from
   your Google account address; we delete the account and all its records
   within 30 days. Instructions: https://appfiveam.pages.dev/delete-account
9. **How long we keep data.** Cloud records are kept while your account
   exists. Delete markers (without the record content) are kept for 90 days so
   a deletion reaches all your devices. The IP address at sign-up is kept for
   2 days (protection against mass sign-ups). If an account is blocked for
   abuse, its email and the reason are kept, and the IP address is erased
   after 30 days. The account's cloud size counter holds none of your records.
10. **Children.** The app is not directed at children under 13.
11. **Contact:**
     email: arsenholo9@gmail.com 
     telegram: @yuuub1
