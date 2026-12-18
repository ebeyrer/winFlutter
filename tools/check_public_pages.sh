#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
for page in web_invite/{,privacy/,terms/,support/}index.html; do
  test -s "$page" || { echo "Missing $page"; exit 1; }
done
pattern='[A-Z][A-Z0-9]*(_[A-Z0-9]+)+|\b(TODO|FIXME|TBD|PLACEHOLDER|CHANGEME)\b|example\.(invalid|com|org)|\{\{[^}]+\}\}'
if LC_ALL=C grep -rnE "$pattern" web_invite; then
  echo 'Fill in the public page placeholders above.'
  exit 1
else
  test "$?" = 1
fi
