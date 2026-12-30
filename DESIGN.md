---
name: Agent-Guard
description: A warm, considered space for conversation.
colors:
  canvas: "#fcfbf9"
  sidebar: "#f2f1ed"
  surface: "#fff"
  hover: "#e8e7e1"
  user: "#efeee9"
  text: "#292d29"
  secondary: "#62675f"
  muted: "#656b61"
  line: "#dedfd7"
  accent: "#485e4e"
  on-accent: "#fff"
  danger: "#a33e36"
  danger-surface: "#f9eeeb"
  selection: "#dde6d9"
  dark-canvas: "#20231f"
  dark-sidebar: "#1a1d19"
  dark-surface: "#292d27"
  dark-hover: "#343a30"
  dark-user: "#30352d"
  dark-text: "#ebede7"
  dark-secondary: "#b6bdb0"
  dark-muted: "#a1a99a"
  dark-line: "#3c4337"
  dark-accent: "#bacab0"
  dark-on-accent: "#20291d"
  dark-danger: "#efaaa0"
  dark-danger-surface: "#392a26"
  dark-selection: "#45523c"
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
    backgroundColor: "{colors.accent}"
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
    backgroundColor: "{colors.accent}"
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
    padding: "18px 16px 12px"
  user-message:
    backgroundColor: "{colors.user}"
    textColor: "{colors.text}"
    padding: "14px 20px"
  activity-summary:
    textColor: "{colors.secondary}"
    rounded: "{rounded.control}"
    padding: "4px 8px"
  menu:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.text}"
    rounded: "{rounded.menu}"
    padding: "6px"
---

# Design System: Agent-Guard

## Overview

**Creative North Star: "Conversation first"**

Conversation first is expressed through warm off-white or charcoal surfaces, a softly differentiated history sidebar, and restrained sage actions. Reading has the strongest hierarchy; execution details stay alongside their response.

The same self-hosted typeface, spacing, controls and clear states serve chat and authentication. The interface follows the system theme. Its mixed-case Agent-Guard wordmark is understated; the name does not introduce a security aesthetic.

**Key Characteristics:**

- Warm neutral surfaces in both system themes.
- Readable conversation with a stable bottom composer.
- Restrained sage actions and expressive geometric controls.
- Real session-only activity with a reopenable completion summary.

## Colors

Warm near-white and charcoal neutrals carry the interface; sage distinguishes actions in both themes. The frontmatter's unprefixed colors describe light mode, and its `dark-` counterparts replace the same semantic roles under `prefers-color-scheme: dark`. Source custom properties are defined in `frontend/src/style.css`.

### Primary

- **Sage action** (`accent` / `dark-accent`): send, stop, primary authentication actions, activity in progress, links, caret and focus outlines. `on-accent` is the paired foreground.
- **Danger state** (`danger` / `dark-danger`): authentication errors, stream failures, message limits and activity requiring attention. `danger-surface` supplies the error background; this is a state role.

### Neutral

- **Canvas**: the workspace and authentication page background.
- **Sidebar**: history navigation and Markdown code blocks, differentiated tonally from the canvas.
- **Surface**: composer, authentication fields, new-chat action and menus.
- **Hover**: highlighted history, hovered controls and highlighted menu items.
- **User**: user messages, selected activity details, quiet notices and disabled send background.
- **Text, secondary and muted**: main reading text, supporting text, then small captions and placeholders. Muted remains legible on the tinted surfaces where enabled text appears.
- **Line**: composer and input borders, footer divider, Markdown dividers and scrollbars.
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
- **Label:** authentication fields and common controls. History items use (13px), activity summaries and steps (12px), and quiet captions (11px). Supporting authentication prose uses (14px / 1.7).
- **Wordmark:** “Agent” uses medium weight; “-Guard” uses regular weight and the secondary text role. Preserve its mixed case.

## Layout

The workspace fills (100dvh). Above (900px), the history sidebar is open initially and occupies (260px), with internal padding (20px 16px 16px). Its history list scrolls independently. The main header is (76px) high with padding (20px 32px).

Transcript and composer share a centered maximum outer width of (800px), including their gutters. Transcript padding is (32px); assistant text is additionally bounded to (70ch). Turns are separated by (40px). User messages align right, occupy at most (85%) of the available width, and precede the assistant by (24px). Assistant responses remain unboxed. The empty greeting centers in the transcript while the composer stays at the bottom.

At or below (900px), history becomes a dismissible drawer of width `min(300px, calc(100vw - 48px))`, with a scrim and an inert main workspace while open. Its controls trap keyboard focus; dismissal returns focus to the history opener. The header becomes (68px) high. At or below (600px), it becomes (60px), transcript gutters become (20px), composer gutters become (16px), the composer respects the bottom safe area, and user messages can occupy (92%).

Authentication uses a column page with the wordmark at the top, a centered form bounded to (340px), and a quiet footer. Desktop page padding is (32px 40px 24px); small screens use (24px). Login, invitation password replacement, reset request and verification share this layout. Loading and configuration failure use centered full-height states.

**The Reading Measure Rule.** Keep the transcript and composer on the same centered outer measure; the conversation scrolls independently above the composer.

## Elevation & Depth

The workspace is flat and opaque. Tonal changes distinguish sidebar, canvas, user messages and controls; borders mark fields and the composer. Menus are the lifted surface, using `--shadow`: light (0 8px 32px rgb(34 40 31 / 10%)) and dark (0 8px 32px rgb(0 0 0 / 24%)). The mobile drawer scrim is black at (32%) opacity. There is no decorative background image or glass layer.

## Shapes

Use the modest, role-specific radius scale in the frontmatter. Icon controls and history rows use the control radius; send, account, new-chat and authentication controls use the action radius; menus and code blocks use the menu radius. The composer uses its larger radius, reducing to the mobile radius on small screens. User messages have an asymmetric silhouette (16px 16px 4px 16px). Borders are (1px), while visible focus uses an accent outline (2px) offset by (4px); the composer's focus-within outline is offset by (3px).

## Components

### Buttons

Primary authentication actions are solid sage with the paired foreground, a minimum height of (48px), medium (14px) text and the action radius. Hover uses the main text role against the canvas role. Icon buttons are transparent (36px) squares with secondary text, a control radius, and a tonal hover. The send/stop control is a solid sage (36px) square with an (18px) SVG; its disabled state uses the user surface and muted foreground. Text actions are quiet secondary text that underline on hover.

Button and link color feedback lasts (160ms); press feedback scales to (0.97) over (120ms). Enabled send hover lifts by (1px). All use `cubic-bezier(0.23, 1, 0.32, 1)`. Reduced motion removes transitions and animations.

### Inputs / Fields

Authentication fields are opaque surfaces with a line border, action radius, minimum height (48px) and padding (12px 14px). Labels remain visible above fields. Errors use the danger surface and foreground, while notices use the user surface and secondary foreground. Busy forms disable their controls. Password setup and verification retain their visible password requirements.

### Composer

The composer is an opaque surface with a line border and its own focus-within outline. The textarea grows until `min(240px, 30dvh)`, then scrolls. A quiet keyboard hint and send/stop action sit below it. Enter sends; Shift + Enter inserts a line break. The latter hint is hidden on small screens. Storage, stream and size feedback sit above the composer; the account-history disclosure sits below it.

### Navigation

History rows use a (40px) minimum height, single-line ellipsis and tonal hover/active backgrounds. Conversation actions appear on hover or focus on desktop and remain visible in drawer layouts. New chat uses an opaque surface with a sage SVG. Conversation and account menus use a minimum width of (180px), menu radius, (6px) padding and the menu shadow; items use (10px) padding and (16px) SVGs. Rename is an inline field. Account memory controls preserve their existing confirmation and feedback behavior.

### Conversation

User prompts preserve whitespace in their tonal bubble. Assistant Markdown wraps long strings, keeps code blocks independently scrollable, and uses the code font only for code. Supporting states explicitly describe stopped generation or a missing reply. The empty greeting uses three small, tilted sage strokes rather than a branded illustration.

### Panel Control and Activity

The history toggle is an SVG panel with a filled sidebar segment; its opacity changes with open state. The requested 3×3 Dot Matrix loader accompanies active execution, uses the current activity color and accessible status, and pauses for hidden-page or reduced-motion conditions. Activity is expanded while a request runs, then folds into a quiet, reopenable summary. The completed summary uses three small geometric bars; disclosure and step-status marks are SVG geometry. Selecting a step reveals its actual state and elapsed time. Nested steps indent by (12px) per level. Attention states use danger color and readable state text.

**The Honest Activity Rule.** Show received activity for this session, collapse it when execution ends, and explain unavailable historical activity instead of reconstructing it.

## Do's and Don'ts

### Do:

- Do use the mixed-case Agent-Guard wordmark and self-hosted DM Sans.
- Do preserve the light and dark semantic roles, visible focus, and reduced-motion behavior.
- Do keep the composer at the bottom in both empty and active conversations.
- Do keep activity inline with its response and retain stopped, failed, empty, and unavailable states.

### Don't:

- Don't reintroduce ASCII branding, smoke, orbital imagery, red brand decoration, sparkle motifs, or ornamental glass.
- Don't fabricate activity for restored conversations or let execution details dominate the conversation.
- Don't use the danger palette as the brand accent or load remote fonts.
