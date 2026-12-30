---
name: Agent-Guard
description: A neutral conversation workspace with silver metal and restrained color.
colors:
  canvas: "#fafafa"
  sidebar: "#efefef"
  surface: "#fff"
  hover: "#e5e5e8"
  user: "#ededf0"
  text: "#24242b"
  secondary: "#60606a"
  muted: "#62626c"
  line: "#cecece"
  accent: "#2d386c"
  on-accent: "#fff"
  danger: "#a33e36"
  danger-surface: "#f9eeeb"
  selection: "#e1e1f1"
  indigo: "#2d386c"
  midnight: "#291a6a"
  plum: "#b63e8e"
  dark-canvas: "#17171b"
  dark-sidebar: "#121215"
  dark-surface: "#202025"
  dark-hover: "#2b2b32"
  dark-user: "#27272e"
  dark-text: "#eeeef2"
  dark-secondary: "#b9b9c3"
  dark-muted: "#a7a7b3"
  dark-line: "#3b3b44"
  dark-accent: "#d5d4eb"
  dark-on-accent: "#202035"
  dark-danger: "#efaaa0"
  dark-danger-surface: "#392a26"
  dark-selection: "#3d3a56"
typography:
  headline:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "32px"
    fontWeight: 500
    lineHeight: 1.2
    letterSpacing: "-0.03em"
  auth-title:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "30px"
    fontWeight: 500
    lineHeight: 1.25
    letterSpacing: "-0.03em"
  title:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 500
    lineHeight: 1.4
  body:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.8
  message:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.65
  label:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 500
  wordmark:
    fontFamily: "DM Sans, ui-sans-serif, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 500
    letterSpacing: "-0.02em"
  code:
    fontFamily: "ui-monospace, SFMono-Regular, Consolas, monospace"
    fontSize: "0.85em"
rounded:
  inline: "4px"
  detail: "6px"
  control: "8px"
  action: "10px"
  menu: "12px"
  composer-mobile: "14px"
  composer: "16px"
spacing:
  step-4: "4px"
  step-8: "8px"
  step-12: "12px"
  step-16: "16px"
  step-20: "20px"
  step-24: "24px"
  step-32: "32px"
  step-40: "40px"
components:
  button-primary:
    textColor: "{colors.on-accent}"
    rounded: "{rounded.action}"
    padding: "12px 20px"
    height: "48px"
  button-primary-hover:
    backgroundColor: "{colors.text}"
    textColor: "{colors.canvas}"
  button-icon:
    textColor: "{colors.secondary}"
    rounded: "{rounded.control}"
    size: "36px"
  button-text:
    textColor: "{colors.secondary}"
    rounded: "{rounded.inline}"
    padding: "4px 0"
  button-send:
    textColor: "{colors.on-accent}"
    rounded: "{rounded.action}"
    size: "36px"
  input-auth:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.text}"
    rounded: "{rounded.action}"
    padding: "12px 14px"
    height: "48px"
  history-row:
    textColor: "{colors.text}"
    rounded: "{rounded.control}"
    padding: "12px"
  history-row-active:
    backgroundColor: "{colors.hover}"
  composer:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.text}"
    rounded: "{rounded.composer}"
    padding: "14px"
  user-message:
    backgroundColor: "{colors.user}"
    textColor: "{colors.text}"
    padding: "14px 20px"
  activity-summary:
    textColor: "{colors.secondary}"
    rounded: "{rounded.control}"
    padding: "4px 8px"
  metal-star:
    size: "56px"
  menu:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.text}"
    rounded: "{rounded.menu}"
    padding: "6px"
---

# Design System: Agent-Guard

## Overview

**Creative North Star: "Conversation first"**

Conversation first is expressed through neutral white and grey or graphite surfaces, a softly differentiated history sidebar, and deep blue-to-purple action interiors. Reading has the strongest hierarchy; execution details stay alongside their response.

The same self-hosted typeface, spacing, controls and clear states serve chat and authentication. The interface follows the system theme. A hollow four-point silver star accompanies the understated mixed-case Agent-Guard wordmark and anchors the empty state. Metal and state changes carry visible, short motion while decorative supporting copy stays out of the reading space.

**Key Characteristics:**

- Neutral white/grey and graphite surfaces in both system themes.
- Readable conversation with a stable single-row bottom composer.
- Indigo-to-midnight action gradients, sparse plum loading detail and an animated silver star.
- Real session-only activity with a reopenable completion summary.

## Colors

Neutral near-white, platinum and graphite carry the interface; blue/purple lives inside primary controls and loading details, with plum reserved for occasional loader dots. The frontmatter's unprefixed colors describe light mode, and its `dark-` counterparts replace the same semantic roles under `prefers-color-scheme: dark`. Indigo, midnight and plum are shared across themes. Source custom properties are defined in `frontend/src/style.css`.

### Primary

- **Twilight indigo and midnight blue** (`indigo`, `midnight`): enabled send/stop and authentication action interiors use a linear gradient at (130deg). Their foreground stays white in both themes; the complete gradient lives in the sidecar component CSS because it is not a flat color token.
- **Interaction accent** (`accent` / `dark-accent`): links, caret, focus outlines, activity states and small navigation icons. The dark role is pale lavender for legibility.
- **Raspberry plum** (`plum`): every third active activity-loader dot, alternating with indigo and midnight. In dark mode these dots mix with white at (30%) for plum and (50%) for each blue. Plum does not become a broad surface fill.
- **Danger state** (`danger` / `dark-danger`): authentication errors, stream failures, message limits and activity requiring attention. `danger-surface` supplies the error background; this is a state role.

### Neutral

- **Canvas**: the workspace and authentication page background.
- **Sidebar**: history navigation and Markdown code blocks, differentiated tonally from the canvas.
- **Surface**: composer, authentication fields, new-chat action and menus.
- **Hover**: highlighted history, hovered controls and highlighted menu items.
- **User**: user messages, selected activity details, quiet notices and disabled send background.
- **Text, secondary and muted**: main reading text, supporting text, then small captions and placeholders. Muted remains legible on the tinted surfaces where enabled text appears.
- **Line**: silver composer and input borders, sidebar-footer divider, Markdown dividers and scrollbars in light mode; a graphite counterpart serves dark mode.
- **Selection**: selected text background paired with the main text foreground.

**The System Theme Rule.** Use the complete light or dark palette selected by the system; apply the corresponding semantic role to every surface and state.

## Typography

**Display and Body Font:** Self-hosted DM Sans with the fallback stack recorded in the frontmatter. The bundled variable font supports weights 100–1000; interface text primarily uses regular, medium and semibold weights. Optical sizing is automatic.

**Code Font:** The platform monospace stack, restricted to code. The wordmark and interface labels use DM Sans.

### Hierarchy

- **Headline:** the empty-conversation greeting; reduces to (27px) on small screens.
- **Authentication title:** sign-in, invitation password, reset and verification headings.
- **Title:** Markdown first- and second-level headings; lower headings use (17px).
- **Body:** assistant Markdown, bounded to (70ch). At the small-screen breakpoint it uses (15px) with the same generous line height.
- **Message:** user messages; the composer uses the same desktop size with line height (1.7), increasing to (16px) on small screens.
- **Label:** authentication fields and common controls. History items use (13px), activity summaries and steps (12px), and the retention note (11px), increasing to (12px) in drawer layouts. Functional password/reset instructions use (14px / 1.7).
- **Wordmark:** “Agent” uses medium weight; “-Guard” uses regular weight and the secondary text role. A silver star (22px) precedes the name with an (8px) gap. Preserve its mixed case.

## Layout

The workspace fills (100dvh). Above (900px), the history sidebar is open initially and occupies (260px), with internal padding (20px 16px 16px). Its history list scrolls independently. The main header is (76px) high with padding (20px 32px).

Transcript and composer share a centered maximum outer width of (800px), including their gutters. Transcript padding is (32px); assistant text is additionally bounded to (70ch). Turns are separated by (40px). User messages align right, occupy at most (85%) of the available width, and precede the assistant by (24px). Assistant responses remain unboxed. The empty greeting centers in the transcript while the composer stays at the bottom.

At or below (900px), history becomes a dismissible drawer of width `min(300px, calc(100vw - 48px))`, with a scrim and an inert main workspace while open. Its controls trap keyboard focus; dismissal returns focus to the history opener. The header becomes (68px) high. At or below (600px), it becomes (60px), transcript gutters become (20px), composer gutters become (16px), the composer respects the bottom safe area, and user messages can occupy (92%).

Authentication uses a column page with the wordmark at the top and a centered form bounded to (340px). Sign-in has no decorative subtitle or footer; password setup and recovery retain their functional instructions. Desktop page padding is (32px 40px 24px); small screens use (24px). Login, invitation password replacement, reset request and verification share this layout. Loading and configuration failure use centered full-height states.

**The Reading Measure Rule.** Keep the transcript and composer on the same centered outer measure; the conversation scrolls independently above the composer.

## Elevation & Depth

The workspace is flat and opaque. Tonal changes distinguish sidebar, canvas, user messages and controls; borders mark fields and the composer. Menus are the lifted surface, using `--shadow`: light (0 8px 32px rgb(25 25 40 / 10%)) and dark (0 8px 32px rgb(0 0 0 / 24%)). The mobile drawer scrim is black at (32%) opacity. There is no decorative background image or glass layer.

## Shapes

Use the modest, role-specific radius scale in the frontmatter. Icon controls and history rows use the control radius; send, account, new-chat and authentication controls use the action radius; menus and code blocks use the menu radius. The composer uses its larger radius, reducing to the mobile radius on small screens. User messages have an asymmetric silhouette (16px 16px 4px 16px). Borders are (1px), while visible focus uses an accent outline (2px) offset by (4px); the composer's focus-within outline is offset by (3px).

## Components

### Buttons

Primary authentication actions use the indigo-to-midnight gradient and white foreground, a minimum height of (48px), medium (14px) text and the action radius. Hover uses the main text role against the canvas role. Icon buttons are transparent (36px) squares with secondary text, a control radius, and a tonal hover. The send/stop control uses the same gradient in a (36px) square with an (18px) SVG; its disabled state uses the user surface and muted foreground. Text actions are quiet secondary text that underline on hover.

Button and link color feedback lasts (160ms); press feedback scales to (0.97) over (120ms), with send pressing to (0.95). Enabled send hover lifts by (1px). All use `cubic-bezier(0.23, 1, 0.32, 1)`.

Desktop history slides over (320ms), with opacity over (200ms). Its width changes at once while position-only Web Animations move the header, transcript and composer over (280ms), keeping text unstretched. Mobile history and scrim use (200ms). User messages enter over (240ms) from (10px) below at scale (0.98); assistant content enters over (200ms) from (8px) below. Empty-state and form entry take (280ms), with the empty heading delayed (60ms). Reduced motion removes CSS transitions/animations, skips the position animation and cancels an active position animation when the system preference changes.

### Inputs / Fields

Authentication fields are opaque surfaces with a line border, action radius, minimum height (48px) and padding (12px 14px). Labels remain visible above fields. Errors use the danger surface and foreground, while notices use the user surface and secondary foreground. Busy forms disable their controls. Password setup and verification retain their visible password requirements.

### Composer

The composer is an opaque surface with a line border, padding (14px), a (12px) gap and its own focus-within outline. The textarea and send/stop action share one row, aligned at the bottom. The textarea grows until `min(240px, 30dvh)`, then scrolls. Enter sends; Shift + Enter inserts a line break. Keyboard hints and a permanent privacy caption are absent. Storage, stream and size feedback remain above the composer. Account-history disclosure is available inside the account menu.

### Navigation

History rows use a (40px) minimum height, single-line ellipsis and tonal hover/active backgrounds. Conversation actions appear on hover or focus on desktop and remain visible in drawer layouts. New chat uses an opaque surface with an accent SVG. Conversation and account menus use a minimum width of (180px), menu radius, (6px) padding and the menu shadow; items use (10px) padding and (16px) SVGs. Rename is an inline field. Account memory controls preserve their existing confirmation and feedback behavior. The account menu includes the account-history disclosure in a bounded (240px) text block, while the sidebar retains the history expiry note.

### Conversation

User prompts preserve whitespace in their tonal bubble. Assistant Markdown wraps long strings, keeps code blocks independently scrollable, and uses the code font only for code. Supporting states explicitly describe stopped generation or a missing reply. The empty greeting consists of the silver star and its heading, with no supporting subtitle.

### Silver Star

The hollow four-point outline is the pinned identity mark. Compact wordmarks use the static silver SVG at (22px), without an additional WebGL scene. The (56px) empty-state mark loads `metal-fx` lazily and uses the silver preset, an outline mask with a (4px) stroke in a (64px) view box, automatic theme, no glow and a transparent host. A static SVG with the same outline and five silver gradient stops remains underneath as the loading/unsupported-rendering fallback. The empty-state effect stays mounted when the greeting is hidden after a turn; it pauses while turns are present, for reduced motion or for a hidden page. Keeping that scene mounted avoids the library context teardown/recreation race. The sidecar previews the exact static SVG; it does not pretend to run the shader.

### Panel Control and Activity

The history toggle is an SVG panel with a filled sidebar segment; its opacity changes with open state. The requested 3×3 Dot Matrix loader accompanies active execution, uses the indigo/midnight/plum dot sequence and accessible status, and pauses for hidden-page or reduced-motion conditions. Activity is expanded while a request runs, then folds into a quiet, reopenable summary. Disclosure animates its grid from (0fr) to (1fr) over (240ms), with opacity over (200ms); collapsed content is inert and hidden after the transition. The completed summary uses three small geometric bars; disclosure and step-status marks are SVG geometry. Selecting a step reveals its actual state and elapsed time. Nested steps indent by (12px) per level. Attention states use danger color and readable state text.

**The Honest Activity Rule.** Show received activity for this session, collapse it when execution ends, and explain unavailable historical activity instead of reconstructing it.

## Do's and Don'ts

### Do:

- Do use the mixed-case Agent-Guard wordmark, hollow four-point silver star and self-hosted DM Sans.
- Do preserve the light and dark semantic roles, visible focus, and reduced-motion behavior.
- Do keep the single-row composer at the bottom in both empty and active conversations.
- Do keep activity inline with its response and retain stopped, failed, empty, and unavailable states.
- Do keep account-data disclosure available on demand and retain functional authentication instructions.

### Don't:

- Don't reintroduce sage, the three-stroke mark, ASCII branding, smoke, orbital imagery, or red brand decoration.
- Don't fabricate activity for restored conversations or let execution details dominate the conversation.
- Don't turn the sparse plum loading accent into a large pink surface or load remote fonts.
- Don't restore decorative login/empty-state subtitles, login footers, or composer keyboard hints.
