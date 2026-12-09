# UI modernization ("Scoreboard") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Apply the approved Scoreboard design system to the Win the Year Flutter app with no behavior change.

**Architecture:** All tokens go into `lib/app/theme.dart` (`AppTokens` theme extension and tuned `ColorScheme`s). Shared components in `lib/ui/components/` read the tokens. Screens get layout passes only.

**Tech Stack:** Flutter 3.41.7, Material 3, Riverpod, go_router. No new packages.

**Spec:** `docs/superpowers/specs/2026-12-08-ui-modernize-design.md`

## Global Constraints

- No change to behavior, routes, providers or data flow.
- No new fonts or packages. No gradients for decoration, glass, emoji or icon tiles.
- Tap targets 44 pt or more. Text contrast WCAG AA.
- Primary CTA visible without a scroll on iPhone SE (375×667 pt).
- The palette picker (`AppThemeMode` slate/forest/sunset/grape) and its stored keys stay.
- Prose in ASD-STE100.

## Review Focus

- Text scale 2.0: rows and pinned bars must not overflow.
- Dark mode for each palette: text on accent stays readable.
- Reduce motion on: no animations that block input.
- Widget tests that look for exact widgets (`find.byType(Card)`, icon finders) must still pass.
- Desktop shell (`desktop_nav_shell.dart`) must still render with the new theme.

---

### Task 1: Tokens and ThemeData

**Files:** Modify `lib/app/theme.dart`; Test `test/app/theme_test.dart`.

**Interfaces:**
- Produces: `class AppTokens extends ThemeExtension<AppTokens>` with `paper, card, raised, hairline, muted, win, onWin, loss, onLoss` (Color); `AppTokens.of(BuildContext)`. `Color accentFor(AppThemeMode, Brightness)`. `themeFor(AppThemeMode, Brightness)` keeps its signature. `kRadiusSmall = 8`, `kRadiusMedium = 12`, `kRadiusSheet = 20`.

- [ ] Test: for each palette and brightness, `themeFor(...).colorScheme.primary` equals `accentFor(...)`, and the contrast of `onPrimary` on `primary` is >= 4.5. `AppTokens` is present.
- [ ] Implement the values from the spec. Text theme: letter spacing 0 (body), -0.6 (titleLarge 28/800), display 40/800 tabular.
- [ ] Run `flutter test test/app/theme_test.dart`, then commit.

### Task 2: Shared components

**Files:** `lib/ui/components/{section_header,empty_state_card,error_state,primary_cta,priority_pill,accent_card}.dart`, `lib/ui/nav_shell.dart`, `lib/ui/app_scaffold.dart`; new `lib/ui/components/pinned_action_bar.dart`, `lib/ui/components/skeleton.dart`, `lib/ui/haptics.dart`.

**Interfaces:**
- Produces: `PinnedActionBar({required Widget child})`; `AppScaffold.bottomAction` (Widget?) that renders a `PinnedActionBar`; `SkeletonBlock({double height, double? width})`; `Haptics.selection()`, `Haptics.light()`, `Haptics.medium()` (no-op when not mobile).

- [ ] Restyle each component to the tokens. Section header: uppercase caption.
- [ ] Run `flutter analyze` and `flutter test`, then commit.

### Task 3: Today screen

Score card, section cards, task rows (animated check, haptic), quick add, voice FAB clearance. Commit.

### Task 4: Tasks screen

Search at top, filters in a horizontal chip row. Same filter state. Commit.

### Task 5: Focus setup and dashboard

Numbered intro, pinned "Get started". Dashboard cards to tokens. Check iPhone SE. Commit.

### Task 6: Settings, Progress, Social, Welcome/Auth, Notes, onboarding

Grouped cards, W/L colors on the year grid, pinned CTAs. Commit.

### Task 7: Verification

`flutter analyze`, `flutter test`, after screenshots (iPhone 17 Pro and iPhone SE, light and dark), PR.
