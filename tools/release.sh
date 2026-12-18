#!/usr/bin/env bash
# Build a checked iOS release archive of Win the Year.
#
# Every check below stops a failure we know about. docs/RELEASE_CHECKLIST.md
# lists them with the reason for each, and the items a person must still check.
#
# Usage:
#   tools/release.sh [--dry-run] [--env PATH] [--build-number N]
#
#   --dry-run         Run every check, but do not change pubspec.yaml and do
#                     not build. Keeps going after a failure, so you see them all.
#   --env PATH        The release env file (default: assets/env).
#   --build-number N  Use build number N. Default: the current one plus 1.
#
# How the env reaches the app: lib/app/env.dart reads --dart-define values
# first, then the bundled assets/env. This script passes the env file with
# --dart-define-from-file, so the values compiled into the app are exactly the
# ones checked here, whichever assets/env happens to be in the tree. It also
# lets the check after the build find the privacy URL in the binary.
#
# The script never prints env values, only key names.

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

EXPECTED_BUNDLE_ID="com.wintheyear.app"
ARCHIVE="build/ios/archive/Runner.xcarchive"
APP="$ARCHIVE/Products/Applications/Runner.app"

dry_run=0
env_file="assets/env"
build_number=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --env) env_file="${2:-}"; shift ;;
    --build-number) build_number="${2:-}"; shift ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

failures=0

ok()   { echo "  ok    $*"; }
warn() { echo "  WARN  $*"; }
fail() {
  echo "  FAIL  $*"
  failures=$((failures + 1))
}
step() { echo; echo "== $*"; }

# In a real run, stop at the end of the first stage that failed. A dry run
# keeps going, so it reports everything at once.
stop_if_failed() {
  if [ "$failures" -gt 0 ] && [ "$dry_run" -eq 0 ]; then
    echo
    echo "Stopped: $failures check(s) failed. Nothing was built."
    exit 1
  fi
}

# The value of KEY in the env file: the last KEY=value line, without
# surrounding spaces or quotes. Empty if the key is missing.
env_value() {
  grep -E "^[[:space:]]*$1[[:space:]]*=" "$env_file" 2>/dev/null | tail -n 1 \
    | sed -E 's/^[^=]*=//; s/^[[:space:]]+//; s/[[:space:]]+$//' \
    | sed -E 's/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'
}

# The HTTP status of a URL after redirects, or 000 if there was no answer.
# Some hosts refuse HEAD, so a non-200 HEAD is retried with GET.
http_status() {
  local code
  code="$(curl -sI -L -o /dev/null -w '%{http_code}' --max-time 15 "$1" || true)"
  if [ "$code" != "200" ]; then
    code="$(curl -s -L -o /dev/null -w '%{http_code}' --max-time 15 "$1" || true)"
  fi
  echo "${code:-000}"
}

# --- 1. Env file ------------------------------------------------------------
step "Env file ($env_file)"

if [ ! -f "$env_file" ]; then
  fail "$env_file not found. Copy assets/env.example to it, or pass --env PATH."
  echo
  echo "Stopped: no env file."
  exit 1
fi

# A missing PRIVACY_POLICY_URL or INVITE_BASE_URL makes the release build
# show "can't start" (lib/app/env.dart, missingReleaseConfig). The Supabase
# keys are needed to sign in at all.
if [[ -z "$(env_value SENTRY_DSN)" ]]; then
  warn "SENTRY_DSN is missing. Crash reporting defaults to off."
fi

for key in SUPABASE_URL SUPABASE_ANON_KEY PRIVACY_POLICY_URL INVITE_BASE_URL; do
  if [ -n "$(env_value "$key")" ]; then
    ok "$key is set"
  else
    fail "$key is missing or empty"
  fi
done

# The app's terms of use. Without it the app links Apple's standard EULA, but
# the app has user content, so App Review expects custom terms (guideline 1.2).
if [ -n "$(env_value TERMS_URL)" ]; then
  ok "TERMS_URL is set"
else
  warn "TERMS_URL is not set: the app will link Apple's standard EULA"
fi

# Demo mode signs in a fake local user. Release builds ignore it, but a
# release env that turns it on is a mistake to fix, not to rely on.
demo="$(env_value DEMO_MODE | tr '[:upper:]' '[:lower:]')"
if [ -z "$demo" ] || [ "$demo" = "false" ]; then
  ok "DEMO_MODE is false or unset"
else
  fail "DEMO_MODE must be false for a release"
fi

invite="$(env_value INVITE_BASE_URL)"
case "$invite" in
  *example.invalid*) fail "INVITE_BASE_URL is still the example.invalid placeholder" ;;
esac

# Everything in assets/ ships inside the app, and the env values are compiled
# in. Only the anon key may be there (RLS protects the data). A service role
# key would give anyone full access to the database.
anon="$(env_value SUPABASE_ANON_KEY)"
case "$anon" in
  sb_secret_*) fail "SUPABASE_ANON_KEY is a secret key (sb_secret_), not the anon key" ;;
  eyJ*.*.*)
    payload="$(printf '%s' "$anon" | cut -d. -f2 | tr '_-' '/+')"
    while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
    if printf '%s' "$payload" | base64 -D 2>/dev/null | grep -q '"service_role"'; then
      fail "SUPABASE_ANON_KEY is a service_role key, not the anon key"
    else
      ok "SUPABASE_ANON_KEY is not a service_role key"
    fi
    ;;
  "") ;;
  *) ok "SUPABASE_ANON_KEY is not a secret key" ;;
esac
if grep -q -E 'SERVICE_ROLE|sb_secret_|OPENAI_API_KEY|sk-(proj-)?[A-Za-z0-9_-]{20,}|PRIVATE KEY' "$env_file"; then
  fail "$env_file holds a server secret (service role, OpenAI or private key). It would ship in the app."
else
  ok "no server secret in $env_file"
fi

if [ "$env_file" != "assets/env" ] && [ -f assets/env ]; then
  warn "assets/env also exists and ships in the app. Its values lose to --env, but keep it free of secrets."
fi

stop_if_failed

# --- 2. Public URLs ---------------------------------------------------------
step "Public URLs"

# App Review opens the privacy and terms links (guidelines 5.1.1 and 1.2).
# A 404 there is a rejection.
privacy="$(env_value PRIVACY_POLICY_URL)"
terms="$(env_value TERMS_URL)"
terms_label="TERMS_URL"
if [ -z "$terms" ]; then
  terms="https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
  terms_label="TERMS_URL (Apple EULA default)"
fi
for pair in "PRIVACY_POLICY_URL|$privacy" "$terms_label|$terms"; do
  name="${pair%%|*}"
  url="${pair#*|}"
  [ -z "$url" ] && continue
  code="$(http_status "$url")"
  if [ "$code" = "200" ]; then ok "$name answers 200"; else fail "$name answers $code (want 200)"; fi
done

# Invite links are <INVITE_BASE_URL><username>. On GitHub Pages the invite
# page is served as the 404 page, so only check that the host answers.
if [ -n "$invite" ]; then
  case "$invite" in
    https://*/) ;;
    *) fail "INVITE_BASE_URL must start with https:// and end with /" ;;
  esac
  code="$(http_status "${invite}release-check")"
  if [ "$code" = "000" ] || [ "${code:0:1}" = "5" ]; then
    fail "INVITE_BASE_URL host does not answer ($code)"
  else
    ok "INVITE_BASE_URL host answers ($code)"
  fi
fi

# A paused or wrong Supabase project means nobody can sign in. (Free plan
# projects pause when idle.) The key is sent in a header read from a pipe,
# so it does not show up in the process list.
supabase_url="$(env_value SUPABASE_URL)"
if [ -n "$supabase_url" ] && [ -n "$anon" ]; then
  code="$(printf 'apikey: %s\n' "$anon" \
    | curl -s -o /dev/null -w '%{http_code}' --max-time 15 -H @- \
      "${supabase_url%/}/auth/v1/health" || true)"
  if [ "$code" = "200" ]; then ok "Supabase auth answers 200"; else fail "Supabase auth answers ${code:-000} (want 200)"; fi
fi

stop_if_failed

# --- 3. Project files -------------------------------------------------------
step "Project files"

# Apple rejects uploads without a valid privacy manifest (since May 2024).
if plutil -lint ios/Runner/PrivacyInfo.xcprivacy >/dev/null 2>&1; then
  ok "ios/Runner/PrivacyInfo.xcprivacy is a valid plist"
else
  fail "ios/Runner/PrivacyInfo.xcprivacy is missing or invalid"
fi

# Universal links only open the app if the site's file names this bundle id.
if grep -q "\.$EXPECTED_BUNDLE_ID\"" web_invite/.well-known/apple-app-site-association; then
  ok "apple-app-site-association names $EXPECTED_BUNDLE_ID"
else
  fail "web_invite/.well-known/apple-app-site-association does not name $EXPECTED_BUNDLE_ID"
fi

# The archive should match a commit, so a crash report from build N can be
# traced to its source.
if [ -n "$(git status --porcelain)" ]; then
  if [ "$dry_run" -eq 1 ]; then
    warn "uncommitted changes (a real run stops here)"
  else
    fail "uncommitted changes: commit or stash them first"
  fi
else
  ok "working tree is clean"
fi

if tools/secret_scan/run.sh >/dev/null 2>&1; then
  ok "tools/secret_scan/run.sh passes"
else
  fail "tools/secret_scan/run.sh found a secret (run it to see where)"
fi

stop_if_failed

# --- 4. Version -------------------------------------------------------------
step "Version"

# App Store Connect refuses a build number it already has for this version.
version_line="$(grep -E '^version:' pubspec.yaml)"
version="$(echo "$version_line" | sed -E 's/^version:[[:space:]]*([0-9.]+)\+([0-9]+).*/\1/')"
current="$(echo "$version_line" | sed -E 's/^version:[[:space:]]*([0-9.]+)\+([0-9]+).*/\2/')"
if ! [[ "$current" =~ ^[0-9]+$ ]]; then
  fail "pubspec.yaml version is not NAME+NUMBER: $version_line"
  stop_if_failed
  current=0
fi
[ -z "$build_number" ] && build_number=$((current + 1))
if ! [[ "$build_number" =~ ^[0-9]+$ ]] || [ "$build_number" -le "$current" ]; then
  fail "build number must be a whole number above $current (got $build_number)"
else
  ok "$version+$current -> $version+$build_number"
fi
stop_if_failed

# --- 5. Analyze and test ----------------------------------------------------
step "flutter analyze and flutter test"

# The same commands as CI. The tests include test/app/env_release_test.dart
# (release config rules) and test/platform/release_permissions_test.dart
# (usage strings, export compliance key).
log="$(mktemp)"
if flutter analyze --no-fatal-infos >"$log" 2>&1; then
  ok "flutter analyze (no errors or warnings; infos are allowed, as in CI)"
else
  tail -n 20 "$log"
  fail "flutter analyze"
fi
if flutter test >"$log" 2>&1; then
  ok "flutter test ($(tail -n 1 "$log" | sed -E 's/.*(\+[0-9]+).*/\1 passed/'))"
else
  grep -E 'FAILED|Some tests failed|\[E\]' "$log" | tail -n 20
  fail "flutter test"
fi
rm -f "$log"

if [ "$dry_run" -eq 1 ]; then
  echo
  if [ "$failures" -gt 0 ]; then
    echo "Dry run: $failures check(s) failed. Fix them before a real run."
    exit 1
  fi
  echo "Dry run: all checks passed. Run without --dry-run to build $version+$build_number."
  exit 0
fi
stop_if_failed

# --- 6. Build ---------------------------------------------------------------
step "Build $version+$build_number"

sed -i '' -E "s/^version:.*/version: $version+$build_number/" pubspec.yaml
ok "pubspec.yaml is now $version+$build_number"

rm -rf "$ARCHIVE"
# flutter build ipa also tries to export an .ipa. That step can fail on
# signing even when the archive is fine, so judge by the archive.
flutter build ipa --release \
  --dart-define-from-file="$env_file" \
  --build-name="$version" --build-number="$build_number"
if [ ! -d "$APP" ]; then
  fail "no archive at $ARCHIVE"
  stop_if_failed
fi

# --- 7. Check the archive ---------------------------------------------------
step "Check the archive"

plist="$APP/Info.plist"
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null; }

[ "$(read_plist CFBundleIdentifier)" = "$EXPECTED_BUNDLE_ID" ] \
  && ok "bundle id $EXPECTED_BUNDLE_ID" \
  || fail "bundle id is $(read_plist CFBundleIdentifier), want $EXPECTED_BUNDLE_ID"
[ "$(read_plist CFBundleShortVersionString)" = "$version" ] \
  && ok "version $version" \
  || fail "version is $(read_plist CFBundleShortVersionString), want $version"
[ "$(read_plist CFBundleVersion)" = "$build_number" ] \
  && ok "build $build_number" \
  || fail "build is $(read_plist CFBundleVersion), want $build_number"
# Without this key every upload waits on the export compliance question.
[ "$(read_plist ITSAppUsesNonExemptEncryption)" = "false" ] \
  && ok "ITSAppUsesNonExemptEncryption is false" \
  || fail "ITSAppUsesNonExemptEncryption is not false"
[ -f "$APP/PrivacyInfo.xcprivacy" ] \
  && ok "PrivacyInfo.xcprivacy is in the app" \
  || fail "PrivacyInfo.xcprivacy is not in the app"

# The compiled Dart code must hold the real privacy URL, and no placeholder
# invite link anywhere in the app.
dart_binary="$APP/Frameworks/App.framework/App"
if strings "$dart_binary" | grep -qF "$privacy"; then
  ok "privacy URL is in App.framework/App"
else
  fail "privacy URL is not in App.framework/App"
fi
if strings "$dart_binary" | grep -q "example.invalid" \
  || grep -r -l -a "example.invalid" "$APP" >/dev/null 2>&1; then
  fail "example.invalid is in the app (placeholder invite link)"
else
  ok "no example.invalid in the app"
fi

if [ "$failures" -gt 0 ]; then
  echo
  echo "$failures check(s) failed on the archive. Do not upload it."
  exit 1
fi

echo
echo "Archive: $ROOT/$ARCHIVE"
echo "Open it in Xcode Organizer to distribute:  open \"$ROOT/$ARCHIVE\""
echo "Then commit the pubspec.yaml bump and tag it: git tag v$version+$build_number"
