#!/usr/bin/env bash
# Tests for scripts/clipboard, with stand-ins for cliphist and the
# notifications: your clipboard history isn't read or cleared, and nothing
# outside a temporary folder is changed. Exits nonzero if any check fails.
#
#     tests/clipboard.sh
set -u
S=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/scripts/clipboard
W=$(mktemp -d)
trap 'rm -rf -- "$W"' EXIT
n=0 bad=0 T= R= D= rc=

ok() {
    n=$((n + 1))
    if eval "$2"; then
        echo "ok   $1"
    else
        bad=1
        echo "FAIL $1 (exit $rc)"
        sed 's/^/     /' "$T/log" "$T/out"
    fi
}

# A session folder and a history of three entries, a file each.
fresh() {
    T=$(mktemp -d "$W/XXXXXX")
    R=$T/${1-run} D=$T/${1-run}/quickshell-clipboard
    mkdir -m 700 "$R"
    mkdir "$T/bin" "$T/db"
    : >"$T/log"
    printf one >"$T/db/1"; printf two >"$T/db/2"; printf three >"$T/db/3"
    cat >"$T/bin/cliphist" <<'E'
#!/usr/bin/env bash
echo "cliphist $1" >>"$T/log"
case $1 in
    decode)
        IFS=$'\t' read -r id _
        [[ -f $T/db/$id ]] || { echo "id $id not found" >&2; exit 1; }
        # (read, it's still written out if the history is cleared meanwhile)
        text=$(<"$T/db/$id")
        [[ -z ${SLOW-} ]] || { : >"$T/started"; sleep "$SLOW"; }
        printf %s "$text"
        echo decoded >>"$T/log" ;;
    wipe)
        [[ -z ${WIPE_FAIL-} ]] || { echo "opening db: timeout" >&2; exit 1; }
        rm -f "$T"/db/* ;;
esac
E
    cat >"$T/bin/notify-send" <<'E'
#!/usr/bin/env bash
echo "notify ${@: -2}" >>"$T/log"
E
    chmod +x "$T/bin/"*
}

run() { # [VAR=VALUE...] -- ARGS...
    local vars=()
    while [[ $1 != -- ]]; do vars+=("$1"); shift; done
    shift
    env -i PATH="$T/bin:$PATH" T="$T" XDG_RUNTIME_DIR="$R" ${vars[@]+"${vars[@]}"} "$BASH" "$S" "$@" >"$T/out" 2>&1 </dev/null
    rc=$?
}
files() { find "$D" -type f ! -name lock 2>/dev/null | wc -l; }
started() { # waits for a decoder to be at it
    local i
    for ((i = 0; i < 100; i++)); do [[ ! -e $T/started ]] || return 0; sleep 0.05; done
    return 1
}
# The history was cleared once every decoder was done, not before.
waited() { [[ $(grep -c '^decoded' "$T/log") == 2 && $(tail -n 1 "$T/log") == "cliphist wipe" ]]; }
logged() { grep -q -- "$1" "$T/log"; }

echo "## Previews"
fresh; run -- thumbs 1 3
ok "one for each entry, and where it is" '[[ $rc == 0 && $(<"$T/out") == "1"$'"'\t'"'"$D/thumb-1.png"$'"'\n'"'"3"$'"'\t'"'"$D/thumb-3.png" && $(<"$D/thumb-3.png") == three ]]'
ok "only you can read them" '[[ $(stat -c %a "$D" "$D/thumb-1.png" | xargs) == "700 600" ]]'
run -- thumbs 2 9
ok "those no longer listed go, and one that's gone makes none" '[[ $rc == 0 && $(<"$T/out") == "2"$'"'\t'"'"$D/thumb-2.png" && $(files) == 1 ]]'
run -- thumbs 1 '2; touch x'
ok "only ids are taken" '[[ $rc == 2 ]] && logged "cliphist decode"'
fresh "a \$(touch x) 'b\" #c"; run -- thumbs 1
ok "a folder with an awkward name" '[[ $rc == 0 && $(<"$D/thumb-1.png") == one && $(<"$T/out") == "1"$'"'\t'"'"$D/thumb-1.png" ]]'

echo "## No private folder: no files, anywhere"
none() { # NAME, after run
    ok "$1" '[[ $rc == 3 && ! -s $T/log && ! -s $T/out && $(files) == 0 ]]'
}
fresh; run XDG_RUNTIME_DIR= -- thumbs 1; none "none given"
fresh; run XDG_RUNTIME_DIR=run -- thumbs 1; none "not a full path"
fresh; run XDG_RUNTIME_DIR="$T/no" -- thumbs 1; none "not there"
fresh; chmod 755 "$R"; run -- thumbs 1; none "open to others"
fresh; ln -s "$R" "$T/link"; run XDG_RUNTIME_DIR="$T/link/" -- thumbs 1; none "a link"
fresh; mkdir -m 755 "$D"; run -- thumbs 1; none "the shell's folder in it is open to others"
fresh; mkdir -m 700 "$T/else"; ln -s "$T/else" "$D"; run -- thumbs 1; none "the shell's folder in it is a link"
ok "  and nothing went where it leads" '[[ -z $(ls -A "$T/else") ]]'
fresh; : >"$D"; run -- drag 1 png
ok "it's a file: nothing to drag out either" '[[ $rc == 3 && ! -s $T/log ]]'
ok "the panel has no /tmp of its own" '! grep -q "/tmp" "${S%/scripts/*}/modules/clipboard/ClipboardManager.qml"'

echo "## Dragging out"
fresh; run -- drag 2 jpg
ok "a file with the entry in full" '[[ $rc == 0 && $(<"$T/out") == "$D/drag-2.jpg" && $(<"$D/drag-2.jpg") == two ]]'
run -- drag 2 ../x
ok "only a plain extension" '[[ $rc == 2 ]]'
run -- drag 9 png
ok "an entry that's gone: no file" '[[ $rc == 1 && ! -s $T/out && $(files) == 1 ]]'

echo "## Clearing"
fresh; run -- thumbs 1 2; run -- drag 3 png; run -- wipe
ok "the history and its files go, without a word" '[[ $rc == 0 && -z $(ls -A "$T/db") && $(files) == 0 ]] && ! logged notify'
run -- thumbs 1 2
ok "previews asked for before it, made after: none" '[[ $rc == 0 && ! -s $T/out && $(files) == 0 ]]'
fresh; run -- thumbs 1 2; run WIPE_FAIL=1 -- wipe
ok "it fails: says why, and all is still there" '[[ $rc == 1 && -s $T/db/1 && $(files) == 2 ]] && logged "notify Couldn.t clear the clipboard history opening db: timeout"'
fresh; mkdir -p "$D/thumb-1.png/x"; chmod 700 "$D"; run -- wipe
ok "a preview can't be removed: cleared, but says so" '[[ $rc == 100 && -z $(ls -A "$T/db") ]] && logged "notify .*not all of its previews"'
fresh; chmod 755 "$R"; run -- wipe
ok "without a private folder it clears the history still" '[[ $rc == 0 && -z $(ls -A "$T/db") ]]'

fresh
env -i PATH="$T/bin:$PATH" T="$T" XDG_RUNTIME_DIR="$R" SLOW=1 "$BASH" "$S" thumbs 1 2 >/dev/null 2>&1 &
p=$!
started; run -- wipe; wait "$p"
ok "while previews are being made: it waits, and none is left after" 'waited && [[ $rc == 0 && -z $(ls -A "$T/db") && $(files) == 0 ]]'

# (as when the panel closes)
fresh
env -i PATH="$T/bin:$PATH" T="$T" XDG_RUNTIME_DIR="$R" SLOW=1 "$BASH" "$S" thumbs 1 2 >/dev/null 2>&1 &
p=$!
started; kill -KILL "$p"; wait "$p" 2>/dev/null; run -- wipe; sleep 0.5
ok "the same, their maker killed halfway" 'waited && [[ $rc == 0 && -z $(ls -A "$T/db") && $(files) == 0 ]]'

echo
echo "$n checks: $( ((bad)) && echo FAILURES || echo all passed)"
exit "$bad"
