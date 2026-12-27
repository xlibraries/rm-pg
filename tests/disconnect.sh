#!/usr/bin/env bash
# Tests for `rmpg ls` (live state) and `rmpg disconnect` (final sync, terminate, forget; --force, --all).
# Offline: a fake mutagen serves session states from a file, records every call, and makes a final sync
# succeed, fail or hang per session. Everything lives in tests/.tmp-disconnect, deleted on exit.
# Run: tests/disconnect.sh   (exit code = number of failures)
set -o pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$repo/tests/.tmp-disconnect
proj=$tmp/proj
fake=$tmp/fake
rm -rf "$tmp"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$fake"
cat >"$tmp/bin/mutagen" <<'EOF'
#!/usr/bin/env bash
# Fake mutagen. $FAKE/sessions: name<TAB>paused<TAB>conflicts<TAB>status<TAB>last error (the CLI's template
# format). $FAKE/outs-<session>: output-session count. $FAKE/flush-<session> or flush-out: ok|fail|hang.
echo "$*" >>"$FAKE/calls"
[ "$1" = sync ] || exit 0
cmd=$2
shift 2
case $cmd in
  list)
    sel= sess=
    while [ $# -gt 0 ]; do
      case $1 in --label-selector | --template) [ "$1" = --label-selector ] && sel=$2; shift 2 ;; --long) shift ;; *) sess=$1; shift ;; esac
    done
    if [ -n "$sel" ]; then cat "$FAKE/outs-${sel#rmpg-out=}" 2>/dev/null || echo 0; exit 0; fi
    if [ -n "$sess" ]; then awk -F'\t' -v s="$sess" '$1 == s { print $4; f = 1 } END { exit !f }' "$FAKE/sessions"; exit; fi
    cat "$FAKE/sessions"
    ;;
  flush)
    if [ "$1" = --label-selector ]; then m=$(cat "$FAKE/flush-out" 2>/dev/null); else m=$(cat "$FAKE/flush-$1" 2>/dev/null); fi
    case ${m:-ok} in ok) exit 0 ;; fail) exit 1 ;; hang) exec sleep 60 ;; esac
    ;;
  terminate)
    [ "$1" = --label-selector ] && exit 0
    awk -F'\t' -v s="$1" '$1 != s' "$FAKE/sessions" >"$FAKE/s.new" && mv "$FAKE/s.new" "$FAKE/sessions"
    ;;
esac
exit 0
EOF
chmod +x "$tmp/bin/mutagen"
export RMPG_MUTAGEN=$tmp/bin/mutagen FAKE=$fake

fails=0
check() { # NAME WANT GOT
  if [[ $3 == "$2" ]]; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s\n        want: %s\n        got:  %s\n' "$1" "$2" "$3"
    fails=$((fails + 1))
  fi
}
conn() { # NAME FOLLOW: a connection file for machine NAME, session rmpg-proj-NAME
  cat >"$proj/.rmpg/$1.env" <<EOF
RMPG_USER=root
RMPG_HOST=example.invalid
RMPG_PORT=22
RMPG_DIR=/workspace/proj
RMPG_SESSION=rmpg-proj-$1
RMPG_MACHINE=$1
RMPG_FOLLOW=$2
RMPG_DIRECTION=two-way
EOF
}
session() { printf '%s\t%s\t%s\t%s\t%s\n' "rmpg-proj-$1" "$2" "$3" "$4" "${5:-}" >>"$fake/sessions"; } # NAME PAUSED CONFLICTS STATUS [ERR]
reset() { # fresh project and fake state; cd back in, since the old project dir was the cwd
  rm -rf "$proj" "$fake"/*
  mkdir -p "$proj/.rmpg"
  : >"$fake/sessions"
  : >"$fake/calls"
  cd "$proj" || exit 1
}
called() { grep -qx -- "$1" "$fake/calls" && echo yes || echo no; } # exact mutagen argument line
run() { "$repo/cli/rmpg" "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?; }
has() { grep -q -- "$2" "$1" && echo yes || echo "no: $(cat "$1")"; }
gone() { [[ -e $1 ]] && echo kept || echo removed; }

echo "== rmpg ls"
reset
for n in alpha beta gamma delta eps zeta; do conn "$n" any; done
session alpha false 0 'Watching for changes'
session beta true 0 'Disconnected'
session gamma false 2 'Watching for changes'
session delta false 0 'Scanning files' 'sync failed: waiting: lib on b, follows a'
session eps false 0 'Connecting to beta' 'unable to connect to beta: dial tcp: i/o timeout'
cd "$proj" || exit 1
run ls
state() { awk -F'\t' -v n="@$1" '$1 == n { print $4 }' "$tmp/out"; }
check 'ls: watching' 'watching for changes' "$(state alpha)"
check 'ls: paused' 'paused' "$(state beta)"
check 'ls: conflicts' '2 conflicts' "$(state gamma)"
check 'ls: checkout gate shows as waiting, not error' 'waiting: lib on b, follows a' "$(state delta)"
check 'ls: error' 'error: unable to connect to beta: dial tcp: i/o timeout' "$(state eps)"
check 'ls: connection file without a session' 'no sync session (reconnect)' "$(state zeta)"
check 'ls: host and mode columns kept' $'root@example.invalid:22\tany · two-way' "$(awk -F'\t' '$1 == "@alpha" { print $2 "\t" $3 }' "$tmp/out")"

echo "== rmpg disconnect"
reset
conn alpha any
session alpha false 0 'Watching for changes'
run disconnect
check 'one machine: no @NAME needed, exit 0' 0 "$rc"
check 'final sync ran' yes "$(called 'sync flush rmpg-proj-alpha')"
check 'session terminated' yes "$(called 'sync terminate rmpg-proj-alpha')"
check 'connection file removed' removed "$(gone "$proj/.rmpg/alpha.env")"
check 'says files on the box stay' yes "$(has "$tmp/out" '@alpha disconnected; files on the box were left in place')"

reset
conn alpha any
conn beta any
session alpha false 0 'Watching for changes'
session beta false 0 'Watching for changes'
run disconnect
check 'two machines, no @NAME: refused (exit 2)' 2 "$rc"
check '...nothing terminated' no "$(called 'sync terminate rmpg-proj-alpha')"

echo fail >"$fake/flush-rmpg-proj-alpha"
run @alpha disconnect
check 'final sync fails: refused (exit 3)' 3 "$rc"
check '...kept the connection file' kept "$(gone "$proj/.rmpg/alpha.env")"
check '...did not terminate' no "$(called 'sync terminate rmpg-proj-alpha')"
check '...says how to force it' yes "$(has "$tmp/err" 'rmpg @alpha disconnect --force')"
run @alpha disconnect --force
check '--force: exit 0' 0 "$rc"
check '--force: terminated, file removed' 'yes removed' "$(called 'sync terminate rmpg-proj-alpha') $(gone "$proj/.rmpg/alpha.env")"
check '--force: says the final sync was incomplete' yes "$(has "$tmp/out" 'without a complete final sync')"
check 'the other machine is untouched' 'no kept' "$(called 'sync terminate rmpg-proj-beta') $(gone "$proj/.rmpg/beta.env")"

reset
conn alpha any
session alpha false 0 'Watching for changes'
echo hang >"$fake/flush-rmpg-proj-alpha"
s=$SECONDS
RMPG_DISCONNECT_TIMEOUT=1 run disconnect
took=$((SECONDS - s))
check 'final sync hangs: refused after the timeout (exit 3)' 3 "$rc"
check '...within seconds, not forever' yes "$( ((took <= 4)) && echo yes || echo "no, ${took}s")"
check '...says it timed out' yes "$(has "$tmp/err" 'took over 1s')"

reset
conn alpha any
session alpha false 0 'Connecting to beta' 'unable to connect to beta'
run disconnect
check 'box unreachable: refused without waiting on a final sync' '3 no' "$rc $(called 'sync flush rmpg-proj-alpha')"
run disconnect --force
check 'box unreachable, --force: disconnected' '0 removed' "$rc $(gone "$proj/.rmpg/alpha.env")"

reset
conn beta demand
session beta true 0 'Disconnected'
run disconnect
check 'on-demand: resumed for the final sync, then terminated' 'yes yes yes' \
  "$(called 'sync resume rmpg-proj-beta') $(called 'sync flush rmpg-proj-beta') $(called 'sync terminate rmpg-proj-beta')"
reset
conn beta demand
session beta true 0 'Disconnected'
echo fail >"$fake/flush-rmpg-proj-beta"
run disconnect
check 'on-demand, refused: paused again' '3 yes' "$rc $(called 'sync pause rmpg-proj-beta')"

reset
conn alpha any
session alpha false 0 'Watching for changes'
echo 2 >"$fake/outs-rmpg-proj-alpha"
run disconnect
check 'outputs: final sync and terminate by label' 'yes yes' \
  "$(called 'sync flush --label-selector rmpg-out=rmpg-proj-alpha') $(called 'sync terminate --label-selector rmpg-out=rmpg-proj-alpha')"

reset
conn gamma branch
session gamma false 0 'Scanning files' 'waiting: proj on main, follows feature'
mkdir -p "$proj/.git"
echo 'ref: refs/heads/main' >"$proj/.git/HEAD"
printf '.\tref: refs/heads/feature\n' >"$proj/.rmpg/gamma.heads"
run disconnect
check 'waiting on a checkout: refused, no code sync attempted' '3 no' "$rc $(called 'sync flush rmpg-proj-gamma')"
check '...explains why' yes "$(has "$tmp/err" 'waiting on a checkout')"
run disconnect --force
check 'waiting, --force: terminated, heads file removed too' 'yes removed removed' \
  "$(called 'sync terminate rmpg-proj-gamma') $(gone "$proj/.rmpg/gamma.env") $(gone "$proj/.rmpg/gamma.heads")"

reset
conn alpha any
session alpha false 0 'Watching for changes'
run disconnect
check 'no session left: nothing to sync, just forgotten' '0 removed' "$rc $(gone "$proj/.rmpg/alpha.env")"
reset
conn alpha any
run disconnect
check 'connection file without a session: forgotten, no flush' '0 no removed' "$rc $(called 'sync flush rmpg-proj-alpha') $(gone "$proj/.rmpg/alpha.env")"

echo "== rmpg disconnect --all"
reset
conn alpha any
conn beta any
session alpha false 0 'Watching for changes'
session beta false 0 'Watching for changes'
echo fail >"$fake/flush-rmpg-proj-beta"
run disconnect --all
check '--all: one refused → exit 3' 3 "$rc"
check '--all: the good one is disconnected anyway' 'yes removed' "$(called 'sync terminate rmpg-proj-alpha') $(gone "$proj/.rmpg/alpha.env")"
check '--all: the refused one is kept' 'no kept' "$(called 'sync terminate rmpg-proj-beta') $(gone "$proj/.rmpg/beta.env")"
run disconnect --all --force
check '--all --force: the rest goes too' '0 removed' "$rc $(gone "$proj/.rmpg/beta.env")"

echo
if [[ $fails -eq 0 ]]; then echo "all passed"; else echo "$fails FAILED"; fi
exit "$fails"
