#!/usr/bin/env bash
# Fail if a server-side secret shows up where it would ship to users.
#
# The Flutter app, its assets and the native projects are public: anything in
# them can be pulled out of the built app. The Supabase anon key is fine there
# (RLS protects the data). These are not:
#   - the Supabase service role key, by name or as an `sb_secret_` key
#   - a JWT whose payload says "role":"service_role"
#   - OpenAI keys (`sk-...`) or the OPENAI_API_KEY name
#   - private keys (PEM blocks, Apple .p8, Android keystores)
#
# Server code (supabase/functions) may read these from the environment and is
# not scanned. Only tracked files are scanned.
#
# Usage: tools/secret_scan/run.sh [path ...]   (default: the client paths)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 2

if [ "$#" -gt 0 ]; then
  paths=("$@")
else
  paths=(lib assets ios android macos web web_invite linux windows pigeons)
fi

# A JWT payload with "role":"service_role" base64url-encodes to one of these.
service_role_jwt='eyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]*(InNlcnZpY2Vfcm9sZS|JzZXJ2aWNlX3JvbG|ic2VydmljZV9yb2xl)'
pattern="SUPABASE_SERVICE_ROLE_KEY|SERVICE_ROLE_KEY|sb_secret_[A-Za-z0-9_-]{8,}|OPENAI_API_KEY|sk-(proj-)?[A-Za-z0-9_-]{20,}|-----BEGIN ([A-Z]+ )?PRIVATE KEY-----|$service_role_jwt"

found=0

# Tracked files only, so build output and git-ignored env files do not count.
hits="$(git ls-files -z -- "${paths[@]}" 2>/dev/null \
  | xargs -0 grep -I -n -E "$pattern" -- 2>/dev/null || true)"
if [ -n "$hits" ]; then
  echo "Secret patterns in client code:"
  echo "$hits"
  found=1
fi

key_files="$(git ls-files -- "${paths[@]}" 2>/dev/null \
  | grep -E '\.(p8|p12|pem|jks|keystore)$|(^|/)key\.properties$' || true)"
if [ -n "$key_files" ]; then
  echo "Key files tracked in client code:"
  echo "$key_files"
  found=1
fi

if [ "$found" -ne 0 ]; then
  echo
  echo "Move the secret to the Supabase function environment (supabase secrets set)"
  echo "or a git-ignored file, and rotate it: it is already in the git history."
  exit 1
fi
echo "secret scan: no server secrets in ${paths[*]}"
