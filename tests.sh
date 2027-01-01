#!/bin/sh
# Runs part of the tests, for computers that share them: `./tests.sh 2 4` is the second of four parts.
# Whatever else it is given goes to Blood.
set -e
cd "$(dirname "$0")"
part=$1 parts=$2
shift 2
names=$(sed -nE 's/^test "(([^"\\]|\\.)*)".*/\1/p' src/*_tests.blood | sed 's/\\"/"/g')
# A test's name says which part has it, so that new ones don't move the others, and each part finds what it compiled last time.
# The number that `h` begins with is one that divides the time evenly for now.
mine=$(printf '%s\n' "$names" | LC_ALL=C awk -v part="$part" -v parts="$parts" -v h0=447 '
    BEGIN { for (i = 32; i < 127; i++) code[sprintf("%c", i)] = i }
    { h = h0; for (i = 1; i <= length($0); i++) h = (h * 31 + code[substr($0, i, 1)]) % 1000003; if (h % parts == part - 1) print }')
IFS='
'
set -f
for name in $mine; do set -- "$@" "-k=$name"; done
unset IFS
echo "part $part of $parts: $(printf '%s\n' "$mine" | wc -l) of $(printf '%s\n' "$names" | wc -l) tests"
exec blood test --release --exact "$@"
