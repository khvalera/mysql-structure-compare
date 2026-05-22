#!/usr/bin/env bash
#
# compare_mysql_structure.sh
#
# Safe MySQL/MariaDB schema comparison tool.
# Compares two databases that can be on the same server or on different servers.
# The script is read-only: it does not run ALTER/CREATE/DROP against compared databases.
#
# Main options:
#   --conf FILE
#   --db-a DB_A --db-b DB_B
#
# Preferred mode uses one config file with [client-a] and [client-b] groups.
# If --conf is not provided, the script searches for compare_mysql_structure.cnf
# near the script file and in the current working directory.
#
# Legacy split config mode is still supported:
#   --conf-a FILE --conf-b FILE
#
# Database names may be passed through --db-a/--db-b or stored in the config
# under the custom [compare_mysql_structure] section.
#
# One config mode is passed to mysql/mysqldump internally as:
#   --defaults-file=FILE --defaults-group-suffix=-a|-b
#

set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
RUN_DIR="$(pwd -P)"

DB_A=""
DB_B=""
CONF=""
CONF_A=""
CONF_B=""
CONF_A_SUFFIX=""
CONF_B_SUFFIX=""
OUT_DIR=""
KEEP_AUTO_INCREMENT=0
KEEP_DEFINER=0
KEEP_DB_NAME=0
FAIL_ON_DIFF=0
MYSQL_BIN="${MYSQL_BIN:-}"
MYSQLDUMP_BIN="${MYSQLDUMP_BIN:-}"
SSL_MODE="${SSL_MODE:-auto}"
SSL_MODE_SOURCE="default"
UI_LANG="${COMPARE_MYSQL_LANG:-auto}"
UI_LANG_SOURCE="default"
UI_LANG_RESOLVED="en"
CLIENT_CHARSET="${COMPARE_MYSQL_CLIENT_CHARSET:-utf8}"
CLIENT_CHARSET_SOURCE="default"
ENCODING_FIX="${COMPARE_MYSQL_ENCODING_FIX:-auto}"
ENCODING_FIX_SOURCE="default"
SOURCE_CHARSET="${COMPARE_MYSQL_SOURCE_CHARSET:-cp1251}"
SOURCE_CHARSET_SOURCE="default"

AUTO_CONF_A=0
AUTO_CONF_B=0
AUTO_CONF=0
SINGLE_CONF_MODE=0
DB_A_SOURCE="cli"
DB_B_SOURCE="cli"

SECTIONS_STATUS_FILE=""
DIFF_COUNT=0

usage() {
    cat <<'USAGE'
============================================================
 compare_mysql_structure.sh
============================================================

Safe read-only comparison of two MySQL/MariaDB database structures.

The databases may be:
  - on the same MySQL/MariaDB server;
  - on different MySQL/MariaDB servers;
  - reachable directly or through SSH tunnels.

The script compares:
  - full schema dump;
  - tables;
  - columns;
  - indexes;
  - foreign keys;
  - views;
  - triggers;
  - routines / procedures / functions;
  - routine parameters;
  - events;
  - basic server information.

------------------------------------------------------------
Recommended mode: one config file
------------------------------------------------------------

Create compare_mysql_structure.cnf near the script:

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

Then run:

  ./compare_mysql_structure.sh

Or specify the config explicitly:

  ./compare_mysql_structure.sh --conf /root/compare_mysql_structure.cnf

Command-line database names override config values:

  ./compare_mysql_structure.sh \
    --conf /root/compare_mysql_structure.cnf \
    --db-a old_db \
    --db-b new_db

Important:
  Put connection options into [client-a] and [client-b].
  Put db-a/db-b only into [compare_mysql_structure].

Internally the script uses:

  mariadb/mysql      --defaults-file=FILE --defaults-group-suffix=-a
  mariadb-dump/mysqldump --defaults-file=FILE --defaults-group-suffix=-a

and the same with -b for the second server.

Recommended permissions:

  chmod 600 compare_mysql_structure.cnf

Empty password:

  If the MySQL account has an empty password, either omit the password
  line or set it as:

    password=

SSL/TLS:

  By default the script does not force SSL/TLS.
  If the server does not support SSL but your local client tries to require it,
  set this in [compare_mysql_structure]:

    ssl-mode=disabled

  or run:

    ./compare_mysql_structure.sh --no-ssl

  The script uses --defaults-file in config mode to avoid unexpected global
  client settings from /etc/my.cnf or ~/.my.cnf.

Character encoding:
  Old MySQL 5.x databases often store table/column comments in cp1251.
  The script asks the client for utf8 output and also repairs metadata files
  that are not valid UTF-8 by converting them from source-charset.

  In [compare_mysql_structure] you can set:

    client-charset=utf8
    encoding-fix=auto
    source-charset=cp1251

------------------------------------------------------------
Automatic config discovery
------------------------------------------------------------

If --conf is not provided and --conf-a/--conf-b are not provided,
the script first searches for a single config file:

  compare_mysql_structure.cnf
  mysql-structure-compare.cnf
  mysql-compare.cnf

Search locations:

  1. the directory where compare_mysql_structure.sh is located;
  2. the current working directory, if it is different.

Example files like compare_mysql_structure.example.cnf are ignored.

------------------------------------------------------------
Legacy mode: two config files
------------------------------------------------------------

Two separate config files are still supported.

  ./compare_mysql_structure.sh \
    --conf-a /root/mysql-a.cnf --db-a old_db \
    --conf-b /root/mysql-b.cnf --db-b new_db

If --conf-a and/or --conf-b are not provided, and no single config file
was found, the script searches for:

  mysql-a.cnf
  mysql-b.cnf
  mysql-old.cnf / mysql-new.cnf
  mysql-source.cnf / mysql-target.cnf

Legacy mysql-a.cnf example:

  [client]
  host=192.168.1.10
  port=3306
  user=compare_user
  password=PASSWORD_A

  [compare_mysql_structure]
  side=a
  db-a=old_db
  db=old_db

------------------------------------------------------------
Options
------------------------------------------------------------

Preferred config:
  --conf FILE              Single config file with [client-a]/[client-b]
  --config FILE            Alias for --conf

Database names:
  --db-a NAME              First database name. Optional if set in config.
  --db-b NAME              Second database name. Optional if set in config.

Legacy split config files:
  --conf-a FILE            MySQL client config for database A
  --conf-b FILE            MySQL client config for database B

Compatibility aliases:
  --defaults-a FILE        Alias for --conf-a
  --defaults-b FILE        Alias for --conf-b

Output:
  --out-dir DIR            Report directory

SSL/TLS:
  --ssl-mode MODE          auto, disabled, preferred, required
  --no-ssl                 Alias for --ssl-mode disabled
  --disable-ssl            Alias for --ssl-mode disabled

Language:
  --lang MODE              auto, uk, en. Default: auto from LC_ALL/LC_MESSAGES/LANG

Character encoding:
  --client-charset NAME    Client charset used by mysql/mariadb. Default: utf8
  --source-charset NAME    Fallback charset for invalid UTF-8 metadata. Default: cp1251
  --encoding-fix MODE      auto or disabled. Default: auto
  --no-encoding-fix        Disable automatic metadata encoding repair

Normalization options:
  --keep-auto-increment    Compare AUTO_INCREMENT values too
  --keep-definer           Compare DEFINER clauses too
  --keep-db-name           Do not normalize DB names inside dumps/metadata

Exit code options:
  --fail-on-diff           Exit with code 2 when differences are found

Help:
  -h, --help               Show this help

------------------------------------------------------------
Exit codes
------------------------------------------------------------

  0  Completed successfully
  1  Runtime/configuration error
  2  Differences found, only when --fail-on-diff is used

USAGE
}

log() {
    echo "$@"
}

ok() {
    echo "✅ $@"
}

warn() {
    echo "⚠️  $@" >&2
}

die() {
    echo "❌ $@" >&2
    exit 1
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

normalize_ui_lang() {
    local value="${1:-auto}"
    value="${value,,}"
    value="${value//_/-}"

    case "$value" in
        auto|default|system|'')
            echo "auto"
            ;;
        uk|ua|ukrainian|українська)
            echo "uk"
            ;;
        en|eng|english)
            echo "en"
            ;;
        *)
            die "Unsupported language: $value. Use auto, uk, or en."
            ;;
    esac
}


normalize_encoding_fix_mode() {
    local value="${1:-auto}"
    value="${value,,}"
    value="${value//_/-}"

    case "$value" in
        auto|on|yes|true|1|'')
            echo "auto"
            ;;
        disabled|disable|off|no|false|0|none)
            echo "disabled"
            ;;
        *)
            die "Unsupported encoding-fix mode: $value. Use auto or disabled."
            ;;
    esac
}

read_client_charset_from_conf() {
    local conf_file="$1"
    local value=""
    local key

    [[ -f "$conf_file" ]] || return 0

    for key in client-charset client_charset charset default-character-set default_character_set; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            printf '%s' "$value"
            return 0
        fi
    done

    return 0
}

read_encoding_fix_from_conf() {
    local conf_file="$1"
    local value=""
    local key

    [[ -f "$conf_file" ]] || return 0

    for key in encoding-fix encoding_fix fix-encoding fix_encoding repair-encoding repair_encoding; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            normalize_encoding_fix_mode "$value"
            return 0
        fi
    done

    return 0
}

read_source_charset_from_conf() {
    local conf_file="$1"
    local value=""
    local key

    [[ -f "$conf_file" ]] || return 0

    for key in source-charset source_charset metadata-source-charset metadata_source_charset fallback-charset fallback_charset; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            printf '%s' "$value"
            return 0
        fi
    done

    return 0
}

repair_file_encoding_if_needed() {
    local file="$1"

    [[ -f "$file" ]] || return 0
    [[ "${ENCODING_FIX:-auto}" == "auto" ]] || return 0

    if command -v python3 >/dev/null 2>&1; then
        python3 - "$file" "${SOURCE_CHARSET:-cp1251}" <<'PYENC'
import sys
from pathlib import Path

path = Path(sys.argv[1])
source_charset = sys.argv[2] or "cp1251"
try:
    data = path.read_bytes()
except FileNotFoundError:
    sys.exit(0)

if not data:
    sys.exit(0)

try:
    data.decode("utf-8")
    sys.exit(0)
except UnicodeDecodeError:
    pass

try:
    text = data.decode(source_charset)
except Exception:
    sys.exit(0)

path.write_text(text, encoding="utf-8", newline="")
sys.exit(0)
PYENC
        return 0
    fi

    if command -v iconv >/dev/null 2>&1; then
        if LC_ALL=C grep -q '[^[:print:][:space:]]' "$file" 2>/dev/null; then
            iconv -f "${SOURCE_CHARSET:-cp1251}" -t UTF-8 "$file" > "${file}.utf8.tmp" 2>/dev/null && mv -f "${file}.utf8.tmp" "$file" || rm -f "${file}.utf8.tmp"
        fi
    fi
}

read_ui_lang_from_conf() {
    local conf_file="$1"
    local value=""
    local key

    [[ -f "$conf_file" ]] || return 0

    for key in lang language ui-lang ui_lang output-lang output_lang; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            normalize_ui_lang "$value"
            return 0
        fi
    done

    return 0
}

detect_ui_lang() {
    local value="${UI_LANG:-auto}"
    value="$(normalize_ui_lang "$value")"

    if [[ "$value" == "auto" ]]; then
        local locale_value="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
        locale_value="${locale_value,,}"
        case "$locale_value" in
            uk*|ua*)
                UI_LANG_RESOLVED="uk"
                ;;
            *)
                UI_LANG_RESOLVED="en"
                ;;
        esac
    else
        UI_LANG_RESOLVED="$value"
    fi

    export UI_LANG_RESOLVED
}

say() {
    # Usage: say "English text" "Український текст"
    local en="$1"
    local uk="${2:-$1}"
    if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
        printf '%s\n' "$uk"
    else
        printf '%s\n' "$en"
    fi
}

log_i18n() {
    say "$1" "$2"
}

ok_i18n() {
    if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
        echo "✅ $2"
    else
        echo "✅ $1"
    fi
}

warn_i18n() {
    if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
        echo "⚠️  $2" >&2
    else
        echo "⚠️  $1" >&2
    fi
}

choose_mysql_tools() {
    # Prefer native MariaDB tools when they are installed. On newer MariaDB
    # versions, calling the compatibility name "mysql" prints a deprecation
    # warning, while "mariadb" does not.
    if [[ -z "$MYSQL_BIN" ]]; then
        if command -v mariadb >/dev/null 2>&1; then
            MYSQL_BIN="$(command -v mariadb)"
        elif command -v mysql >/dev/null 2>&1; then
            MYSQL_BIN="$(command -v mysql)"
        else
            die "Required command not found: mariadb or mysql"
        fi
    else
        command -v "$MYSQL_BIN" >/dev/null 2>&1 || die "Configured MYSQL_BIN not found: $MYSQL_BIN"
    fi

    if [[ -z "$MYSQLDUMP_BIN" ]]; then
        if command -v mariadb-dump >/dev/null 2>&1; then
            MYSQLDUMP_BIN="$(command -v mariadb-dump)"
        elif command -v mysqldump >/dev/null 2>&1; then
            MYSQLDUMP_BIN="$(command -v mysqldump)"
        else
            die "Required command not found: mariadb-dump or mysqldump"
        fi
    else
        command -v "$MYSQLDUMP_BIN" >/dev/null 2>&1 || die "Configured MYSQLDUMP_BIN not found: $MYSQLDUMP_BIN"
    fi
}

print_connection_error_hint() {
    local side="$1"
    local errfile="$2"

    warn "Cannot connect to MySQL ${side}"

    if [[ -s "$errfile" ]]; then
        cat "$errfile" >&2 || true
    fi

    if grep -Eqi 'TLS/SSL|SSL is required|server does not support|ssl-mode|SSL connection error' "$errfile" 2>/dev/null; then
        cat >&2 <<'EOF'

Підказка по SSL/TLS:
  Сервер відповідає, що SSL вимагається клієнтом, але сервер його не підтримує.
  Це не схоже на помилку пароля.

  SSL-вимога може прийти не тільки з compare_mysql_structure.cnf, а й зі
  старої версії скрипта, яка використовувала --defaults-extra-file і читала
  глобальні файли /etc/my.cnf, /etc/my.cnf.d/*.cnf, ~/.my.cnf.

  Спробуй явно вимкнути SSL для цього запуску:
    ./compare_mysql_structure.sh --no-ssl

  або додай у [compare_mysql_structure]:
    ssl-mode=disabled

  Якщо пароль порожній, залиш так:
    password=

  або повністю прибери рядок password.

EOF
    fi
}

check_mysql_connection() {
    local side="$1"
    local conf_file="$2"
    local group_suffix="$3"
    local errfile="$4"

    if mysql_run "$conf_file" "$group_suffix" "SELECT 1;" >/dev/null 2>"$errfile"; then
        rm -f "$errfile"
        return 0
    fi

    print_connection_error_hint "$side" "$errfile"
    return 1
}


sql_quote() {
    # Safely quote a string for use as a SQL string literal.
    # Example: abc'def -> 'abc''def'
    local value="$1"
    value=${value//\'/\'\'}
    printf "'%s'" "$value"
}

safe_name() {
    # Make a string safe enough for file names.
    local value="$1"
    value=${value//[^A-Za-z0-9_.-]/_}
    printf '%s' "$value"
}

add_mysql_conf_arg() {
    # mysql/mariadb clients require --defaults-file near the beginning.
    # --defaults-file reads only this config file, avoiding unrelated global
    # client settings such as system-wide SSL requirements.
    # In one-config mode, --defaults-group-suffix selects [client-a] or [client-b].
    local -n _cmd_ref=$1
    local conf_file="$2"
    local group_suffix="${3:-}"

    if [[ -n "$conf_file" ]]; then
        _cmd_ref+=("--defaults-file=$conf_file")
    fi

    if [[ -n "$group_suffix" ]]; then
        _cmd_ref+=("--defaults-group-suffix=$group_suffix")
    fi
}

client_supports_option() {
    local bin="$1"
    local opt="$2"

    "$bin" --no-defaults --help 2>/dev/null | grep -q -- "$opt"
}

add_ssl_args() {
    local -n _cmd_ref=$1
    local bin="$2"

    case "$SSL_MODE" in
        auto|none|default|"")
            return 0
            ;;
        disabled)
            if client_supports_option "$bin" '--ssl-mode'; then
                _cmd_ref+=(--ssl-mode=DISABLED)
            else
                _cmd_ref+=(--ssl=0)
            fi
            ;;
        preferred)
            if client_supports_option "$bin" '--ssl-mode'; then
                _cmd_ref+=(--ssl-mode=PREFERRED)
            fi
            ;;
        required)
            if client_supports_option "$bin" '--ssl-mode'; then
                _cmd_ref+=(--ssl-mode=REQUIRED)
            else
                _cmd_ref+=(--ssl)
            fi
            ;;
        *)
            die "Unsupported SSL mode: $SSL_MODE. Use auto, disabled, preferred, or required."
            ;;
    esac
}

mysql_run() {
    local conf_file="$1"
    local group_suffix="$2"
    local sql="$3"

    local cmd=("$MYSQL_BIN")
    add_mysql_conf_arg cmd "$conf_file" "$group_suffix"
    add_ssl_args cmd "$MYSQL_BIN"
    cmd+=(
        --batch
        --raw
        --skip-column-names
        --default-character-set="${CLIENT_CHARSET}"
        --connect-timeout=10
        -e "$sql"
    )

    "${cmd[@]}"
}

mysql_run_to_file() {
    local conf_file="$1"
    local group_suffix="$2"
    local sql="$3"
    local outfile="$4"

    local tmp_file="${outfile}.tmp"
    mysql_run "$conf_file" "$group_suffix" "$sql" > "$tmp_file"
    repair_file_encoding_if_needed "$tmp_file"
    mv -f "$tmp_file" "$outfile"
}

mysqldump_supports_option() {
    local option_name="$1"
    "$MYSQLDUMP_BIN" --help 2>/dev/null | grep -q -- "$option_name"
}

mysqldump_schema() {
    local conf_file="$1"
    local group_suffix="$2"
    local db_name="$3"
    local outfile="$4"

    local errfile="${outfile}.err"
    local cmd=("$MYSQLDUMP_BIN")
    add_mysql_conf_arg cmd "$conf_file" "$group_suffix"
    add_ssl_args cmd "$MYSQLDUMP_BIN"

    cmd+=(
        --no-data
        --skip-comments
        --compact
        --single-transaction
        --default-character-set="${CLIENT_CHARSET}"
        --hex-blob
    )

    # MySQL 8+ can require PROCESS privilege unless tablespaces are skipped.
    # It is harmless for structure comparison and avoids a very common failure:
    #   Access denied; you need PROCESS privilege ... when trying to dump tablespaces
    if mysqldump_supports_option '--no-tablespaces'; then
        cmd+=(--no-tablespaces)
    fi

    if mysqldump_supports_option '--column-statistics'; then
        cmd+=(--column-statistics=0)
    fi

    local gtid_args=()
    if mysqldump_supports_option '--set-gtid-purged'; then
        gtid_args+=(--set-gtid-purged=OFF)
    fi

    log_i18n "📦 Dumping schema: ${db_name}" "📦 Знімаю структуру: ${db_name}"
    : > "$errfile"

    run_dump_attempt() {
        local attempt_name="$1"
        shift

        local attempt_err="${errfile}.${attempt_name}.tmp"
        local attempt_out="${outfile}.${attempt_name}.tmp"
        local -a attempt_cmd=("${cmd[@]}" "$@" "$db_name")

        if "${attempt_cmd[@]}" > "$attempt_out" 2> "$attempt_err"; then
            repair_file_encoding_if_needed "$attempt_out"
            mv -f "$attempt_out" "$outfile"
            printf '%s\n' "$attempt_name" > "${outfile}.mode"
            rm -f "$attempt_err" "${outfile}."*.tmp "${errfile}."*.tmp
            if [[ "$attempt_name" != "full" ]]; then
                warn_i18n "Full mysqldump mode failed for ${db_name}; succeeded with fallback mode: ${attempt_name}" "Повний mysqldump для ${db_name} не спрацював; fallback режим успішний: ${attempt_name}"
                warn_i18n "The full object details will still be compared through INFORMATION_SCHEMA where possible." "Повні деталі об’єктів усе одно будуть порівняні через INFORMATION_SCHEMA, де це можливо."
            fi
            return 0
        fi

        {
            echo "===== mysqldump attempt: ${attempt_name} ====="
            echo "Command:"
            printf '  %q' "${attempt_cmd[@]}"
            echo
            echo "Error output:"
            if [[ -s "$attempt_err" ]]; then
                cat "$attempt_err"
            else
                echo "  <<empty stderr>>"
            fi
            echo
        } >> "$errfile"

        rm -f "$attempt_out" "$attempt_err"
        return 1
    }

    # Best mode: full schema including routines, events and triggers.
    if run_dump_attempt "full" --routines --events --triggers "${gtid_args[@]}"; then
        rm -f "$errfile"
        return 0
    fi

    # Fallbacks are intentionally read-only and increasingly conservative.
    # They help old/limited servers produce at least a useful CREATE TABLE/VIEW dump.
    if run_dump_attempt "full-no-gtid" --routines --events --triggers; then
        rm -f "$errfile"
        return 0
    fi

    if run_dump_attempt "no-events" --routines --triggers; then
        rm -f "$errfile"
        return 0
    fi

    if run_dump_attempt "no-events-no-routines" --triggers; then
        rm -f "$errfile"
        return 0
    fi

    if run_dump_attempt "tables-views-only" --skip-triggers; then
        rm -f "$errfile"
        return 0
    fi

    warn_i18n "mysqldump failed for database: $db_name" "mysqldump не спрацював для бази: $db_name"
    warn_i18n "Detailed dump errors were saved to: $errfile" "Детальні помилки dump збережено у: $errfile"

    if grep -Eqi 'generation_expression|Unknown column.*generation_expression' "$errfile" 2>/dev/null; then
        warn_i18n             "The selected dump tool is incompatible with this old MySQL/MariaDB server. Schema dump will be skipped; INFORMATION_SCHEMA reports will still be generated."             "Обраний dump tool несумісний з цим старим MySQL/MariaDB сервером. Schema dump буде пропущено; звіти INFORMATION_SCHEMA усе одно будуть створені."
    else
        warn_i18n             "Schema dump will be skipped; INFORMATION_SCHEMA reports will still be generated."             "Schema dump буде пропущено; звіти INFORMATION_SCHEMA усе одно будуть створені."
    fi

    {
        echo "Schema dump skipped."
        echo "Reason: all mysqldump/mariadb-dump attempts failed."
        echo "Details: $errfile"
    } > "$outfile"
    printf '%s
' "skipped" > "${outfile}.mode"
    printf '%s
' "$errfile" > "${outfile}.skip_reason"

    return 0
}
normalize_text_file() {
    local infile="$1"
    local outfile="$2"
    local db_name="$3"

    cp "$infile" "${outfile}.tmp"

    # Normalize AUTO_INCREMENT values unless explicitly requested.
    if [[ "$KEEP_AUTO_INCREMENT" -eq 0 ]]; then
        perl -0777 -i -pe 's/AUTO_INCREMENT=\d+\s*//g' "${outfile}.tmp"
    fi

    # Normalize DEFINER clauses unless explicitly requested.
    if [[ "$KEEP_DEFINER" -eq 0 ]]; then
        perl -0777 -i -pe '
            s/DEFINER=`[^`]+`@`[^`]+`\s*//g;
            s/DEFINER=[^\s]+@[^\s]+\s*//g;
            s/\/\*![0-9]+ DEFINER=`[^`]+`@`[^`]+`\s*/\/\*!50013 /g;
        ' "${outfile}.tmp"
    fi

    # Normalize database name references, useful when comparing old_db vs new_db.
    # This intentionally handles the common mysqldump forms first:
    #   `db_name`.
    #   'db_name'
    # It does not blindly replace every substring in comments/identifiers.
    if [[ "$KEEP_DB_NAME" -eq 0 && -n "$db_name" ]]; then
        DB_NAME_FOR_PERL="$db_name" perl -0777 -i -pe '
            my $db = quotemeta($ENV{DB_NAME_FOR_PERL});
            s/`$db`/`__DB__`/g;
            s/'"'"'$db'"'"'/'"'"'__DB__'"'"'/g;
        ' "${outfile}.tmp"
    fi

    perl -0777 -pe '
        s/\r\n/\n/g;
        s/[ \t]+$//mg;
        s/\n{3,}/\n\n/g;
    ' "${outfile}.tmp" > "$outfile"

    rm -f "${outfile}.tmp"
}

normalize_file_in_place() {
    local file="$1"
    local db_name="$2"
    local tmp="${file}.normalized"
    normalize_text_file "$file" "$tmp" "$db_name"
    mv -f "$tmp" "$file"
}

read_compare_key() {
    # Reads a key from a custom section that mysql/mysqldump ignore.
    # Supported sections:
    #   [compare_mysql_structure]
    #   [mysql_structure_compare]
    #   [compare]
    local conf_file="$1"
    local wanted_key="$2"

    [[ -f "$conf_file" ]] || return 0

    awk -v wanted_key="$wanted_key" '
        function trim(s) {
            gsub(/^[ \t\r\n]+/, "", s)
            gsub(/[ \t\r\n]+$/, "", s)
            return s
        }
        function lower(s) {
            return tolower(s)
        }
        function strip_quotes(s) {
            s = trim(s)
            if (length(s) >= 2) {
                first = substr(s, 1, 1)
                last = substr(s, length(s), 1)
                if ((first == "\"" && last == "\"") || (first == "\047" && last == "\047")) {
                    s = substr(s, 2, length(s) - 2)
                }
            }
            return s
        }
        BEGIN {
            in_section = 0
            wanted = lower(wanted_key)
        }
        /^[ \t]*$/ { next }
        /^[ \t]*[#;]/ { next }
        /^[ \t]*\[/ {
            section = $0
            sub(/^[ \t]*\[/, "", section)
            sub(/\][ \t]*.*$/, "", section)
            section = lower(trim(section))
            in_section = (section == "compare_mysql_structure" || section == "mysql_structure_compare" || section == "compare")
            next
        }
        in_section {
            line = $0
            pos = index(line, "=")
            if (pos == 0) next
            key = lower(trim(substr(line, 1, pos - 1)))
            value = strip_quotes(substr(line, pos + 1))
            if (key == wanted) {
                print value
                exit 0
            }
        }
    ' "$conf_file"
}

read_conf_side() {
    local conf_file="$1"
    local value=""
    local key

    for key in side role compare-side compare_side; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            value="${value,,}"
            case "$value" in
                a|source|old|left|primary)
                    echo "a"
                    return 0
                    ;;
                b|target|new|right|secondary)
                    echo "b"
                    return 0
                    ;;
            esac
        fi
    done

    return 0
}

read_db_from_conf() {
    local conf_file="$1"
    local side="$2"
    local allow_generic="${3:-1}"
    local value=""
    local key
    local keys=()

    [[ -f "$conf_file" ]] || return 0

    if [[ "$side" == "a" ]]; then
        keys=(db-a db_a database-a database_a schema-a schema_a database_a_name db_a_name)
    else
        keys=(db-b db_b database-b database_b schema-b schema_b database_b_name db_b_name)
    fi

    if [[ "$allow_generic" == "1" ]]; then
        keys+=(db database schema db-name db_name database-name database_name schema-name schema_name)
    fi

    for key in "${keys[@]}"; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            printf '%s' "$value"
            return 0
        fi
    done

    return 0
}

normalize_ssl_mode() {
    local value="${1:-auto}"
    value="${value,,}"
    value="${value//_/-}"

    case "$value" in
        auto|default|none|'')
            echo "auto"
            ;;
        disabled|disable|off|false|no|0|skip|skip-ssl|no-ssl)
            echo "disabled"
            ;;
        preferred|prefer)
            echo "preferred"
            ;;
        required|require|on|true|yes|1)
            echo "required"
            ;;
        *)
            die "Unsupported SSL mode in config/CLI: $value. Use auto, disabled, preferred, or required."
            ;;
    esac
}

read_ssl_mode_from_conf() {
    local conf_file="$1"
    local value=""
    local key

    [[ -f "$conf_file" ]] || return 0

    for key in ssl-mode ssl_mode tls-mode tls_mode ssl tls; do
        value="$(read_compare_key "$conf_file" "$key" | head -n 1 || true)"
        if [[ -n "$value" ]]; then
            normalize_ssl_mode "$value"
            return 0
        fi
    done

    return 0
}

is_example_conf() {
    local file="$1"
    local base
    base="$(basename "$file")"

    case "$base" in
        *.example.cnf|*.sample.cnf|*example*|*sample*)
            return 0
            ;;
    esac

    return 1
}

list_mysql_conf_files() {
    local dirs=()
    local dir file

    dirs+=("$SCRIPT_DIR")
    if [[ "$RUN_DIR" != "$SCRIPT_DIR" ]]; then
        dirs+=("$RUN_DIR")
    fi

    shopt -s nullglob
    for dir in "${dirs[@]}"; do
        for file in "$dir"/mysql-*.cnf; do
            [[ -f "$file" ]] || continue
            if is_example_conf "$file"; then
                continue
            fi
            printf '%s\n' "$file"
        done
    done | awk '!seen[$0]++'
    shopt -u nullglob
}

prefer_conf_by_name() {
    local side="$1"
    local exclude_file="${2:-}"
    local dir candidate name
    local dirs=("$SCRIPT_DIR")

    if [[ "$RUN_DIR" != "$SCRIPT_DIR" ]]; then
        dirs+=("$RUN_DIR")
    fi

    local names_a=(mysql-a.cnf mysql-A.cnf mysql-old.cnf mysql-source.cnf mysql-left.cnf mysql-primary.cnf)
    local names_b=(mysql-b.cnf mysql-B.cnf mysql-new.cnf mysql-target.cnf mysql-right.cnf mysql-secondary.cnf)
    local names=()

    if [[ "$side" == "a" ]]; then
        names=("${names_a[@]}")
    else
        names=("${names_b[@]}")
    fi

    for dir in "${dirs[@]}"; do
        for name in "${names[@]}"; do
            candidate="$dir/$name"
            [[ -f "$candidate" ]] || continue
            [[ -n "$exclude_file" && "$candidate" == "$exclude_file" ]] && continue
            is_example_conf "$candidate" && continue
            printf '%s' "$candidate"
            return 0
        done
    done

    return 0
}

find_conf_for_side() {
    local side="$1"
    local exclude_file="${2:-}"
    local file value

    value="$(prefer_conf_by_name "$side" "$exclude_file")"
    if [[ -n "$value" ]]; then
        printf '%s' "$value"
        return 0
    fi

    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        [[ -n "$exclude_file" && "$file" == "$exclude_file" ]] && continue
        value="$(read_conf_side "$file")"
        if [[ "$value" == "$side" ]]; then
            printf '%s' "$file"
            return 0
        fi
    done < <(list_mysql_conf_files)

    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        [[ -n "$exclude_file" && "$file" == "$exclude_file" ]] && continue
        value="$(read_db_from_conf "$file" "$side" 0)"
        if [[ -n "$value" ]]; then
            printf '%s' "$file"
            return 0
        fi
    done < <(list_mysql_conf_files)

    return 0
}

is_single_conf_file() {
    local file="$1"
    local base
    base="$(basename "$file")"

    case "$base" in
        compare_mysql_structure.cnf|mysql-structure-compare.cnf|mysql-compare.cnf)
            return 0
            ;;
    esac

    return 1
}

list_single_conf_files() {
    local dirs=()
    local dir file

    dirs+=("$SCRIPT_DIR")
    if [[ "$RUN_DIR" != "$SCRIPT_DIR" ]]; then
        dirs+=("$RUN_DIR")
    fi

    for dir in "${dirs[@]}"; do
        for file in \
            "$dir/compare_mysql_structure.cnf" \
            "$dir/mysql-structure-compare.cnf" \
            "$dir/mysql-compare.cnf"
        do
            [[ -f "$file" ]] || continue
            is_example_conf "$file" && continue
            printf '%s\n' "$file"
        done
    done | awk '!seen[$0]++'
}

apply_single_conf() {
    local conf_file="$1"
    local auto_flag="${2:-0}"

    CONF="$conf_file"
    CONF_A="$conf_file"
    CONF_B="$conf_file"
    CONF_A_SUFFIX="-a"
    CONF_B_SUFFIX="-b"
    SINGLE_CONF_MODE=1

    if [[ "$auto_flag" -eq 1 ]]; then
        AUTO_CONF=1
        AUTO_CONF_A=1
        AUTO_CONF_B=1
    fi
}

auto_detect_single_conf() {
    local files=()

    # Explicit --conf always wins.
    if [[ -n "$CONF" ]]; then
        [[ -z "$CONF_A" && -z "$CONF_B" ]] || die "Do not mix --conf with --conf-a/--conf-b. Use one mode only."
        apply_single_conf "$CONF" 0
        return 0
    fi

    # If legacy side configs were provided, do not search for a single config.
    if [[ -n "$CONF_A" || -n "$CONF_B" ]]; then
        return 0
    fi

    mapfile -t files < <(list_single_conf_files)

    if [[ "${#files[@]}" -eq 1 ]]; then
        apply_single_conf "${files[0]}" 1
        return 0
    fi

    if [[ "${#files[@]}" -gt 1 ]]; then
        die "Multiple single config files found. Please specify one with --conf FILE: ${files[*]}"
    fi

    return 0
}

auto_detect_confs() {
    local detected=""
    local files=()

    if [[ "$SINGLE_CONF_MODE" -eq 1 ]]; then
        return 0
    fi

    if [[ -z "$CONF_A" ]]; then
        detected="$(find_conf_for_side "a" "$CONF_B")"
        if [[ -n "$detected" ]]; then
            CONF_A="$detected"
            AUTO_CONF_A=1
        fi
    fi

    if [[ -z "$CONF_B" ]]; then
        detected="$(find_conf_for_side "b" "$CONF_A")"
        if [[ -n "$detected" ]]; then
            CONF_B="$detected"
            AUTO_CONF_B=1
        fi
    fi

    # Last fallback: exactly two mysql-*.cnf files. Use sorted/glob order.
    if [[ -z "$CONF_A" || -z "$CONF_B" ]]; then
        mapfile -t files < <(list_mysql_conf_files)
        if [[ "${#files[@]}" -eq 2 ]]; then
            if [[ -z "$CONF_A" && -z "$CONF_B" ]]; then
                CONF_A="${files[0]}"
                CONF_B="${files[1]}"
                AUTO_CONF_A=1
                AUTO_CONF_B=1
            elif [[ -z "$CONF_A" && "${files[0]}" != "$CONF_B" ]]; then
                CONF_A="${files[0]}"
                AUTO_CONF_A=1
            elif [[ -z "$CONF_A" && "${files[1]}" != "$CONF_B" ]]; then
                CONF_A="${files[1]}"
                AUTO_CONF_A=1
            elif [[ -z "$CONF_B" && "${files[0]}" != "$CONF_A" ]]; then
                CONF_B="${files[0]}"
                AUTO_CONF_B=1
            elif [[ -z "$CONF_B" && "${files[1]}" != "$CONF_A" ]]; then
                CONF_B="${files[1]}"
                AUTO_CONF_B=1
            fi
        fi
    fi
}

resolve_db_names_from_confs() {
    local value=""

    if [[ -z "$DB_A" ]]; then
        if [[ -n "$CONF_A" ]]; then
            value="$(read_db_from_conf "$CONF_A" "a" 1)"
        fi
        if [[ -z "$value" && -n "$CONF_B" ]]; then
            value="$(read_db_from_conf "$CONF_B" "a" 0)"
        fi
        if [[ -n "$value" ]]; then
            DB_A="$value"
            DB_A_SOURCE="config"
        fi
    fi

    value=""
    if [[ -z "$DB_B" ]]; then
        if [[ -n "$CONF_B" ]]; then
            value="$(read_db_from_conf "$CONF_B" "b" 1)"
        fi
        if [[ -z "$value" && -n "$CONF_A" ]]; then
            value="$(read_db_from_conf "$CONF_A" "b" 0)"
        fi
        if [[ -n "$value" ]]; then
            DB_B="$value"
            DB_B_SOURCE="config"
        fi
    fi
}

export_server_info() {
    local conf_file="$1"
    local group_suffix="$2"
    local prefix="$3"
    local outfile="$4"

    # Do not use SELECT @@hostname / @@version_comment directly here.
    # Some old MySQL/MariaDB builds do not expose every variable as @@name,
    # and then the whole script stops with:
    #   ERROR 1193 (HY000): Unknown system variable 'hostname'
    # SHOW VARIABLES is safer: missing variables simply do not appear.
    # The prefix argument is kept for compatibility with older calls.
    local tmp_file="${outfile}.tmp"

    mysql_run "$conf_file" "$group_suffix" "SHOW VARIABLES;" \
        | awk -F '\t' '
            BEGIN {
                n = split("hostname version version_comment version_compile_machine version_compile_os lower_case_table_names character_set_server collation_server sql_mode", keys, " ");
                for (i = 1; i <= n; i++) {
                    want[keys[i]] = 1;
                }
            }
            want[$1] {
                seen[$1] = $0;
            }
            END {
                for (i = 1; i <= n; i++) {
                    key = keys[i];
                    if (key in seen) {
                        print seen[key];
                    } else {
                        print key "\t<<not available>>";
                    }
                }
            }
        ' > "$tmp_file"

    mv -f "$tmp_file" "$outfile"
}

ischema_table_exists() {
    local conf_file="$1"
    local group_suffix="$2"
    local table_name="$3"
    local table_sql
    local result=""

    table_sql="$(sql_quote "$table_name")"
    result="$(mysql_run "$conf_file" "$group_suffix" "SELECT COUNT(*) FROM information_schema.TABLES WHERE LOWER(TABLE_SCHEMA) = 'information_schema' AND UPPER(TABLE_NAME) = UPPER(${table_sql});" 2>/dev/null | head -n 1 || true)"

    [[ "${result:-0}" =~ ^[1-9][0-9]*$ ]]
}

ischema_column_exists() {
    local conf_file="$1"
    local group_suffix="$2"
    local table_name="$3"
    local column_name="$4"
    local table_sql column_sql
    local result=""

    table_sql="$(sql_quote "$table_name")"
    column_sql="$(sql_quote "$column_name")"
    result="$(mysql_run "$conf_file" "$group_suffix" "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE LOWER(TABLE_SCHEMA) = 'information_schema' AND UPPER(TABLE_NAME) = UPPER(${table_sql}) AND UPPER(COLUMN_NAME) = UPPER(${column_sql});" 2>/dev/null | head -n 1 || true)"

    [[ "${result:-0}" =~ ^[1-9][0-9]*$ ]]
}

optional_col_expr() {
    local conf_file="$1"
    local group_suffix="$2"
    local table_name="$3"
    local column_name="$4"
    local expression_if_exists="$5"
    local fallback_expression="${6:-''}"

    if ischema_column_exists "$conf_file" "$group_suffix" "$table_name" "$column_name"; then
        printf '%s' "$expression_if_exists"
    else
        printf '%s' "$fallback_expression"
    fi
}

write_empty_metadata_file() {
    local outfile="$1"
    local label="$2"
    : > "$outfile"
    : > "${outfile}.unavailable"
    warn_i18n "${label}: information_schema table is not available on this server; wrote an empty metadata file." "${label}: таблиця information_schema недоступна на цьому сервері; створено порожній metadata-файл."
}

export_metadata() {
    local conf_file="$1"
    local group_suffix="$2"
    local db_name="$3"
    local prefix="$4"
    local meta_dir="$5"

    local db_sql
    db_sql="$(sql_quote "$db_name")"

    log_i18n "🧾 Exporting INFORMATION_SCHEMA metadata: ${db_name}" "🧾 Експортую metadata з INFORMATION_SCHEMA: ${db_name}"

    local tables_engine_expr tables_row_format_expr tables_collation_expr tables_create_options_expr tables_comment_expr
    tables_engine_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TABLES" "ENGINE" "IFNULL(ENGINE, '')")"
    tables_row_format_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TABLES" "ROW_FORMAT" "IFNULL(ROW_FORMAT, '')")"
    tables_collation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TABLES" "TABLE_COLLATION" "IFNULL(TABLE_COLLATION, '')")"
    tables_create_options_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TABLES" "CREATE_OPTIONS" "REPLACE(REPLACE(IFNULL(CREATE_OPTIONS, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"
    tables_comment_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TABLES" "TABLE_COMMENT" "REPLACE(REPLACE(IFNULL(TABLE_COMMENT, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"

    mysql_run_to_file "$conf_file" "$group_suffix" "
SET SESSION group_concat_max_len = 1048576;
SELECT
    TABLE_NAME,
    TABLE_TYPE,
    ${tables_engine_expr},
    ${tables_row_format_expr},
    ${tables_collation_expr},
    ${tables_create_options_expr},
    ${tables_comment_expr}
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = ${db_sql}
ORDER BY TABLE_NAME;
" "$meta_dir/${prefix}.tables.tsv"

    local col_charset_expr col_collation_expr col_key_expr col_comment_expr
    col_charset_expr="$(optional_col_expr "$conf_file" "$group_suffix" "COLUMNS" "CHARACTER_SET_NAME" "IFNULL(CHARACTER_SET_NAME, '')")"
    col_collation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "COLUMNS" "COLLATION_NAME" "IFNULL(COLLATION_NAME, '')")"
    col_key_expr="$(optional_col_expr "$conf_file" "$group_suffix" "COLUMNS" "COLUMN_KEY" "IFNULL(COLUMN_KEY, '')")"
    col_comment_expr="$(optional_col_expr "$conf_file" "$group_suffix" "COLUMNS" "COLUMN_COMMENT" "REPLACE(REPLACE(IFNULL(COLUMN_COMMENT, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"

    mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    TABLE_NAME,
    LPAD(ORDINAL_POSITION, 5, '0'),
    COLUMN_NAME,
    COLUMN_TYPE,
    IS_NULLABLE,
    REPLACE(REPLACE(IFNULL(COLUMN_DEFAULT, '<<NULL>>'), '\n', '\\n'), '\t', '\\t'),
    IFNULL(EXTRA, ''),
    ${col_charset_expr},
    ${col_collation_expr},
    ${col_key_expr},
    ${col_comment_expr}
FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = ${db_sql}
ORDER BY TABLE_NAME, ORDINAL_POSITION;
" "$meta_dir/${prefix}.columns.tsv"

    local idx_type_expr idx_type_group idx_comment_expr idx_comment_group idx_sub_part_expr idx_collation_expr
    idx_type_expr="''"
    idx_type_group=""
    if ischema_column_exists "$conf_file" "$group_suffix" "STATISTICS" "INDEX_TYPE"; then
        idx_type_expr="IFNULL(INDEX_TYPE, '')"
        idx_type_group=", INDEX_TYPE"
    fi

    idx_comment_expr="''"
    idx_comment_group=""
    if ischema_column_exists "$conf_file" "$group_suffix" "STATISTICS" "INDEX_COMMENT"; then
        idx_comment_expr="REPLACE(REPLACE(IFNULL(INDEX_COMMENT, ''), '\\n', '\\\\n'), '\\t', '\\\\t')"
        idx_comment_group=", INDEX_COMMENT"
    fi

    idx_sub_part_expr="''"
    if ischema_column_exists "$conf_file" "$group_suffix" "STATISTICS" "SUB_PART"; then
        idx_sub_part_expr="IF(SUB_PART IS NULL, '', CONCAT('(', SUB_PART, ')'))"
    fi

    idx_collation_expr="''"
    if ischema_column_exists "$conf_file" "$group_suffix" "STATISTICS" "COLLATION"; then
        idx_collation_expr="IF(COLLATION IS NULL, '', CONCAT(':', COLLATION))"
    fi

    mysql_run_to_file "$conf_file" "$group_suffix" "
SET SESSION group_concat_max_len = 1048576;
SELECT
    TABLE_NAME,
    INDEX_NAME,
    NON_UNIQUE,
    ${idx_type_expr},
    GROUP_CONCAT(
        CONCAT(
            LPAD(SEQ_IN_INDEX, 5, '0'),
            ':',
            COLUMN_NAME,
            ${idx_sub_part_expr},
            ${idx_collation_expr}
        )
        ORDER BY SEQ_IN_INDEX
        SEPARATOR ','
    ) AS index_columns,
    ${idx_comment_expr}
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = ${db_sql}
GROUP BY TABLE_NAME, INDEX_NAME, NON_UNIQUE${idx_type_group}${idx_comment_group}
ORDER BY TABLE_NAME, INDEX_NAME;
" "$meta_dir/${prefix}.indexes.tsv"

    local rc_update_expr rc_delete_expr rc_join_sql rc_update_group rc_delete_group
    rc_update_expr="''"
    rc_delete_expr="''"
    rc_join_sql=""
    rc_update_group=""
    rc_delete_group=""
    if ischema_table_exists "$conf_file" "$group_suffix" "REFERENTIAL_CONSTRAINTS"; then
        if ischema_column_exists "$conf_file" "$group_suffix" "REFERENTIAL_CONSTRAINTS" "UPDATE_RULE"; then
            rc_update_expr="IFNULL(rc.UPDATE_RULE, '')"
            rc_update_group=", rc.UPDATE_RULE"
        fi
        if ischema_column_exists "$conf_file" "$group_suffix" "REFERENTIAL_CONSTRAINTS" "DELETE_RULE"; then
            rc_delete_expr="IFNULL(rc.DELETE_RULE, '')"
            rc_delete_group=", rc.DELETE_RULE"
        fi
        rc_join_sql="LEFT JOIN information_schema.REFERENTIAL_CONSTRAINTS rc
    ON rc.CONSTRAINT_SCHEMA = k.CONSTRAINT_SCHEMA
   AND rc.CONSTRAINT_NAME = k.CONSTRAINT_NAME
   AND rc.TABLE_NAME = k.TABLE_NAME"
    fi

    mysql_run_to_file "$conf_file" "$group_suffix" "
SET SESSION group_concat_max_len = 1048576;
SELECT
    k.TABLE_NAME,
    k.CONSTRAINT_NAME,
    GROUP_CONCAT(k.COLUMN_NAME ORDER BY k.ORDINAL_POSITION SEPARATOR ',') AS columns_local,
    k.REFERENCED_TABLE_NAME,
    GROUP_CONCAT(k.REFERENCED_COLUMN_NAME ORDER BY k.ORDINAL_POSITION SEPARATOR ',') AS columns_referenced,
    ${rc_update_expr},
    ${rc_delete_expr}
FROM information_schema.KEY_COLUMN_USAGE k
${rc_join_sql}
WHERE k.TABLE_SCHEMA = ${db_sql}
  AND k.REFERENCED_TABLE_NAME IS NOT NULL
GROUP BY
    k.TABLE_NAME,
    k.CONSTRAINT_NAME,
    k.REFERENCED_TABLE_NAME${rc_update_group}${rc_delete_group}
ORDER BY k.TABLE_NAME, k.CONSTRAINT_NAME;
" "$meta_dir/${prefix}.foreign_keys.tsv"

    if ischema_table_exists "$conf_file" "$group_suffix" "VIEWS"; then
        local view_definition_expr view_check_expr view_updatable_expr view_definer_expr view_security_expr view_charset_expr view_collation_expr
        view_definition_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "VIEW_DEFINITION" "REPLACE(REPLACE(IFNULL(VIEW_DEFINITION, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"
        view_check_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "CHECK_OPTION" "IFNULL(CHECK_OPTION, '')")"
        view_updatable_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "IS_UPDATABLE" "IFNULL(IS_UPDATABLE, '')")"
        view_definer_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "DEFINER" "IFNULL(DEFINER, '')")"
        view_security_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "SECURITY_TYPE" "IFNULL(SECURITY_TYPE, '')")"
        view_charset_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "CHARACTER_SET_CLIENT" "IFNULL(CHARACTER_SET_CLIENT, '')")"
        view_collation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "VIEWS" "COLLATION_CONNECTION" "IFNULL(COLLATION_CONNECTION, '')")"

        mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    TABLE_NAME,
    ${view_definition_expr},
    ${view_check_expr},
    ${view_updatable_expr},
    ${view_definer_expr},
    ${view_security_expr},
    ${view_charset_expr},
    ${view_collation_expr}
FROM information_schema.VIEWS
WHERE TABLE_SCHEMA = ${db_sql}
ORDER BY TABLE_NAME;
" "$meta_dir/${prefix}.views.tsv"
    else
        write_empty_metadata_file "$meta_dir/${prefix}.views.tsv" "views"
    fi

    if ischema_table_exists "$conf_file" "$group_suffix" "TRIGGERS"; then
        local trg_orientation_expr trg_statement_expr trg_sql_mode_expr trg_definer_expr trg_charset_expr trg_collation_expr trg_db_collation_expr
        trg_orientation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "ACTION_ORIENTATION" "IFNULL(ACTION_ORIENTATION, '')")"
        trg_statement_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "ACTION_STATEMENT" "REPLACE(REPLACE(IFNULL(ACTION_STATEMENT, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"
        trg_sql_mode_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "SQL_MODE" "IFNULL(SQL_MODE, '')")"
        trg_definer_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "DEFINER" "IFNULL(DEFINER, '')")"
        trg_charset_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "CHARACTER_SET_CLIENT" "IFNULL(CHARACTER_SET_CLIENT, '')")"
        trg_collation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "COLLATION_CONNECTION" "IFNULL(COLLATION_CONNECTION, '')")"
        trg_db_collation_expr="$(optional_col_expr "$conf_file" "$group_suffix" "TRIGGERS" "DATABASE_COLLATION" "IFNULL(DATABASE_COLLATION, '')")"

        mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    TRIGGER_NAME,
    EVENT_MANIPULATION,
    EVENT_OBJECT_TABLE,
    ACTION_TIMING,
    ${trg_orientation_expr},
    ${trg_statement_expr},
    ${trg_sql_mode_expr},
    ${trg_definer_expr},
    ${trg_charset_expr},
    ${trg_collation_expr},
    ${trg_db_collation_expr}
FROM information_schema.TRIGGERS
WHERE TRIGGER_SCHEMA = ${db_sql}
ORDER BY EVENT_OBJECT_TABLE, TRIGGER_NAME;
" "$meta_dir/${prefix}.triggers.tsv"
    else
        write_empty_metadata_file "$meta_dir/${prefix}.triggers.tsv" "triggers"
    fi

    if ischema_table_exists "$conf_file" "$group_suffix" "ROUTINES"; then
        local routine_dtd_expr routine_deterministic_expr routine_data_access_expr routine_security_expr routine_sql_mode_expr routine_definition_expr
        routine_dtd_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "DTD_IDENTIFIER" "IFNULL(DTD_IDENTIFIER, '')")"
        routine_deterministic_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "IS_DETERMINISTIC" "IFNULL(IS_DETERMINISTIC, '')")"
        routine_data_access_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "SQL_DATA_ACCESS" "IFNULL(SQL_DATA_ACCESS, '')")"
        routine_security_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "SECURITY_TYPE" "IFNULL(SECURITY_TYPE, '')")"
        routine_sql_mode_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "SQL_MODE" "IFNULL(SQL_MODE, '')")"
        routine_definition_expr="$(optional_col_expr "$conf_file" "$group_suffix" "ROUTINES" "ROUTINE_DEFINITION" "REPLACE(REPLACE(IFNULL(ROUTINE_DEFINITION, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"

        mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    ROUTINE_TYPE,
    ROUTINE_NAME,
    ${routine_dtd_expr},
    ${routine_deterministic_expr},
    ${routine_data_access_expr},
    ${routine_security_expr},
    ${routine_sql_mode_expr},
    ${routine_definition_expr}
FROM information_schema.ROUTINES
WHERE ROUTINE_SCHEMA = ${db_sql}
ORDER BY ROUTINE_TYPE, ROUTINE_NAME;
" "$meta_dir/${prefix}.routines.tsv"
    else
        write_empty_metadata_file "$meta_dir/${prefix}.routines.tsv" "routines"
    fi

    if ischema_table_exists "$conf_file" "$group_suffix" "PARAMETERS"; then
        local param_mode_expr param_name_expr param_dtd_expr
        param_mode_expr="$(optional_col_expr "$conf_file" "$group_suffix" "PARAMETERS" "PARAMETER_MODE" "IFNULL(PARAMETER_MODE, '')")"
        param_name_expr="$(optional_col_expr "$conf_file" "$group_suffix" "PARAMETERS" "PARAMETER_NAME" "IFNULL(PARAMETER_NAME, '')")"
        param_dtd_expr="$(optional_col_expr "$conf_file" "$group_suffix" "PARAMETERS" "DTD_IDENTIFIER" "IFNULL(DTD_IDENTIFIER, '')")"

        mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    SPECIFIC_NAME,
    ROUTINE_TYPE,
    LPAD(ORDINAL_POSITION, 5, '0'),
    ${param_mode_expr},
    ${param_name_expr},
    ${param_dtd_expr}
FROM information_schema.PARAMETERS
WHERE SPECIFIC_SCHEMA = ${db_sql}
ORDER BY SPECIFIC_NAME, ORDINAL_POSITION;
" "$meta_dir/${prefix}.routine_parameters.tsv"
    else
        write_empty_metadata_file "$meta_dir/${prefix}.routine_parameters.tsv" "routine_parameters"
    fi

    if ischema_table_exists "$conf_file" "$group_suffix" "EVENTS"; then
        local event_definer_expr event_type_expr event_execute_at_expr event_interval_value_expr event_interval_field_expr event_starts_expr event_ends_expr event_status_expr event_on_completion_expr event_definition_expr
        event_definer_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "DEFINER" "IFNULL(DEFINER, '')")"
        event_type_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "EVENT_TYPE" "IFNULL(EVENT_TYPE, '')")"
        event_execute_at_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "EXECUTE_AT" "IFNULL(EXECUTE_AT, '')")"
        event_interval_value_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "INTERVAL_VALUE" "IFNULL(INTERVAL_VALUE, '')")"
        event_interval_field_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "INTERVAL_FIELD" "IFNULL(INTERVAL_FIELD, '')")"
        event_starts_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "STARTS" "IFNULL(STARTS, '')")"
        event_ends_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "ENDS" "IFNULL(ENDS, '')")"
        event_status_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "STATUS" "IFNULL(STATUS, '')")"
        event_on_completion_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "ON_COMPLETION" "IFNULL(ON_COMPLETION, '')")"
        event_definition_expr="$(optional_col_expr "$conf_file" "$group_suffix" "EVENTS" "EVENT_DEFINITION" "REPLACE(REPLACE(IFNULL(EVENT_DEFINITION, ''), '\\n', '\\\\n'), '\\t', '\\\\t')")"

        mysql_run_to_file "$conf_file" "$group_suffix" "
SELECT
    EVENT_NAME,
    ${event_definer_expr},
    ${event_type_expr},
    ${event_execute_at_expr},
    ${event_interval_value_expr},
    ${event_interval_field_expr},
    ${event_starts_expr},
    ${event_ends_expr},
    ${event_status_expr},
    ${event_on_completion_expr},
    ${event_definition_expr}
FROM information_schema.EVENTS
WHERE EVENT_SCHEMA = ${db_sql}
ORDER BY EVENT_NAME;
" "$meta_dir/${prefix}.events.tsv"
    else
        write_empty_metadata_file "$meta_dir/${prefix}.events.tsv" "events"
    fi

    # Normalize metadata files too, because view/routine/trigger definitions may contain DB names.
    if [[ "$KEEP_DB_NAME" -eq 0 ]]; then
        for file in "$meta_dir/${prefix}."*.tsv; do
            [[ -f "$file" ]] || continue
            normalize_file_in_place "$file" "$db_name"
        done
    elif [[ "$KEEP_DEFINER" -eq 0 || "$KEEP_AUTO_INCREMENT" -eq 0 ]]; then
        for file in "$meta_dir/${prefix}."*.tsv; do
            [[ -f "$file" ]] || continue
            normalize_file_in_place "$file" ""
        done
    fi
}

line_count() {
    local file="$1"
    if [[ -f "$file" ]]; then
        wc -l < "$file" | tr -d ' '
    else
        echo "0"
    fi
}

make_diff() {
    local label="$1"
    local file_a="$2"
    local file_b="$3"
    local out_file="$4"

    if diff -u --label "A/${label}" --label "B/${label}" "$file_a" "$file_b" > "$out_file"; then
        ok_i18n "$label: identical" "$label: однаково"
        printf '%s\t%s\t%s\t%s\t%s\n' "$label" "OK" "$(line_count "$file_a")" "$(line_count "$file_b")" "$out_file" >> "$SECTIONS_STATUS_FILE"
        return 0
    fi

    warn_i18n "$label: differences found -> $out_file" "$label: знайдено відмінності -> $out_file"
    printf '%s\t%s\t%s\t%s\t%s\n' "$label" "DIFF" "$(line_count "$file_a")" "$(line_count "$file_b")" "$out_file" >> "$SECTIONS_STATUS_FILE"
    DIFF_COUNT=$((DIFF_COUNT + 1))
    return 0
}


make_skipped() {
    local label="$1"
    local file_a="$2"
    local file_b="$3"
    local out_file="$4"
    local reason="$5"

    {
        echo "# ${label}: skipped"
        echo
        echo "$reason"
    } > "$out_file"

    warn_i18n "$label: skipped -> $out_file" "$label: пропущено -> $out_file"
    printf '%s\t%s\t%s\t%s\t%s\n' "$label" "SKIP" "$(line_count "$file_a")" "$(line_count "$file_b")" "$out_file" >> "$SECTIONS_STATUS_FILE"
    return 0
}

compare_metadata_section() {
    local label="$1"
    local file_a="$2"
    local file_b="$3"
    local out_file="$4"

    if [[ -e "${file_a}.unavailable" || -e "${file_b}.unavailable" ]]; then
        local a_state="available"
        local b_state="available"
        [[ -e "${file_a}.unavailable" ]] && a_state="not available"
        [[ -e "${file_b}.unavailable" ]] && b_state="not available"
        make_skipped "$label" "$file_a" "$file_b" "$out_file" \
            "This INFORMATION_SCHEMA section cannot be compared reliably because availability differs or is missing. A: ${a_state}; B: ${b_state}."
        return 0
    fi

    make_diff "$label" "$file_a" "$file_b" "$out_file"
}

check_conf_file() {
    local label="$1"
    local conf_file="$2"

    [[ -z "$conf_file" ]] && return 0
    [[ -f "$conf_file" ]] || die "$label config file not found: $conf_file"

    if command -v stat >/dev/null 2>&1; then
        local mode=""
        mode="$(stat -c '%a' "$conf_file" 2>/dev/null || true)"
        if [[ -n "$mode" && "$mode" != "600" && "$mode" != "400" ]]; then
            warn "$label config file may be too permissive: $conf_file mode=$mode. Recommended: chmod 600 $conf_file"
        fi
    fi
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --db-a)
                DB_A="${2:-}"
                DB_A_SOURCE="cli"
                shift 2
                ;;
            --db-b)
                DB_B="${2:-}"
                DB_B_SOURCE="cli"
                shift 2
                ;;
            --conf|--config)
                CONF="${2:-}"
                shift 2
                ;;
            --conf-a|--defaults-a)
                CONF_A="${2:-}"
                shift 2
                ;;
            --conf-b|--defaults-b)
                CONF_B="${2:-}"
                shift 2
                ;;
            --out-dir)
                OUT_DIR="${2:-}"
                shift 2
                ;;
            --ssl-mode)
                SSL_MODE="$(normalize_ssl_mode "${2:-}")"
                SSL_MODE_SOURCE="cli"
                shift 2
                ;;
            --lang)
                UI_LANG="$(normalize_ui_lang "${2:-}")"
                UI_LANG_SOURCE="cli"
                shift 2
                ;;
            --no-ssl|--disable-ssl)
                SSL_MODE="disabled"
                SSL_MODE_SOURCE="cli"
                shift
                ;;
            --client-charset)
                CLIENT_CHARSET="${2:-}"
                CLIENT_CHARSET_SOURCE="cli"
                shift 2
                ;;
            --source-charset)
                SOURCE_CHARSET="${2:-}"
                SOURCE_CHARSET_SOURCE="cli"
                shift 2
                ;;
            --encoding-fix)
                ENCODING_FIX="$(normalize_encoding_fix_mode "${2:-}")"
                ENCODING_FIX_SOURCE="cli"
                shift 2
                ;;
            --no-encoding-fix)
                ENCODING_FIX="disabled"
                ENCODING_FIX_SOURCE="cli"
                shift
                ;;
            --keep-auto-increment)
                KEEP_AUTO_INCREMENT=1
                shift
                ;;
            --keep-definer)
                KEEP_DEFINER=1
                shift
                ;;
            --keep-db-name)
                KEEP_DB_NAME=1
                shift
                ;;
            --fail-on-diff)
                FAIL_ON_DIFF=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option: $1"
                ;;
        esac
    done
}


write_human_columns_report() {
    local outfile="$1"
    local file_a="$2"
    local file_b="$3"

    awk -F '\t' '
        function esc(s) {
            gsub(/\r/, "", s);
            gsub(/\|/, "\\|", s);
            gsub(/`/, "\\`", s);
            return s;
        }
        function remember_table(t) {
            if (!(t in table_seen)) {
                table_seen[t] = 1;
                table_order[++table_count] = t;
            }
        }
        function remember_key(k, t) {
            if (!(k in key_seen)) {
                key_seen[k] = 1;
                key_order[++key_count] = k;
                key_table[k] = t;
            }
        }
        function add_row(t, col, attr, va, vb) {
            remember_table(t);
            rows[t] = rows[t] "| `" esc(col) "` | " esc(attr) " | `" esc(va) "` | `" esc(vb) "` |\n";
            table_diff_count[t]++;
            total++;
        }
        NR == FNR {
            k = $1 SUBSEP $3;
            a[k] = $0;
            remember_key(k, $1);
            next;
        }
        {
            k = $1 SUBSEP $3;
            b[k] = $0;
            remember_key(k, $1);
        }
        END {
            lang = ENVIRON["UI_LANG_RESOLVED"];
            if (lang == "uk") {
                label[2] = "позиція";
                label[4] = "тип";
                label[5] = "NULL дозволено";
                label[6] = "default";
                label[7] = "extra";
                label[8] = "charset";
                label[9] = "collation";
                label[10] = "ключ колонки";
                label[11] = "коментар";
            } else {
                label[2] = "position";
                label[4] = "type";
                label[5] = "nullable";
                label[6] = "default";
                label[7] = "extra";
                label[8] = "charset";
                label[9] = "collation";
                label[10] = "column key";
                label[11] = "comment";
            }
            attr_count = split("2 4 5 6 7 8 9 10 11", attr_order, " ");

            for (i = 1; i <= key_count; i++) {
                k = key_order[i];
                has_a = (k in a);
                has_b = (k in b);

                split(k, parts, SUBSEP);
                t = parts[1];
                c = parts[2];

                if (!has_a && has_b) {
                    add_row(t, c, (lang == "uk" ? "колонка існує" : "column exists"), (lang == "uk" ? "немає в A" : "missing in A"), (lang == "uk" ? "є в B" : "present in B"));
                    continue;
                }
                if (has_a && !has_b) {
                    add_row(t, c, (lang == "uk" ? "колонка існує" : "column exists"), (lang == "uk" ? "є в A" : "present in A"), (lang == "uk" ? "немає в B" : "missing in B"));
                    continue;
                }

                split(a[k], A, "\t");
                split(b[k], B, "\t");

                for (j = 1; j <= attr_count; j++) {
                    idx = attr_order[j];
                    if (A[idx] != B[idx]) {
                        add_row(t, c, label[idx], A[idx], B[idx]);
                    }
                }
            }

            if (ENVIRON["UI_LANG_RESOLVED"] == "uk") {
                print "# Зрозумілі відмінності колонок";
                print "";
                if (total == 0) { print "✅ Відмінностей у колонках немає."; exit; }
                print "Знайдено **" total "** відмінність(ей) на рівні колонок.";
                print "";
                print "Формат: таблиця → поле → що відрізняється → значення в A → значення в B.";
            } else {
                print "# Human-readable column differences";
                print "";
                if (total == 0) { print "✅ No column differences."; exit; }
                print "Found **" total "** column-level difference(s).";
                print "";
                print "Format: table → field → what differs → value in A → value in B.";
            }
            print "";
            for (i = 1; i <= table_count; i++) {
                t = table_order[i];
                if (!(t in rows)) {
                    continue;
                }
                if (ENVIRON["UI_LANG_RESOLVED"] == "uk") {
                    print "## Таблиця `" esc(t) "`";
                    print "";
                    print "| Поле | Відмінність | A | B |";
                } else {
                    print "## Table `" esc(t) "`";
                    print "";
                    print "| Field | Difference | A | B |";
                }
                print "|---|---|---|---|";
                printf "%s", rows[t];
                print "";
            }
        }
    ' "$file_a" "$file_b" > "$outfile"
}

write_human_tables_report() {
    local outfile="$1"
    local file_a="$2"
    local file_b="$3"

    awk -F '\t' '
        function esc(s) {
            gsub(/\r/, "", s);
            gsub(/\|/, "\\|", s);
            gsub(/`/, "\\`", s);
            return s;
        }
        function remember_key(k) {
            if (!(k in key_seen)) {
                key_seen[k] = 1;
                key_order[++key_count] = k;
            }
        }
        function add_row(t, attr, va, vb) {
            rows[t] = rows[t] "| " esc(attr) " | `" esc(va) "` | `" esc(vb) "` |\n";
            total++;
        }
        NR == FNR {
            k = $1;
            a[k] = $0;
            remember_key(k);
            next;
        }
        {
            k = $1;
            b[k] = $0;
            remember_key(k);
        }
        END {
            lang = ENVIRON["UI_LANG_RESOLVED"];
            if (lang == "uk") {
                label[2] = "тип таблиці";
                label[3] = "engine";
                label[4] = "row format";
                label[5] = "collation таблиці";
                label[6] = "create options";
                label[7] = "коментар таблиці";
            } else {
                label[2] = "table type";
                label[3] = "engine";
                label[4] = "row format";
                label[5] = "table collation";
                label[6] = "create options";
                label[7] = "table comment";
            }
            attr_count = split("2 3 4 5 6 7", attr_order, " ");

            for (i = 1; i <= key_count; i++) {
                t = key_order[i];
                has_a = (t in a);
                has_b = (t in b);

                if (!has_a && has_b) {
                    add_row(t, (lang == "uk" ? "таблиця існує" : "table exists"), (lang == "uk" ? "немає в A" : "missing in A"), (lang == "uk" ? "є в B" : "present in B"));
                    continue;
                }
                if (has_a && !has_b) {
                    add_row(t, (lang == "uk" ? "таблиця існує" : "table exists"), (lang == "uk" ? "є в A" : "present in A"), (lang == "uk" ? "немає в B" : "missing in B"));
                    continue;
                }

                split(a[t], A, "\t");
                split(b[t], B, "\t");
                for (j = 1; j <= attr_count; j++) {
                    idx = attr_order[j];
                    if (A[idx] != B[idx]) {
                        add_row(t, label[idx], A[idx], B[idx]);
                    }
                }
            }

            if (ENVIRON["UI_LANG_RESOLVED"] == "uk") {
                print "# Зрозумілі відмінності таблиць";
                print "";
                if (total == 0) { print "✅ Відмінностей на рівні таблиць немає."; exit; }
                print "Знайдено **" total "** відмінність(ей) на рівні таблиць.";
            } else {
                print "# Human-readable table differences";
                print "";
                if (total == 0) { print "✅ No table-level differences."; exit; }
                print "Found **" total "** table-level difference(s).";
            }
            print "";
            for (i = 1; i <= key_count; i++) {
                t = key_order[i];
                if (!(t in rows)) {
                    continue;
                }
                if (lang == "uk") {
                    print "## Таблиця `" esc(t) "`";
                    print "";
                    print "| Відмінність | A | B |";
                } else {
                    print "## Table `" esc(t) "`";
                    print "";
                    print "| Difference | A | B |";
                }
                print "|---|---|---|";
                printf "%s", rows[t];
                print "";
            }
        }
    ' "$file_a" "$file_b" > "$outfile"
}

write_human_indexes_report() {
    local outfile="$1"
    local file_a="$2"
    local file_b="$3"

    awk -F '\t' '
        function esc(s) {
            gsub(/\r/, "", s);
            gsub(/\|/, "\\|", s);
            gsub(/`/, "\\`", s);
            return s;
        }
        function remember_table(t) {
            if (!(t in table_seen)) {
                table_seen[t] = 1;
                table_order[++table_count] = t;
            }
        }
        function remember_key(k, t) {
            if (!(k in key_seen)) {
                key_seen[k] = 1;
                key_order[++key_count] = k;
                key_table[k] = t;
            }
        }
        function add_row(t, idx_name, attr, va, vb) {
            remember_table(t);
            rows[t] = rows[t] "| `" esc(idx_name) "` | " esc(attr) " | `" esc(va) "` | `" esc(vb) "` |\n";
            total++;
        }
        NR == FNR {
            k = $1 SUBSEP $2;
            a[k] = $0;
            remember_key(k, $1);
            next;
        }
        {
            k = $1 SUBSEP $2;
            b[k] = $0;
            remember_key(k, $1);
        }
        END {
            lang = ENVIRON["UI_LANG_RESOLVED"];
            if (lang == "uk") {
                label[3] = "не унікальний";
                label[4] = "тип індексу";
                label[5] = "колонки";
                label[6] = "коментар";
            } else {
                label[3] = "non unique";
                label[4] = "index type";
                label[5] = "columns";
                label[6] = "comment";
            }
            attr_count = split("3 4 5 6", attr_order, " ");

            for (i = 1; i <= key_count; i++) {
                k = key_order[i];
                split(k, parts, SUBSEP);
                t = parts[1];
                idx_name = parts[2];

                has_a = (k in a);
                has_b = (k in b);

                if (!has_a && has_b) {
                    add_row(t, idx_name, (lang == "uk" ? "індекс існує" : "index exists"), (lang == "uk" ? "немає в A" : "missing in A"), (lang == "uk" ? "є в B" : "present in B"));
                    continue;
                }
                if (has_a && !has_b) {
                    add_row(t, idx_name, (lang == "uk" ? "індекс існує" : "index exists"), (lang == "uk" ? "є в A" : "present in A"), (lang == "uk" ? "немає в B" : "missing in B"));
                    continue;
                }

                split(a[k], A, "\t");
                split(b[k], B, "\t");
                for (j = 1; j <= attr_count; j++) {
                    idx = attr_order[j];
                    if (A[idx] != B[idx]) {
                        add_row(t, idx_name, label[idx], A[idx], B[idx]);
                    }
                }
            }

            if (ENVIRON["UI_LANG_RESOLVED"] == "uk") {
                print "# Зрозумілі відмінності індексів";
                print "";
                if (total == 0) { print "✅ Відмінностей в індексах немає."; exit; }
                print "Знайдено **" total "** відмінність(ей) на рівні індексів.";
            } else {
                print "# Human-readable index differences";
                print "";
                if (total == 0) { print "✅ No index differences."; exit; }
                print "Found **" total "** index-level difference(s).";
            }
            print "";
            for (i = 1; i <= table_count; i++) {
                t = table_order[i];
                if (!(t in rows)) {
                    continue;
                }
                if (lang == "uk") {
                    print "## Таблиця `" esc(t) "`";
                    print "";
                    print "| Індекс | Відмінність | A | B |";
                } else {
                    print "## Table `" esc(t) "`";
                    print "";
                    print "| Index | Difference | A | B |";
                }
                print "|---|---|---|---|";
                printf "%s", rows[t];
                print "";
            }
        }
    ' "$file_a" "$file_b" > "$outfile"
}

write_human_server_report() {
    local outfile="$1"
    local file_a="$2"
    local file_b="$3"

    awk -F '\t' '
        function esc(s) {
            gsub(/\r/, "", s);
            gsub(/\|/, "\\|", s);
            gsub(/`/, "\\`", s);
            return s;
        }
        function remember_key(k) {
            if (!(k in key_seen)) {
                key_seen[k] = 1;
                key_order[++key_count] = k;
            }
        }
        NR == FNR {
            a[$1] = $2;
            remember_key($1);
            next;
        }
        {
            b[$1] = $2;
            remember_key($1);
        }
        END {
            if (ENVIRON["UI_LANG_RESOLVED"] == "uk") {
                print "# Зрозумілі відмінності сервера";
                print "";
                print "| Параметр | A | B |";
            } else {
                print "# Human-readable server differences";
                print "";
                print "| Parameter | A | B |";
            }
            print "|---|---|---|";
            for (i = 1; i <= key_count; i++) {
                k = key_order[i];
                if (a[k] != b[k]) {
                    print "| " esc(k) " | `" esc(a[k]) "` | `" esc(b[k]) "` |";
                    total++;
                }
            }
            if (total == 0) {
                print "";
                if (ENVIRON["UI_LANG_RESOLVED"] == "uk") { print "✅ Відмінностей сервера немає."; } else { print "✅ No server differences."; }
            }
        }
    ' "$file_a" "$file_b" > "$outfile"
}

write_human_reports() {
    local human_dir="$1"
    mkdir -p "$human_dir"

    if ! command -v python3 >/dev/null 2>&1; then
        warn_i18n "python3 not found; generating Markdown human reports only." "python3 не знайдено; створюю тільки Markdown human-звіти."
        write_human_server_report "$human_dir/server.md" "$REPORT_META_DIR/a.server.tsv" "$REPORT_META_DIR/b.server.tsv"
        write_human_tables_report "$human_dir/tables.md" "$REPORT_META_DIR/a.tables.tsv" "$REPORT_META_DIR/b.tables.tsv"
        write_human_columns_report "$human_dir/columns.md" "$REPORT_META_DIR/a.columns.tsv" "$REPORT_META_DIR/b.columns.tsv"
        write_human_indexes_report "$human_dir/indexes.md" "$REPORT_META_DIR/a.indexes.tsv" "$REPORT_META_DIR/b.indexes.tsv"
        {
            if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
                echo "# Зрозумілі відмінності структури"
                echo
                echo "python3 не знайдено, тому створено тільки Markdown-звіти."
                echo
                echo "## Колонки"
            else
                echo "# Human-readable structure differences"
                echo
                echo "python3 was not found, so only Markdown reports were generated."
                echo
                echo "## Columns"
            fi
            echo
            sed '1,2d' "$human_dir/columns.md" 2>/dev/null || true
        } > "$human_dir/structure-differences.md"
        return 0
    fi

    UI_LANG_RESOLVED="${UI_LANG_RESOLVED:-en}" \
    HUMAN_TXT_MAX_CELL="${HUMAN_TXT_MAX_CELL:-90}" \
    python3 - "$human_dir" \
        "$REPORT_META_DIR/a.server.tsv" "$REPORT_META_DIR/b.server.tsv" \
        "$REPORT_META_DIR/a.tables.tsv" "$REPORT_META_DIR/b.tables.tsv" \
        "$REPORT_META_DIR/a.columns.tsv" "$REPORT_META_DIR/b.columns.tsv" \
        "$REPORT_META_DIR/a.indexes.tsv" "$REPORT_META_DIR/b.indexes.tsv" <<'PYHUMAN'
import csv
import os
import sys
from pathlib import Path

human_dir = Path(sys.argv[1])
server_a_file, server_b_file = map(Path, sys.argv[2:4])
tables_a_file, tables_b_file = map(Path, sys.argv[4:6])
columns_a_file, columns_b_file = map(Path, sys.argv[6:8])
indexes_a_file, indexes_b_file = map(Path, sys.argv[8:10])
lang = os.environ.get("UI_LANG_RESOLVED", "en")
try:
    max_cell = int(os.environ.get("HUMAN_TXT_MAX_CELL", "90"))
except ValueError:
    max_cell = 90
max_cell = max(20, max_cell)

T = {
    "uk": {
        "no": "<немає>",
        "missing_a": "немає в A",
        "missing_b": "немає в B",
        "present_a": "є в A",
        "present_b": "є в B",
        "table": "Таблиця",
        "desc": "Опис",
        "desc_a": "Опис A",
        "desc_b": "Опис B",
        "field": "Поле",
        "index": "Індекс",
        "difference": "Відмінність",
        "parameter": "Параметр",
        "columns_title_md": "# Зрозумілі відмінності колонок",
        "columns_title_txt": "# Зрозумілі відмінності колонок (для термінала)",
        "columns_none": "✅ Відмінностей у колонках немає.",
        "columns_found": "Знайдено {n} відмінність(ей) на рівні колонок.",
        "columns_format": "Формат: таблиця → поле → що відрізняється → значення в A → значення в B.",
        "tables_title_md": "# Зрозумілі відмінності таблиць",
        "tables_title_txt": "# Зрозумілі відмінності таблиць (для термінала)",
        "tables_none": "✅ Відмінностей на рівні таблиць немає.",
        "tables_found": "Знайдено {n} відмінність(ей) на рівні таблиць.",
        "indexes_title_md": "# Зрозумілі відмінності індексів",
        "indexes_title_txt": "# Зрозумілі відмінності індексів (для термінала)",
        "indexes_none": "✅ Відмінностей в індексах немає.",
        "indexes_found": "Знайдено {n} відмінність(ей) на рівні індексів.",
        "server_title_md": "# Зрозумілі відмінності сервера",
        "server_title_txt": "# Зрозумілі відмінності сервера (для термінала)",
        "server_none": "✅ Відмінностей сервера немає.",
        "server_found": "Знайдено {n} відмінність(ей) на рівні сервера.",
        "structure_title_md": "# Зрозумілі відмінності структури",
        "structure_title_txt": "# Зрозумілі відмінності структури (для термінала)",
        "structure_intro": "Цей звіт групує відмінності як таблиця → поле/індекс → відмінність → A → B.",
        "section_server": "Сервер",
        "section_tables": "Таблиці",
        "section_columns": "Колонки",
        "section_indexes": "Індекси",
        "exists_col": "колонка існує",
        "exists_table": "таблиця існує",
        "exists_index": "індекс існує",
        "column_labels": {
            1: "позиція",
            3: "тип",
            4: "NULL дозволено",
            5: "default",
            6: "extra",
            7: "charset",
            8: "collation",
            9: "ключ колонки",
            10: "коментар",
        },
        "table_labels": {
            1: "тип таблиці",
            2: "engine",
            3: "row format",
            4: "collation таблиці",
            5: "create options",
            6: "коментар таблиці",
        },
        "index_labels": {
            2: "не унікальний",
            3: "тип індексу",
            4: "колонки",
            5: "коментар",
        },
    },
    "en": {
        "no": "<none>",
        "missing_a": "missing in A",
        "missing_b": "missing in B",
        "present_a": "present in A",
        "present_b": "present in B",
        "table": "Table",
        "desc": "Description",
        "desc_a": "Description A",
        "desc_b": "Description B",
        "field": "Field",
        "index": "Index",
        "difference": "Difference",
        "parameter": "Parameter",
        "columns_title_md": "# Human-readable column differences",
        "columns_title_txt": "# Human-readable column differences (terminal)",
        "columns_none": "✅ No column differences.",
        "columns_found": "Found {n} column-level difference(s).",
        "columns_format": "Format: table → field → what differs → value in A → value in B.",
        "tables_title_md": "# Human-readable table differences",
        "tables_title_txt": "# Human-readable table differences (terminal)",
        "tables_none": "✅ No table-level differences.",
        "tables_found": "Found {n} table-level difference(s).",
        "indexes_title_md": "# Human-readable index differences",
        "indexes_title_txt": "# Human-readable index differences (terminal)",
        "indexes_none": "✅ No index differences.",
        "indexes_found": "Found {n} index-level difference(s).",
        "server_title_md": "# Human-readable server differences",
        "server_title_txt": "# Human-readable server differences (terminal)",
        "server_none": "✅ No server differences.",
        "server_found": "Found {n} server-level difference(s).",
        "structure_title_md": "# Human-readable structure differences",
        "structure_title_txt": "# Human-readable structure differences (terminal)",
        "structure_intro": "This report groups differences as table → field/index → difference → A → B.",
        "section_server": "Server",
        "section_tables": "Tables",
        "section_columns": "Columns",
        "section_indexes": "Indexes",
        "exists_col": "column exists",
        "exists_table": "table exists",
        "exists_index": "index exists",
        "column_labels": {
            1: "position",
            3: "type",
            4: "nullable",
            5: "default",
            6: "extra",
            7: "charset",
            8: "collation",
            9: "column key",
            10: "comment",
        },
        "table_labels": {
            1: "table type",
            2: "engine",
            3: "row format",
            4: "table collation",
            5: "create options",
            6: "table comment",
        },
        "index_labels": {
            2: "non unique",
            3: "index type",
            4: "columns",
            5: "comment",
        },
    },
}
L = T.get(lang, T["en"])

def read_tsv(path):
    if not path.exists() or path.stat().st_size == 0:
        return []
    with path.open("r", encoding="utf-8", errors="replace", newline="") as f:
        return list(csv.reader(f, delimiter="\t"))

def val(row, idx):
    return row[idx] if idx < len(row) else ""

def clean(s):
    s = "" if s is None else str(s)
    return s.replace("\r", "").replace("\n", "\\n").replace("\t", "\\t")

def md_escape(s):
    s = clean(s)
    return s.replace("\\", "\\\\").replace("|", "\\|").replace("`", "\\`")

def md_code(s):
    return "`" + md_escape(s) + "`"

def short(s):
    s = clean(s)
    if len(s) > max_cell:
        return s[: max_cell - 1] + "…"
    return s

def width(s):
    # Good enough for Cyrillic/Latin/box drawing in common UTF-8 terminals.
    return len(str(s))

def pad(s, w):
    s = str(s)
    return s + " " * max(0, w - width(s))

def border(left, mid, right, widths):
    return left + mid.join("─" * (w + 2) for w in widths) + right

def box(headers, rows):
    rows = [[short(c) for c in row] for row in rows]
    headers = [short(c) for c in headers]
    if not rows:
        return []
    widths = [width(h) for h in headers]
    for row in rows:
        for i, c in enumerate(row):
            widths[i] = max(widths[i], width(c))
    out = [border("┌", "┬", "┐", widths)]
    out.append("│ " + " │ ".join(pad(headers[i], widths[i]) for i in range(len(headers))) + " │")
    out.append(border("├", "┼", "┤", widths))
    for row in rows:
        out.append("│ " + " │ ".join(pad(row[i], widths[i]) for i in range(len(headers))) + " │")
    out.append(border("└", "┴", "┘", widths))
    return out

def table_comments(rows):
    data = {}
    order = []
    for r in rows:
        if not r:
            continue
        name = val(r, 0)
        if name not in data:
            order.append(name)
        data[name] = val(r, 6)
    return data, order

tables_a_rows = read_tsv(tables_a_file)
tables_b_rows = read_tsv(tables_b_file)
comments_a, tables_order_a = table_comments(tables_a_rows)
comments_b, tables_order_b = table_comments(tables_b_rows)

def all_table_order(*orders):
    seen = set()
    result = []
    for order in orders:
        for t in order:
            if t not in seen:
                seen.add(t)
                result.append(t)
    return result

def table_description_md(t):
    a = clean(comments_a.get(t, ""))
    b = clean(comments_b.get(t, ""))
    no = L["no"]
    if a == b:
        return f"{L['desc']}: {md_code(a if a else no)}"
    return f"{L['desc_a']}: {md_code(a if a else no)}  \n{L['desc_b']}: {md_code(b if b else no)}"

def table_description_txt(t):
    a = clean(comments_a.get(t, ""))
    b = clean(comments_b.get(t, ""))
    no = L["no"]
    if a == b:
        return [f"{L['desc']}: {a if a else no}"]
    return [f"{L['desc_a']}: {a if a else no}", f"{L['desc_b']}: {b if b else no}"]

def write(path, lines):
    path.write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")

def compare_simple(rows_a, rows_b, key_fn, table_fn, labels, exists_label):
    a = {}
    b = {}
    key_order = []
    seen = set()
    table_order = []
    table_seen = set()

    def remember(k, t):
        if k not in seen:
            seen.add(k)
            key_order.append(k)
        if t not in table_seen:
            table_seen.add(t)
            table_order.append(t)

    for r in rows_a:
        k = key_fn(r)
        t = table_fn(r)
        a[k] = r
        remember(k, t)
    for r in rows_b:
        k = key_fn(r)
        t = table_fn(r)
        b[k] = r
        remember(k, t)

    grouped = {t: [] for t in table_order}
    total = 0
    for k in key_order:
        t = table_fn(a.get(k) or b.get(k))
        has_a = k in a
        has_b = k in b
        if not has_a and has_b:
            grouped.setdefault(t, []).append((k, exists_label, L["missing_a"], L["present_b"]))
            total += 1
            continue
        if has_a and not has_b:
            grouped.setdefault(t, []).append((k, exists_label, L["present_a"], L["missing_b"]))
            total += 1
            continue
        ra = a[k]
        rb = b[k]
        for idx, label in labels.items():
            if val(ra, idx) != val(rb, idx):
                grouped.setdefault(t, []).append((k, label, val(ra, idx), val(rb, idx)))
                total += 1
    return grouped, table_order, total

def column_key(row):
    return (val(row, 0), val(row, 2))

def index_key(row):
    return (val(row, 0), val(row, 1))

def table_key(row):
    return val(row, 0)

def row_table(row):
    return val(row, 0)

def make_columns():
    rows_a = read_tsv(columns_a_file)
    rows_b = read_tsv(columns_b_file)
    grouped, torder, total = compare_simple(rows_a, rows_b, column_key, row_table, L["column_labels"], L["exists_col"])

    md = [L["columns_title_md"], ""]
    txt = [L["columns_title_txt"], ""]
    if total == 0:
        md.append(L["columns_none"])
        txt.append(L["columns_none"])
        write(human_dir / "columns.md", md)
        write(human_dir / "columns.txt", txt)
        return total
    md += [L["columns_found"].format(n=total), "", L["columns_format"], ""]
    txt += [L["columns_found"].format(n=total), "", L["columns_format"], ""]
    headers = [L["field"], L["difference"], "A", "B"]
    for t in torder:
        items = grouped.get(t, [])
        if not items:
            continue
        md += [f"## {L['table']} `{md_escape(t)}`", "", table_description_md(t), "", f"| {L['field']} | {L['difference']} | A | B |", "|---|---|---|---|"]
        txt += [f"## {L['table']} `{t}`"]
        txt += table_description_txt(t)
        box_rows = []
        for (k, diff, va, vb) in items:
            col = k[1]
            md.append(f"| {md_code(col)} | {md_escape(diff)} | {md_code(va)} | {md_code(vb)} |")
            box_rows.append([col, diff, va, vb])
        md.append("")
        txt += box(headers, box_rows) + [""]
    write(human_dir / "columns.md", md)
    write(human_dir / "columns.txt", txt)
    return total

def make_indexes():
    rows_a = read_tsv(indexes_a_file)
    rows_b = read_tsv(indexes_b_file)
    grouped, torder, total = compare_simple(rows_a, rows_b, index_key, row_table, L["index_labels"], L["exists_index"])

    md = [L["indexes_title_md"], ""]
    txt = [L["indexes_title_txt"], ""]
    if total == 0:
        md.append(L["indexes_none"])
        txt.append(L["indexes_none"])
        write(human_dir / "indexes.md", md)
        write(human_dir / "indexes.txt", txt)
        return total
    md += [L["indexes_found"].format(n=total), ""]
    txt += [L["indexes_found"].format(n=total), ""]
    headers = [L["index"], L["difference"], "A", "B"]
    for t in torder:
        items = grouped.get(t, [])
        if not items:
            continue
        md += [f"## {L['table']} `{md_escape(t)}`", "", table_description_md(t), "", f"| {L['index']} | {L['difference']} | A | B |", "|---|---|---|---|"]
        txt += [f"## {L['table']} `{t}`"]
        txt += table_description_txt(t)
        box_rows = []
        for (k, diff, va, vb) in items:
            idx_name = k[1]
            md.append(f"| {md_code(idx_name)} | {md_escape(diff)} | {md_code(va)} | {md_code(vb)} |")
            box_rows.append([idx_name, diff, va, vb])
        md.append("")
        txt += box(headers, box_rows) + [""]
    write(human_dir / "indexes.md", md)
    write(human_dir / "indexes.txt", txt)
    return total

def make_tables():
    rows_a = tables_a_rows
    rows_b = tables_b_rows
    grouped, torder, total = compare_simple(rows_a, rows_b, table_key, row_table, L["table_labels"], L["exists_table"])

    md = [L["tables_title_md"], ""]
    txt = [L["tables_title_txt"], ""]
    if total == 0:
        md.append(L["tables_none"])
        txt.append(L["tables_none"])
        write(human_dir / "tables.md", md)
        write(human_dir / "tables.txt", txt)
        return total
    md += [L["tables_found"].format(n=total), ""]
    txt += [L["tables_found"].format(n=total), ""]
    headers = [L["difference"], "A", "B"]
    for t in torder:
        items = grouped.get(t, [])
        if not items:
            continue
        md += [f"## {L['table']} `{md_escape(t)}`", "", table_description_md(t), "", f"| {L['difference']} | A | B |", "|---|---|---|"]
        txt += [f"## {L['table']} `{t}`"]
        txt += table_description_txt(t)
        box_rows = []
        for (_k, diff, va, vb) in items:
            md.append(f"| {md_escape(diff)} | {md_code(va)} | {md_code(vb)} |")
            box_rows.append([diff, va, vb])
        md.append("")
        txt += box(headers, box_rows) + [""]
    write(human_dir / "tables.md", md)
    write(human_dir / "tables.txt", txt)
    return total

def make_server():
    rows_a = read_tsv(server_a_file)
    rows_b = read_tsv(server_b_file)
    a = {val(r, 0): val(r, 1) for r in rows_a}
    b = {val(r, 0): val(r, 1) for r in rows_b}
    order = []
    seen = set()
    for r in rows_a + rows_b:
        k = val(r, 0)
        if k not in seen:
            seen.add(k)
            order.append(k)
    rows = []
    for k in order:
        if a.get(k, "") != b.get(k, ""):
            rows.append([k, a.get(k, ""), b.get(k, "")])
    md = [L["server_title_md"], ""]
    txt = [L["server_title_txt"], ""]
    if not rows:
        md.append(L["server_none"])
        txt.append(L["server_none"])
    else:
        md += [L["server_found"].format(n=len(rows)), "", f"| {L['parameter']} | A | B |", "|---|---|---|"]
        for k, va, vb in rows:
            md.append(f"| {md_escape(k)} | {md_code(va)} | {md_code(vb)} |")
        txt += [L["server_found"].format(n=len(rows)), ""]
        txt += box([L["parameter"], "A", "B"], rows)
    write(human_dir / "server.md", md)
    write(human_dir / "server.txt", txt)
    return len(rows)

server_total = make_server()
tables_total = make_tables()
columns_total = make_columns()
indexes_total = make_indexes()

# Combined Markdown report.
md = [L["structure_title_md"], "", L["structure_intro"], ""]
for title, filename in [
    (L["section_server"], "server.md"),
    (L["section_tables"], "tables.md"),
    (L["section_columns"], "columns.md"),
    (L["section_indexes"], "indexes.md"),
]:
    md += [f"## {title}", ""]
    content = (human_dir / filename).read_text(encoding="utf-8", errors="replace").splitlines()
    # Drop title and following empty line.
    md += content[2:] if len(content) > 2 else content
    md.append("")
write(human_dir / "structure-differences.md", md)

# Combined terminal report.
txt = [L["structure_title_txt"], "", L["structure_intro"], ""]
for title, filename in [
    (L["section_server"], "server.txt"),
    (L["section_tables"], "tables.txt"),
    (L["section_columns"], "columns.txt"),
    (L["section_indexes"], "indexes.txt"),
]:
    txt += [f"## {title}", ""]
    content = (human_dir / filename).read_text(encoding="utf-8", errors="replace").splitlines()
    txt += content[2:] if len(content) > 2 else content
    txt.append("")
write(human_dir / "structure-differences.txt", txt)

# Machine-readable small stats for shell preview, if needed later.
write(human_dir / "human-summary.tsv", [
    f"server\t{server_total}",
    f"tables\t{tables_total}",
    f"columns\t{columns_total}",
    f"indexes\t{indexes_total}",
])
PYHUMAN
}

print_human_console_preview() {
    local columns_txt="$REPORT_HUMAN_DIR/columns.txt"
    local columns_md="$REPORT_HUMAN_DIR/columns.md"
    local indexes_txt="$REPORT_HUMAN_DIR/indexes.txt"
    local tables_txt="$REPORT_HUMAN_DIR/tables.txt"
    local combined_txt="$REPORT_HUMAN_DIR/structure-differences.txt"

    echo
    if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
        echo "👀 Короткий зрозумілий перегляд відмінностей"
        echo "============================================================"
        echo "Колонки — перші рядки terminal-звіту:"
    else
        echo "👀 Short human-readable difference preview"
        echo "============================================================"
        echo "Columns — first lines from the terminal report:"
    fi

    if [[ -s "$columns_txt" ]]; then
        sed -n '1,100p' "$columns_txt"
    elif [[ -s "$columns_md" ]]; then
        sed -n '1,100p' "$columns_md"
    else
        if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
            echo "Файл колонок порожній або не створений: $columns_txt"
        else
            echo "Column report is empty or missing: $columns_txt"
        fi
    fi

    echo
    if [[ "${UI_LANG_RESOLVED:-en}" == "uk" ]]; then
        echo "Повні звіти для термінала:"
        echo "  less '$combined_txt'"
        echo "  less '$columns_txt'"
        echo "  less '$indexes_txt'"
        echo "  less '$tables_txt'"
        echo
        echo "Markdown-звіти:"
        echo "  less '$REPORT_HUMAN_DIR/structure-differences.md'"
        echo "  less '$REPORT_HUMAN_DIR/columns.md'"
    else
        echo "Full terminal reports:"
        echo "  less '$combined_txt'"
        echo "  less '$columns_txt'"
        echo "  less '$indexes_txt'"
        echo "  less '$tables_txt'"
        echo
        echo "Markdown reports:"
        echo "  less '$REPORT_HUMAN_DIR/structure-differences.md'"
        echo "  less '$REPORT_HUMAN_DIR/columns.md'"
    fi
}

write_summary() {
    local summary_md="$1"
    local generated_at
    generated_at="$(date '+%Y-%m-%d %H:%M:%S %z')"

    {
        echo "# MySQL/MariaDB structure comparison report"
        echo
        echo "Generated: ${generated_at}"
        echo
        echo "## Databases"
        echo
        echo "| Side | Database | DB source | Config file | Config source |"
        echo "|---|---|---|---|---|"
        if [[ "$SINGLE_CONF_MODE" -eq 1 ]]; then
            echo "| A | \`${DB_A}\` | ${DB_A_SOURCE} | \`${CONF_A:-local mysql client config}\` / \`[client${CONF_A_SUFFIX}]\` | $([[ "$AUTO_CONF" -eq 1 ]] && echo 'auto single config' || echo 'manual single config') |"
            echo "| B | \`${DB_B}\` | ${DB_B_SOURCE} | \`${CONF_B:-local mysql client config}\` / \`[client${CONF_B_SUFFIX}]\` | $([[ "$AUTO_CONF" -eq 1 ]] && echo 'auto single config' || echo 'manual single config') |"
        else
            echo "| A | \`${DB_A}\` | ${DB_A_SOURCE} | \`${CONF_A:-local mysql client config}\` | $([[ "$AUTO_CONF_A" -eq 1 ]] && echo 'auto' || echo 'manual/local') |"
            echo "| B | \`${DB_B}\` | ${DB_B_SOURCE} | \`${CONF_B:-local mysql client config}\` | $([[ "$AUTO_CONF_B" -eq 1 ]] && echo 'auto' || echo 'manual/local') |"
        fi
        echo
        echo "## Normalization"
        echo
        echo "| Item | Mode |"
        echo "|---|---|"
        echo "| AUTO_INCREMENT | $([[ "$KEEP_AUTO_INCREMENT" -eq 1 ]] && echo 'compared' || echo 'ignored') |"
        echo "| DEFINER | $([[ "$KEEP_DEFINER" -eq 1 ]] && echo 'compared' || echo 'ignored') |"
        echo "| Database name in definitions | $([[ "$KEEP_DB_NAME" -eq 1 ]] && echo 'compared' || echo 'normalized to `__DB__`') |"
        echo
        echo "## Dump modes"
        echo
        echo "| Side | mysqldump mode |"
        echo "|---|---|"
        echo "| A | \`${DUMP_MODE_A:-unknown}\` |"
        echo "| B | \`${DUMP_MODE_B:-unknown}\` |"
        echo
        echo "## Result"
        echo
        if [[ "$DIFF_COUNT" -eq 0 ]]; then
            echo "✅ No differences were found in compared sections."
        else
            echo "⚠️ Differences were found in **${DIFF_COUNT}** section(s)."
        fi
        echo
        echo "## Sections"
        echo
        echo "| Section | Status | Lines A | Lines B | Diff file |"
        echo "|---|---:|---:|---:|---|"
        while IFS=$'\t' read -r label status lines_a lines_b diff_file; do
            [[ -n "${label:-}" ]] || continue
            echo "| ${label} | ${status} | ${lines_a} | ${lines_b} | \`${diff_file}\` |"
        done < "$SECTIONS_STATUS_FILE"
        echo
        echo "## Server information"
        echo
        echo "### A"
        echo
        echo '```text'
        cat "$REPORT_META_DIR/a.server.tsv" 2>/dev/null || true
        echo '```'
        echo
        echo "### B"
        echo
        echo '```text'
        cat "$REPORT_META_DIR/b.server.tsv" 2>/dev/null || true
        echo '```'
        echo
        echo "## Human-readable reports"
        echo
        echo "Terminal-friendly reports:"
        echo
        echo "- Main terminal report: \`${REPORT_HUMAN_DIR}/structure-differences.txt\`"
        echo "- Column differences by table/field: \`${REPORT_HUMAN_DIR}/columns.txt\`"
        echo "- Index differences by table/index: \`${REPORT_HUMAN_DIR}/indexes.txt\`"
        echo "- Table differences: \`${REPORT_HUMAN_DIR}/tables.txt\`"
        echo "- Server differences: \`${REPORT_HUMAN_DIR}/server.txt\`"
        echo
        echo "Markdown reports:"
        echo
        echo "- Main Markdown report: \`${REPORT_HUMAN_DIR}/structure-differences.md\`"
        echo "- Column differences by table/field: \`${REPORT_HUMAN_DIR}/columns.md\`"
        echo "- Index differences by table/index: \`${REPORT_HUMAN_DIR}/indexes.md\`"
        echo "- Table differences: \`${REPORT_HUMAN_DIR}/tables.md\`"
        echo "- Server differences: \`${REPORT_HUMAN_DIR}/server.md\`"
        echo
        echo "## Important technical files"
        echo
        echo "- Full normalized schema diff: \`${REPORT_DIFF_DIR}/schema.diff\`"
        echo "- Column diff: \`${REPORT_DIFF_DIR}/columns.diff\`"
        echo "- Index diff: \`${REPORT_DIFF_DIR}/indexes.diff\`"
        echo "- Foreign key diff: \`${REPORT_DIFF_DIR}/foreign_keys.diff\`"
        echo "- Raw dumps: \`${REPORT_RAW_DIR}/\`"
        echo "- Normalized dumps: \`${REPORT_DUMP_DIR}/\`"
        echo "- Metadata exports: \`${REPORT_META_DIR}/\`"
    } > "$summary_md"
}

main() {
    parse_args "$@"

    auto_detect_single_conf
    auto_detect_confs
    resolve_db_names_from_confs

    if [[ "$SSL_MODE_SOURCE" == "default" ]]; then
        local ssl_from_conf=""
        if [[ "$SINGLE_CONF_MODE" -eq 1 && -n "${CONF:-}" ]]; then
            ssl_from_conf="$(read_ssl_mode_from_conf "$CONF" || true)"
        elif [[ -n "${CONF_A:-}" ]]; then
            ssl_from_conf="$(read_ssl_mode_from_conf "$CONF_A" || true)"
        fi
        if [[ -n "$ssl_from_conf" ]]; then
            SSL_MODE="$ssl_from_conf"
            SSL_MODE_SOURCE="config"
        else
            SSL_MODE="$(normalize_ssl_mode "$SSL_MODE")"
        fi
    fi

    if [[ "$UI_LANG_SOURCE" == "default" ]]; then
        local lang_from_conf=""
        if [[ "$SINGLE_CONF_MODE" -eq 1 && -n "${CONF:-}" ]]; then
            lang_from_conf="$(read_ui_lang_from_conf "$CONF" || true)"
        elif [[ -n "${CONF_A:-}" ]]; then
            lang_from_conf="$(read_ui_lang_from_conf "$CONF_A" || true)"
        fi
        if [[ -n "$lang_from_conf" ]]; then
            UI_LANG="$lang_from_conf"
            UI_LANG_SOURCE="config"
        fi
    fi
    if [[ "$CLIENT_CHARSET_SOURCE" == "default" ]]; then
        local charset_from_conf=""
        if [[ "$SINGLE_CONF_MODE" -eq 1 && -n "${CONF:-}" ]]; then
            charset_from_conf="$(read_client_charset_from_conf "$CONF" || true)"
        elif [[ -n "${CONF_A:-}" ]]; then
            charset_from_conf="$(read_client_charset_from_conf "$CONF_A" || true)"
        fi
        if [[ -n "$charset_from_conf" ]]; then
            CLIENT_CHARSET="$charset_from_conf"
            CLIENT_CHARSET_SOURCE="config"
        fi
    fi

    if [[ "$ENCODING_FIX_SOURCE" == "default" ]]; then
        local encoding_fix_from_conf=""
        if [[ "$SINGLE_CONF_MODE" -eq 1 && -n "${CONF:-}" ]]; then
            encoding_fix_from_conf="$(read_encoding_fix_from_conf "$CONF" || true)"
        elif [[ -n "${CONF_A:-}" ]]; then
            encoding_fix_from_conf="$(read_encoding_fix_from_conf "$CONF_A" || true)"
        fi
        if [[ -n "$encoding_fix_from_conf" ]]; then
            ENCODING_FIX="$encoding_fix_from_conf"
            ENCODING_FIX_SOURCE="config"
        else
            ENCODING_FIX="$(normalize_encoding_fix_mode "$ENCODING_FIX")"
        fi
    fi

    if [[ "$SOURCE_CHARSET_SOURCE" == "default" ]]; then
        local source_charset_from_conf=""
        if [[ "$SINGLE_CONF_MODE" -eq 1 && -n "${CONF:-}" ]]; then
            source_charset_from_conf="$(read_source_charset_from_conf "$CONF" || true)"
        elif [[ -n "${CONF_A:-}" ]]; then
            source_charset_from_conf="$(read_source_charset_from_conf "$CONF_A" || true)"
        fi
        if [[ -n "$source_charset_from_conf" ]]; then
            SOURCE_CHARSET="$source_charset_from_conf"
            SOURCE_CHARSET_SOURCE="config"
        fi
    fi

    detect_ui_lang

    [[ -n "$DB_A" ]] || die "Missing database A name. Use --db-a NAME or set db-a under [compare_mysql_structure] in the config."
    [[ -n "$DB_B" ]] || die "Missing database B name. Use --db-b NAME or set db-b under [compare_mysql_structure] in the config."

    if [[ "$SINGLE_CONF_MODE" -eq 1 ]]; then
        check_conf_file "config" "$CONF_A"
    else
        check_conf_file "A" "$CONF_A"
        check_conf_file "B" "$CONF_B"
    fi

    choose_mysql_tools
    need_cmd diff
    need_cmd perl
    need_cmd sed
    need_cmd grep
    need_cmd wc
    need_cmd date
    need_cmd awk

    local safe_a safe_b
    safe_a="$(safe_name "$DB_A")"
    safe_b="$(safe_name "$DB_B")"

    if [[ -z "$OUT_DIR" ]]; then
        OUT_DIR="./mysql-structure-compare-${safe_a}-vs-${safe_b}-$(date +%Y%m%d-%H%M%S)"
    fi

    # Export these for write_summary.
    REPORT_RAW_DIR="$OUT_DIR/raw"
    REPORT_DUMP_DIR="$OUT_DIR/dump"
    REPORT_META_DIR="$OUT_DIR/metadata"
    REPORT_DIFF_DIR="$OUT_DIR/diff"
    REPORT_TMP_DIR="$OUT_DIR/tmp"
    REPORT_HUMAN_DIR="$OUT_DIR/human"
    export REPORT_RAW_DIR REPORT_DUMP_DIR REPORT_META_DIR REPORT_DIFF_DIR REPORT_TMP_DIR REPORT_HUMAN_DIR

    mkdir -p "$REPORT_RAW_DIR" "$REPORT_DUMP_DIR" "$REPORT_META_DIR" "$REPORT_DIFF_DIR" "$REPORT_TMP_DIR" "$REPORT_HUMAN_DIR"
    SECTIONS_STATUS_FILE="$REPORT_TMP_DIR/sections.tsv"
    : > "$SECTIONS_STATUS_FILE"

    log "============================================================"
    log_i18n " MySQL/MariaDB structure comparison" " Порівняння структури MySQL/MariaDB"
    log "============================================================"
    log_i18n "Database A   : $DB_A ($DB_A_SOURCE)" "База A       : $DB_A ($DB_A_SOURCE)"
    log_i18n "Database B   : $DB_B ($DB_B_SOURCE)" "База B       : $DB_B ($DB_B_SOURCE)"
    if [[ "$SINGLE_CONF_MODE" -eq 1 ]]; then
        log_i18n "Config       : ${CONF:-$CONF_A} $([[ "$AUTO_CONF" -eq 1 ]] && echo '(auto)')" "Конфіг       : ${CONF:-$CONF_A} $([[ "$AUTO_CONF" -eq 1 ]] && echo '(auto)')"
        log_i18n "Group A      : [client${CONF_A_SUFFIX}]" "Група A      : [client${CONF_A_SUFFIX}]"
        log_i18n "Group B      : [client${CONF_B_SUFFIX}]" "Група B      : [client${CONF_B_SUFFIX}]"
    else
        log_i18n "Conf A       : ${CONF_A:-local mysql client config} $([[ "$AUTO_CONF_A" -eq 1 ]] && echo '(auto)')" "Конфіг A     : ${CONF_A:-локальний mysql client config} $([[ "$AUTO_CONF_A" -eq 1 ]] && echo '(auto)')"
        log_i18n "Conf B       : ${CONF_B:-local mysql client config} $([[ "$AUTO_CONF_B" -eq 1 ]] && echo '(auto)')" "Конфіг B     : ${CONF_B:-локальний mysql client config} $([[ "$AUTO_CONF_B" -eq 1 ]] && echo '(auto)')"
    fi
    log_i18n "Search dir 1 : $SCRIPT_DIR" "Пошук dir 1 : $SCRIPT_DIR"
    if [[ "$RUN_DIR" != "$SCRIPT_DIR" ]]; then
        log_i18n "Search dir 2 : $RUN_DIR" "Пошук dir 2 : $RUN_DIR"
    fi
    log_i18n "Report dir   : $OUT_DIR" "Звіт dir     : $OUT_DIR"
    log_i18n "AUTO_INC     : $([[ "$KEEP_AUTO_INCREMENT" -eq 1 ]] && echo 'compared' || echo 'ignored')" "AUTO_INC     : $([[ "$KEEP_AUTO_INCREMENT" -eq 1 ]] && echo 'порівнюється' || echo 'ігнорується')"
    log_i18n "DEFINER      : $([[ "$KEEP_DEFINER" -eq 1 ]] && echo 'compared' || echo 'ignored')" "DEFINER      : $([[ "$KEEP_DEFINER" -eq 1 ]] && echo 'порівнюється' || echo 'ігнорується')"
    log_i18n "DB name refs : $([[ "$KEEP_DB_NAME" -eq 1 ]] && echo 'compared' || echo 'normalized')" "Назви БД     : $([[ "$KEEP_DB_NAME" -eq 1 ]] && echo 'порівнюються' || echo 'нормалізуються')"
    log_i18n "SSL mode     : $SSL_MODE ($SSL_MODE_SOURCE)" "SSL режим    : $SSL_MODE ($SSL_MODE_SOURCE)"
    log_i18n "Client charset: $CLIENT_CHARSET ($CLIENT_CHARSET_SOURCE)" "Кодування клієнта: $CLIENT_CHARSET ($CLIENT_CHARSET_SOURCE)"
    log_i18n "Encoding fix : $ENCODING_FIX, fallback=$SOURCE_CHARSET ($ENCODING_FIX_SOURCE/$SOURCE_CHARSET_SOURCE)" "Виправлення кодування: $ENCODING_FIX, fallback=$SOURCE_CHARSET ($ENCODING_FIX_SOURCE/$SOURCE_CHARSET_SOURCE)"
    log_i18n "Client       : $MYSQL_BIN" "Клієнт       : $MYSQL_BIN"
    log_i18n "Dump tool    : $MYSQLDUMP_BIN" "Dump tool    : $MYSQLDUMP_BIN"
    log "============================================================"
    echo

    log_i18n "🔌 Checking MySQL connectivity..." "🔌 Перевіряю підключення до MySQL..."
    check_mysql_connection "A" "$CONF_A" "$CONF_A_SUFFIX" "$REPORT_TMP_DIR/connect-a.err" || exit 1
    check_mysql_connection "B" "$CONF_B" "$CONF_B_SUFFIX" "$REPORT_TMP_DIR/connect-b.err" || exit 1
    ok_i18n "Connection check passed." "Підключення перевірено."

    local db_a_sql db_b_sql
    db_a_sql="$(sql_quote "$DB_A")"
    db_b_sql="$(sql_quote "$DB_B")"

    mysql_run "$CONF_A" "$CONF_A_SUFFIX" "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = ${db_a_sql};" | grep -Fxq "$DB_A" \
        || die "Database A not found: $DB_A"
    mysql_run "$CONF_B" "$CONF_B_SUFFIX" "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = ${db_b_sql};" | grep -Fxq "$DB_B" \
        || die "Database B not found: $DB_B"
    ok_i18n "Both databases exist." "Обидві бази існують."

    echo
    export_server_info "$CONF_A" "$CONF_A_SUFFIX" "A" "$REPORT_META_DIR/a.server.tsv"
    export_server_info "$CONF_B" "$CONF_B_SUFFIX" "B" "$REPORT_META_DIR/b.server.tsv"

    echo
    mysqldump_schema "$CONF_A" "$CONF_A_SUFFIX" "$DB_A" "$REPORT_RAW_DIR/a.schema.raw.sql"
    mysqldump_schema "$CONF_B" "$CONF_B_SUFFIX" "$DB_B" "$REPORT_RAW_DIR/b.schema.raw.sql"

    DUMP_MODE_A="$(cat "$REPORT_RAW_DIR/a.schema.raw.sql.mode" 2>/dev/null || echo unknown)"
    DUMP_MODE_B="$(cat "$REPORT_RAW_DIR/b.schema.raw.sql.mode" 2>/dev/null || echo unknown)"
    export DUMP_MODE_A DUMP_MODE_B

    if [[ "$DUMP_MODE_A" != "$DUMP_MODE_B" ]]; then
        warn_i18n "Schema dump modes differ: A=${DUMP_MODE_A}, B=${DUMP_MODE_B}. The schema diff will be marked as SKIP to avoid false noise." "Режими schema dump різні: A=${DUMP_MODE_A}, B=${DUMP_MODE_B}. schema diff буде SKIP, щоб не показувати фальшивий шум."
        warn_i18n "Use the human reports and INFORMATION_SCHEMA sections for real table/column/index differences." "Для реальних відмінностей таблиць/колонок/індексів використовуй human-звіти та INFORMATION_SCHEMA."
    fi

    log_i18n "🧹 Normalizing schema dumps..." "🧹 Нормалізую schema dumps..."
    normalize_text_file "$REPORT_RAW_DIR/a.schema.raw.sql" "$REPORT_DUMP_DIR/a.schema.normalized.sql" "$DB_A"
    normalize_text_file "$REPORT_RAW_DIR/b.schema.raw.sql" "$REPORT_DUMP_DIR/b.schema.normalized.sql" "$DB_B"

    echo
    export_metadata "$CONF_A" "$CONF_A_SUFFIX" "$DB_A" "a" "$REPORT_META_DIR"
    export_metadata "$CONF_B" "$CONF_B_SUFFIX" "$DB_B" "b" "$REPORT_META_DIR"

    echo
    log_i18n "🔍 Comparing exported structures..." "🔍 Порівнюю експортовані структури..."

    if [[ "${DUMP_MODE_A:-unknown}" == "skipped" || "${DUMP_MODE_B:-unknown}" == "skipped" ]]; then
        make_skipped "schema" "$REPORT_DUMP_DIR/a.schema.normalized.sql" "$REPORT_DUMP_DIR/b.schema.normalized.sql" "$REPORT_DIFF_DIR/schema.diff" \
            "Schema dump was skipped because mysqldump/mariadb-dump was incompatible or failed: A=${DUMP_MODE_A:-unknown}, B=${DUMP_MODE_B:-unknown}. Use the human reports generated from INFORMATION_SCHEMA."
    elif [[ "${DUMP_MODE_A:-unknown}" == "${DUMP_MODE_B:-unknown}" ]]; then
        make_diff "schema" "$REPORT_DUMP_DIR/a.schema.normalized.sql" "$REPORT_DUMP_DIR/b.schema.normalized.sql" "$REPORT_DIFF_DIR/schema.diff"
    else
        make_skipped "schema" "$REPORT_DUMP_DIR/a.schema.normalized.sql" "$REPORT_DUMP_DIR/b.schema.normalized.sql" "$REPORT_DIFF_DIR/schema.diff" \
            "Schema dumps were produced with different modes: A=${DUMP_MODE_A:-unknown}, B=${DUMP_MODE_B:-unknown}. Comparing them would create false differences."
    fi

    make_diff "server" "$REPORT_META_DIR/a.server.tsv" "$REPORT_META_DIR/b.server.tsv" "$REPORT_DIFF_DIR/server.diff"
    compare_metadata_section "tables" "$REPORT_META_DIR/a.tables.tsv" "$REPORT_META_DIR/b.tables.tsv" "$REPORT_DIFF_DIR/tables.diff"
    compare_metadata_section "columns" "$REPORT_META_DIR/a.columns.tsv" "$REPORT_META_DIR/b.columns.tsv" "$REPORT_DIFF_DIR/columns.diff"
    compare_metadata_section "indexes" "$REPORT_META_DIR/a.indexes.tsv" "$REPORT_META_DIR/b.indexes.tsv" "$REPORT_DIFF_DIR/indexes.diff"
    compare_metadata_section "foreign_keys" "$REPORT_META_DIR/a.foreign_keys.tsv" "$REPORT_META_DIR/b.foreign_keys.tsv" "$REPORT_DIFF_DIR/foreign_keys.diff"
    compare_metadata_section "views" "$REPORT_META_DIR/a.views.tsv" "$REPORT_META_DIR/b.views.tsv" "$REPORT_DIFF_DIR/views.diff"
    compare_metadata_section "triggers" "$REPORT_META_DIR/a.triggers.tsv" "$REPORT_META_DIR/b.triggers.tsv" "$REPORT_DIFF_DIR/triggers.diff"
    compare_metadata_section "routines" "$REPORT_META_DIR/a.routines.tsv" "$REPORT_META_DIR/b.routines.tsv" "$REPORT_DIFF_DIR/routines.diff"
    compare_metadata_section "routine_parameters" "$REPORT_META_DIR/a.routine_parameters.tsv" "$REPORT_META_DIR/b.routine_parameters.tsv" "$REPORT_DIFF_DIR/routine_parameters.diff"
    compare_metadata_section "events" "$REPORT_META_DIR/a.events.tsv" "$REPORT_META_DIR/b.events.tsv" "$REPORT_DIFF_DIR/events.diff"

    write_human_reports "$REPORT_HUMAN_DIR"
    write_summary "$OUT_DIR/summary.md"
    print_human_console_preview

    echo
    log "============================================================"
    log_i18n " Summary" " Підсумок"
    log "============================================================"
    if [[ "$DIFF_COUNT" -eq 0 ]]; then
        ok_i18n "No differences found in compared sections." "Відмінностей у порівнюваних секціях не знайдено."
    else
        warn_i18n "Differences found in $DIFF_COUNT section(s)." "Знайдено відмінності у $DIFF_COUNT секції(ях)."
    fi
    echo
    log_i18n "📁 Report directory:" "📁 Каталог звіту:"
    log "   $OUT_DIR"
    log_i18n "📄 Summary:" "📄 Підсумок:"
    log "   $OUT_DIR/summary.md"
    log_i18n "👀 Human-readable terminal report:" "👀 Зрозумілий terminal-звіт:"
    log "   $REPORT_HUMAN_DIR/structure-differences.txt"
    log_i18n "📝 Human-readable Markdown report:" "📝 Зрозумілий Markdown-звіт:"
    log "   $REPORT_HUMAN_DIR/structure-differences.md"
    log_i18n "🔎 Main diff:" "🔎 Основний diff:"
    log "   $REPORT_DIFF_DIR/schema.diff"
    echo
    log_i18n "Useful commands:" "Корисні команди:"
    log "   less '$REPORT_HUMAN_DIR/structure-differences.txt'"
    log "   less '$REPORT_HUMAN_DIR/columns.txt'"
    log "   less '$REPORT_HUMAN_DIR/indexes.txt'"
    log "   less '$OUT_DIR/summary.md'"
    echo
    ok_i18n "Done." "Готово."

    if [[ "$FAIL_ON_DIFF" -eq 1 && "$DIFF_COUNT" -gt 0 ]]; then
        exit 2
    fi
}

main "$@"
