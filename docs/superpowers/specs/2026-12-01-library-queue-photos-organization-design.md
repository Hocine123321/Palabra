# Library queue, multi-photo chat, image support, TTS, organization

Approved 2026-12-01.

## Intent
Nothing the person typed or photographed is lost or fails vaguely because of the network, the model or the provider.

## Design
1. **Library add queues.** The add bar queues the word (`WordQueueItem`) and returns at once; the queue saves it
   straight to the library. Regenerate and tap-a-word keep the preview sheet. Retries never block other queued words.
   A queued word that was meanwhile saved another way is dropped, never overwritten.
2. **Several photos per chat message** (up to 8), each removable. Old chats still load.
3. **Models without image input** get "This model can't read images" with a choose-model action; chat falls back to
   reading the photo's text on the phone when the model is known not to take images. Backup models that can't read
   images are skipped for image requests.
4. **Pronunciation under any provider** uses the Gemini speech model with the saved Gemini key, with retries, and
   words that have no audio are filled in later. Without a Gemini key it says so.
5. **Library organization:** move a word / edit its tags; rename, merge and delete sections; collapsed sections are
   remembered, collapse/expand all; **Smart Order** (on by default, switchable) puts months, weekdays, seasons,
   numbers and similar series in their natural order. On-device, no AI call.

## Approaches
- Queue: reuse the existing offline queue (picked) vs. a second "pending add" store (duplicate state).
- Smart Order: fixed on-device series (picked: instant, offline, free, predictable) vs. asking the model (costs
  calls, can be wrong, needs storage).
- Photos: a list on the chat turn with the old single thumbnail kept (picked: old chats decode) vs. a new type.

## Non-goals
No review step for library adds. No cloud TTS other than Gemini. No manual drag ordering.
