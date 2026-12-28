# Lafzya pour iPhone

Lafzya est un lecteur du Coran en SwiftUI. Les pages des éditions de Médine 1441H, 1421H et 1405H conservent leurs lignes. Un appui long affiche le verset en français et met en évidence le sens du mot sélectionné. Toucher ce mot dans la phrase ouvre sa fiche : son sens dans le verset, sa nature, sa racine et les autres passages où il apparaît.

Toutes les commandes tiennent dans une barre en bas de l’écran. Toucher le micro lance la récitation. Le maintenir permet de choisir entre écouter un récitateur, réciter, tester sa mémorisation et traduire en direct. Une erreur rougit aussi au milieu d’un verset : les mots remplacés ou laissés de côté passent en rouge dès que la récitation reprend plus loin. Un mot dévoilé reste en brun sur la page et compte comme une erreur dans le taux. En plein écran, la sourate, le juz, le hizb et le numéro de page restent affichés en petit. **Options** regroupe notamment l’accueil, le tafsir, le programme, le vocabulaire et les réglages.

**Traduire en direct** suit la voix d’un imam, d’une radio ou d’une vidéo lue par un autre appareil. L’app retrouve le verset, tourne la page et allume le français mot à mot. **Moushaf papier** reconnaît à l’appareil photo une page d’un Moushaf de Médine de 604 pages et ouvre la fiche du mot montré du doigt, posé juste en dessous. Ces deux fonctions ont été essayées sur des prières et des photos simulées, pas encore en conditions réelles.

Le vocabulaire alterne plusieurs exercices. Le tafsir compare les versets semblables et entraîne à trouver la bonne suite. La recherche accepte les fautes de frappe et l’arabe en lettres latines. **Réglages** propose un rappel quotidien et une sauvegarde dans un fichier, sans compte ni serveur.

## Compiler sur Mac

Exécuter **sh Outils/assembler.sh** depuis la racine pour assembler le PDF 1421H et vérifier son empreinte. Ouvrir ensuite Lafzya.xcodeproj dans Xcode, sélectionner le schéma Lafzya et un simulateur iPhone. Pour tester la logique et compiler sur simulateur, lancer **sh Outils/verifier.sh**.

Les workflows manuels iOS et IPA iPhone non signé assemblent automatiquement les ressources. L’installation sur appareil nécessite une signature Apple.

## Données

Les commentaires français sont consultables en ligne dans cette distribution. Ils s’ouvrent sur l’explication du verset choisi, et **Lire tout le passage** affiche le commentaire entier. Le suivi vocal Tilawa et le programme utilisent les données locales. Le son du micro et l’image de l’appareil photo sont analysés sur l’iPhone, sans être envoyés. L’évaluation vocale est expérimentale. Un enseignant peut aider à vérifier la récitation. Le français surligné est un alignement automatique.

Consulter [les sources et limites](SOURCES.md), la [licence de la police](LICENCE-POLICE.txt), les [crédits du modèle vocal](Lafzya/Corpus/Voice/Credits.txt), [Swift FSRS](Vendor/FSRS/LICENSE) et [FSRS 7](Vendor/FSRS7-LICENSE). Les ressources tierces conservent leurs conditions respectives.
