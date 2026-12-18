"""Index local après learning.py. Entrée : dossier QuranMorph contenant les deux CSV.
QuranMorph: Morphologically Annotated Quranic Corpus, Diyam Akra, Tymaa Hammouda,
Mustafa Jarrar, SinaLab, Birzeit University (2025). https://sina.birzeit.edu/quran/
https://sinalab.github.io/resources/ · CC BY 4.0 https://creativecommons.org/licenses/by/4.0/
Adaptation Lafzya : regroupement pédagogique des POS, alignement, familles de lemmes.
"""
import csv
import json
import sys
import unicodedata as ud
from collections import defaultdict
from pathlib import Path

C = Path(__file__).resolve().parents[1] / "Lafzya" / "Corpus"
# Codes stables de Learning.Category. Un mot composé prend la classe principale.
POS = {
    1: {"PV", "IV", "CV", "VERB"},
    2: {"NOUN"},
    3: {"ADJ"},
    4: {"ADV"},
    5: {"PART", "CONJ", "SUB_CONJ", "PREP", "NEG_PART", "VERB_PART", "FOCUS_PART",
        "PSEUDO_VERB", "FUT_PART", "INTERROG_PART", "RESTRIC_PART", "-", "PREP + SUB_CONJ",
        "PREP + REL_PRON", "SUB_CONJ + NEG_PART", "PSEUDO_VERB + REL_PRON", "PREP + INTERROG_PART"},
    6: {"PRON", "REL_PRON", "DEM_PRON"},
    7: {"NOUN_PROP"},
    8: {"ABBREV"},
}
CODES = {tag: code for code, tags in POS.items() for tag in tags}


def letters(s):
    s = s.replace("أٓ", "ءَا").replace("ٔ", "ء").replace("يٕ", "ئ").replace("وٕ", "ؤ")
    s = s.removesuffix("نَن")
    return "".join(c for c in s if ud.category(c) == "Lo").replace("ٱ", "ا").replace("ى", "ي")


def build(source):
    with (source / "tagset_translation.csv").open(encoding="utf-8-sig") as src:
        tags = dict(list(csv.reader(src))[1:])
    tags["حرف جر + أداة استفهام"] = "PREP + INTERROG_PART"
    tokens = {}
    with (source / "quran-dataset.csv").open(encoding="utf-8-sig") as src:
        for row in csv.DictReader(src):
            key = int(row["surah_number"]) * 1000 + int(row["verse_number"])
            pos = row["POS"].split("|")[0].strip()
            code = 4 if pos == "أداة استفهام" and "ظرف" in row["POS"] else CODES[tags[pos]]
            tokens[key, int(row["word_position"]) - 1] = (row["word"], code, row["qabas_lemma_id"])
    assert len(tokens) == 77429
    index = json.loads((C / "learning.json").read_text(encoding="utf8"))
    duplicates = {k for group in index["groups"] for k in group[1:]}
    families = defaultdict(list)
    categories, empty = {}, []
    # بَعْدَمَا en un seul mot chez QuranMorph. Dans le Moushaf, distinguer
    # بَعْدَ et مَا avant de poursuivre le parcours de chaque verset.
    split = {2181: 2, 8006: 3, 13037: 7}
    spellings = {("يصحبي", "يصيحبي"), ("والكتب", "والكتاب")}
    for chapter in range(1, 115):
        for verse in json.loads((C / f"{chapter:03}.json").read_text(encoding="utf8")):
            key = chapter * 1000 + verse["id"]
            parts = categories[key] = []
            words = verse["words"]
            for i, word in enumerate(words):
                local = letters(word["arabic"])
                if key in split and i == split[key] + 1:
                    assert local == "ما"
                    code, lemma = (6 if key == 13037 else 5), "ma"
                else:
                    j = i - int(key in split and i > split[key])
                    arabic, code, lemma = tokens.pop((key, j))
                    if split.get(key) == i:
                        local += letters(words[i + 1]["arabic"])
                    original = letters(arabic)
                    assert local == original or (local, original) in spellings, (key, i, local, original)
                parts.append(code)
                term = key * 1000 + i
                if term in duplicates:
                    continue
                if not any(c.isalpha() for c in word["french"]):
                    empty.append(term)
                families[code, lemma if lemma and lemma != "-" else local].append(term)
    assert not tokens and sum(map(len, categories.values())) == index["total"]
    data = dict(source="QuranMorph · SinaLab, Birzeit University (2025) · Akra, Hammouda, Jarrar · "
                "https://sina.birzeit.edu/quran/ · https://creativecommons.org/licenses/by/4.0/ · "
                "Lafzya: regroupement et alignement des catégories et lemmes",
                categories=categories, empty=empty, families=[g for g in families.values() if len(g) > 1])
    (C / "vocabulary.json").write_text(json.dumps(data, separators=(",", ":"), ensure_ascii=False), encoding="utf8")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
