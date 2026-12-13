# Study → Exam

Tests the person on their own vocabulary. Spec for what exists; see AGENTS.md for the rules to keep.

## What the person sees

1. **Spanish hub → Study → Exam tile** → setup. A plan card at the top says what the choices add up to — questions, words, roughly how long — and the numbers update as anything changes. Below it: which words (one-tap chips for all, weakest first, recently added, Need Review, each with its count; a section or a tag from a menu), how many questions (5/10/20/30, with the estimated time under it), which skills, and an "Use AI" switch. The Start button is disabled with a line saying why (no words for that choice, or no skill picked).
2. **Questions**, one at a time. The top strip has one bar per question: green right, orange partly right, red wrong, grey still to come, the current one taller. Next to the skill chip: the run of right answers ("3 in a row") and the score so far. After answering, the result card shows the verdict, the answer, the explanation, and a "Next"/"See Results" button. "End Exam" keeps what was answered so far.
3. **Result**: a hero card with the score ring, the headline, how many were right and the duration, and under it either "Your best score so far" or how many points this one moved from the last exam. Then the score per skill (with icons and question counts), the missed answers, the AI coach, "Practice the Missed Words" (a new exam on just those words), and "Add Them to Need Review".
4. **Past Exams**: an average/best card with a small bar for each of the last twelve scores, then every saved exam (newest 100) grouped by month, and a "Needs practice" list of words that keep going wrong with their accuracy and how many times they were tried.

## Skills and question kinds

| Skill | Kinds | Needs |
|---|---|---|
| Meaning | pick the meaning, pick the Spanish word, pick the similar word, match pairs | library only |
| Typing | type the Spanish, type the meaning | library only |
| Grammar | fill the blank (cloze), choose the right form, put the words in order | words with examples/forms |
| Listening | hear a word or short sentence, type it | phone's own voice (free) |
| Speaking | say the word, the phone listens | speech recognition + microphone permission |
| Writing | write a sentence with the word, translate a sentence | AI (or self-check when AI can't answer) |

## The plan (`ExamPlan`)

Pure and tested (`ExamPlanTests`): it counts the words the chosen source offers (the same rule `ExamBuilder` selects by, so the count on screen cannot disagree with the exam), the words a question count will really cover (a long exam asks some words twice), the kinds the chosen skills allow, and an estimate in seconds from a per-kind average (12–45 s). The result screen compares with earlier exams through `ExamBenchmark` (the previous percent, the best, how many exams), built from the percents of the exams before this one — never including the exam being looked at.

## Grading

`AnswerMatcher`: exact = 1, missing accents = 0.75, one/two letters off = 0.5 (none for words under 4 letters, one under 9), otherwise 0. English answers ignore "to/the/a" and bracketed notes and accept any listed meaning. Matching: 1 minus a share per mistake. Ordering: share of words in place. AI-graded writing: 0...1 with feedback and a corrected sentence. `ExamOutcome` puts each score in the same bands, for the progress strip.

## AI (optional)

`ExamAI` (generic `generateJSON`): fresh cloze + translation sentences for the exam's words (one request, at most 15 words), grading a written answer, and the coach summary. Failures never block the exam: the exam is built from the person's own words and a notice says so; an unchecked written answer is graded by the person.

## Data

`ExamResult` (SwiftData): config JSON, answer records JSON, score sum, duration. In the `.palabra` backup as `exams`. Nothing about the plan, the strip or the comparison is stored: all of it is derived.

## UI identifiers

`examTile`, `examPlanCard`, `examSkill-<raw>`, `examSourcePicker`, `examSourceClear`, `examCountPicker`, `examAIToggle`, `startExamButton`, `examHistoryButton`, `examProgressStrip`, `examProgressLabel`, `examStreakLabel`, `examOption-<n>`, `examTypedField`, `examCheckButton`, `examReorderClear`, `examNextButton`, `examVerdict`, `endExamButton`, `examScoreCard`, `examBestLabel`, `examChangeLabel`, `examMissedRow`, `practiceMissedButton`, `flagMissedButton`, `flaggedLabel`, `examDoneButton`, `examHistorySummary`, `examScoreTrend`, `examHistoryRow`, `practiceWeakButton`, `deleteAllExamsButton`.
