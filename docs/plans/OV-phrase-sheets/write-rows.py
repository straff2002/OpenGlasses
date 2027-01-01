#!/usr/bin/env python3
"""Write the app's phrase rows from the sheets beside this script.

    python3 -I docs/plans/OV-phrase-sheets/write-rows.py

A native reader's correction goes into the sheet; this carries it into Swift. It writes one file per
language under Sources/Services/Flow/Phrases, ShippedModePhrases.swift for the phrases that start
a shipped mode, LiveModeNames.swift for what each live mode is called, English included, and
ApprovalAnswerPhrases.swift for how an approval is answered. `PhraseSheetTests` fails when a row and its sheet differ. English is written by hand,
and so is which lens command each word is part of (`CommandPhrases.lensRecipe`, lens/commands.json here).
"""
import json
import pathlib

SHEETS = pathlib.Path(__file__).resolve().parent
OUT = SHEETS.parents[2] / "OpenGlasses/Sources/Services/Flow/Phrases"

NAMES = {
    "ar": "Arabic", "cs": "Czech", "da": "Danish", "de": "German", "es": "Spanish", "fi": "Finnish", "fr": "French", "he": "Hebrew", "hi": "Hindi",
    "hu": "Hungarian", "id": "Indonesian", "mi": "Maori", "ms": "Malay", "nb": "Norwegian", "sv": "Swedish", "th": "Thai",
    "it": "Italian", "ja": "Japanese", "ko": "Korean", "nl": "Dutch", "pl": "Polish", "pt": "Portuguese",
    "ru": "Russian", "uk": "Ukrainian", "ur": "Urdu", "yue": "Cantonese", "zh": "Chinese",
}
# The order PhraseSet declares them in, which is the order Swift wants them.
FIELDS = ["phrases", "whole", "around", "joinedEndings", "thanks", "thanksMayFollowName", "ambiguous",
          "questionWords", "questionOpenings", "notBefore", "lastWordMayGoOn", "longestUtterance",
          "articles", "wordsBefore"]
WIDTH = 108


def quoted(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def array(values, indent):
    """A Swift array literal, on one line when it fits."""
    line = "[" + ", ".join(quoted(value) for value in values) + "]"
    if indent + len(line) + 24 <= WIDTH:
        return line
    rows, row = [], ""
    for value in values:
        piece = quoted(value) + ", "
        if row and indent + 4 + len(row) + len(piece) > WIDTH:
            rows.append(row.rstrip())
            row = ""
        row += piece
    rows.append(row.rstrip())
    pad = " " * (indent + 4)
    return "[\n" + "\n".join(pad + line for line in rows) + "\n" + " " * indent + "]"


def phrase_set(body):
    unknown = set(body) - set(FIELDS)
    if unknown:
        raise SystemExit(f"unknown fields {sorted(unknown)}")
    parts = []
    for field in FIELDS:
        value = body.get(field)
        if value is None or value == [] or value is False:
            continue
        if isinstance(value, bool):
            value = "true"
        elif isinstance(value, list):
            value = array(value, 8)
        parts.append(f"        {field}: {value}")
    return "PhraseSet(\n" + ",\n".join(parts) + ")"


def row(code, name, sheet):
    lines = [
        f"// Written from docs/plans/OV-phrase-sheets/{code}.json by write-rows.py. Change the sheet, not this.",
        "",
        f"/// What a {name} speaker says for the everyday commands and the features (Plan OV).",
        f"enum {name}Phrases {{",
        "    typealias PhraseSet = CommandPhrases.PhraseSet",
        "",
        "    static let row = CommandPhrases.Row(",
    ]
    if sheet["isUnspaced"]:
        lines.append("        isUnspaced: true,")
    lines += [f"        {key}: {array(sheet[key], 8)},"
              for key in ("questionLeadIns", "wordsBefore", "wordsAfter")] + ["        groups: ["]
    lines += [f"            .{group}: {group}," for group in sheet["groups"]]
    lens = sheet["lens"]
    lines += [f"        ]).adding(CommandPhrases.lens(lens, articles: {array(lens['articles'], 8)}))", "",
              "    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.",
              "    private static let lens: [CommandPhrases.LensWord: [String]] = ["]
    lines += [f"        .{word}: {array(phrases, 8)}," for word, phrases in lens.items() if word != "articles"]
    lines += ["    ]", ""]
    for group, body in sheet["groups"].items():
        lines += [f"    private static let {group} = {phrase_set(body)}", ""]
    lines[-1] = "}"
    return "\n".join(lines) + "\n"


def modes(sheets):
    lines = [
        "// Written from docs/plans/OV-phrase-sheets by write-rows.py. Change the sheets, not this.",
        "",
        "/// What starts a shipped mode in each language, by the recogniser's language and the mode's id",
        "/// (Plan OV P2). Chinese is `ShippedNames.chineseModePhrases`, and English is in the modes",
        "/// themselves.",
        "enum ShippedModePhrases {",
        "    static let byLanguage: [String: [String: [String]]] = [",
    ]
    lines += [f'        "{code}": {NAMES[code].lower()},' for code in sheets]
    lines += ["    ]", ""]
    for code, table in sheets.items():
        lines.append(f"    private static let {NAMES[code].lower()}: [String: [String]] = [")
        lines += [f'        "{mode}": {array(phrases, 8)},' for mode, phrases in table.items()]
        lines += ["    ]", ""]
    lines[-1] = "}"
    return "\n".join(lines) + "\n"


def live_modes(sheets):
    names = {"en": "English", **NAMES}
    lines = [
        "// Written from docs/plans/OV-phrase-sheets by write-rows.py. Change the sheets, not this.",
        "",
        "/// What each live mode is called when it is started by name, by the phrase table's row and the live",
        "/// mode's id (Plan OU). The name goes in the gap of `CommandPhrases.Group.liveStartMode`.",
        "enum LiveModeNames {",
        "    static let byLanguage: [String: [String: [String]]] = [",
    ]
    lines += [f'        "{code}": {names[code].lower()},' for code in sheets]
    lines += ["    ]", ""]
    for code, table in sheets.items():
        lines.append(f"    private static let {names[code].lower()}: [String: [String]] = [")
        lines += [f'        "{mode}": {array(said, 8)},' for mode, said in table.items()]
        lines += ["    ]", ""]
    lines[-1] = "}"
    return "\n".join(lines) + "\n"


def approvals(sheets):
    lines = [
        "// Written from docs/plans/OV-phrase-sheets by write-rows.py. Change the sheets, not this.",
        "",
        "/// How each language answers an approval, by the phrase table's row (Plan OV). English is",
        "/// `RemoteActionVoiceConsent`.",
        "enum ApprovalAnswerPhrases {",
        "    static let byLanguage: [String: ApprovalAnswers] = [",
    ]
    lines += [f'        "{code}": {NAMES[code].lower()},' for code in sheets]
    lines += ["    ]", ""]
    for code, (answers, unspaced) in sheets.items():
        lines.append(f"    private static let {NAMES[code].lower()} = ApprovalAnswers(")
        fields = [f"        {key}: {array(answers[key], 8)}" for key in ("yes", "no", "always", "afterYes", "wholeHome", "around")]
        lines += [",\n".join(fields + ["        isUnspaced: true"] * unspaced) + ")", ""]
    lines[-1] = "}"
    return "\n".join(lines) + "\n"


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    starts, answers = {}, {}
    english = json.loads((SHEETS / "en.json").read_text(encoding="utf-8"))
    names = {"en": english["liveModes"]}
    for code, name in NAMES.items():
        sheet = json.loads((SHEETS / f"{code}.json").read_text(encoding="utf-8"))
        (OUT / f"{name}Phrases.swift").write_text(row(code, name, sheet), encoding="utf-8")
        if "modes" in sheet:
            starts[code] = sheet["modes"]
        names[code] = sheet["liveModes"]
        answers[code] = (sheet["approval"], sheet["isUnspaced"])
    (OUT / "ShippedModePhrases.swift").write_text(modes(starts), encoding="utf-8")
    (OUT / "LiveModeNames.swift").write_text(live_modes(names), encoding="utf-8")
    (OUT / "ApprovalAnswerPhrases.swift").write_text(approvals(answers), encoding="utf-8")


if __name__ == "__main__":
    main()
