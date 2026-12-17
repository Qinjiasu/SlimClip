#!/usr/bin/env python3
"""Check SlimClip localisation: every key used in Swift exists in en + zh-Hans,
the two .strings files carry identical key sets, and placeholder signatures match."""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "Sources"
EN = ROOT / "Resources/en.lproj/Localizable.strings"
ZH = ROOT / "Resources/zh-Hans.lproj/Localizable.strings"

ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'"}


def unescape(s: str) -> str:
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n in ESC:
                out.append(ESC[n])
                i += 2
                continue
            if n == "u" and i + 5 < len(s):
                out.append(chr(int(s[i + 2:i + 6], 16)))
                i += 6
                continue
            out.append(n)
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


PAIR = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.S)


def load_strings(path):
    text = path.read_text(encoding="utf-8")
    body = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    d = {}
    for k, v in PAIR.findall(body):
        d[unescape(k)] = unescape(v)
    return d


def swift_keys():
    keys = set()
    for f in SRC.rglob("*.swift"):
        code = f.read_text(encoding="utf-8")
        for m in re.finditer(r'L10n\.(?:t|f)\(\s*"((?:[^"\\]|\\.)*)"', code):
            keys.add(unescape(m.group(1)))
    return keys


def fmt_sig(s: str):
    return (s.count("%@"), s.count("%ld"), s.count("%%"))


def main():
    en, zh = load_strings(EN), load_strings(ZH)
    used = swift_keys()
    problems = []

    for name, table in (("en", en), ("zh-Hans", zh)):
        missing = sorted(k for k in used if k not in table)
        if missing:
            problems.append(f"{name}: {len(missing)} key(s) used in code but missing:\n  " + "\n  ".join(missing))
        unused = sorted(k for k in table if k not in used)
        if unused:
            problems.append(f"{name}: {len(unused)} key(s) in file but unused in code:\n  " + "\n  ".join(unused))

    only_en = sorted(set(en) - set(zh))
    only_zh = sorted(set(zh) - set(en))
    if only_en:
        problems.append("only in en: " + repr(only_en))
    if only_zh:
        problems.append("only in zh-Hans: " + repr(only_zh))

    for k in sorted(set(en) & set(zh)):
        if fmt_sig(en[k]) != fmt_sig(zh[k]):
            problems.append(f"placeholder mismatch for {k!r}: en={fmt_sig(en[k])} zh={fmt_sig(zh[k])}")

    print(f"keys used in code: {len(used)}  en: {len(en)}  zh-Hans: {len(zh)}")
    if problems:
        print("\nPROBLEMS:\n" + "\n\n".join(problems))
        return 1
    print("OK: all keys present in both languages, no unused keys, placeholders match")
    return 0


if __name__ == "__main__":
    sys.exit(main())
