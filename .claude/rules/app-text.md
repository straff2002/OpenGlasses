# The app's text: one file per language

`Localization/` is the source and is in git. `OpenGlasses/Sources/Resources/Localizable.xcstrings` is put together from it by
`Scripts/generate-xcodeproj.sh`, is ignored by git, and is what Xcode, the guards and the other text scripts read
([Plan QA](../../docs/plans/QA-one-text-file-per-language.md)). Never commit the catalog, and never point a script at it as
something to keep.

- `Localization/en.json` holds every key, in Xcode's order, with its comment. `Localization/<language>.json` holds that
  language's text. One key to a line, so a changed sentence is one changed line. The head of `Scripts/string-catalog.py`
  describes the format.
- **After a pull or a branch switch**, the build stops if the files are newer than the catalog. Run
  `python3 Scripts/string-catalog.py assemble`; generating the project again does the same.
- **New English text.** A build adds it to the assembled catalog (`SWIFT_EMIT_LOC_STRINGS: "YES"`). Bring it into the files
  with `python3 Scripts/string-catalog.py copy-back`, then translate it into every language in the same pull request. To keep
  a throwaway build from adding any, pass `SWIFT_EMIT_LOC_STRINGS=NO` to `xcodebuild`.
- **A translation changed in Xcode, or by `translation-review.py import` or `rename-to-avenkin.swift`**, is in the assembled
  catalog only, until `copy-back`. `assemble` will not overwrite one; `assemble --discard` drops it.
- **Editing the files directly** is fine: change the line, run `assemble`. A new key goes in `en.json` at its place in
  Xcode's order. `copy-back` finds that place, so adding keys to the assembled catalog is easier.
- **A new language** is a new file, and then the lists the guards name (`LocalizationCatalogGuardTests.completeLanguages`,
  `LocalizationManager.bundledLanguages`, `knownRegions`, `InfoPlist.xcstrings`).
- After text the widget, watch or extensions show has changed: `python3 -I Scripts/sync-extension-catalogs.py`. Their small
  catalogs are in git, and take their translations from the app's.
- Two branches that add a key at the same place still conflict, on those lines only. Keep both.
