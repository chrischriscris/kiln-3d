#!/bin/sh
# Runs some of the tests, as GitHub does: `./tests.sh window` has those about working by hand, `render` those about pictures, `fast`
# those about `--fast`, photos and denoising, and `program` all others. More than one of these can be named. Whatever comes after
# them goes to Blood, which runs one test after the other. So this runs two Bloods, which is as many as help.
cd "$(dirname "$0")" || exit
asked=" "
while [ $# -gt 0 ]; do
    case $1 in render|fast|window|program) asked="$asked$1 " ;; *) break ;; esac
    shift
done
if [ "$asked" = " " ]; then echo "usage: ./tests.sh render|fast|window|program... [what blood test takes]" >&2; exit 2; fi
files=
for f in src/*_tests.blood; do
    name=${f#src/}
    case ${name%_tests.blood} in
        gpu|light|look|surfaces) about=render ;;
        denoiser|photo|quick|softer) about=fast ;;
        apart|cutting|ears|hands|home|mate|moves|overlay|panels|posing|six|teammate|touch|window) about=window ;;
        *) about=program ;;
    esac
    case $asked in *" $about "*) files="$files $f" ;; esac
done
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
sed -nE 's/^test "(([^"\\]|\\.)*)".*/\1/p' $files | sed 's/\\"/"/g' > "$out/names"

# A test's name says which of the two has it, so that new ones don't move the others, and what was compiled stays good.
# The number that `h` begins with is one that divides the time evenly for now.
LC_ALL=C awk -v out="$out/" '
    BEGIN { for (i = 32; i < 127; i++) code[sprintf("%c", i)] = i }
    { h = 9513; for (i = 1; i <= length($0); i++) h = (h * 31 + code[substr($0, i, 1)]) % 1000003; print "-k=" $0 > (out "half" h % 2) }' "$out/names"
# Each has a store of its own, as Blood refuses what one asks when the other asks something else in the same one.
half() {
    IFS='
'
    set -f
    exec blood --db ".blood/half$n" test --release --exact "$@" $(cat "$out/half$n")
}
n=0; (half "$@") > "$out/0" 2>&1 & first=$!
n=1; (half "$@") > "$out/1" 2>&1 & second=$!
failed=0
wait $first || failed=1
wait $second || failed=1
cat "$out/0" "$out/1"

# Each has to have run, also if Blood didn't find one by its name.
passed=$(sed -n 's/^ok .* passed=\([0-9]*\).*/\1/p' "$out/0" "$out/1" | awk '{ n += $1 } END { print n + 0 }')
all=$(($(wc -l < "$out/names")))
echo "$passed of $all tests passed"
[ $failed = 0 ] && [ "$passed" -eq "$all" ]
