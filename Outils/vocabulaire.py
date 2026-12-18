"""Repères de diversité pour le tri local. À lancer après learning.py."""
import json
import unicodedata as ud
from collections import defaultdict
from pathlib import Path

C = Path(__file__).resolve().parents[1] / "Lafzya" / "Corpus"

# Formes fréquentes du Moushaf sans marques de vocalisation. Ce classement
# pédagogique ne change ni l'arabe, ni le sens, ni l'identifiant des cartes.
FUNCTION = set("""
من عن في على إلى حتى مع بين بعد قبل عند لدى لدن دون فوق تحت حول خلف وراء حيث إذ إذا يومئذ
كل بعض غير أي مثل كلا كلتا جميعا
إن أن إنما أنما لأن كأن كأنما لعل ليت لكن ولكن بل ثم أو أم إما أما إلا ألا بلى نعم
لا ما لم لما لن لات لولا لو لئن لوما قد لقد إذا إذن هل ألم ألن ألما أليس أولا
كيف أين أينما أنى متى أيان لماذا كم مهما كلما ربما بما مما عما فيما كما كذا كذلك لذلك
هو هي هما هم هن أنا نحن أنت أنتم أنتن أنتما إياك إياكم إياه إياهم إياي
هذا هذه هذان هذين هاتين هؤلاء ذلك ذلكم تلك أولئك أولئكم أولاء هنالك هنا
الذي التي الذين اللذين اللاتي الئي اللذان من ذا ماذا يأيها يأيتها أيها أيتها يويلتى
لمن عمن بمن كمن ممن فمن كي لكي لكيلا لئلا بم عم مم فيم إلي إذما للذين للذي للتي لفي لعلى بأن بأنه بأنهم بأنكم فإنما
سوف لهو كالذين كالذي بالتي ءأنتم هأنتم أهؤلاء أئنكم أيكم يليتني
الم المص الر المر كهيعص طه طسم طس يس ص حم عسق ق ن
أفلا أولم أفلم أفمن أومن أفإن أإن أإذا أأنتم أءذا أءنا أئن أئذا
""".split())
SUFFIX = "ي ني نا ك كما كم كن ه ها هم هما هن".split()
for stem in "إن أن كأن لكن لعل ل ب من عن في علي إلي عند بين مع بعد قبل مثل دون فوق تحت خلف لدن كل بعض غير إيا".split():
    FUNCTION.update(stem + ending for ending in SUFFIX)
FUNCTION.update("إنا منا عنا علينا إلينا فينا علي".split())

FUNCTION.discard("بني")  # بني إسرائيل et non une préposition suffixée

# On espace également quelques variantes très fréquentes. Pas de suppression
# automatique de la première lettre d’un mot (par exemple وجه ou فجر).
RELATED = {}
for group in (
    "الله بالله لله تالله ءالله اللهم",
    "قال قالوا قالا قالت قل قلنا قلت قلتم قالو يقول يقولون تقول تقولون يقولوا",
    "رب ربي ربنا ربك ربكم ربهم ربه ربها ربكما بربك بربهم لربك",
    "ءامنوا ءامن ءامنا يؤمنون يؤمن",
    "كفروا كفر كفرتم يكفرون",
    "كان كانوا كانت كنتم كنت يكون تكون",
    "يوم اليوم باليوم بيوم",
    "خلق خلقنا خلقكم خلقه يخلق",
):
    forms = group.split()
    RELATED.update(dict.fromkeys(forms, forms[0]))


def features(form):
    if form.startswith(("و", "ف")) and (form[1:] in FUNCTION or form[1:] in RELATED or form[1:].startswith("ال")):
        form = form[1:]
    return form in FUNCTION, RELATED.get(form, form)


def build():
    index = json.loads((C / "learning.json").read_text(encoding="utf8"))
    duplicates = {key for group in index["groups"] for key in group[1:]}
    families = defaultdict(list)
    tools, empty = [], []
    for chapter in range(1, 115):
        for verse in json.loads((C / f"{chapter:03}.json").read_text(encoding="utf8")):
            for i, word in enumerate(verse["words"]):
                key = (chapter * 1000 + verse["id"]) * 1000 + i
                if key in duplicates:
                    continue
                if not any(c.isalpha() for c in word["french"]):
                    empty.append(key)
                form = "".join(c for c in word["arabic"] if ud.category(c) == "Lo").replace("ٱ", "ا")
                tool, family = features(form)
                if tool:
                    tools.append(key)
                families[family].append(key)
    assert sum(map(len, families.values())) + len(duplicates) == index["total"]
    data = dict(tools=tools, empty=empty, families=[g for g in families.values() if len(g) > 1])
    (C / "vocabulary.json").write_text(json.dumps(data, separators=(",", ":")), encoding="utf8")


if __name__ == "__main__":
    build()
