# UI modernization: design direction ("Scoreboard")

Status: approved by the user on 2026-12-08.

Visual version with screenshots and mockups: `docs/ui-modernize/direction.html`.

## Intent

Win the Year counts each day as a W or an L. The app has a streak, a W–L record and "Day 342 of 365". The UI must look like a scoreboard for one person: confident, high contrast and fast to scan. The current UI uses the default Material 3 seed look. This gives grey cards, pastel buttons in dark mode, wide letter spacing and generic icon tiles.

## Audit (before)

Screenshots are in `docs/ui-modernize/before/`.

| Today | Tasks | Focus setup | Dark |
|---|---|---|---|
| ![](../../ui-modernize/before/03-today-mid.png) | ![](../../ui-modernize/before/05-tasks.png) | ![](../../ui-modernize/before/06-focus-onboarding.png) | ![](../../ui-modernize/before/09-today-dark.png) |

- Theme: `ColorScheme.fromSeed` gives muted, grey-blue tones. Dark mode primary is a pastel blue with low energy.
- Cards: every section is a grey filled card (`surfaceContainerHighest` at 70%). Cards inside cards occur (Quick add).
- Type: `Typography.material2021` letter spacing (0.25–0.5) looks loose on iOS SF Pro. Weights 600/700/800/900 compete.
- Today: the score card, the Focus toggle, quick add and the voice FAB all have the same weight. The voice FAB covers content.
- Tasks: the filter panel uses half of the first screen.
- Focus setup: icons in tinted squares (an AI-slop tell). The CTA is cut off by the nav bar.
- Progress: W uses the brand color, not a W color. The year grid has low contrast.

## Approaches

1. **Theme-first, then screen passes (recommended).** Replace the seed scheme with tuned tokens in one `ThemeData`. Restyle shared components. Then fix the layout of each main screen. Low risk, because widgets keep their state and data flow.
2. Custom component library. New widgets for every control. More control of the look, but a large diff and high risk of behavior change.
3. Cupertino look. Native iOS controls. The code is Material, so this fights the widget tree, and Android and desktop lose consistency.

## Tokens

### Color

- Neutral base, light: paper `#F6F5F2`, card `#FFFFFF`, hairline `#E4E2DC`, ink `#15171A`, muted ink `#5F6368`.
- Neutral base, dark: background `#0D0E10`, card `#17181B`, raised `#202226`, hairline `#2A2C31`, ink `#F2F2F0`, muted `#A3A6AD`.
- One accent per user palette. The palette picker stays. Dark mode uses a brighter accent with dark text on it, not a pastel.
  - Slate → cobalt `#2747D6` / dark `#8DA2FF`
  - Forest → `#1E7A4C` / dark `#5FD196`
  - Sunset → `#C4470F` / dark `#FF9259`
  - Grape → `#6B2FD6` / dark `#B9A0FF` (the user picks this; it is not the default)
- Result colors, used only for day results: W green `#0E8040` (dark `#3DD68C`), L red `#D93036` (dark `#FF6369`). These do not change with the palette.
- All text pairs meet WCAG AA (4.5:1 for body, 3:1 for large text).

### Type

System font (SF Pro on iOS). Letter spacing 0 for body, negative for large titles. Two weights for body (400, 600) and one display weight (800).

| Role | Size / line | Weight |
|---|---|---|
| display (scores, streak) | 40 / 44, tabular figures | 800 |
| title large (screen title) | 28 / 34 | 800 |
| title medium (section, card title) | 17 / 22 | 600 |
| body | 16 / 22 | 400 |
| label | 14 / 18 | 600 |
| caption | 13 / 18 | 400 |

Section headers become small captions (13 pt, 700) in muted ink. They keep their case, so screen readers and tests read the same text.

### Spacing, radii, elevation

- Spacing: keep 4 / 8 / 12 / 16 / 24. Add 32 for gaps between major sections.
- Radii: 8 for chips and pills, 12 for buttons, inputs and cards, 20 for the top corners of bottom sheets.
- Elevation: flat. Cards use a 1 px hairline, not a shadow. Only the FAB and sheets get a shadow.

### Motion and haptics

- 200 ms `easeOutCubic` for state changes. 300 ms for large layout changes.
- The task checkbox animates the check and the strike-through.
- Haptics: selection click on segments, toggles and tabs; light impact on task done; medium impact on a won day.
- Respect "reduce motion" (`MediaQuery.disableAnimations`).

## Components

- Nav bar: card color, top hairline, accent icon and label for the active tab, no pill indicator.
- Buttons: filled accent 52 pt high for the primary action. Tonal and outlined use the hairline. Text buttons for low-priority actions.
- Segmented buttons: no check icon. The selected segment is filled with ink (light) or the raised color (dark).
- Inputs: card color with a hairline. The focus ring is the accent at 2 px.
- Cards: white or card color with a hairline. Remove nested cards.
- Score card: a large tabular streak number, the W–L week as tiles with "W" or "L" text in result colors.
- Empty, loading and error states: one shared style. Left-aligned text, one action, no icon tile. Loading uses skeleton blocks that pulse.

## Screens in scope

Today, Tasks, Focus (setup and dashboard), Settings, Progress, Friends and Alerts, Welcome and Sign-in, Notes. Other screens get the new look through the theme only.

## Non-goals

- No change to behavior, routes, providers or data flow.
- No new fonts or packages.
- No gradients, glass effects, emoji or icon tiles.

## Primary action above the fold

On a small iPhone (iPhone SE 3rd gen, 375×667 pt, and iPhone 13 mini, 375×812 pt), the primary action of each screen must be visible without a scroll.

- Focus setup: pin "Get started" to the bottom of the safe area, above the nav bar. The intro content scrolls behind it.
- Check every screen that has a bottom CTA (onboarding, welcome, sign-in, setup flows, editors with a save action). Use a pinned bottom action bar, not a CTA at the end of a scroll view.
- Verify with screenshots on the iPhone SE simulator.

## Accessibility

- Tap targets 44 pt or more.
- No fixed-height text containers, so dynamic type works up to 200%.
- Contrast AA for all text and for the focus ring.
