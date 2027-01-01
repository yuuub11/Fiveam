# Як зміна доходить до користувачів

Шлях один: гілка → PR → `main` → staging → продакшн. Обійти його випадково не можна: `main` захищено ruleset-ом на GitHub, а продакшн запускається тільки вручну.

## 1. Гілка і PR

1. Нова гілка від свіжого `main`: `fix/<назва>`, `feat/<назва>` або `chore/<назва>`. Одна гілка — одна зміна.
2. Push гілки, PR у `main`. Заповни шаблон PR і пройди `docs/qa-checklist.md`.
3. CI запускає 5 обов'язкових перевірок: `analyze`, `test`, `secrets`, `deps`, `stress` (на PR stress ганяє два часові пояси, UTC і Київ; усі чотири — на `main` перед staging). Якщо PR змінює лише тексти, `test` і `stress` одразу зелені (`tool/ci/needs_tests.sh`). Окрема перевірка `platforms` збирає веб і, коли змінено `android/`, ганяє Kotlin-тести; для злиття вона не обов'язкова, але staging без неї не збереться. Довгі збірки (`builds.yml`) не обов'язкові й не запускаються на кожен push: додай мітку один раз, коли PR готовий. `build:android` збирає веб, debug APK і ганяє Kotlin-тести (потрібна, коли змінено `android/`, `web/` або `pubspec.*`), `build:windows` збирає Windows і ганяє тести на Windows (коли змінено `windows/` або `pubspec.*`). Перевірка `secrets` нагадає про мітку. Щоб повторити збірку, зніми мітку й додай знову.
4. Злиття тільки squash і тільки коли всі перевірки зелені. Прямий push у `main` GitHub відхиляє. Локальний hook `tool/hooks/pre-push` ловить його ще раніше (вмикається один раз: `git config core.hooksPath tool/hooks`).

## 2. Staging (тільки вручну)

Workflow `Staging` (`.github/workflows/staging.yml`) запускається тільки вручну: Actions → **Staging** → **Run workflow**, гілка `main`. Злиття PR нічого не збирає.

Перед запуском опиши нову версію у `docs/release-notes/<версія>.md`: кілька речень простими словами, українською й англійською. Цей текст і посилання на повний список змін потраплять в опис staging і продакшн-релізу. Без файлу обидва workflow зупиняються одразу.

Що він робить:

1. Ще раз проганяє перевірки CI на `main` і тест на емуляторі Android (`android-smoke.yml`: блокування Deep Work, нагадування, віджети). Якщо тест не пройшов, pre-release не публікується. Production бере ті самі файли, тому окремо там він не запускається.
2. Збирає один підписаний APK (arm64, без обфускації: журнал помилок у застосунку тоді показує файл і рядок), Windows x64 і Windows ARM64 (zip і інсталятор для кожної) і веб-версію (zip). ARM64 збирається на раннері `windows-11-arm` і тільки тоді, коли при запуску увімкнено галочку `windows_arm64` (для приватного репозиторію цей раннер платний). Для продакшн-релізу з `web: true` галочка обовʼязкова: без файлу ARM64 Production зупиниться ще до створення релізу. Номер збірки тільки росте: це найбільше з номера в `pubspec.yaml`, номера запуску workflow і останнього тегу `staging-v*-b*` + 1. Тому новий pre-release ніколи не замінює попередній.
3. AAB і Google Play зараз не використовуються: застосунку ще немає в Play. Щоб повернути їх, додай у `staging.yml` збірку `flutter build appbundle` і крок завантаження через `tool/play_track.py`.
4. Публікує GitHub **pre-release** `staging-v<версія>-b<збірка>` з усіма файлами, `SHA256SUMS.txt` і `staging-info.json`.
5. Якщо в environment `release` налаштовано Cloudflare, викладає веб-версію на тестову адресу `https://staging.<піддомен>.pages.dev`. Без Cloudflare цей крок пропускається.

Тестувальники ставлять збірку з pre-release. Перевір на телефоні те, що позначено в PR: сповіщення, віджет, синхронізація.

### Бекенд (Supabase)

Зміну схеми, RLS або Edge Functions спершу застосуй до тестового проєкту або гілки Supabase і перевір на staging-збірці. До робочої бази застосовуй тільки після цього, перед продакшн-релізом застосунку. Міграції бази мають працювати і зі старою версією застосунку: частина користувачів оновиться пізніше. Після зміни правил доступу запусти в SQL Editor `server/supabase/tests/two_accounts.sql`: він перевіряє, що два акаунти не бачать даних одне одного, і нічого не зберігає.

## 3. Продакшн (тільки вручну)

Actions → **Production** → Run workflow:
- `staging_tag`: pre-release, який перевірили, наприклад `staging-v1.0.0-b12`;
- `android`: почати викатування в Google Play;
- `rollout`: перша частка користувачів, 10% (рекомендовано);
- `github_release`: GitHub Release `v<версія>` з APK і Windows-файлами (x64 і ARM64);
- `web`: викласти веб-zip з цього pre-release на основну адресу Cloudflare Pages.

Workflow нічого не збирає заново. Він перевіряє, що pre-release існує, що його коміт є в `main`, що контрольні суми збігаються і що збірка була на internal track. Потім викатує саме ці файли.

Версія в `pubspec.yaml` має бути новою для кожного продакшн-релізу: Release `v<версія>` вдруге не створюється.

### Повідомлення про оновлення

Після продакшн-релізу онови таблицю `app_release` у Supabase (Table Editor), окремо для кожної платформи: `android`, `windows-x64`, `windows-arm64`, `web`.

- `latest` — назва версії, наприклад `1.2.0`.
- `latest_build` — номер збірки `build_number` зі `staging-info.json` або підсумку workflow Staging / Production (не `+N` у `pubspec.yaml`, бо Staging сам збільшує номер збірки).
- `url` — пряме посилання на файл, вже заповнене й зазвичай не змінюється. Це постійні адреси на сайті, які ведуть на файли в GitHub Releases; production (`web: true`) оновлює їх для кожного релізу (`tool/release/stage_downloads.sh`):
  - `https://appfiveam.pages.dev/download/Fiveam-android.apk`
  - `https://appfiveam.pages.dev/download/Fiveam-windows-x64-setup.exe`
  - `https://appfiveam.pages.dev/download/Fiveam-windows-arm64-setup.exe`

  Staging робить такі самі адреси на `https://staging.appfiveam.pages.dev/download/...`: для перевірки кнопки тимчасово поставте в `url` staging-адресу. Для `web` поле порожнє: кнопка перезавантажує сторінку.
- `notes_uk` / `notes_en` — один-два рядки про реліз (необов'язково).
- `min_build` — став більше за 0 тільки тоді, коли старі збірки не можна пускати в синхронізацію (наприклад, змінився формат даних на сервері). Збірки з номером менше `min_build` бачать «Потрібне оновлення» і не синхронізуються, поки людина не оновить додаток. Дані на пристрої лишаються.

Піднімай `latest_build` тільки після production із `web: true`: тоді посилання вже ведуть на нові файли, інакше люди натиснуть «Оновити» і отримають 404 або стару версію.

Застосунок перевіряє таблицю не частіше ніж раз на добу, тож людина побачить попап протягом доби після оновлення рядка.

### Поетапне викатування в Play

Actions → **Play rollout** → Run workflow:
- `rollout-50`: 50% користувачів (через 1–2 дні, якщо немає збоїв);
- `rollout-100`: усі користувачі;
- `halt`: зупинити;
- `resume`: продовжити зупинене.

## 4. Відкат

### Google Play

1. **Зупини викатування:** Play rollout → `halt`. Нові користувачі перестануть отримувати версію. Ті, хто вже оновився, лишаються на ній.
2. **Поверни робочу версію:** Play не дає відкотити номер версії назад. Виправ помилку або поверни зміну (revert PR) у новій гілці, злий її і викати нову staging-збірку з більшим номером. Далі Production → `rollout` 10%.
3. Зупинити можна і вручну: Play Console → Release → Production → Halt rollout.

### Windows

1. Відкрий GitHub Releases. Попередній Release `v<стара версія>` лишається там з усіма файлами.
2. Познач поганий Release як pre-release (Edit → Set as a pre-release), щоб він не був «Latest».
3. Скажи користувачам поставити інсталятор попередньої версії поверх нової. Дані зберігаються в профілі користувача і не видаляються.
4. Виправлення йде звичайним шляхом: гілка → PR → staging → Production.

## Секрети

- Секрети репозиторію: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `GOOGLE_WEB_CLIENT_ID`, `GOOGLE_DESKTOP_CLIENT_ID`, `GOOGLE_DESKTOP_CLIENT_SECRET`, `R2_ARCHIVE_URL`.
- Environment `release` (тільки `main` і теги `v*`): `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `PLAY_SERVICE_ACCOUNT_JSON`.
- Environment `release`, Cloudflare: секрет `CLOUDFLARE_API_TOKEN`, змінні `CLOUDFLARE_ACCOUNT_ID` і `CLOUDFLARE_PAGES_PROJECT` (за замовчуванням `appfiveam`).
- Змінна environment `release`: `PLAY_INTERNAL_STATUS`. Поки застосунок ще не опубліковано в Play, постав `draft`. Після публікації видали змінну або постав `completed`.

## Що треба зробити один раз для Google Play

1. Створи застосунок `app.fiveam` у Play Console і вручну завантаж перший AAB в Internal testing. API не створює застосунок і не приймає перше завантаження.
2. Google Cloud: створи service account, увімкни Google Play Android Developer API, створи JSON-ключ.
3. Play Console → Users and permissions → запроси email service account з правами на випуски для `app.fiveam`.
4. GitHub → Settings → Environments → `release` → Add secret `PLAY_SERVICE_ACCOUNT_JSON` (увесь JSON). Нікуди більше цей файл не клади і видали його з диска.
5. Новий особистий акаунт розробника: перед Production Google вимагає закрите тестування, 12 тестувальників протягом 14 днів.
6. Play Console → Policy → App content: заповни декларації для чутливих дозволів. Без них Google відхилить випуск.
   - `SYSTEM_ALERT_WINDOW`: Deep Work показує екран блокування поверх інших застосунків, поки триває сесія фокусу. Додай коротке відео, як це працює.
   - `FOREGROUND_SERVICE_SPECIAL_USE`: `DeepWorkLockService` тримає екран блокування Deep Work активним із постійним сповіщенням під час сесії фокусу.
   - `PACKAGE_USAGE_STATS`: Deep Work бачить, який застосунок відкрито, щоб повернути користувача до фокусу. Дані не покидають телефон.
   - `READ_CALENDAR` / `WRITE_CALENDAR`: показ і запис подій календаря телефону в плані дня.
   - `RECORD_AUDIO`: голосове введення задач.
   - Data safety: ті самі дані, що в [політиці конфіденційності](privacy.md).

## Що треба зробити один раз для Cloudflare (веб-версія)

Проєкт Pages створює сам workflow (крок `wrangler pages project create`), руками в Cloudflare його створювати не треба. Не підключай репозиторій через **Connect to Git**: такий проєкт збирає код на серверах Cloudflare, де немає Flutter, і обходить staging.

1. Зареєструйся на cloudflare.com (безкоштовний план) і підтверди email.
2. Account ID: Workers & Pages → права колонка **Account details** → **Account ID** → Copy.
3. API-токен: аватар → **Profile** → **API Tokens** → **Create Token** → **Create Custom Token**:
   - Token name: `fiveam-github-pages`;
   - Permissions: **Account** → **Cloudflare Pages** → **Edit**;
   - Account Resources: **Include** → твій акаунт;
   - Continue to summary → Create Token → скопіюй токен (його покажуть один раз).
4. GitHub → репозиторій → Settings → Environments → `release`:
   - Environment secrets → Add secret: `CLOUDFLARE_API_TOKEN` = токен;
   - Environment variables → Add variable: `CLOUDFLARE_ACCOUNT_ID` = Account ID;
   - (за бажанням) змінна `CLOUDFLARE_PAGES_PROJECT`, якщо проєкт має зватися не `appfiveam`.
5. Запусти Staging (Actions → Staging → Run workflow на `main`). Job `deploy-web` створить проєкт і викладе тестову версію.
6. Cloudflare → Workers & Pages → проєкт → подивись адресу `https://<піддомен>.pages.dev`. Якщо `fiveam` зайнятий, у піддомені буде суфікс.
7. Google Cloud → APIs & Services → Credentials → OAuth client **Web** → Authorized JavaScript origins: додай `https://<піддомен>.pages.dev` і `https://staging.<піддомен>.pages.dev`.
8. Supabase → Authentication → URL Configuration: основну адресу постав у Site URL, обидві адреси додай у Redirect URLs.
9. Production з галочкою `web` викладає ту саму збірку на основну адресу.
