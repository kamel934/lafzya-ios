#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
pdf=Lafzya/Corpus/Moushaf1421.pdf
tmp=$(mktemp "$pdf.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cat Ressources/Moushaf1421.01 Ressources/Moushaf1421.02 > "$tmp"
echo "08eaf9325ac8f476d007f236756baae3f5b08bb8e81aa6a6617000c14e150996  $tmp" | shasum -a 256 -c -
if test -f "$pdf"; then
 cmp "$tmp" "$pdf"
else
 mv "$tmp" "$pdf"
fi
