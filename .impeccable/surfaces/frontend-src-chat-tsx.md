---
version: 1
slug: "frontend-src-chat-tsx"
primary_target: "frontend/src/Chat.tsx"
related_targets: ["frontend/src/App.tsx", "frontend/src/ActivitySteps.tsx"]
---

# Conversation and authentication

Mode: Operate. Scope: all existing chat, history, activity, account and authentication states. Build path: code-first app screen. Product truth is in PRODUCT.md.

## Direction contract

THESIS: Give conversation and reading the first claim on attention. Existing capabilities remain intact; execution details live with their response rather than in a detached monitor.

OWN-WORLD: Neutral white and grey with graphite dark surfaces, self-hosted DM Sans and modest radii. Use the user's #2D386C indigo and #291A6A midnight blue inside action controls and #B63E8E raspberry plum sparingly in loader details. The discrete mixed-case Agent-Guard wordmark and empty-state mark use a hollow four-point silver star rendered with metal-fx. No sage, ASCII, smoke, orbital imagery or red brand decoration.

STORY: Start a fresh conversation, read and continue it, inspect real execution events when useful, and return to history. Existing authentication and memory controls retain their semantics.

FIRST VIEWPORT: A 260px history sidebar open on desktop, compact conversation header, readable centered transcript and bottom composer sharing an 800px outer measure. Empty content occupies the transcript without moving the composer. Mobile uses a dismissible history drawer. Both system themes receive the same care.

FORM: seed: none (pinned). Confirmed choices: "Conversation first", "Follow the system", "Show a small sequence of steps inline", "Visible by default", "Composer at the bottom from the start", and "Collapse into a quiet summary that can be reopened". The revised palette, metallic star and visible motion supersede the initial warm/sage treatment.

SIGNATURE: A live silver shader follows the hollow four-point star, with an SVG fallback. History slides while conversation positions animate without stretching text; message entry and activity disclosure have visible short transitions. The 3×3 Dot Matrix loader carries the soft indigo/purple/pink accents. Layered shadows lift the composer and authentication form; actual Liquid Glass popup surfaces animate floating menus while Base UI preserves their accessible behavior. Keyboard focus stays inside controls without large outer outlines. Metal pauses for reduced motion and hidden pages. Remove decorative supporting copy and keyboard hints; account-data disclosure lives in the account menu. Missing historical activity is explained rather than reconstructed.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
