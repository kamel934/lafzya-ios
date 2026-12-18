# Lafzya pour iPhone

Lafzya est un lecteur du Coran en SwiftUI. Les pages des éditions de Médine 1441H, 1421H et 1405H conservent leurs lignes. Un appui long affiche le verset en français et met en évidence le sens du mot sélectionné.

Le bouton en bas à droite lance le dernier mode utilisé. Maintenir le bouton permet de choisir entre écouter un récitateur, réciter au micro et tester sa mémorisation. Le menu en haut à gauche ouvre l’accueil, le programme et le vocabulaire.

## Compiler sur Mac

Exécuter **sh Outils/assembler.sh** depuis la racine pour assembler le PDF 1421H et vérifier son empreinte. Ouvrir ensuite Lafzya.xcodeproj dans Xcode, sélectionner le schéma Lafzya et un simulateur iPhone. Pour tester la logique et compiler sur simulateur, lancer **sh Outils/verifier.sh**.

Les workflows manuels iOS et IPA iPhone non signé assemblent automatiquement les ressources. L’installation sur appareil nécessite une signature Apple.

## Données

Les commentaires français sont consultables en ligne dans cette distribution. Le suivi vocal Tilawa et le programme utilisent les données locales. L’évaluation vocale est expérimentale. Un enseignant peut aider à vérifier la récitation. Le français surligné est un alignement automatique.

Consulter [les sources et limites](SOURCES.md), la [licence de la police](LICENCE-POLICE.txt), les [crédits du modèle vocal](Lafzya/Corpus/Voice/Credits.txt), [Swift FSRS](Vendor/FSRS/LICENSE) et [FSRS 7](Vendor/FSRS7-LICENSE). Les ressources tierces conservent leurs conditions respectives.
