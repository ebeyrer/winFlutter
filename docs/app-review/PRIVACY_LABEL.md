# Win the Year for iOS

## App Privacy

**Do you or your third-party partners collect data from this app? Yes.** Select the eight Yes rows, including optional features. Select only App Functionality for each. No analytics, advertising, marketing, product personalization, other purposes or tracking domains.

| Apple data type | Collected | Linked to identity | Tracking | Purpose | Evidence |
|---|---|---|---|---|---|
| Contact Info → Name | Yes | Yes | No | App Functionality | Profile display name |
| Contact Info → Email Address | Yes | Yes | No | App Functionality | Account email including Apple relay addresses, optional friend matching |
| Contacts → Contacts | Yes | Yes | No | App Functionality | Normalized contact emails and stored friendships |
| User Content → Photos or Videos | Yes | Yes | No | App Functionality | Optional clown-filter photo uploaded for that Crew on early exit |
| User Content → Customer Support | Yes | Yes | No | App Functionality | Feedback and abuse reports |
| User Content → Other User Content | Yes | Yes | No | App Functionality | Tasks, reflections, notes, trackers, day results, focus sessions and Crew actions |
| Identifiers → User ID | Yes | Yes | No | App Functionality | Auth UUID, username and account references |
| Identifiers → Device ID | Yes | Yes | No | App Functionality | Device registration and push tokens |
| Every remaining type listed below | No | N/A | No | None | Leave unchecked |

- Contact Info → Phone Number, Physical Address, Other User Contact Info
- Health & Fitness → Health, Fitness
- Financial Info → Payment Info, Credit Info, Other Financial Info
- Location → Precise Location, Coarse Location
- Sensitive Info
- User Content → Emails or Text Messages, Audio Data, Gameplay Content
- Browsing History, Search History, Purchases
- Usage Data → Product Interaction, Advertising Data, Other Usage Data
- Diagnostics → Crash Data, Performance Data, Other Diagnostic Data
- Surroundings → Environment Scanning
- Body → Hands, Head
- Other Data Types

**If #66 ships**, add Diagnostics → Crash Data and Other Diagnostic Data. For each select collected Yes, linked No, tracking No, App Functionality only. Verify reports exclude account and device IDs and personal content before submission. Update the manifest with the integration.

## Evidence

[Runner](../../ios/Runner/PrivacyInfo.xcprivacy) declares those eight linked types. [Shield configuration](../../ios/WinTheYearShieldConfig/PrivacyInfo.xcprivacy) and [widgets](../../ios/WinTheYearWidgets/PrivacyInfo.xcprivacy) declare empty collection arrays. Shared defaults are local. Screen Time enforcement does not send a browsing history to the developer.

Compare [migrations](../../supabase/migrations) for core tables, notes, trackers, day results and the task ledger with [repositories](../../lib/data). W/L and Crew session records power the scoreboard and sync. No separate usage analytics stream was identified. Free-form task text does not require a disclosure for every subject a user can type.

The [social repository](../../lib/data/social/supabase_social_repository.dart) sends normalized emails to the authenticated match_contacts RPC. Friendships persist even though matching does not store the address book. The clown-photos bucket and quit_alerts hold the photo and reference. [Crew v2](../../supabase/migrations/20261213000001_crew_v2.sql) sets a 24-hour expiry. [Retention](../../supabase/migrations/20261216000001_data_retention.sql) allows a restricted evidence copy until 90 days after a report. A filtered selfie is a photo without biometric identification. Share cards are rendered locally and passed to the system share sheet.

The [push service](../../lib/platform/push/push_notification_service.dart) associates a push token and provider with the user in user_devices. Feedback and social reports use user_feedback or the report RPC. When remote translation is enabled, the [assistant client](../../lib/assistant/assistant_client.dart) sends a transcript and base date to the assistant function. Treat text as Other User Content. That payload contains no audio.

The [emergency exit sheet](../../lib/features/focus/ui/emergency_exit_sheet.dart) sends an optional reason of up to 140 characters. It is a field on exit_requests, shown to the Crew for an approval decision. Classify it under Other User Content. The app does not read the inbox or SMS history. A pledge records a commitment without processing a payment.

## Age rating

| Question | Answer |
|---|---|
| Parental controls, age assurance | No to both. Focus is self-directed. |
| Unrestricted web access | No. Specific outbound links only. |
| User-generated content | Yes. Crew members can see names, shared task titles and the optional clown photo. |
| Messaging and chat | Yes. A member can send a written reason with a request to leave Focus and the Crew can respond. There is no open chat. |
| Advertising | No |
| Profanity or crude humor, horror or fear, alcohol, tobacco or drug use | None for each. The clown effect is a playful overlay. |
| Medical or treatment information | None |
| Health or wellness topics | No |
| Mature or suggestive themes, sexual content or nudity, graphic sexual content or nudity | None for each |
| Cartoon or fantasy violence, realistic violence, prolonged graphic or sadistic realistic violence, guns or other weapons | None for each |
| Contests | Infrequent for the friends’ weekly leaderboard |
| Simulated gambling | None |
| Gambling, loot boxes | No to both |

Use Apple's calculated rating. Leave the Kids category off.

## Export compliance

**Does the app use non-exempt encryption? No.** Keep ITSAppUsesNonExemptEncryption false in [Info.plist](../../ios/Runner/Info.plist). If asked about any encryption, answer Yes for HTTPS. For algorithms implemented by the app select **None of the algorithms mentioned above** for standard platform services. Reassess if adding custom or bundled non-exempt cryptography.

See Apple's [App privacy details](https://developer.apple.com/app-store/app-privacy-details/), [age rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) and [export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/).
