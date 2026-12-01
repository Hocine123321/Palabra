# Library queue, multi-photo chat, image support, TTS, organization — Plan

**Spec:** ../specs/2026-12-01-library-queue-photos-organization-design.md
**Execution:** inline; CI (GitHub Actions) is the only compiler.

## Constraints
AGENTS.md rules: frozen persisted names, tolerant decoders, `Motion`, `Theme`, `Text(verbatim:)` for AI text,
Arabic for every new fixed string, `scripts/check-conventions.sh`.

## Tasks
1. `AIError.imagesUnsupported` (not retryable, `.chooseModel`); preflight in `RoutingAIClient`; provider error mapping;
   backup filtering in `ResilientAIClient`; `SolveError` case.
2. `AIClient.generateJSON(prompt:images:...)` + single-image convenience; all clients and doubles.
3. Chat: attachments array (8), `ChatTurn.moreThumbnails`, multi-select picker, on-device reading per photo,
   text-only models read stored photos on the phone.
4. TTS: `AppEnvironment.speechAI`, `hasSpeechKey`, catalogue refresh, `backfillPronunciation`.
5. Queue: library add enqueues (`queueWord`), non-blocking retries, never overwrite, model repair, banner states.
6. Organization: section/tags sheet, manage sections, persisted collapse, `SmartOrder` + setting.

## Review focus
- Offline add of five words, app closed and reopened: all five arrive once.
- Photo chat, then switch to a text-only model: the next message still works.
- An old chat with a single photo still shows it.
- Smart Order with "mayo" alone: no reordering (one series member is not a series).
- Rename a section to an existing name: merged, no words lost.
