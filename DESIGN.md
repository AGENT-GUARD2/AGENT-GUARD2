---
name: AGENT-GUARD
description: A calm, focused demonstration workspace.
colors:
  primary: "#315d51"
  canvas: "#f6f7f8"
  surface: "#ffffff"
  soft-surface: "#edf1ee"
  text: "#242a30"
  muted: "#606870"
  border: "#dce1e2"
  error: "#a13131"
typography:
  body:
    fontFamily: "Inter, ui-sans-serif, system-ui, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
  headline:
    fontSize: "2rem"
    fontWeight: 500
    letterSpacing: "-0.025em"
  label:
    fontSize: "0.875rem"
    fontWeight: 550
rounded:
  control: "7px"
  message: "12px"
  composer: "14px"
spacing:
  small: "12px"
  medium: "24px"
  large: "36px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.surface}"
    rounded: "{rounded.control}"
    padding: "12px 18px"
---

# Design System: AGENT-GUARD

## Overview

A quiet workspace: light neutral surfaces, restrained green accents, generous separation, and direct English copy. The application supports focused work. The invitation-only login and chat share the same visual language. The system is recorded from `frontend/src/style.css` and the rendered component structure; visual browser verification remains pending because the browser host was unavailable.

## Colors

Green identifies primary actions and focus. White surfaces sit on a cool neutral canvas; soft green supports the introduction and user messages. Text uses charcoal, secondary text uses muted slate, and errors use dark red.

**The Single Accent Rule.** Use green for primary actions and interaction feedback; use the error color only for a problem that needs attention.

## Typography

Use the local system sans stack, with Inter when already available. No external font service is required. Body text is readable at the browser’s default size; form labels and controls are slightly smaller. Headings use medium weight and restrained negative tracking. Message content uses a relaxed line height (1.75) and a maximum measure (72ch).

## Layout

Desktop login divides into an introduction and focused form. At the mobile breakpoint (760px), the introduction contracts to the brand and the form fills the remaining viewport. The chat uses a full-height workspace, scrolling conversation, and an always-available composer. Header actions wrap on narrow screens. The composer container is bounded (788px) with mobile gutters (16px).

## Elevation & Depth

Use tonal surfaces and fine borders. The implementation has no decorative shadows or overlays. Interactive state changes are immediate with short feedback transitions (160ms); reduced-motion preferences disable transitions.

## Shapes

Controls use gently rounded corners. Messages are softer, and the composer has the largest recurring radius. Avoid making every surface a card.

## Components

Primary buttons use green with white text; secondary actions use white with a fine border. Controls have visible focus outlines (3px) with an offset (4px) and minimum button height (44px). Hover and press feedback are subtle. Every form input has a persistent visible label. Chat messages preserve whitespace and wrap long strings safely.

**The Honest State Rule.** Label every assistant response as a demonstration; distinguish pending, stopped, complete, and interrupted responses in the status region.

## Do's and Don'ts

Keep one clear primary action per form. Preserve keyboard focus, reduced-motion behavior, readable contrast, and browser text rendering. Keep invitation and demonstration copy accurate. Do not introduce decorative animation, remote fonts, or raw HTML message rendering.
