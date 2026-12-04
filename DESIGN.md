---
name: AGENT-GUARD
description: A restrained, dark demonstration workspace.
colors:
  accent: "#e03a41"
  canvas: "#050506"
  surface: "#141416"
  text: "#ebebec"
  muted: "#a4a4aa"
  border: "#303035"
typography:
  body:
    fontFamily: "Cantarell, ui-sans-serif, system-ui, sans-serif"
  technical:
    fontFamily: "ui-monospace, SFMono-Regular, Consolas, monospace"
---

# Design System: AGENT-GUARD

## Direction

Technical minimalism with near-black surfaces, restrained gray type, fine borders, and a small red accent for primary actions and focus. The sign-in screen uses a continuous black background, a centered outlined ASCII wordmark, and an orbital security shield beside the form. A quiet dot grid adds texture to the signed-in workspace without competing with content.

## Layout and typography

Desktop sign-in uses a split layout; on smaller screens, a compact version of the artwork sits above the form. The chat remains a full-height workspace with a scrolling conversation and bounded composer. Use locally hosted Cantarell for reading and controls, and monospace for the wordmark and small technical labels. Do not load remote fonts.

## Components and interaction

Use rounded sign-in controls, thin borders, visible labels, and a minimum 44px button height. Preserve clear focus outlines, readable contrast, error and status feedback, invitation-only access, and the demonstration labels. Messages preserve whitespace and wrap long strings. The canvas artwork is decorative, pauses when the page is hidden, and renders a still frame for reduced motion. The pixel-grid loading indicator accompanies accessible status text and is static for reduced motion.
