# MySQL/MariaDB Structure Compare

`compare_mysql_structure.sh` is a safe **read-only** tool for comparing the structure of two MySQL/MariaDB databases.

The databases can be:

- on the same server;
- on different servers;
- reachable directly or through SSH tunnels.

The script **does not modify databases**. It only reads schema information and creates a local report.

---

## Recommended mode: one config file

The preferred mode now uses one file:

```text
compare_mysql_structure.cnf
```

It contains separate sections for the two connections:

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

Then run:

```bash
./compare_mysql_structure.sh
```

The script automatically finds `compare_mysql_structure.cnf` when it is located near the script or in the current working directory.

---

## Why `[client-a]` and `[client-b]`

MySQL/MariaDB supports `--defaults-group-suffix`.

For side A, the script runs:

```bash
mariadb/mysql --defaults-file=compare_mysql_structure.cnf --defaults-group-suffix=-a
mariadb-dump/mysqldump --defaults-file=compare_mysql_structure.cnf --defaults-group-suffix=-a
```

Therefore `mysql` and `mysqldump` read:

```ini
[client-a]
```

For side B, the script uses:

```ini
[client-b]
```

This allows one config file to hold both server connections.

---

## Important

Database names must be stored outside `[client-a]` / `[client-b]`:

```ini
[compare_mysql_structure]
db-a=old_db
db-b=new_db

# auto | disabled | preferred | required
ssl-mode=disabled
```

Do not do this:

```ini
[client-a]
db-a=old_db
```

`mysql` or `mysqldump` may fail because of unknown options.

---

## Quick start

```bash
cp compare_mysql_structure.example.cnf compare_mysql_structure.cnf
nano compare_mysql_structure.cnf
chmod 600 compare_mysql_structure.cnf
./compare_mysql_structure.sh
```

---

## Specify one config explicitly

```bash
./compare_mysql_structure.sh --conf /root/compare_mysql_structure.cnf
```

Or:

```bash
./compare_mysql_structure.sh --config /root/compare_mysql_structure.cnf
```

---

## Override database names from CLI

Command-line parameters override config values:

```bash
./compare_mysql_structure.sh \
  --conf /root/compare_mysql_structure.cnf \
  --db-a old_db \
  --db-b new_db
```

---

## Auto-discovery

If `--conf` is not provided, the script searches for:

```text
compare_mysql_structure.cnf
mysql-structure-compare.cnf
mysql-compare.cnf
```

Search locations:

1. the directory where `compare_mysql_structure.sh` is located;
2. the current working directory, if it is different.

Files such as `*.example.cnf` and `*.sample.cnf` are ignored.

---

## Legacy mode: two config files

The old two-config mode is still supported:

```bash
./compare_mysql_structure.sh \
  --conf-a /root/mysql-a.cnf --db-a old_db \
  --conf-b /root/mysql-b.cnf --db-b new_db
```

Example `mysql-a.cnf`:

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

Example `mysql-b.cnf`:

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

## What the script compares

The script performs two comparison types:

1. normalized `mysqldump --no-data`;
2. separate metadata reports from `INFORMATION_SCHEMA`.

Compared sections:

| Section | Meaning |
|---|---|
| `schema` | Full normalized schema dump |
| `server` | Basic server and version information |
| `tables` | Tables/views, engine, row format, collation, comments |
| `columns` | Column order, type, `NULL`, `DEFAULT`, charset/collation, comments |
| `indexes` | Primary, unique, and regular indexes |
| `foreign_keys` | Foreign keys and update/delete rules |
| `views` | View definitions and security options |
| `triggers` | Triggers, timing, event, body, SQL mode |
| `routines` | Procedures/functions |
| `routine_parameters` | Procedure/function parameters |
| `events` | MySQL/MariaDB events |

---

## Normalization

By default, the script ignores common non-essential differences:

- `AUTO_INCREMENT=123`;
- `DEFINER=...`;
- database names inside dumps/metadata are normalized to `__DB__`.

To compare these too:

```bash
./compare_mysql_structure.sh \
  --keep-auto-increment \
  --keep-definer \
  --keep-db-name
```

---

## Output

The script creates a directory like:

```text
mysql-structure-compare-old_db-vs-new_db-YYYYMMDD-HHMMSS/
```

Main files:

- `human/structure-differences.txt` — main terminal-friendly report with box-drawing tables.
- `human/columns.txt` — column differences as table → field → difference → A → B.
- `human/indexes.txt` — index differences as table → index → difference → A → B.
- `human/tables.txt` — table-level differences.
- `human/*.md` — the same reports in Markdown for GitHub/documentation.
- `diff/*.diff` — technical unified diff for detailed review.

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

Start in terminal with:

```bash
less mysql-structure-compare-*/human/structure-differences.txt
less mysql-structure-compare-*/human/columns.txt
less mysql-structure-compare-*/human/indexes.txt
less mysql-structure-compare-*/summary.md
```

---

## SSH tunnel example

```bash
ssh -L 3307:127.0.0.1:3306 root@server-a
ssh -L 3308:127.0.0.1:3306 root@server-b
```

Then config:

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

## MySQL/MariaDB permissions

A read-only schema comparison user is usually enough:

```sql
CREATE USER 'compare_user'@'YOUR_CLIENT_IP' IDENTIFIED BY 'PASSWORD';
GRANT SELECT, SHOW VIEW, TRIGGER, EVENT, EXECUTE ON old_db.* TO 'compare_user'@'YOUR_CLIENT_IP';
FLUSH PRIVILEGES;
```

Repeat similarly on the second server for `new_db`.

---

## Syntax check

```bash
bash -n compare_mysql_structure.sh
./compare_mysql_structure.sh --help
```

---

## Empty password

If the MySQL/MariaDB account has an empty password, use:

```ini
[client-a]
host=192.168.1.10
port=3306
user=compare_user
password=
```

Or remove the `password` line completely.

---

## TLS/SSL error

If you see:

```text
TLS/SSL error: SSL is required, but the server does not support it
```

it usually means the client requires SSL, but the MySQL/MariaDB server does not support SSL for this connection. This is **not likely to be a password error**.

The SSL requirement may come from outside `compare_mysql_structure.cnf`. If an older script version uses `--defaults-extra-file`, the client may also read global option files such as `/etc/my.cnf`, `/etc/my.cnf.d/*.cnf`, `~/.my.cnf`, or a login-path file.

For old/internal servers without TLS, use:

```ini
[compare_mysql_structure]
ssl-mode=disabled
```

Or for one run:

```bash
./compare_mysql_structure.sh --no-ssl
```

For diagnostics, check what the client reads by default:

```bash
mysql --print-defaults
mariadb --print-defaults
```

The updated script uses `--defaults-file` instead of `--defaults-extra-file` in config mode. This reduces the risk of accidentally inheriting global SSL client settings.

---

## `Unknown system variable 'hostname'`

If an older script version fails with:

```text
ERROR 1193 (HY000): Unknown system variable 'hostname'
```

it means the MySQL/MariaDB server does not support direct `@@hostname` access. Version 2 fixes this by reading server metadata through safe `SHOW VARIABLES`, so missing variables do not stop the comparison.

---

## If `mariadb-dump` / `mysqldump` fails

Starting with version 3, the script no longer fails silently. If the dump fails, it prints every attempted mode and stores details in a file like:

```text
mysql-structure-compare-.../raw/a.schema.raw.sql.err
```

The script tries several safe read-only modes:

1. full dump: tables, views, triggers, routines, events;
2. full dump without the GTID option;
3. without events;
4. without events/routines;
5. tables/views only, without triggers.

Common causes:

- missing `SHOW VIEW`, `TRIGGER`, `EVENT`, or `EXECUTE` privileges;
- MySQL 8+ requires `PROCESS` for tablespaces, so the script adds `--no-tablespaces` when supported by the dump tool;
- very old server versions do not support some dump options;
- the selected `mariadb-dump/mysqldump` client is incompatible with the server version.

Minimal manual test:

```bash
mariadb-dump --defaults-file=compare_mysql_structure.cnf \
  --defaults-group-suffix=-a \
  --no-data --skip-triggers azs >/tmp/azs.schema.sql
```

## Version 4 — old INFORMATION_SCHEMA compatibility

Older MySQL/MariaDB versions may not expose some `information_schema` columns, for example `STATISTICS.INDEX_COMMENT`.
The script now checks available `information_schema` tables/columns before exporting metadata and uses an empty value instead of referencing a missing column.

This applies to indexes, views, triggers, routines, routine parameters, and events.

## v6 notes

- If `mysqldump` succeeds with different modes on A and B, the `schema` section is marked as `SKIP` to avoid false differences.
- If an `INFORMATION_SCHEMA` section is unavailable on one side, that section is marked as `SKIP` instead of a real difference.
- Main human-readable report: `human/structure-differences.md`, especially `human/columns.md`.


## v7/v8: human-readable reports and screen language

The script creates human-readable reports in two formats:

```text
human/structure-differences.txt   # convenient with less
human/columns.txt
human/indexes.txt
human/tables.txt

human/structure-differences.md    # Markdown for GitHub/documentation
human/columns.md
human/indexes.md
human/tables.md
```

In `human/columns.txt` and `human/columns.md`, differences are grouped as:

```text
table → table description → field → what differs → A value → B value
```

Terminal report example:

```text
## Table `agnks_auto`
Description: Cars
┌──────────┬────────────┬─────────────┬─────────────┐
│ Field    │ Difference │ A           │ B           │
├──────────┼────────────┼─────────────┼─────────────┤
│ AUTONAME │ type       │ varchar(60) │ varchar(80) │
│ AUTONAME │ nullable   │ YES         │ NO          │
└──────────┴────────────┴─────────────┴─────────────┘
```

Markdown example:

```markdown
## Table `agnks_auto`

Description: `Cars`

| Field | Difference | A | B |
|---|---|---|---|
| `AUTONAME` | type | `varchar(60)` | `varchar(80)` |
```

Screen language:

```bash
./compare_mysql_structure.sh --lang auto
./compare_mysql_structure.sh --lang uk
./compare_mysql_structure.sh --lang en
```

`auto` detects language through `LC_ALL`, `LC_MESSAGES`, or `LANG`. It can also be set in the config:

```ini
[compare_mysql_structure]
lang=auto
```

Terminal reports use `python3` when it is available. If `python3` is missing, the script still creates Markdown reports.

---

## v9: cp1251 → UTF-8 encoding repair

Old MySQL 5.x databases with `character_set_server=cp1251` may export table/column comments as invalid UTF-8, which then appears in reports as `����`. Starting with v9, the script:

- uses `client-charset=utf8` instead of `utf8mb4`, which is safer for MySQL 5.0;
- checks metadata files after export;
- if a metadata file is not valid UTF-8, it automatically converts it from `source-charset`, default `cp1251`, to UTF-8.

Recommended settings in `compare_mysql_structure.cnf`:

```ini
[compare_mysql_structure]
client-charset=utf8
encoding-fix=auto
source-charset=cp1251
```

You can also pass them from the command line:

```bash
./compare_mysql_structure.sh \
  --client-charset utf8 \
  --encoding-fix auto \
  --source-charset cp1251
```

If your database is not cp1251, set a different fallback charset, for example:

```bash
./compare_mysql_structure.sh --source-charset latin1
```

Important: if an already generated report contains replacement characters like `����`, they may not be recoverable from `human/*.txt`. Re-run the comparison with v9 so the script can repair raw metadata before generating human reports.
