# Sources et périmètre de la vérification

## Palette de tajwid

Les huit paires de valeurs RVB de jour et de nuit proviennent des propriétés de couleur de Tarteel iOS 5.83.7 dans le fichier fourni par l’utilisateur. Le projet conserve les [valeurs de tajwid](Outils/tajwid-couleurs.json). Aucun fichier de l’application tierce n’est requis pour la génération.

Pour les pages QPC V4, les indices 1, 2 et 15 correspondent au gris, 3 au rouge sombre, 4 à l’orange, 5 à l’ocre, 6 au vert, 7 au bleu pétrole, 8 au bleu clair et 9 au rose. Les indices 10 à 14 conservent les ornements. Les annotations Hafs V22 ne comprennent pas le tafkhim. Elles utilisent les sept autres couleurs, avec les deux catégories d’allongement obligatoire en rose, l’allongement permis en orange et les assimilations sans nasalisation en gris. La palette commune ne garantit pas des annotations identiques entre les sources. 

## Médine 1441H et 1421H

Bayān utilise les dispositions de QUL [KFGQPC V4, 1441H](https://qul.tarteel.ai/resources/mushaf-layout/kfgqpc-v4-layout-1441h-print) et [KFGQPC V2, 1421H](https://qul.tarteel.ai/resources/mushaf-layout/kfgqpc-v2-layout-1421h-print). Les bases SQLite, les codes de glyphes, les polices par page et les métadonnées des 30 juz et 60 hizb proviennent du [miroir de ces ressources](https://github.com/awabelmahi/quran-data-collection/tree/23c24b97198a53be8b374c4d2a9e10ee5044fb8a). Les noms de chapitres et les basmalas liminaires réutilisent les ornements et la typographie du projet. Les espacements horizontaux sont recalculés. L’application emploie la reconstruction QPC V4 pour conserver la sélection mot par mot. Le PDF personnel 1441H en tracés Illustrator, conservé séparément, ne contient aucun texte sélectionnable.

Les deux nouveaux PDF comportent chacun trois séries de 604 pages, monochrome, tajwid de jour puis tajwid de nuit. En 1441H les couches COLR de QPC V4 sont recolorées pour les deux thèmes. En 1421H la version couleur emploie les annotations mot à mot et la police Hafs V22. Les emplacements des versets et les zones tactiles suivent la disposition de chaque édition. Les comparaisons de séquences et d’index ne remplacent pas une relecture visuelle et religieuse des signes, des ornements et des règles de couleur.

Pour reconstruire depuis la racine, exécuter au préalable le générateur du 1405H puis `python Outils/collecte_editions.py` (dépendance requests). Lancer `python Outils/editions.py 4` et `python Outils/editions.py 2`. La collecte vérifie les empreintes des fichiers téléchargés. Ces opérations ne sont pas nécessaires pour compiler l’application.

## Pages imprimées du 1405H

Le projet embarque une copie identique du fichier personnel `Moushaf_1405_QPC_V1_KOReader_uniforme.pdf` sous le nom `Lafzya/Corpus/Moushaf1405.pdf`. Son empreinte SHA-256 est `8d7d9549fea80726d2183183364515970637875bbf91b598365579d72db5413e`. La fidélité de la mise en page s’entend par rapport à cette reconstruction vectorielle. Le fichier 1441H reste indépendant.

Les coordonnées proviennent du PDF. Elles sont vérifiées avec la [disposition KFGQPC V1](https://qul.tarteel.ai/resources/mushaf-layout/kfgqpc-v1-layout-1405h-print) et les [glyphes mot à mot](https://qul.tarteel.ai/resources/quran-script/qpc-v1-glyphs-word-by-word) de QUL, obtenus via le [miroir](https://github.com/awabelmahi/quran-data-collection/tree/23c24b97198a53be8b374c4d2a9e10ee5044fb8a). Le générateur vérifie chaque ligne de droite à gauche, en regroupant les glyphes appartenant à un même mot. Les 6 236 médaillons de verset sont contrôlés, puis exclus des zones de traduction.

La [documentation QUL sur les glyphes](https://qul.tarteel.ai/docs/glyph-based) explique le dessin des mots en bloc. Le mode classique conserve le PDF d’origine. Pour le tajwid, HarfBuzz compose chaque mot entier en Hafs V22. Le générateur positionne les glyphes dans les coordonnées de ce mot et leur attribue une couleur d’après les annotations. Les lignes, les titres et les emplacements des médaillons sont conservés. La forme et la largeur des lettres peuvent varier. Les couleurs suivent la palette indiquée plus haut.

Pour reconstruire l’index après le corpus, installer PyMuPDF (version de travail 1.27.2.2), puis exécuter `python3 Outils/moushaf.py` depuis la racine. Le générateur vérifie l’empreinte du PDF, les 8 820 lignes de versets, les 114 bandeaux, les 112 basmalas et les 77 880 positions. Le script ne modifie pas le PDF intégré.

Pour recréer les planches de tajwid, installer aussi fonttools 4.66.1 et uharfbuzz 0.57.0 puis exécuter `python3 Outils/tajwid.py` après `moushaf.py`. Le fichier `Tajwid1405.pdf` contient 604 pages de jour puis les 604 planches préparées pour l’inversion des couleurs du lecteur en mode nuit. Chaque paire partage les mêmes tracés. Les 112 basmalas liminaires reprennent les annotations du premier verset avec un étirement graphique. Si une variante contextuelle fusionne une annotation dans un glyphe voisin, le générateur recompose ce mot sans la variante et contrôle que chaque plage a un glyphe. Ce contrôle ne valide pas les règles de récitation. Le volet agrandi utilise le moteur typographique d’iOS, qui peut traiter différemment certaines ligatures.

## Fichiers du prototype

- **Texte arabe** — KFGQPC Hafs, mot par mot, et QPC Hafs Script – With Tajweed, via [Quranic Universal Library](https://qul.tarteel.ai/) et le [miroir de données QUL](https://github.com/awabelmahi/quran-data-collection/tree/23c24b97198a53be8b374c4d2a9e10ee5044fb8a/quran-script). Les balises indiquent les plages de tajwid. Le mot agrandi et les rendus Hafs V22 partagent sept familles de couleurs.
- **Police** — KFGQPC HAFS Uthmanic Script V22, Complexe du roi Fahd, [fichier du miroir](https://github.com/awabelmahi/quran-data-collection/tree/23c24b97198a53be8b374c4d2a9e10ee5044fb8a/fonts/QPC%20Hafs%20Font). Fichier inchangé. La licence inscrite dans la police est aussi fournie dans [LICENCE-POLICE.txt](LICENCE-POLICE.txt).
- **Surlignage du français** — `alignement-fr.json` est produit en trois passes à partir des 114 fichiers locaux : `Outils/aligner.py`, puis `Outils/controle_lexical.py` et `Outils/reviser_alignement.py`, enfin `Outils/aligner_racines.py`. Les associations statistiques entre mots arabes et français, les gloses et plusieurs corrections manuelles définissent les plages UTF-16 dans le texte de Hamidullah. La troisième passe apprend aussi par mot de base et par racine, et laisse intacts les versets et les mots corrigés à la main. Elle garde entiers les mots français que la glose confirme, et fixe une centaine de mots relus un par un. Sur 100 mots tirés au hasard et notés sans voir le résultat, 98 ont leur bon mot français, contre 85 avant elle. Les tests vérifient la validité des plages, sans garantir leur exactitude linguistique.
- **Français mot à mot** — [French wbw translation, via Quranic Universal Library (QUL)](https://qul.tarteel.ai/resources/translation/french-wbw-translation?tab=licence), ressource 95, [JSON du miroir](https://github.com/Ib-dI/tafsir-app/blob/99ea66a68fbb6105b180564a8eb11aa0e20fa8f6/src/lib/data/quran-wbw/raw/french-wbw-translation.json). Les 77 429 entrées ont été jointes par identifiant de sourate, verset et mot, sans traduction automatique.
- **Racines et mots de base** — [Quranic Arabic Corpus](http://corpus.quran.com), morphologie, version 0.4, Copyright (C) 2011 Kais Dukes, licence publique générale GNU. Le fichier `quranic-corpus-morphology-0.4.txt` vient de la [copie du projet CLTK](https://github.com/cltk/arabic_morphology_quranic-corpus), SHA-256 `a1d12923815341face765083805d2148ed2d9f5cc3f7d6665219d887675d8c46`. Il reste inchangé dans `.cache/qac04`, hors du dépôt. Ses conditions permettent l’usage dans une application si la source est indiquée avec un lien, ce que fait l’écran « À propos de Lafzya ». Il s’appuie sur le texte de [Tanzil](http://tanzil.info), version 1.0.2, Copyright (C) 2008-2009 Tanzil.info, licence CC BY-ND 3.0. Les mots de base et leurs catégories viennent de [QuranMorph](https://sina.birzeit.edu/quran/), SinaLab, licence CC BY 4.0. `python Outils/racines.py` réunit ces sources dans `Lafzya/Corpus/racines.sqlite` : 1 638 racines, 4 632 mots de base et les 77 432 mots du Coran. Les avis complets y sont conservés dans la table `source`. Les décisions prises à la main se trouvent dans `Outils/racines_choix.py`.
- **Sens courts des mots d’une racine** — Rédigés pour Lafzya dans `Outils/racines-sens.txt` à partir de la traduction mot à mot. Ils ne viennent d’aucun dictionnaire et restent à faire relire par une personne qualifiée.
- **Empreintes des pages** — `empreintes.bin` est calculé par `Outils/empreintes.py` à partir des trois PDF embarqués, et suit donc leur provenance. Il décrit la forme de l’encre autour de 300 points par page, sans image ni texte. Aucun modèle appris ni aucune photo n’a servi à le produire. Les images de `Tests/Papier` sont simulées à partir de ces mêmes PDF.
- **Français par verset** — Muhammad Hamidullah, [traduction 31 de Quran.com](https://api.quran.com/api/v4/quran/translations/31), texte hors appels de notes. Les noms français des sourates et leurs métadonnées proviennent du [catalogue](https://api.quran.com/api/v4/chapters?language=fr).
- **Texte de contrôle** — [QPC Hafs par verset, Quran.com](https://api.quran.com/api/v4/quran/verses/qpc_hafs). Les 6 236 versets, numéros compris, concordent caractère par caractère une fois les espaces retirés. Les deux fournisseurs peuvent partager une source commune. Ce contrôle ne remplace pas une relecture.
- **Stockage local** — Le manifeste de confidentialité déclare l’utilisation des préférences propres à l’application selon la [documentation Apple](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons).

L’accès à ces ressources ne suffit pas à établir les droits de publication. Les permissions relatives aux traductions, aux données et à la police doivent être confirmées avant diffusion. Aucune publication ou soumission à l’App Store n’a été effectuée.

## Points de contrôle

| Référence | Traitement |
| --- | --- |
| 2:181, mot 14 | Proposition « Omniscient » pour عَلِيمٞ |
| 8:6, mot 12 | Proposition « regardent » pour يَنظُرُونَ |
| 13:37, mot 20 | Proposition « défenseur » pour وَاقٖ |
| 37:130, mot 3 | Les deux parties du nom propre sont alignées sur une seule entrée française. |
| 32:3, mot 3 | Une entité HTML parasite de la couche de couleurs est ignorée. |

Le code garde les lettres du fichier Hafs sans les réécrire. Les deux graphies diffèrent parfois dans les signes d’arrêt, les allographes et l’ordre des marques. Le script transfère les annotations à l’intérieur de chaque mot et traite explicitement quelques signes décalés. Les 69 890 plages calculées sont dans les limites UTF-16 du texte et ne se chevauchent pas. Une plage techniquement valide ne garantit ni la bonne interprétation de la règle ni le rendu de chaque signe par iOS.

Les trois gloses ajoutées ne sont pas attribuées à QUL. Elles sont signalées dans le volet de lecture et le détail du verset. La traduction de Hamidullah est indépendante des gloses. Les différences de formulation entre ces deux ressources sont attendues.

## Reproduction du corpus

Depuis la racine du projet, lancer la commande suivante avec Python 3.10 ou plus récent et un accès réseau. L’application n’a pas besoin de cette étape pour démarrer.

~~~sh
python3 Outils/corpus.py
~~~

Les fichiers sources sont mis en cache dans `.cache`. Les empreintes SHA-256 sont comparées à [sources.json](Outils/sources.json). Si un fichier distant change, vérifier la nouvelle version et sa provenance avant de mettre à jour ces empreintes. L’index et les 114 fichiers sont générés dans le dossier Corpus du projet.

## Suivi vocal sur l’appareil

- [Tilawa 2.5.1](https://github.com/yazinsai/tilawa/tree/v2.5.1/packages/tilawa-swift), SDK Swift sous licence MIT, avec ONNX Runtime 1.24.3. Les références du code et du modèle sont figées dans le projet.
- [Tilawa (tilawa.dev)](https://tilawa.dev/), suivi V3 Lite `tilawa-v3-lite-c16-l256-int8@1` et vérificateur V5 `tilawa-v5-word-microscope-int8@1`, distribués sans modification sous [licence MIT](https://github.com/yazinsai/tilawa/blob/v2.5.1/NOTICE.md). [Fiche et sources d’entraînement](https://github.com/yazinsai/tilawa/blob/v2.5.1/docs/model-card.md). [Attributions intégrées](Lafzya/Corpus/Voice/Credits.txt).
- [Référence phonétique v3](https://github.com/yazinsai/tilawa/blob/v2.5.1/packages/tilawa-core/assets/ref-v3.json) fournie telle quelle par Tilawa, texte de [Tanzil](https://tanzil.net/). Les références de mots du moteur commencent à 1. Les mots 3 et 4 de 37:130 correspondent à une seule zone tactile dans cette édition.
- Essais de recherche libre sur les enregistrements de [Quran.com](https://api.quran.com/api/v4/verses/by_key/71:7?audio=7) et [EveryAyah](https://everyayah.com/data/). Les extraits d’essai ne sont pas inclus dans l’application.

## Révisions et recherche

[Swift FSRS 6.0.0](https://github.com/open-spaced-repetition/swift-fsrs/tree/74cb02977ba94dd505aa2a13149238b5f5d48a1b) est intégré localement sous [licence MIT](Vendor/FSRS/LICENSE). La cible de tests amont a été retirée du manifeste local. Les révisions de versets conservent les paramètres FSRS 6. Pour les cartes de vocabulaire, WordSchedule.swift reprend les équations de [fsrs-rs 7.0.0](https://github.com/open-spaced-repetition/fsrs-rs/tree/v7.0.0) sous [licence BSD-3-Clause](Vendor/FSRS7-LICENSE) avec une rétention cible de 90 %. Les règles de notation et de regroupement sont propres à Bayān.

L’index de recherche est dérivé des 114 fichiers JSON de Bayān par `Outils/recherche.py`. Il conserve les traductions fournies et les marqueurs des gloses de travail. L’exemple de Nuh 71:11 reprend tel quel le français du corpus, y compris son accord à vérifier. Aucune base de données de l’IPA n’est embarquée. Les rapprochements d’orthographe, les fautes corrigées et l’arabe en lettres latines sont calculés sur l’iPhone à partir de ce seul index, par des règles écrites pour Lafzya dans `Search.swift`. Aucun dictionnaire extérieur n’est utilisé.

Les versets semblables et les suites à départager viennent de `echos.json` et `learning.json`, déjà dérivés du même corpus. Les mots proposés dans les exercices viennent de la traduction mot à mot et de `racines.sqlite`.

## Écoute et commentaires

- [MP3Quran](https://docs.mp3quran.net/sync-with-timings) fournit le flux et les [minutages par verset](https://api.mp3quran.net/v4/recitations/ali-hudhaifi/r1/surahs/71/ayah-timings). Lafzya lit une piste complète de la même édition r1 par sourate. Aucun enregistrement de récitateur n’est fourni dans l’IPA.
- [Tafsir.be](https://tafsir.be/) fournit le texte français abrégé d’Ibn Kathir par sourate via ses fichiers JSON. Les bornes des commentaires sont lues dans les champs `from` et `to`. La version locale privée inclut les 114 fichiers, soit 1 903 passages couvrant les 6 236 versets numérotés et 111 introductions. Les fichiers conservent leurs mentions de source. Aucune licence publique de redistribution de cette traduction n’a été identifiée. Vérifier les autorisations avant toute diffusion. Les fichiers sont exclus du dépôt Git et des compilations GitHub.
- [As-Sa’di en français, livre 42 sur Kutub](https://kutub.io/fr/book/42). Le sommaire de 1 998 entrées est embarqué dans `saadi-fr.json`. La version locale privée inclut uniquement le texte des commentaires en français dans 114 blocs DEFLATE, un par sourate. Le lecteur décompresse le fichier à la demande. Seules les installations sans ce corpus chargent les pages de Kutub en ligne. L’index suit la pagination de cette édition. La copie locale ajuste cinq débuts de passage au texte des pages 658, 798, 1338, 1342 et 2087. Les 56 pages de titre isolées, les préfaces et les annexes ne sont pas incluses. Pour régénérer les repères, enregistrer la fiche HTML et exécuter `python Outils/index_saadi.py sommaire.html`. Pour reconstruire les fichiers compressés à partir des pages de traduction au format texte UTF-8 numérotées `N.txt`, lancer `python Outils/saadi_local.py --pages dossier`. Le fichier `tafsir-versets.json`, propre à Lafzya, repère par calcul les phrases qui expliquent chaque verset dans ces deux commentaires français. Il contient des nombres, aucun extrait. Les [conditions Kutub](https://kutub.io/fr/legal/terms) décrivent la réutilisation et les limites des traductions initiales par IA aux sections 7 et 8.
- Quran.com fournit [As-Sa’di](https://quran.com/fr/71:11/tafsirs/ar-tafseer-al-saddi) et [Ibn Kathir](https://quran.com/fr/71:11/tafsirs/ar-tafsir-ibn-kathir) en arabe via les ressources 91 et 14 de son API v4. L’application contrôle la référence et la source, retire les balises, puis affiche le texte dans SwiftUI. Les réponses validées sont mises en cache à la consultation. Les commentaires arabes nécessitent un premier chargement en ligne.
- `python Outils/learning.py` régénère l’index local de vocabulaire et des suites possibles à partir des 114 fichiers du corpus. Les rapprochements après normalisation servent de pistes de révision.
