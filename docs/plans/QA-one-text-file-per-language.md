# Plan QA — One Text File per Language

**Status:** ✅ Built 2027-01-02, once the seven pull requests open the day before were merged. The assembled catalog has the
same SHA-256 as the last tracked one. The text still missing, 412 entries, was then added in every language, with two more
that give a day off its own word. That settles every catalog sync the other plans still list as owed. Owed: Xcode Cloud's first run after the merge, and a native read of the new text.
**Track:** Every build. The app itself does not change.
**Related:** [Plan EC](EC-ui-localization.md) (the catalog and its guards), [Plan FY](FY-rename-to-avenkin.md) (the
script that holds the catalog in Xcode's order).

## Outcome

The app's text lives in one small file per language. Adding a sentence changes one line in each of them. The single
75 MB catalog is no longer in git: the script that makes the Xcode project puts it together, byte for byte as it was.

## Why

- `OpenGlasses/Sources/Resources/Localizable.xcstrings` is 57 MB on `main` and 75 MB with the seven languages in #1770.
  GitHub warns above 50 MB and refuses a file above 100 MB, and European Portuguese is being added there too. Fewer than ten more languages would stop every push.
- Every change that adds text edits this one file. Two that add languages conflict all the way through it, as #1770 and
  #1768 do.
- Each Xcode build may rewrite it, so unrelated commits can pick up its changes.

## Tried first

A throwaway version of the format was run on the real catalogs on 2027-01-01. Nothing from it is in the repo.

| Catalog | One file today | Largest new file | All new files | Same bytes when put back together |
|---|---|---|---|---|
| `main` (12,761 keys, 21 languages and English) | 57.2 MB | 2.6 MB | 37.2 MB | Yes |
| #1770 (28 languages and English) | 74.9 MB | 2.6 MB | 48.6 MB | Yes |
| #1768 (22 languages and English) | 60.0 MB | 2.6 MB | 39.1 MB | Yes |

- Putting it together takes 5 to 8 seconds, and works with the Python 3.9 that comes with Apple's tools.
- #1770 and #1768 merged in the new layout with no conflict, and no change from either was lost.
- One trap: languages must be ordered by code, not by file name. `es-MX.json` sorts before `es.json`, which puts the two
  languages the wrong way round.

## Decisions

1. **Build from `main` with everything in** (owner). No open pull request has to be moved to the new layout.
2. **Text the catalog still lacks is added in every language** (owner), straight after the split and in its own commit.
   That is 30 languages besides English once #1770, which is also getting European Portuguese, and #1768 are in.
3. **One pull request, two commits that matter.** The first is the split alone, so it can be checked byte for byte. The
   second is the added text.
4. **The files live in `Localization/` at the top of the repo.** Everything under `OpenGlasses/Sources` is copied into the
   app, so 30 source files there would ship unless every project spec left them out.
5. **Only the big catalog is split.** `InfoPlist.xcstrings` and the four extension catalogs are under 0.6 MB each and stay
   as they are. `sync-extension-catalogs.py` still copies from the assembled catalog.
6. **Git history is not rewritten.** Old versions of the big file stay in it, so a full clone gets no smaller.

## The files

`Localization/en.json` holds every key, in Xcode's order. `Localization/<language>.json` holds that language's text in
the same order. Each key takes one line, so a change to one sentence is a one-line change.

```json
{
"%lld bookings": {"plural": {"one": "%lld réservation", "many": "%lld de réservations", "other": "%lld réservations"}},
"— end —": "— fin —",
"Not checked yet": {"new": "Pas encore vérifié"}
}
```

| What the catalog holds | How it is written |
|---|---|
| A finished translation (nearly all of them) | The text itself |
| Any other state (`new`, `needs_review`) | `{"<state>": "text"}` |
| Plurals | `{"plural": {…}}`, each form written as above, in the order the catalog has them |
| Anything else (by device, substitutions) | `{"raw": …}`, the catalog's own JSON. None exists today |
| Comments, and whether Xcode wrote them | On the key's line in `en.json` |
| Extraction state (`manual`, `stale`) | On the key's line in `en.json` |
| Not for translation | `"translate": false` on the key's line in `en.json`. No key uses it today |
| English that differs from the key (501 keys) | `"text"` on the key's line in `en.json` |
| An entry with no translations, or with its fields in an unusual order | Marked on the key's line in `en.json`, so the bytes match |

The plural order is kept because the catalog mixes two orders. A language file with a key `en.json` lacks, a key listed
twice, or a field the script does not know stops the script with the file and line. It never drops text.

The languages are whatever the catalog holds, or whatever files are in the folder. The script has no list of its own, so a
new language is a new file.

## The script

`Scripts/string-catalog.py`, standard library only, with `translation-review.py`'s `dump_catalog` as the one writer of
Xcode's format.

| Command | What it does |
|---|---|
| `assemble` | Puts the catalog together at its present path. Writes only when the bytes differ, so Xcode does not recompile it for nothing |
| `check` | Says whether the assembled catalog matches the files, and writes nothing |
| `copy-back` | Brings changes in the assembled catalog back into the files |
| `split` | Makes the files from a catalog. Used once, and by the tests |

**Copy back.** Xcode still writes newly found English text into the assembled catalog. `copy-back` adds those keys to
`en.json`, where Xcode sorts them, and brings back translations edited in Xcode's own editor. It only adds and updates: a
key Xcode calls stale is listed, not marked or removed, because that guess is often wrong here. `translation-review.py`
and `rename-to-avenkin.swift` keep working on the assembled catalog and say to run `copy-back` afterwards.

**Nothing is overwritten in silence.** `assemble` leaves a note of what it last wrote in `.generated/`. If the catalog has
changed since:

- Only newly found English text: it carries on and says so. The next build finds that text again.
- A translation or a comment was edited: it stops and names `copy-back`, or `assemble --discard`.

## Where the catalog is made

`Localizable.xcstrings` stays at its present path, listed in `.gitignore`. Every build already runs
`Scripts/generate-xcodeproj.sh`, so `assemble` goes there, before the phone-only step and before XcodeGen.

| Path | What changes |
|---|---|
| A fresh clone or worktree | Nothing to learn: the generate script is already the first step |
| GitHub Actions | `tests.yml`, `accessibility.yml` and `safety-eval.yml` all generate the project, so the Swift guards find the catalog where they look today |
| Xcode Cloud | `ci_post_clone.sh` calls the generate script. Nothing else |
| Phone-only | `prepare-phone-only-build.py` reads the assembled catalog, so it must run after `assemble` |

- **A missing catalog must fail.** XcodeGen takes whatever is in the folder, so without the file it would make an app with
  no translations and say nothing. `project.base.yml` will name the file, which makes its absence an error.
- **An old catalog must fail.** After `git pull` the files may be newer than the assembled catalog. A build step compares
  them with the note in `.generated/` and stops with the command to run. Build steps here run in Xcode's sandbox, so it
  has to list the files it reads.
- **`xcodegen generate` on its own** is offered in `project.yml` as a second way to make the project. It skips `assemble`,
  so that comment goes.

## Taking the old file out

- The pull request deletes the tracked file and adds it to `.gitignore` in the same commit. The deletion is too large for
  GitHub to show, so the description gives the command that proves the bytes match.
- After pulling it, git removes the file from each checkout. Run `Scripts/generate-xcodeproj.sh` once to get it back.
- Going back to an older commit works: git puts the old tracked file back over the ignored one.
- Before building, list again every branch that edits the catalog. On 2027-01-01, besides #1770 and #1768, there were four
  local ones, none with a pull request: two backups (2026-10-26 and 2026-12-04) and two used for phone builds. They are
  left alone. If one is ever needed, its changes are carried over key by key, its catalog against the one it started from.

## Steps

1. Update from `main`. Confirm the seven are merged or closed, and list any other branch that edits the catalog.
2. The script and its tests. Then the split, `.gitignore`, the generate script, the project spec and the build step, in
   one commit.
3. The text still missing. Search the whole app, not only the seven: several earlier plans still say their catalog sync is
   owed. Add what is missing to `en.json`, translate it into every language, then refresh the extension catalogs. These
   are machine translations, and a native read stays owed.
4. The notes that describe the old way: the comments in `tests.yml`, `safety-eval-report.sh` and `project.base.yml`,
   [Plan EC](EC-ui-localization.md), and the local `CLAUDE.md`. That file is not tracked, so its change is made in the
   main checkout and cannot be in the pull request. The rule goes in `.claude/rules/`, which is tracked, as well.

## Tests

`Scripts/tests/test_string_catalog.py` runs on Linux in the job that checks the UI test groups, so a mistake shows within
a minute and costs no Mac time.

- Split then assemble gives the same bytes, on a small catalog with every shape in the table above.
- Assemble, add keys as Xcode would, copy back, assemble again: the same bytes as the changed catalog.
- Languages in code order (`es` before `es-MX`), and both plural orders kept.
- A language the script has never seen splits and assembles with no change to the script.
- A changed translation stops `assemble`. Newly found English text does not.
- An unknown field, a key listed twice, and a key missing from `en.json` each stop with the file and line.
- The assembled catalog is not tracked, and no file in `Localization/` is over 10 MB.
- The real files assemble, and splitting the result gives the same files.

Once, by hand, with the results in the pull request:

- The assembled catalog against `main`'s last tracked one, by checksum.
- A fresh clone: generate the glasses project and the phone-only one, and run the Swift guards.
- Apple's own extraction tool on the assembled catalog, then `copy-back`.

## Not in this plan

- The vendored speech and model engines. Three of their files are over 42 MB, and the largest, the simulator's
  onnxruntime, is 88 MB. They are binaries, have nothing to do with the text, and rarely change.
- Splitting by screen as well as by language. The largest file is 2.6 MB.
- Downloading languages instead of shipping them.
- Any change to how the app picks or shows a language.
- An end to all conflicts. Two branches that add text in the same place in the alphabet still conflict, on those lines
  only, and the answer is to keep both.

## Gates

CI green. Say plainly in the pull request whether a Release build was made. Xcode Cloud can only be checked by its next run
after the merge, so that stays owed until it has happened.
