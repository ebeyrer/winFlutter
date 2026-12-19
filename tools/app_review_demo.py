"""Manual only. See docs/app-review/HANDOFF.md. Uses libpq PG* settings."""
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
from urllib.request import Request, urlopen
from uuid import UUID


def sql(statement, **variables):
    args = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"]
    for name, value in variables.items():
        args.extend(["-v", f"{name}={value}"])
    return subprocess.run(args, input=statement, text=True, check=True,
                          stdout=subprocess.PIPE).stdout.strip()


def account(url, key, email, password, tag):
    # app_metadata is admin-controlled. Never adopt or reset an ordinary user.
    existing = sql("""
        select case when raw_app_meta_data->>'wty_review' = :'tag'
                    then id::text else 'unrelated' end
        from auth.users where lower(email) = lower(:'email');
    """, email=email, tag=tag)
    if existing:
        if existing == "unrelated":
            raise SystemExit("Email already belongs to a non-demo account.")
        print(f"Reusing {tag} without changing its password.")
        return UUID(existing)

    body = dict(email=email, password=password, email_confirm=True,
                app_metadata={"wty_review": tag})
    request = Request(url + "/auth/v1/admin/users", json.dumps(body).encode(),
                      {"apikey": key, "Authorization": "Bearer " + key,
                       "Content-Type": "application/json"})
    with urlopen(request, timeout=30) as response:
        return UUID(json.load(response)["id"])


def main():
    url = os.environ["SUPABASE_URL"].rstrip("/")
    key = os.environ["SUPABASE_SERVICE_ROLE_KEY"]
    email = os.environ["REVIEW_EMAIL"].strip().lower()
    password = os.environ["REVIEW_PASSWORD"]
    if not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url):
        raise SystemExit("Use the project's HTTPS Supabase URL.")
    if not password or not email or not key or not os.environ.get("PGHOST"):
        raise SystemExit("Missing credentials or PGHOST.")
    reviewer = account(url, key, email, password, "reviewer")
    friend = account(url, key, f"crew-{reviewer}@example.com",
                     secrets.token_urlsafe(32), f"friend-{reviewer}")
    seed = Path(__file__).resolve().parents[1] / "supabase/seed/app_review_demo.sql"
    sql(seed.read_text(), reviewer=reviewer, friend=friend)
    print("Demo data ready. Verify sign-in in the release build.")


if __name__ == "__main__":
    main()
