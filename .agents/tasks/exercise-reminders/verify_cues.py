#!/usr/bin/env python3
"""One-off verbatim check of reminder cue copy (design §9.4).

Extracts the numbered reminder sentences from spec.md §10–16 and compares them
byte-for-byte, in catalog order, with the `text:` literals of `ReminderCue(...)`
in lib/exercise.dart.

  python3 verify_cues.py          # compare; exit 0 only on "22/22 identical"
  python3 verify_cues.py --emit   # print Dart ReminderCue text literals per section
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SPEC = os.path.join(HERE, "spec.md")
EXERCISE = os.path.join(REPO, "lib", "exercise.dart")
EXPECTED_TOTAL = 22


def spec_sections():
    """Returns [(section title, [sentence, ...]), ...] for spec §10–16."""
    with open(SPEC, encoding="utf-8") as f:
        lines = f.read().split("\n")
    sections = []
    inside = False
    title = None
    in_reminder = False
    for line in lines:
        if line.startswith("# 10."):
            inside = True
        elif line.startswith("# 17."):
            break
        if not inside:
            continue
        if line.startswith("# "):
            title = line[2:].strip()
            sections.append((title, []))
            in_reminder = False
            continue
        if line.startswith("Reminder:") or line.startswith("Reminder (4문장):"):
            in_reminder = True
            continue
        if in_reminder:
            m = re.match(r"^[1-4]\. (.*)$", line)
            if m:
                sections[-1][1].append(m.group(1))
            elif line.strip():
                in_reminder = False
    return sections


def catalog_texts():
    with open(EXERCISE, encoding="utf-8") as f:
        src = f.read()
    texts = []
    for block in re.finditer(r"ReminderCue\((.*?)\)", src, re.S):
        m = re.search(r"text:\s*'((?:[^'\\]|\\.)*)'", block.group(1))
        if m:
            texts.append(m.group(1))
    return texts


def main():
    sections = spec_sections()
    if "--emit" in sys.argv:
        for title, sentences in sections:
            print(f"// {title} ({len(sentences)})")
            for s in sentences:
                print(f"text: '{s}',")
        print(f"// total {sum(len(s) for _, s in sections)}")
        return 0
    spec = [s for _, ss in sections for s in ss]
    cat = catalog_texts()
    identical = 0
    for i in range(max(len(spec), len(cat))):
        a = spec[i] if i < len(spec) else None
        b = cat[i] if i < len(cat) else None
        if a is not None and a == b:
            identical += 1
        else:
            print(f"[{i}] spec:    {a!r}")
            print(f"[{i}] catalog: {b!r}")
    print(f"{identical}/{EXPECTED_TOTAL} identical")
    ok = (
        identical == EXPECTED_TOTAL
        and len(spec) == EXPECTED_TOTAL
        and len(cat) == EXPECTED_TOTAL
    )
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
