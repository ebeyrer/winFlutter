# Win the Year · App Review handoff (#48)

## Changes

- `web_invite/{index.html,privacy/index.html,terms/index.html,support/index.html}` use the published contact ebeyrer@gmail.com, explain account deletion and optional sharing, and provide help before a store ID exists.
- `tools/check_public_pages.sh` runs in `.github/workflows/ci.yml` and `pages.yml`. Pages copies the full site and uses the invite page for 404s.
- `tools/app_review_demo.py` provisions two confirmed Auth accounts. `supabase/seed/app_review_demo.sql` adds 14 scored days, four recent wins, an open day, a habit, tracker, note, friend, Crew session, streak and reaction. Neither runs automatically.
- `docs/RELEASE_CHECKLIST.md` tracks deployment and demo verification. [Review notes](REVIEW_NOTES.md) fit the App Store Connect notes field.

## Needs Evan

1. Publish through main and verify the following URLs after Pages deploys. Enter the first two in App Store Connect for com.wintheyear.app. Set the release environment before building.
   - Support URL — https://ebeyrer.github.io/winFlutter/support/
   - Privacy URL and `PRIVACY_POLICY_URL` — https://ebeyrer.github.io/winFlutter/privacy/
   - `TERMS_URL` — https://ebeyrer.github.io/winFlutter/terms/
   - `INVITE_BASE_URL` — https://ebeyrer.github.io/winFlutter/add/ (keep the trailing slash). Test an invite by username.
2. Confirm Family Controls distribution approval and provisioning for the app and applicable extensions in the Apple Developer portal. Choose iPhone only or test iPad and supply screenshots.
3. Reconcile App Privacy with the shipped build, policy and ios/Runner/PrivacyInfo.xcprivacy. Review name, email, user and device IDs, contacts, photos, customer support and other user content for app functionality, linkage and no tracking. Resolve Product Interaction for session and completion history before submitting.
4. Run the manual seed close to review. Use Python 3 and psql with current migrations applied. In a private shell export `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER` and `PGSSLMODE=require` for the **same production project**. Use a protected libpq password file or secret manager. The database role needs Auth read and application write access. Export `REVIEW_EMAIL` with a fresh dedicated address you control and `REVIEW_PASSWORD` with a unique password you choose. Keep secrets out of shell history, source control and the app. From the repo root run `python3 tools/app_review_demo.py`. Close the private shell afterward.
5. Verify email/password sign-in in TestFlight, history, Crew and Focus without permissions. Enter the credentials in App Review Information and paste the notes, replacing bracketed references with “the supplied email” and “the supplied password”. Keep the account available throughout review.

Auth creation precedes the SQL transaction. If interrupted, rerun with the same settings. The script refuses unrelated accounts and reuses tagged accounts without changing passwords. An existing demo session skips reseeding, so reruns preserve edits and do not move dates forward. If the reviewer deletes the account, provision a fresh demo and update the credentials.

## Local verification

The four pages returned HTTP 200 locally and parsed in jsdom. The placeholder check passed. Running the SQL twice against the migrations in PGlite with the repository's Supabase stubs left 30 tasks, 11 wins, 3 losses and one reaction. The sandbox denied native PostgreSQL shared memory. The hosted Auth API, production database and Apple services were untouched.
