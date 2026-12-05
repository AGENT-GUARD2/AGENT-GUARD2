# Chat follow-up implementation plan

Work on `feature/chat-memory` for PR #18 into `develop`. Start the three agent tracks in parallel. The lead owns the PR template and integrates the changes.

## Agent 1 · Chat composer and transcript

- In `frontend/src/Chat.tsx`, compute the draft's UTF-8 byte length once and use the same over-limit flag for the warning, Send button, and keyboard submission. Remove the permanent byte counter. Allow typing and pasting past 49,152 bytes, keep the draft intact, and show an accessible warning only while it exceeds the cap. The warning should tell the user how many bytes to remove.
- Render assistant replies as Markdown during streaming and after reload. Use a React Markdown renderer with raw HTML disabled and safe link handling. Keep the stored reply as its original string and user prompts as plain text. Scope typography and code-block overflow to assistant messages in `frontend/src/style.css`.
- Fade each transcript edge only when more content is hidden beyond it. Recalculate on scrolling, resizing, conversation switches, and streamed content growth. Keep the composer outside the fade and preserve scrolling, selection, and clicks.
- Use **Neon Drift** (`DotmSquare1`, registry item `@dotmatrix/dotm-square-1`) for every pending reply. Add the component through the configured registry using the existing shared renderer and hooks. Remove the loader array, index, ref, and rotation logic from `Chat.tsx`, then remove the five obsolete variant components and their test mocks. Preserve the accessible “Preparing a reply” text, page-visibility behavior, and static reduced-motion state. Replace the rotation test in `App.test.tsx` with two successive requests that both show Neon Drift and dismiss it when the reply arrives. [Neon Drift in the Dot Matrix playground](https://dotmatrix.zzzzshawn.cloud/playground?loader=dotm-square-1)
- Verify exactly 49,152 bytes, one byte over, a multibyte paste, and recovery after editing. Test Markdown in an assistant reply and literal Markdown in a prompt. Check short, overflowing, and streaming conversations in the local chat preview.

## Agent 2 · DynamoDB persistence

- Reproduce one full turn and a fresh mount through the production entry point. Trace the initial and final save from `Chat.tsx` through `frontend/src/history.ts`, the authenticated history POST, and the DynamoDB transaction in `backend/lambdas/api/src/history.py`. Trace the GET back into a fresh chat. Record the first step where expected and actual data diverge. The local preview intercepts these requests and stores history in a module-level array, so refreshing that preview alone cannot establish a production failure.
- Add a failing regression at the first broken boundary, then fix that boundary. Preserve the API payloads, descriptive table keys, and authenticated-user partition. If the local production path passes, inspect the configured route, table binding, permissions, and available read-only evidence before changing code.
- Verify that a fresh client recovers the original prompt and final reply, the final save updates the same turn, another user cannot read it, and a failed save is visible. Use the existing frontend and backend test harnesses. Report separately what was verified against a simulated table and what was observed in an actual environment.

## Agent 3 · Backend mutation report

The failed report contains 333 unique surviving mutations and 26 mutations with no tests in `runtime.main`. The survivors span history (100), runtime (150), HTTP helpers (49), replies (32), and identity (2). Use the logged mutant IDs and diffs as the baseline. [PR #18 mutation job](https://github.com/AGENT-GUARD2/AGENT-GUARD2/actions/runs/47525604349/job/145691407179)

1. Start with runtime, HTTP helpers, replies, and identity while Agent 2 traces persistence. Group mutants that break the same observable behavior. For the runtime loop, use a finite fake invocation source and verify dispatch and error handling without invoking AWS.
2. Cover history against the final persistence code. For `read_history`, give two users the same conversation ID and one user a second conversation with different turns. Assert the exact returned turns so dropping or swapping the user or conversation argument fails. Apply the same approach to query pagination, write contents, and rename/delete conditions.
3. From the repository root run `python3 scripts/services.py mutation`. Record the before/after counts and explain any equivalent mutants individually. Keep the job separate from the required gate and keep its existing reporting behavior. The current command exits nonzero for remaining entries, including documented equivalents. Report its actual exit status.

## Lead · Pull request standard and integration

- Add `.github/pull_request_template.md` with What, Why, Changes, Tests, and Notes headings. Put writing prompts in HTML comments. In `AGENTS.md`, require authors to replace prompts with concrete details about the observable outcome, reason, implementation choices, commands and results, and reviewer-relevant limitations or rollout details. Include a category only when it conveys information about the change. Preview the rendered template with a description of this work.
- Agent 1 owns chat presentation and Agent 2 owns save/load behavior. Integrate their edits to `Chat.tsx` and `App.test.tsx` by hunk if both touch those files. Agent 2 owns the persistence regression. Agent 3 builds on it for the history mutants.
- From `frontend/`, run `npm test`, `npm run lint`, `npm run format:check`, and `npm run build`. From the root, run `python3 scripts/services.py check` and the full mutation report after integration. Preserve the 85% Python coverage gate. Run the applicable dependency scan if the renderer changes the lockfile. Include the persistence reproduction, UI boundary results, and mutation counts in the PR description.
