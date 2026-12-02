# Easter eggs (spoilers)

The owner asked not to be told what these are: he wants to find them himself. **Do not list them in a summary,
a commit message, release notes or a chat reply.** Say how many exist and point here. Keep this file in step when
one changes. The matching and wording live in `Palabra/Features/Vocabulary/Domain/EasterEggs.swift`; the
screens only call it. All of it is off in tests (`EasterEggs.enabled`: false under `-UITestStub` and under XCTest),
so no test or UI test can meet one.

All text is Spanish content, shown verbatim (not in `Localizable.strings`).

1. **Konami code in Spanish.** Type `arriba arriba abajo abajo izquierda derecha izquierda derecha b a` (case,
   accents and punctuation do not matter; a trailing `start` / `enter` is fine) into the add bar and submit.
   Nothing is queued; confetti and a pill. Also caught the same way: `hola palabra` and `sentido de la vida` (any of
   "el sentido…", "¿cuál es el sentido…?"). The 60-character limit is applied after this check, since the code is longer.
2. **The windmills.** Search the library for something that matches nothing: `molino(s)`, `gigante(s)`,
   `quijote`, `don quijote`, `viento` (the giants line), `sancho`, `dulcinea`, `rocinante`, `cervantes`, `macondo`,
   `42`, or `ñ`. The "No matches" screen changes. It only shows when nothing matched (a saved word called "viento" wins).
3. **Maracas.** Shake the phone on the Spanish tab. Four lines in turn (confetti on the first three), by shake count
   since launch. `applicationSupportsShakeToEdit` is turned off so the "Undo Typing" alert does not answer it.
   The shake comes from `UIWindow.motionEnded` → `Notification.Name.deviceDidShake` → `AppEnvironment.shaken()`.
4. **The add bar's hint.** On Dec 24/25, Dec 31, Jan 1, Jan 6, Feb 14, Apr 23, Sep 30 and Nov 2 (device calendar),
   and 14:00–17:00 (siesta) and 00:00–05:00 (late night), the placeholder is different. A day wins over an hour.
5. **Proverbs.** Save a phrase that is the first half of a proverb (e.g. `dime con quién andas`, `más vale tarde`,
   `en boca cerrada`, `ojos que no ven`, 13 in all, see `proverbs`): the "Added…" pill shows the ending instead.
6. **Words with something to say.** When the saved word is one of six untranslatable words (`sobremesa`, `duende`,
   `estrenar`, `madrugada`, `querencia`, `anteayer`), has each of a, e, i, o, u exactly once (`murciélago`), is a
   palindrome (`oso`, `reconocer`), or is 14+ letters long: its own pill instead of "Added…". Checked in that order,
   after milestones and proverbs.
7. **Milestones.** The library reaches exactly 42, 100, 365, 500 or 1000 words: a line, with confetti.
   It replaces "Added…" for that save only.
8. **The wave.** Tap the headword on a word's detail screen seven times, fast. Each letter hops in turn
   (`WordWave`); words over 14 letters hop as one piece (`WordHop`). With Reduce Motion on, only the haptic.
9. **Developer mode.** Tap the "Version x.y" line in Settings seven times. Confetti and a pill ("it's a joke").

## Where the surprises are drawn

- Pills go through `ResilienceCenter.Message.verbatim` (`AppEnvironment.play(_:)`); confetti through `EggCenter`
  and `EggOverlay` (a full-screen, touch-proof overlay in `RootView`).
- Tests: `PalabraTests/Vocabulary/EasterEggsTests.swift` pins what each matcher catches and ignores.

## Adding one

Put the matcher in `EasterEggs` (pure, tested), call it from the one screen where it can happen, guard the call with
`EasterEggs.enabled`, add it here, and keep it out of every summary.
