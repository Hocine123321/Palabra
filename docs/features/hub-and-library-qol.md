# Spanish hub and Library: quality-of-life pass

Changes in this pass, all in the App layer or in a view's own file, so no stored data changed and no formats moved.

## Spanish hub (`Features/Spanish`)

- **One tap to review.** When Study has cards ready, the hub shows a `Start Review` card above the library
  (`spanishRow.startReview`). It opens Study's review directly with Study's home underneath, so Back goes to the decks
  (`Router.openReview()`), instead of the old path through Study's home and the today card.
- **What "ready" counts.** The card shows due cards plus the new cards this study day still allows
  (`CardRepository.remainingNewCards(now:newLimit:)`, the same number `studyQueue` uses), so it never promises more cards
  than a session will show. The Spanish tab's badge stays due cards only.
- **The tool cards are labelled.** Chat, Artifacts, Study and Need Review sit under a `Study tools` heading, two per row
  (one per row at accessibility text sizes), so what each card opens is readable before tapping it.
- **The library card previews.** It shows the saved count and the three newest words as paper chips, and collapses the chips
  at accessibility sizes instead of shrinking them.
- **Cheaper and steadier.** The hub no longer loads every word (and its audio) on each appearance: it reads a partial fetch
  (id, key, spanish, translation) and rebuilds the word of the day when the day changes, not on every visit.

## Library (`Features/Vocabulary/Library`)

- **Search always shows results.** Typing a search or picking a tag now shows flat matches even when the sections are
  collapsed; the grouped view returns as soon as the search is cleared.
- **Result count and one clear.** While filtering, a row above the words says how many results there are and offers
  `Clear Filters` (search, tag and words/phrases at once). The empty state now explains a tag filter with no matches.
- **The add bar says when a word is too long.** Past the 60-character limit the bar explains it (`Use 60 characters or fewer.`)
  and stops both the add button and the keyboard's Done from sending it.

## Queued words (`Features/Vocabulary/Queue`)

- The banner shows the count and a chevron and folds the rows away (a single queued word stays open), so a long queue no
  longer pushes the library down. A failed request is named in the header (`1 to check`).
- Removing a request asks first (`Remove this request?`), because the request is lost.
- The word is shown exactly as typed (`Text(verbatim:)`), not capitalized.

## Study (`Features/Study`)

- Study's today card and a deck's `Review This Deck` button are enabled by what will actually be shown (due cards plus what is
  left of the new-card allowance), so they can no longer open a session with nothing in it.
