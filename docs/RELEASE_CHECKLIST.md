# Release checklist (iOS)

Run `tools/release.sh` for every TestFlight or App Store build. It does the checks marked **Script**. A person does the ones marked **You**, once per release unless the item says otherwise.

Each item is here because it stops a known failure. If an item no longer stops anything, delete it.

```
tools/release.sh --dry-run                 # every check, no build, no file changes
tools/release.sh                           # bump the build number, check, build, check the archive
tools/release.sh --env PATH --build-number N
```

The script passes the env file to the build with `--dart-define-from-file`. `lib/app/env.dart` reads those values before the bundled `assets/env`, so the app gets exactly the values the script checked.

Status is as of 2026-12-17 (env labelled "TestFlight build 1.0.0+7", main at `cfb3142`).

## Configuration

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `PRIVACY_POLICY_URL`, `INVITE_BASE_URL` set in the env | A release build without the privacy URL or invite base shows "Win the Year can't start" (`Env.missingReleaseConfig`). Before this change, a missing invite base shipped `https://example.invalid/add/` links. | Script reads key names only | Script | **Fail**: `PRIVACY_POLICY_URL` and `INVITE_BASE_URL` missing |
| `TERMS_URL` set to the app's own terms | The app has user content, so it needs custom terms with rules for objectionable content (guideline 1.2). Without it the app links Apple's standard EULA. | Script warns if unset | Script (warning) | **Open**: unset |
| `DEMO_MODE=false` | Demo mode signs in a fake local user. Release builds ignore it since PR #41; the script still refuses a release env that turns it on. | Script | Script | Pass |
| Supabase key is the anon key, no other secret in the env | The env is compiled into the app and `assets/` ships in it. A service role key would give anyone full database access. | Script decodes the key's role; looks for service role, OpenAI and private-key patterns; runs `tools/secret_scan/run.sh` | Script | Pass |
| Supabase project answers | A paused (Free plan) or wrong project means nobody can sign in. | Script calls `/auth/v1/health` | Script | Pass |

## Public pages

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| Privacy policy URL answers 200 | A missing privacy policy link, in the app or in App Store Connect, is a rejection (guideline 5.1.1(i)). | Script, `curl` after redirects | Script | **Fail**: no URL in the env. The page at `https://ebeyrer.github.io/winFlutter/privacy/` answers 200 |
| Terms URL answers 200 | Broken terms link (guideline 1.2) | Script | Script | Pass (Apple EULA default) |
| Pages hold no placeholders | Reviewers and users see `CONTACT_EMAIL`, `OWNER_NAME`, `GOVERNING_STATE` on the live pages; no real contact for privacy requests (5.1.1(i)). | Open the pages; search for capitals | You | **Fail**: the live privacy page shows `CONTACT_EMAIL` 4 times |
| Support URL answers 200 | App Store Connect requires a support URL that leads to contact information (guideline 1.5). | Open it | You | **Fail**: no support page exists (`/winFlutter/support/` is 404) |
| Invite base host answers | Invite links that lead nowhere. On GitHub Pages the invite page is served as the 404 page, so the script only checks that the host answers. | Script | Script | **Fail**: not set |

## Identity and version

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| Bundle id is `com.wintheyear.app` in the built app and in `apple-app-site-association` | An upload under the wrong app record (the id cannot change after the first upload); universal links that never open the app. | Script reads the archive's `Info.plist` and the site file | Script | Pass in the project. The archive check runs on a real build |
| Build number above the last upload | App Store Connect refuses a build number it already has for the version. | Script bumps `pubspec.yaml` (`--build-number N` to choose) and checks the archive | Script | Next is `1.0.0+12` |
| Clean tree, tag after upload | A crash in build N that you cannot trace to its source. | Script refuses uncommitted changes; tag `v1.0.0+N` after upload | Script / You | Builds 8 to 11 have release PRs but no tags |

## Apple requirements

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| `PrivacyInfo.xcprivacy` valid and in the app | Upload rejected for a missing privacy manifest or required-reason API (ITMS-91053). | Script: `plutil -lint`, then present in `Runner.app` | Script | Pass. Still decide on "Product Interaction" |
| App Store Connect privacy label matches `PrivacyInfo.xcprivacy` | A label that disagrees with the app (guideline 5.1.2). | Compare with section 7 of `docs/launch/APP_STORE_LISTING.md` (removed in c898a9b; read it with `git show c898a9b^:docs/launch/APP_STORE_LISTING.md`) | You | Open |
| `ITSAppUsesNonExemptEncryption = false` | Each build waits on the export compliance question before testers get it. | `test/platform/release_permissions_test.dart`, and the script reads the archive | Script | Pass |
| Usage strings for camera, contacts, microphone, speech, Screen Time | iOS ends the app when it touches a protected API with no usage string; vague strings are a rejection (5.1.1). | `test/platform/release_permissions_test.dart` (runs in `flutter test`) | Script | Pass |
| Account deletion in the app | Apps with sign-up must let users delete the account in the app (5.1.1(v)). | Settings > Account > Delete account, on TestFlight, with a throwaway account | You | Pass (built and tested: `account_deletion_service.dart`, `delete_my_account_test.sql`) |
| Sign in with Apple token revoked on deletion | 5.1.1(v) asks SIWA apps to revoke tokens. The app has no third-party login (only email and SIWA), so 4.8 does not require SIWA, but it offers it. | Delete a SIWA test account; the `apple_siwa` function revokes | You | Pass in code; check once on a device |
| Family Controls distribution entitlement | Without Apple's approval for the app and both shield extensions, the release archive cannot be signed for distribution. | Apple Developer > Identifiers | You | Open (open item 4 of the removed `APP_STORE_LISTING.md`) |
| iPad works, iPad screenshots | The app targets iPhone and iPad (`TARGETED_DEVICE_FAMILY = "1,2"`). Review tests on iPad (2.4.1) and the listing needs iPad screenshots. | Run on an iPad simulator; or limit to iPhone | You | Open |

## App Review submission

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| Demo account with seeded data, and review notes | Rejection for an app the reviewer cannot sign in to or understand (2.1), especially Screen Time and the clown photo. | Section 8 of the removed `APP_STORE_LISTING.md` has the notes and the data to seed | You | **Fail**: open item 3, no demo account yet |
| No debug banner in screenshots | Screenshots that do not show the shipped app (2.3.3). The app does not set `debugShowCheckedModeBanner`, so debug builds show the banner. | Take screenshots from a profile or release build | You | `docs/launch/screens/` are references only |

## Build

| Item | Prevents | How to check | Who | Status |
|------|----------|--------------|-----|--------|
| `flutter analyze` and `flutter test` pass | Shipping a regression that CI would catch. Same commands as CI (`--no-fatal-infos`). | Script | Script | Pass (860 passed, 5 skipped, 0 failed on 2026-12-18) |
| Privacy URL in the binary, no `example.invalid` anywhere in the app | A build made from the wrong env: placeholder invite links or the "can't start" screen. | Script runs `strings` on `Runner.app/Frameworks/App.framework/App` and searches the whole app | Script | Runs after a real build. Debug builds keep the placeholder; release builds drop it (`Env.debugInviteBaseUrl`) |

## After the build

1. Open the archive the script prints in Xcode Organizer and distribute it.
2. Commit the `pubspec.yaml` bump (as the `release/build-N` PRs did) and tag it `v1.0.0+N`.
3. Install the TestFlight build and open Settings: the privacy and terms links open, and an invite link starts with `INVITE_BASE_URL`.
