#!/usr/bin/env bash
# Apply all Supabase migrations to a scratch PostgreSQL 17 server and run the
# tests in supabase/tests plus the scenario in this folder.
#
# See README.md. The server and its data live in a temp folder, and the
# script stops the server at the end.
#
# Usage: [VERBOSE=1] tools/db_harness/run.sh [test-file ...]
#   With no arguments, the script runs every file in supabase/tests and
#   tools/db_harness/scenario.sql.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
PG_BIN="${PG_BIN:-/opt/homebrew/opt/postgresql@17/bin}"  # CI: /usr/lib/postgresql/17/bin
PORT="${PGPORT_HARNESS:-54329}"
# A template with X's works with both BSD (macOS) and GNU (Linux) mktemp.
DATA="$(mktemp -d "${TMPDIR:-/tmp}/wty_db_harness.XXXXXX")"
LOG="$DATA/server.log"
DB=harness

export PATH="$PG_BIN:$PATH"
PSQL=(psql -X -q -h "$DATA" -p "$PORT" -d "$DB" -v ON_ERROR_STOP=1 --no-psqlrc)

cleanup() {
  pg_ctl -D "$DATA/pg" -m fast stop >/dev/null 2>&1 || true
  rm -rf "$DATA"
}
trap cleanup EXIT

initdb -D "$DATA/pg" -U postgres --auth=trust >/dev/null || exit 1
pg_ctl -D "$DATA/pg" -l "$LOG" -o "-p $PORT -k $DATA -c listen_addresses=''" -w start >/dev/null || {
  cat "$LOG"; exit 1;
}
export PGUSER=postgres
createdb -h "$DATA" -p "$PORT" "$DB" || exit 1
psql -X -q -h "$DATA" -p "$PORT" -d "$DB" -c \
  "alter database $DB set search_path = \"\$user\", public, extensions" || exit 1

# These extensions do not exist here. stubs.sql and pgtap_shim.sql make
# their objects instead.
strip_ext() {
  perl -pe 's/^\s*create extension if not exists (pg_net|supabase_vault|pg_cron|pgtap)\b.*;/-- (harness) $&/i' "$1"
}

echo "== stubs"
"${PSQL[@]}" -c "set client_min_messages = error" -f "$HERE/stubs.sql" >/dev/null || exit 1
"${PSQL[@]}" -f "$HERE/pgtap_shim.sql" || exit 1

echo "== migrations"
for f in "$ROOT"/supabase/migrations/*.sql; do
  if ! strip_ext "$f" | "${PSQL[@]}" >"$DATA/out.txt" 2>&1; then
    echo "FAILED: $(basename "$f")"
    cat "$DATA/out.txt"
    exit 1
  fi
  echo "ok   $(basename "$f")"
done

if [ "$#" -gt 0 ]; then
  files=("$@")
else
  files=("$ROOT"/supabase/tests/*.sql "$HERE/scenario.sql")
fi

echo "== tests"
failed=0
for f in "${files[@]}"; do
  out="$(strip_ext "$f" | psql -X -h "$DATA" -p "$PORT" -d "$DB" -v ON_ERROR_STOP=1 \
    --no-psqlrc -t -A 2>&1)"
  status=$?
  if [ -n "${VERBOSE:-}" ]; then echo "$out"; fi
  if [ $status -ne 0 ] || grep -q "^not ok" <<<"$out" || grep -q "^# Looks like" <<<"$out"; then
    echo "FAIL $(basename "$f")"
    grep -E "^(not ok|#|psql:|ERROR)" <<<"$out" | head -60
    failed=$((failed + 1))
  else
    echo "pass $(basename "$f") ($(grep -c '^ok' <<<"$out") checks)"
  fi
done

if [ $failed -gt 0 ]; then
  echo "== $failed file(s) failed"
  exit 1
fi
echo "== all passed"
