"""Unicode CLDR 48.0.0, https://github.com/unicode-org/cldr-json/releases/tag/48.0.0.
Refresh with --extract DIR pointing at node_modules containing cldr-core,
cldr-misc-full, cldr-dates-full and cldr-numbers-full, each at exactly 48.0.0. Offline by default.
"""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "packages/nativebit/format"
DATA = Path(__file__).with_name("locale48.json")
TAGS = "es-ES fr-FR pt-BR it-IT nl-NL ru-RU ko-KR ar-EG he-IL tr-TR pl-PL hi-IN".split()
REGIONS = "es-MX es-US es-AR es-CO fr-CA fr-CH fr-BE pt-PT it-CH nl-BE ar-SA ar-AE".split()
BASE = "en de ja zh-Hans zh-Hant".split()
UNITS = "second minute hour day week month year".split()


def extract(root, tag):
    lang = tag.split("-")[0]
    loc = tag if tag in REGIONS or tag.startswith(("zh", "ar")) else lang

    def read(kind, name):
        file = root / ("cldr-" + kind + "-full") / "main" / loc / (name + ".json")
        return json.loads(file.read_text(encoding="utf-8"))["main"][loc]

    fields = read("dates", "dateFields")["dates"]["fields"]
    rows = {}
    for unit in UNITS:
        f = fields[unit]
        for direction in ("past", "future"):
            forms = f["relativeTime-type-" + direction]
            for k, v in forms.items():
                rows[unit + direction + k.rsplit("-", 1)[1]] = v
        for i in (-1, 0, 1):
            if (key := f"relative-type-{i}") in f:
                rows[unit + str(i)] = f[key]
    if tag in BASE:
        return rows
    cal = read("dates", "ca-gregorian")["dates"]["calendars"]["gregorian"]
    for i in range(1, 13):
        for key, group, style in (("M","stand-alone","wide"),("L","format","wide"),("S","format","abbreviated")):
            rows[key + str(i)] = cal["months"][group][style][str(i)]
    for i, day in enumerate("mon tue wed thu fri sat sun".split()):
        rows["W" + str(i)] = cal["days"]["format"]["wide"][day]
    for style in ("short", "medium", "long"):
        rows[style] = re.sub(r"'([^']*)'|M+|y+|d+", lambda m: m[1] if m[1] is not None else "{"+m[0]+"}", cal["dateFormats"][style])
    rows["head"] = re.sub(r"'([^']*)'|M+|L+|y+", lambda m: m[1] if m[1] is not None else "{"+m[0]+"}", cal["dateTimeFormats"]["availableFormats"]["yMMMM"])
    date = cal["dateFormats"]["short"]
    rows["order"] = "".join(re.findall("[ydM]",re.sub(r"(.)\1+",r"\1",date)))
    rows["sep"] = re.search(r"[./-]",date)[0]
    for i,day in enumerate("mon tue wed thu fri sat sun".split()):
        rows["D"+str(i)] = cal["days"]["stand-alone"]["short"][day]
    for k,v in read("misc","listPatterns")["listPatterns"]["listPattern-type-standard"].items():
        rows["list"+k] = v
    for k in ("am","pm"):
        rows[k] = cal["dayPeriods"]["format"]["wide"][k]
    rows["clock"] = cal["timeFormats"]["short"]
    week = json.loads((root/"cldr-core/supplemental/weekData.json").read_text(encoding="utf-8"))["supplemental"]["weekData"]["firstDay"]
    rows["first"] = week.get(tag[-2:],week["001"])
    n = read("numbers", "numbers")["numbers"]
    system = n["defaultNumberingSystem"]
    rows["digits"] = json.loads((root / "cldr-core/supplemental/numberingSystems.json").read_text(encoding="utf-8"))["supplemental"]["numberingSystems"][system]["_digits"]
    for key in ("decimal", "group", "minusSign"):
        rows[key] = n["symbols-numberSystem-" + system][key]
    rows["min"] = n["minimumGroupingDigits"]
    rows["grouping"] = n["decimalFormats-numberSystem-" + system]["standard"]
    rows["pattern"] = n["currencyFormats-numberSystem-" + system]["standard"]
    rows["percent"] = n["percentFormats-numberSystem-"+system]["standard"].replace("%",n["symbols-numberSystem-"+system]["percentSign"])
    currencies = read("numbers","currencies")["numbers"]["currencies"]
    for code in "MXN ARS COP CAD CHF BRL AED SAR INR USD GBP EUR JPY CNY TWD HKD".split():
        rows["currency" + code] = currencies[code].get("symbol",code)
    return rows


def pack(rows):
    return "|".join(k + "=" + v for k, v in rows.items())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--extract", type=Path)
    mode.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.extract:
        for package in ("cldr-core", "cldr-misc-full", "cldr-dates-full", "cldr-numbers-full"):
            assert json.loads((args.extract / package / "package.json").read_text(encoding="utf-8"))["version"] == "48.0.0"
        (OUT / "LICENSE-UNICODE").write_bytes((args.extract / "cldr-core/LICENSE").read_bytes())
        rows = {tag: extract(args.extract, tag) for tag in TAGS + BASE + REGIONS}
        for tag in REGIONS:
            base = next(t for t in TAGS if t[:2] == tag[:2])
            rows[tag] = {k:v for k,v in rows[tag].items() if rows[base].get(k) != v}
        DATA.write_text(json.dumps(rows, ensure_ascii=False, separators=(",",":"))+"\n", encoding="utf-8", newline="\n")
    rows = json.loads(DATA.read_text(encoding="utf-8"))

    def write(file, text):
        if args.check:
            if not file.exists() or file.read_text(encoding="utf-8") != text:
                raise SystemExit(f"Regenerate {file} with scripts/generate_locale.py")
        else:
            file.parent.mkdir(exist_ok=True)
            file.write_text(text, encoding="utf-8", newline="\n")

    def literal(tag):
        s = pack(rows[tag])
        for other in REGIONS:
            if other[:2] == tag[:2]:
                s += "|" + pack({other[-2:] + "." + k:v for k,v in rows[other].items()})
        assert "|" not in "".join(rows[tag].values()) and not re.search(r'["\\\n]',s)
        return '"' + s + '"'

    header = '// Generated by scripts/generate_locale.py from Unicode CLDR 48.0.0\n\n'
    for tag in TAGS:
        folder = OUT / tag.split("-")[0]
        write(folder / "moon.pkg", 'import {\n  "z23cc/nativebit/format",\n}\n')
        write(folder / "locale.mbt",header + f'///|\npub let locale : @format.Locale = @format.table(\n  "{tag}", {literal(tag)},\n)\n')
    cases = ''.join(f'    "{tag}" =>\n      {literal(tag)}\n' for tag in BASE[1:])
    write(OUT.parent / 'widgets/locale_span_data.mbt',header+'///|\nfn span_data(language : String) -> String {\n  match language {\n'+cases+f'    _ =>\n      {literal("en")}\n  }}\n}}\n')


if __name__ == "__main__":
    main()
