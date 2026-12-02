# Palabra

A native iPhone study app powered by an AI model of your choice (Google Gemini, OpenRouter or Groq, with your own key). It is growing from a Spanish-vocabulary app into a general study app; see `AGENTS.md` for the architecture and the rules for changing it.

**Vocabulary** (the current feature): enter a Spanish word; the app asks the AI model for three example paragraphs, meaning and usage, word forms and similar words, saves it permanently, lets you ask follow-up questions about it, and can play its pronunciation. A word added from the library goes through the offline queue: it is saved when the AI answers, even if you leave the app or the model fails first.

**Library organization:** the AI can group your words into sections and tag them; you can also place words, rename, merge and reorder sections by hand, and collapse them. **Smart Order** (on/off, no AI call) keeps series such as months, weekdays and numbers in their natural order. Search by word, meaning, section or `#tag`. See `docs/features/library-organization.md`.

**Study:** flashcards with spaced repetition. Decks, a review screen, AI card generation from pasted notes; library words are mirrored into a "Vocabulary" deck.

**Exam:** tests built from your own words: meaning, typing, grammar (blanks, forms, word order), listening and speaking. It works fully offline; with AI switched on it adds fresh sentences, checks written answers and coaches you on your mistakes. Results, weak words and history are kept.

**Solve:** typed or photographed math problems, solved on the device first, then by Wolfram|Alpha (your own App ID, optional), then by Gemini.

**Artifacts and Chat:** AI-built tables, charts, checklists and small apps that run in a locked-down web view, and an assistant that can read and (with your approval) change your library, decks and review list. Chat takes up to 8 photos per message; a model that cannot read images is told so, and the text in the photos is read on the device instead.

**Books and Mirror:** a reading shelf (`docs/features/books.md`), and an optional browser copy of the library once the phone is paired (`docs/features/mirroring.md`).

**Providers:** each provider keeps its own key, model list and chosen model. Pronunciation is Gemini-only, so it uses your Gemini key whichever provider is active; words made under another provider still get their audio.

**Reliability:** automatic retries, a backup key and backup models, and an offline queue for words added without a connection.

## Build and install (no Mac required)

1. Create a GitHub repository, push this project to `main`.
2. Open the repository's **Actions** tab. The **Build** workflow starts automatically (or run it with *Run workflow*).
3. When the `ipa` job finishes, download the artifact **Palabra-unsigned-ipa** and extract `Palabra-unsigned.ipa`.
4. Sideload it with a tool that signs with your free Apple ID (AltStore, Sideloadly, or a Linux equivalent). Free certificates last 7 days; re-sign weekly.
5. In the app, pick a provider and paste its API key (Gemini: https://aistudio.google.com/apikey). Pronunciation needs a Gemini key.

The IPA is **unsigned by design**. It cannot be installed until a sideload tool signs it.

## Tests

The `tests` job (one build) runs every unit test plus a short UI smoke set; the full UI suite runs when the workflow is started by hand or the commit message contains `[ui]`. Failure screenshots go to the `test-results` artifact. It packages nothing. The recorded Books tour is the `tour` job: run the workflow by hand or put `[tour]` in the commit message. To also run the live Google API smoke test, add a repository secret named `GEMINI_API_KEY`.

## Data safety

Some sideload tools rewrite the bundle id; if it changes, the on-device library does not carry over. Use **Settings > Data > Export library** before reinstalling and **Import library** afterwards. The export is one compact `.palabra` file (compressed binary, not JSON) with the words, sections and tags, pronunciation audio, chats, your decks and study progress. Importing merges: nothing already in the library is overwritten. Exports from older versions (`.json`) still import.

## Project layout

~~~
Palabra/App                  app entry, dependency container, navigation router
Palabra/Core                 shared by every feature: AI client, audio, model catalogue, design system, storage
Palabra/Features/Vocabulary  the Spanish word library (domain, storage, AI prompts, pronunciation, offline queue, screens)
Palabra/Features/Study       flashcards and spaced repetition
Palabra/Features/Solve       math solver (on-device, Wolfram|Alpha, Gemini)
Palabra/Features/Artifacts   AI-built tables, charts and small apps
Palabra/Features/Chat        the assistant
Palabra/Features/Books       reading shelf
Palabra/Features/Mirroring   browser copy of the library
Palabra/Features/Review      Need Review list
Palabra/Features/Resilience  retry, backup key and model settings
Palabra/Features/Settings    app-wide settings, provider and model picker, app icons
Palabra/Features/Onboarding  first-run screen
PalabraTests                 unit tests (folders mirror Palabra/)
PalabraUITests               UI tests (stubbed AI)
docs/features                notes on shipped features
docs/superpowers/specs       design specs, including future work not built yet (e.g. the web companion)
docs/REVIEW.md               code review: open weaknesses and what was fixed
project.yml                  XcodeGen project definition
~~~

See `AGENTS.md` for conventions and for the names that must not change.
