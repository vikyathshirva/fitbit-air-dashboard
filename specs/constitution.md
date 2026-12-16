# Pulse constitution

Principles every spec and task on this repository follows. Amend by commit.

1. **The monitor is sacred.** The web dashboard in `public/` is the first screen
   of the iPhone app and the browser version. Features arrive beside it as
   native tabs and sheets; they never replace or restyle it.
2. **Local first.** Readings, sessions, meals, plans and scores live on the
   phone. Nothing leaves the device except the single AI request the user
   sends through the provider they chose, and what they write to Apple Health.
3. **Typed replies only.** The user never sees raw model text. Every AI reply
   is decoded against a schema, bounded, and rendered as a card; anything that
   fails is rejected, not displayed.
4. **Estimates say so.** Calories, load, readiness, sleep and nutrition figures
   are labelled as estimates with their confidence. No diagnosis, no dosing,
   no medical claims; medical questions get a fixed "see a clinician" card.
5. **Every step ships.** Work is cut so each task leaves the app installable
   and testable on a phone, with the previous behaviour intact.
6. **Discardable.** Experimental work lives on its own branch with its own
   data stores and settings keys, so switching back to `main` and reinstalling
   loses nothing the main app owns.
7. **Same numbers everywhere.** Web and Swift logic that compute the same
   thing share tests with the same expectations.
