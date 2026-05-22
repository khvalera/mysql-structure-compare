# Порівняння структури MySQL/MariaDB

`compare_mysql_structure.sh` — безпечний **read-only** інструмент для порівняння структури двох баз MySQL/MariaDB.

Бази можуть бути:

- на одному сервері;
- на різних серверах;
- доступні напряму або через SSH tunnel.

Скрипт **нічого не змінює в базах**. Він тільки читає структуру і створює локальний звіт.

---

## Рекомендований варіант: один конфіг

Тепер основний режим — один файл:

```text
compare_mysql_structure.cnf
```

У ньому є окремі секції для двох підключень:

```ini
[client-a]
host=192.168.1.10
port=3306
user=compare_user
password=PASSWORD_A

[client-b]
host=192.168.1.20
port=3306
user=compare_user
password=PASSWORD_B

[compare_mysql_structure]
db-a=old_db
db-b=new_db

# auto | disabled | preferred | required
ssl-mode=disabled
```

Потім достатньо запустити:

```bash
./compare_mysql_structure.sh
```

Скрипт сам знайде `compare_mysql_structure.cnf`, якщо він лежить поруч зі скриптом або в поточному каталозі.

---

## Чому `[client-a]` і `[client-b]`

MySQL/MariaDB підтримує `--defaults-group-suffix`.

Для сторони A скрипт викликає:

```bash
mariadb/mysql --defaults-file=compare_mysql_structure.cnf --defaults-group-suffix=-a
mariadb-dump/mysqldump --defaults-file=compare_mysql_structure.cnf --defaults-group-suffix=-a
```

Тому `mysql` і `mysqldump` читають секцію:

```ini
[client-a]
```

Для сторони B використовується:

```ini
[client-b]
```

Це дозволяє тримати **один конфіг** для двох серверів.

---

## Важливо

Назви баз потрібно писати **не** в `[client-a]` / `[client-b]`, а в окремій секції:

```ini
[compare_mysql_structure]
db-a=old_db
db-b=new_db

# auto | disabled | preferred | required
ssl-mode=disabled
```

Не роби так:

```ini
[client-a]
db-a=old_db
```

Бо `mysql` або `mysqldump` можуть завершитися помилкою через невідомий параметр.

---

## Швидкий старт

```bash
cp compare_mysql_structure.example.cnf compare_mysql_structure.cnf
nano compare_mysql_structure.cnf
chmod 600 compare_mysql_structure.cnf
./compare_mysql_structure.sh
```

---

## Явно вказати один конфіг

```bash
./compare_mysql_structure.sh --conf /root/compare_mysql_structure.cnf
```

Або:

```bash
./compare_mysql_structure.sh --config /root/compare_mysql_structure.cnf
```

---

## Перевизначити назви баз з командного рядка

Параметри командного рядка мають пріоритет над конфігом:

```bash
./compare_mysql_structure.sh \
  --conf /root/compare_mysql_structure.cnf \
  --db-a old_db \
  --db-b new_db
```

---

## Автопошук конфігу

Якщо `--conf` не вказано, скрипт шукає:

```text
compare_mysql_structure.cnf
mysql-structure-compare.cnf
mysql-compare.cnf
```

Пошук виконується:

1. у каталозі, де лежить `compare_mysql_structure.sh`;
2. у поточному робочому каталозі, якщо він відрізняється.

Файли типу `*.example.cnf` і `*.sample.cnf` ігноруються.

---

## Legacy-режим: два конфіги

Старий режим теж залишено для сумісності:

```bash
./compare_mysql_structure.sh \
  --conf-a /root/mysql-a.cnf --db-a old_db \
  --conf-b /root/mysql-b.cnf --db-b new_db
```

Приклад `mysql-a.cnf`:

```ini
[client]
host=192.168.1.10
port=3306
user=compare_user
password=PASSWORD_A

[compare_mysql_structure]
side=a
db-a=old_db
db=old_db
```

Приклад `mysql-b.cnf`:

```ini
[client]
host=192.168.1.20
port=3306
user=compare_user
password=PASSWORD_B

[compare_mysql_structure]
side=b
db-b=new_db
db=new_db
```

---

## Що порівнює скрипт

Скрипт робить два типи порівняння:

1. нормалізований `mysqldump --no-data`;
2. окремі metadata-звіти з `INFORMATION_SCHEMA`.

Порівнюються:

| Секція | Що означає |
|---|---|
| `schema` | Повний нормалізований dump структури |
| `server` | Базова інформація про сервер і версію |
| `tables` | Таблиці/views, engine, row format, collation, comments |
| `columns` | Порядок колонок, тип, `NULL`, `DEFAULT`, charset/collation, comments |
| `indexes` | Primary, unique та звичайні індекси |
| `foreign_keys` | Foreign keys і правила update/delete |
| `views` | Визначення views і security options |
| `triggers` | Triggers, timing, event, тіло, SQL mode |
| `routines` | Procedures/functions |
| `routine_parameters` | Параметри procedures/functions |
| `events` | MySQL/MariaDB events |

---

## Нормалізація

За замовчуванням скрипт ігнорує різницю, яка часто не важлива при порівнянні структури:

- `AUTO_INCREMENT=123`;
- `DEFINER=...`;
- назви баз у dump/metadata нормалізуються до `__DB__`.

Якщо потрібно порівнювати це теж:

```bash
./compare_mysql_structure.sh \
  --keep-auto-increment \
  --keep-definer \
  --keep-db-name
```

---

## Результат

Після запуску створюється каталог типу:

```text
mysql-structure-compare-old_db-vs-new_db-YYYYMMDD-HHMMSS/
```

Основні файли:

- `human/structure-differences.txt` — основний звіт для перегляду в терміналі, з таблицями у псевдографіці.
- `human/columns.txt` — відмінності колонок у форматі: таблиця → поле → що відрізняється → A → B.
- `human/indexes.txt` — відмінності індексів у форматі: таблиця → індекс → що відрізняється → A → B.
- `human/tables.txt` — відмінності параметрів таблиць.
- `human/*.md` — ті самі звіти у Markdown для GitHub/документації.
- `diff/*.diff` — технічний unified diff для детальної перевірки.

```text
summary.md
human/
  structure-differences.txt
  columns.txt
  indexes.txt
  tables.txt
  structure-differences.md
  columns.md
raw/
dump/
metadata/
diff/
```

Дивитися спочатку в терміналі:

```bash
less mysql-structure-compare-*/human/structure-differences.txt
less mysql-structure-compare-*/human/columns.txt
less mysql-structure-compare-*/human/indexes.txt
less mysql-structure-compare-*/summary.md
```

---

## Приклад через SSH tunnel

```bash
ssh -L 3307:127.0.0.1:3306 root@server-a
ssh -L 3308:127.0.0.1:3306 root@server-b
```

Тоді конфіг:

```ini
[client-a]
host=127.0.0.1
port=3307
user=compare_user
password=PASSWORD_A

[client-b]
host=127.0.0.1
port=3308
user=compare_user
password=PASSWORD_B

[compare_mysql_structure]
db-a=old_db
db-b=new_db

# auto | disabled | preferred | required
ssl-mode=disabled
```

---

## Права MySQL/MariaDB

Зазвичай достатньо користувача з правами читання структури:

```sql
CREATE USER 'compare_user'@'YOUR_CLIENT_IP' IDENTIFIED BY 'PASSWORD';
GRANT SELECT, SHOW VIEW, TRIGGER, EVENT, EXECUTE ON old_db.* TO 'compare_user'@'YOUR_CLIENT_IP';
FLUSH PRIVILEGES;
```

На другому сервері аналогічно для `new_db`.

---

## Синтаксична перевірка

```bash
bash -n compare_mysql_structure.sh
./compare_mysql_structure.sh --help
```

---

## Порожній пароль

Якщо користувач MySQL/MariaDB має порожній пароль, у конфігу можна зробити так:

```ini
[client-a]
host=192.168.1.10
port=3306
user=compare_user
password=
```

Або повністю прибрати рядок `password`.

---

## Помилка TLS/SSL

Якщо бачиш помилку типу:

```text
TLS/SSL error: SSL is required, but the server does not support it
```

це зазвичай означає, що клієнт вимагає SSL, а сервер MySQL/MariaDB не підтримує SSL для цього підключення. Це **не схоже на помилку пароля**.

Перевір конфіг:

```bash
grep -niE 'ssl|ssl-mode|ssl-ca|ssl-cert|ssl-key|ssl-verify' compare_mysql_structure.cnf
```

Якщо знайдеш такі рядки у `[client-a]` або `[client-b]`, прибери їх:

```ini
ssl
ssl=1
ssl-mode=REQUIRED
ssl-ca=/path/to/ca.pem
ssl-cert=/path/to/client-cert.pem
ssl-key=/path/to/client-key.pem
ssl-verify-server-cert
```

Починаючи з оновленої версії, скрипт у режимі конфігу використовує `--defaults-file`, а не `--defaults-extra-file`. Це зменшує ризик, що він випадково підхопить глобальні SSL-налаштування з `/etc/my.cnf` або `~/.my.cnf`.

---

## Помилка `Unknown system variable 'hostname'`

Якщо стара версія скрипта падає так:

```text
ERROR 1193 (HY000): Unknown system variable 'hostname'
```

це означає, що сервер MySQL/MariaDB не підтримує пряме читання `@@hostname`. У версії 2 це виправлено: серверна інформація читається через безпечне `SHOW VARIABLES`, тому відсутні змінні не зупиняють порівняння.

---

## Якщо `mariadb-dump` / `mysqldump` падає

Починаючи з версії 3, скрипт не завершується мовчки. Якщо dump не вдався, він показує всі спроби та зберігає деталі у файлі виду:

```text
mysql-structure-compare-.../raw/a.schema.raw.sql.err
```

Скрипт пробує кілька безпечних read-only режимів:

1. повний dump: tables, views, triggers, routines, events;
2. повний dump без GTID-опції;
3. без events;
4. без events/routines;
5. тільки tables/views без triggers.

Найчастіші причини помилки:

- немає прав `SHOW VIEW`, `TRIGGER`, `EVENT`, `EXECUTE`;
- MySQL 8+ вимагає `PROCESS` для tablespaces, тому скрипт додає `--no-tablespaces`, якщо dump tool це підтримує;
- дуже стара версія сервера не підтримує частину опцій;
- клієнт `mariadb-dump/mysqldump` несумісний із версією сервера.

Мінімальна ручна перевірка:

```bash
mariadb-dump --defaults-file=compare_mysql_structure.cnf \
  --defaults-group-suffix=-a \
  --no-data --skip-triggers azs >/tmp/azs.schema.sql
```

## Версія 4 — сумісність зі старими INFORMATION_SCHEMA

У старих MySQL/MariaDB деяких колонок у `information_schema` може не бути, наприклад `STATISTICS.INDEX_COMMENT`.
Скрипт тепер перед експортом metadata перевіряє наявність таблиць/колонок `information_schema` і використовує порожнє значення замість звернення до неіснуючої колонки.

Це стосується індексів, views, triggers, routines, routine parameters та events.

## v6 notes

- Якщо `mysqldump` для A і B спрацював у різних режимах, `schema` позначається як `SKIP`, щоб не показувати помилкові відмінності.
- Якщо секція `INFORMATION_SCHEMA` недоступна на одній зі сторін, відповідна секція позначається як `SKIP`, а не як реальна різниця.
- Основний робочий звіт для людини: `human/structure-differences.md`, особливо `human/columns.md`.


## v7/v8: зрозумілі звіти і мова екрана

Скрипт додатково створює зрозумілі звіти у двох форматах:

```text
human/structure-differences.txt   # зручно дивитися через less
human/columns.txt
human/indexes.txt
human/tables.txt

human/structure-differences.md    # Markdown для GitHub/документації
human/columns.md
human/indexes.md
human/tables.md
```

У `human/columns.txt` і `human/columns.md` відмінності групуються так:

```text
таблиця → опис таблиці → поле → що відрізняється → значення A → значення B
```

Приклад terminal-звіту:

```text
## Таблиця `agnks_auto`
Опис: Автомобілі
┌──────────┬────────────────┬─────────────┬─────────────┐
│ Поле     │ Відмінність    │ A           │ B           │
├──────────┼────────────────┼─────────────┼─────────────┤
│ AUTONAME │ тип            │ varchar(60) │ varchar(80) │
│ AUTONAME │ NULL дозволено │ YES         │ NO          │
└──────────┴────────────────┴─────────────┴─────────────┘
```

Markdown-варіант:

```markdown
## Таблиця `agnks_auto`

Опис: `Автомобілі`

| Поле | Відмінність | A | B |
|---|---|---|---|
| `AUTONAME` | тип | `varchar(60)` | `varchar(80)` |
```

Мова повідомлень на екрані:

```bash
./compare_mysql_structure.sh --lang auto
./compare_mysql_structure.sh --lang uk
./compare_mysql_structure.sh --lang en
```

`auto` визначає мову через `LC_ALL`, `LC_MESSAGES` або `LANG`. Також можна вказати у конфігу:

```ini
[compare_mysql_structure]
lang=auto
```

Для terminal-звітів використовується `python3`, якщо він є в системі. Якщо `python3` відсутній, скрипт усе одно створить Markdown-звіти.

---

## v9: виправлення кодування cp1251 → UTF-8

Для старих MySQL 5.x баз із `character_set_server=cp1251` описи таблиць/колонок можуть потрапляти у звіт як `����`. Починаючи з v9, скрипт:

- використовує `client-charset=utf8` замість `utf8mb4`, що краще сумісно зі старими MySQL 5.0;
- перевіряє metadata-файли після експорту;
- якщо файл не є валідним UTF-8, автоматично конвертує його з `source-charset`, за замовчуванням `cp1251`, у UTF-8.

Рекомендовані параметри в `compare_mysql_structure.cnf`:

```ini
[compare_mysql_structure]
client-charset=utf8
encoding-fix=auto
source-charset=cp1251
```

Також можна задати з командного рядка:

```bash
./compare_mysql_structure.sh \
  --client-charset utf8 \
  --encoding-fix auto \
  --source-charset cp1251
```

Якщо база не cp1251, можна вказати інше кодування, наприклад:

```bash
./compare_mysql_structure.sh --source-charset latin1
```

Важливо: якщо у вже створеному звіті символи вже стали `����`, їх не завжди можна відновити з готового `human/*.txt`. Треба перезапустити порівняння v9, щоб скрипт конвертував сирі metadata-файли до генерації human-звітів.
