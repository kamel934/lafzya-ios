#!/bin/bash
set -euo pipefail
if [[ "$1" == "--boot" ]]; then
device=$(xcrun simctl list devices available -j | python3 -c '
import sys, json
devices = json.load(sys.stdin)["devices"]
for k in sorted(devices, key=lambda x: (".iOS-18-" in x, x), reverse=True):
    if ".iOS-" not in k: continue
    phones = [d for d in devices[k] if d["name"].startswith("iPhone")]
    if phones:
        p = next((p for p in phones if p["name"] in ("iPhone 17","iPhone 16")), phones[0])
        print(k, p["name"], file=sys.stderr)
        print(p["udid"])
        break')
test -n "$device"
echo "SIM_DEVICE=$device" >> "$GITHUB_ENV"
xcrun simctl boot "$device"
exit 0
fi
app=$1
out=$2
device=${SIM_DEVICE:?}
xcrun simctl bootstatus "$device"
echo "Installation de Lafzya"
xcrun simctl install "$device" "$app"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(fr)' -AppleLocale fr_FR
sleep 15
xcrun simctl io "$device" screenshot "$out/Accueil.png"
xcrun simctl terminate "$device" "$bundle"
if [[ "${VERIFIER_VOIX:-false}" == "true" ]]; then
    docs="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
    cp "$RUNNER_TEMP/Build/SourcePackages/checkouts/tilawa/web/frontend/e2e/fixtures/multi_036_001_005.wav" "$docs/voice.wav"
    xcrun simctl launch "$device" "$bundle" -welcomeCompleted YES -VerifyVoice
    for _ in {1..120}; do
        [[ -s "$docs/voice-result.txt" ]] && break
        sleep 1
    done
    cat "$docs/voice-result.txt"
    grep -q 'V5' "$docs/voice-cached.txt"
    grep -qE 'Yasin .*4.*5' "$docs/voice-result.txt"
    xcrun simctl terminate "$device" "$bundle"
    echo "V5 disponible hors connexion et suivi de Ya-Sin validé."
    exit 0
fi
# Part du processeur prise par l’app pendant trois secondes, et sa mémoire.
# Un écran en place ne doit presque plus rien calculer. Sinon, la pile dit ce qui l’occupe.
mesurer() {
    perl -MTime::HiRes=time,sleep -e '
        my ($name, $pid) = @ARGV;
        sub cpu { my $s = 0; $s = $s * 60 + $_ for split /:/, `ps -o time= -p $pid`; $s }
        my ($t, $c) = (time, cpu());
        sleep 3;
        my $share = 100 * (cpu() - $c) / (time - $t);
        printf "%s : processeur %d %%, mémoire %d Mo\n", $name, $share, `ps -o rss= -p $pid` / 1024;
        print `sample $pid 2 -file /dev/stdout 2>/dev/null | head -n 160` if $share > 60;
    ' "$1" "$2"
}
capture() {
    local name=$1 pid pause=6 accueilli=YES
    shift
    if [[ "$name" == Guide* ]]; then accueilli=NO; fi
    pid=$(xcrun simctl launch "$device" "$bundle" -AppleLanguages '(fr)' -AppleLocale fr_FR -welcomeCompleted "$accueilli" "$@" | awk '{ print $NF }')
    case "$name" in
        Ecoute|Explorer|Papier*) pause=11 ;;
    esac
    sleep "$pause"
    mesurer "$name" "$pid"
    xcrun simctl io "$device" screenshot "$out/$name.png"
    xcrun simctl terminate "$device" "$bundle"
}
# La traduction en direct et le Moushaf papier, seuls ou avec les autres écrans de lecture.
captures_direct() {
    capture Direct -PageTest -Direct
    capture DirectNuit -PageTest -Direct -Nuit
    capture DirectLong -PageTest -Direct -Long
    capture DirectAttente -PageTest -Direct -Attente
    capture DirectCherche -PageTest -Direct -Cherche
    capture DirectReplie -PageTest -Direct -Replie
    capture DirectOptions -PageTest -Direct -Options
    capture Ailleurs -PageTest -Ailleurs
    capture Papier -PageTest -Papier
    capture PapierNuit -PageTest -Papier -Nuit
    capture PapierVide -PageTest -Papier -SansMot
}
# Les exercices de vocabulaire, avant et après la réponse.
captures_exercices() {
    capture Sens -PageTest -Cartes -Sens
    capture SensFaux -PageTest -Cartes -Sens -Faux
    capture Trou -PageTest -Cartes -Trou
    capture TrouTrouve -PageTest -Cartes -Trou -Trouve -Nuit
}
# Tout ce qui aide à apprendre, à retrouver un passage et à garder ses données.
captures_etude() {
    captures_exercices
    capture Semblables -PageTest -Semblables
    capture SemblablesLong -PageTest -Semblables -Long -Nuit
    capture Suite -PageTest -Semblables -Suite
    capture SuiteFaux -PageTest -Semblables -Suite -Faux
    capture Confusions -PageTest -Confusions
    capture Recherche -PageTest -Recherche misericorde
    capture RechercheSon -PageTest -Recherche sirat
    capture Rappel -PageTest -Rappel -reminder.on YES -reminder.minute 1170
    capture Sauvegarde -PageTest -Sauvegarde
    capture GuideGestes -Gestes
    capture GuideMicro -Micro
}
if [[ "${CAPTURES_ETUDE:-false}" == "true" ]]; then
    captures_etude
    capture Tafsir -PageTest -Tafsir
    capture Test -PageTest -Quiz
    capture Journal -PageTest -Journal
    capture Reglages -PageTest -Reglages
    capture Programme -PageTest -Programme -Exemple
    capture DirectCherche -PageTest -Direct -Cherche
    exit 0
fi
if [[ "${CAPTURES_DIRECT:-false}" == "true" ]]; then
    captures_direct
    exit 0
fi
if [[ "${CAPTURES_MASQUE:-false}" == "true" ]]; then
    capture Premier -PageTest -Suivi -Voile -Ala -Liaison -SansErreur
    capture Suivant -PageTest -Suivi -Voile -Ala -SansErreur
    capture Nuit -PageTest -Suivi -Voile -Ala -SansErreur -Nuit
    capture Erreur -PageTest -Suivi -Voile -Ala
    capture SansTajwid -PageTest -Suivi -Voile -Ala -SansErreur -SansTajwid
    capture Visible -PageTest -Suivi -Ala -SansErreur
    exit 0
fi
if [[ "${CAPTURES_SURLIGNAGE:-false}" == "true" ]]; then
    capture Selection -PageTest -Surligner -Selection
    capture Passages -PageTest -Surligner
    capture Favoris -PageTest -Surligner -Favoris
    capture Debut -PageTest -Surligner -Debut
    capture Action -PageTest -Surligner -Action
    capture Edition -PageTest -Surligner -Edition -Nuit
    exit 0
fi
if [[ "${CAPTURES_TRADUCTION:-false}" == "true" ]]; then
    capture Ala -PageTest -Suivi -Ala -SansErreur
    capture Liaison -PageTest -Suivi -Ala -Liaison -SansErreur
    capture RetourLigne -PageTest -Suivi -RetourLigne -SansErreur
    capture Long -PageTest -Suivi -Long
    capture Nuit -PageTest -Suivi -RetourLigne -Nuit -SansErreur
    capture Suivi -PageTest -Suivi
    exit 0
fi
if [[ "${CAPTURES_VOCABULAIRE:-false}" == "true" ]]; then
    capture Categories -PageTest -Cartes -Categories
    capture Recto -PageTest -Cartes -Recto
    capture Reponse -PageTest -Cartes -Carte
    capture Explorer -PageTest -Cartes -Explorer
    capture Cartes -PageTest -Cartes -DeckDemo
    capture MotsAcquis -PageTest -Cartes -MotsAcquis
    captures_exercices
    exit 0
fi
if [[ "${CAPTURES_LECTURE:-false}" == "true" ]]; then
    capture Lecture -PageTest -Fixe
    capture Suivi -PageTest -Suivi
    capture Historique -PageTest -Suivi -HistoriqueSourate
    capture Programme -PageTest -Exemple -Programme
    capture Planning -PageTest -Planning
    capture Demain -PageTest -Planning -Demain
    capture Detail -PageTest -Suivi -HistoriqueSourate -Detail
    capture VersetSaute -PageTest -Suivi -VersetSaute
    capture SansTajwid -PageTest -Suivi -VersetSaute -SansTajwid
    capture Masque -PageTest -Suivi -Voile
    capture MotsDevoiles -PageTest -Suivi -Voile -Ala -SansErreur -Devoile
    capture MotsDevoilesPlein -PageTest -Suivi -Voile -Ala -SansErreur -Devoile -Plein
    capture MotsDevoilesNuit -PageTest -Suivi -Voile -Ala -SansErreur -Devoile -Nuit
    capture SansFrancais -reader.translateWhileReciting NO -PageTest -Suivi
    capture Reglages -reader.translateWhileReciting NO -PageTest -Reglages
    capture Devoiler -PageTest -Masque
    capture Traduction -reader.translateWhileReciting NO -PageTest
    capture Long -PageTest -Suivi -Long
    capture Nuit -PageTest -Suivi -Nuit
    capture Options -PageTest -Fixe -Options
    capture OptionsNuit -PageTest -Fixe -Options -Nuit
    capture Modes -PageTest -Modes
    capture PageFrancais -PageTest -Francais
    capture Fiche -PageTest -Fiche
    capture FicheRacine -PageTest -Fiche -Racine
    capture FichePassages -PageTest -Fiche -Passages
    capture FicheNuit -PageTest -Fiche -Nuit
    captures_direct
    captures_etude
    capture Ecoute -PageTest -Fixe -Ecoute
    capture Surligner -PageTest -Surligner -Selection
    # En dernier : cette séance est enregistrée dans le simulateur.
    capture Fin -PageTest -Suivi -Fin
    exit 0
fi
capture Suivi -PageTest -Suivi
capture ReglagesTest -PageTest -Quiz -Parametres
capture Acquis -PageTest -Programme -Question1
capture Objectif -PageTest -Programme -Question2
capture Rythme -PageTest -Programme -Question3
capture Jours -PageTest -Programme -Question4
capture Programme -PageTest -Programme -Exemple
capture Ecoute -PageTest -Fixe -Ecoute
capture Test -PageTest -Quiz
capture Fiche -PageTest -Fiche
capture FicheRacine -PageTest -Fiche -Racine
capture FichePassages -PageTest -Fiche -Passages
capture Menu -PageTest -Accueil
capture Recto -PageTest -Cartes -Recto
capture Reponse -PageTest -Cartes -Carte
capture Explorer -PageTest -Cartes -Explorer
capture ReponseTest -PageTest -Quiz -Manche
capture Cartes -PageTest -Cartes -DeckDemo
capture Seconde -PageTest -Cartes -Seconde
capture Libre -PageTest -Cartes -Libre
capture Tafsir -PageTest -Tafsir
capture Lecture -PageTest -RetourLecture
if [[ "${CAPTURES_COMPLETES:-0}" == "1" ]]; then
capture Fixe -PageTest -Fixe
capture Modes -PageTest -Modes
capture Plein -PageTest -Fixe -Plein
capture Traduction -PageTest
capture Masque -PageTest -Masque
capture Journal -PageTest -Journal
capture Manche -PageTest -Quiz -Manche
fi
