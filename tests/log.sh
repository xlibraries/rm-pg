#!/usr/bin/env bash
# Tests for `rmpg log`, `rmpg log -f` and `rmpg jobs`. Offline: a fake ssh runs the box-side command
# here (and can drop the first connection), a fake tmux lists "windows" from a file, and
# RMPG_REMOTE_LOGDIR points the box's log dir at tests/.tmp-log/box. Deleted on exit.
# Run: tests/log.sh   (exit code = number of failures)
set -o pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$repo/tests/.tmp-log
proj=$tmp/proj
box=$tmp/box
rm -rf "$tmp"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$proj/.rmpg" "$tmp/bin"
{ # RMPG_DIR = the project itself: the "box" is this machine
  echo RMPG_USER=root
  echo RMPG_HOST=example.invalid
  echo RMPG_PORT=22
  printf 'RMPG_DIR=%q\n' "$proj"
  echo RMPG_SESSION=rmpg-proj-alpha
  echo RMPG_MACHINE=alpha
  echo RMPG_FOLLOW=any
  echo RMPG_DIRECTION=two-way
} >"$proj/.rmpg/alpha.env"
printf '#!/bin/sh\nexit 0\n' >"$tmp/bin/mutagen" # fake mutagen: every sync flush succeeds
cat >"$tmp/bin/ssh" <<'EOF'
#!/usr/bin/env bash
# Fake ssh: drops the options and the destination and runs the command here. Counts calls in
# $FAKE_SSH_COUNT; with FAKE_SSH_DROP=N the first call is killed after N s and exits 255 (lost connection).
while [ $# -gt 0 ]; do case $1 in -p | -o) shift 2 ;; -*) shift ;; *) break ;; esac; done
shift
n=$(($(cat "$FAKE_SSH_COUNT" 2>/dev/null || echo 0) + 1))
echo "$n" >"$FAKE_SSH_COUNT"
if [ -n "${FAKE_SSH_DROP:-}" ] && [ "$n" = 1 ]; then
  bash -c "$*" &
  p=$!
  sleep "$FAKE_SSH_DROP"
  kill "$p" 2>/dev/null
  wait "$p" 2>/dev/null
  exit 255
fi
exec bash -c "$*"
EOF
cat >"$tmp/bin/tmux" <<'EOF'
#!/usr/bin/env bash
# Fake tmux: new-window records -n NAME in $FAKE_TMUX_WINDOWS and runs the window's command in the
# background (bash -lc -> bash -c: no login profile); has-session succeeds; anything else lists the names.
case $1 in
  new-window)
    while [ $# -gt 1 ]; do
      case $1 in -n) name=$2; shift 2 ;; *) shift ;; esac
    done
    echo "$name" >>"$FAKE_TMUX_WINDOWS"
    bash -c "${1/bash -lc/bash -c}" </dev/null >/dev/null 2>&1 &
    ;;
  has-session) exit 0 ;;
  *) cat "$FAKE_TMUX_WINDOWS" 2>/dev/null ;;
esac
EOF
chmod +x "$tmp/bin/ssh" "$tmp/bin/tmux" "$tmp/bin/mutagen"
export PATH=$tmp/bin:$PATH RMPG_REMOTE_LOGDIR=$box TMPDIR=$tmp/t RMPG_MUTAGEN=$tmp/bin/mutagen
export FAKE_SSH_COUNT=$tmp/ssh.count FAKE_TMUX_WINDOWS=$tmp/windows

fails=0
check() { # NAME WANT GOT
  if [[ $3 == "$2" ]]; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s\n        want: %s\n        got:  %s\n' "$1" "$2" "$3"
    fails=$((fails + 1))
  fi
}
reset() { # empty box, no windows, no ssh calls, no drop
  rm -rf "$box" "$TMPDIR" "$FAKE_SSH_COUNT"
  mkdir -p "$box" "$TMPDIR"
  : >"$FAKE_TMUX_WINDOWS"
  unset FAKE_SSH_DROP
}
follow() { # ARGS... -> $rc; stdout in $tmp/out, stderr in $tmp/err. A hang fails after 30 s (rc 124)
  "$repo/cli/rmpg" log -f "$@" >"$tmp/out" 2>"$tmp/err" &
  local p=$! n=0
  while kill -0 "$p" 2>/dev/null && ((n < 300)); do
    sleep 0.1
    n=$((n + 1))
  done
  if kill -0 "$p" 2>/dev/null; then # dump who is still running (and in what state) before killing it
    echo "HANG: rmpg log -f $* still running after 30 s. stderr: $(cat "$tmp/err")" >&2
    ps -A -o pid=,ppid=,stat=,args= | grep -E "rmpg|\.tmp-log|tail|tee|wc|sleep" | grep -v grep | cut -c1-200 >&2
    if [[ -d /proc/$p ]]; then # Linux: where each child waits in the kernel, and who holds the follow fifos
      for c in $(pgrep -P "$p"); do echo "  pid $c ($(cat /proc/$c/comm)) waits in: $(cat /proc/$c/wchan)" >&2; done
      for d in /proc/[0-9]*; do
        h=$(ls -l "$d/fd" 2>/dev/null | grep -E 'rmpg-follow' | sed 's/.* \([0-9]*\) -> /fd \1 -> /' | tr '\n' ' ')
        [[ -n $h ]] && echo "  ${d#/proc/} ($(cat "$d/comm" 2>/dev/null)): $h" >&2
      done
    fi
    pkill -TERM -P "$p" 2>/dev/null
    kill -TERM "$p" 2>/dev/null
    sleep 1
    kill -KILL "$p" 2>/dev/null
  fi
  wait "$p"
  rc=$?
  if ((n >= 300)); then rc=124; fi
}
same() { cmp -s "$1" "$2" && echo identical || echo "differ: $(od -c "$2" | head -3 | tr -s ' ')"; }
calls() { cat "$FAKE_SSH_COUNT" 2>/dev/null || echo 0; }
cd "$proj" || exit 1

echo "== rmpg log -f"
reset
printf 'hello\nworld\n[rmpg exit 3]\n' >"$box/rmpg-1.log"
printf 'old\n[rmpg exit 0]\n' >"$box/rmpg-0.log"
touch -t 202001010000 "$box/rmpg-0.log"
follow rmpg-1
check 'finished job: prints the log' identical "$(same "$box/rmpg-1.log" "$tmp/out")"
check 'finished job: exits with its exit code' 3 "$rc"
follow
check 'no name: follows the newest log' 3 "$rc"
check 'temp dir removed' '' "$(ls -A "$TMPDIR")"

reset
L=$box/rmpg-2.log
echo rmpg-2 >"$FAKE_TMUX_WINDOWS"
printf 'start\n' >"$L"
(
  sleep 0.8
  printf 'epoch 1  10%%\repoch 1  50%%\r' >>"$L"
  sleep 0.8
  printf 'epoch 1 100%%\n' >>"$L"
  sleep 0.5
  printf '[rmpg exit 0]\n' >>"$L"
) &
follow rmpg-2
wait
check 'running job: streams to the end, \r bytes intact' identical "$(same "$L" "$tmp/out")"
check 'running job: exit code 0' 0 "$rc"
check 'running job: one ssh connection' 1 "$(calls)"

reset
L=$box/rmpg-3.log
echo rmpg-3 >"$FAKE_TMUX_WINDOWS"
: >"$L"
(
  for i in $(seq 1 30); do
    printf 'line %s\n' "$i" >>"$L"
    sleep 0.1
  done
  printf '[rmpg exit 7]\n' >>"$L"
) &
export FAKE_SSH_DROP=1
follow rmpg-3
wait
check 'ssh drop: output byte-identical (no gap, no repeat)' identical "$(same "$L" "$tmp/out")"
check 'ssh drop: exit code passed through' 7 "$rc"
check 'ssh drop: reconnected once' 2 "$(calls)"
check 'ssh drop: says so on stderr' yes "$(grep -q 'reconnecting in 1s, resuming at byte' "$tmp/err" && echo yes || echo "no: $(cat "$tmp/err")")"

reset
printf 'step 1\n' >"$box/rmpg-4.log" # no exit line, no tmux window
follow rmpg-4
check 'killed job: exit 5' 5 "$rc"
check 'killed job: explains' yes "$(grep -q 'ended without an exit line' "$tmp/err" && echo yes || echo "no: $(cat "$tmp/err")")"

reset
L=$box/rmpg-5.log
echo rmpg-5 >"$FAKE_TMUX_WINDOWS"
printf 'step 1\n' >"$L"
(sleep 1 && rm "$L") &
follow rmpg-5
wait
check 'log deleted mid-follow: exit 4' 4 "$rc"

reset
follow nomatch
check 'no such log: exit 3' 3 "$rc"
check 'no such log: one attempt, no retry loop' 1 "$(calls)"

reset
echo rmpg-6 >"$FAKE_TMUX_WINDOWS"
printf 'forever\n' >"$box/rmpg-6.log"
"$repo/cli/rmpg" log -f rmpg-6 >/dev/null 2>&1 &
p=$!
sleep 1.5
kill -TERM "$p"
wait "$p"
rc=$?
sleep 1
check 'kill (TERM) while idle: exits 143 at once' 143 "$rc"
check 'kill: temp dir removed' '' "$(ls -A "$TMPDIR")"
check 'kill: no box-side loop left' 0 "$(pgrep -f "$box" | wc -l | tr -d ' ')"

echo "== rmpg log"
reset
seq 1 250 >"$box/rmpg-7.log"
"$repo/cli/rmpg" log rmpg-7 >"$tmp/out" 2>&1
check 'plain log: last 200 lines' '200 51' "$(wc -l <"$tmp/out" | tr -d ' ') $(head -n 1 "$tmp/out")"

echo "== rmpg jobs"
reset
printf 'a\n[rmpg exit 1]\n' >"$box/rmpg-100000-1.log"
printf 'python a.py\n' >"$box/rmpg-100000-1.cmd"
printf 'b\n' >"$box/rmpg-110000-2.log"
printf 'python b.py --lr 1e-3\n' >"$box/rmpg-110000-2.cmd"
printf 'c\n' >"$box/rmpg-120000-3.log"
# Distinct mtimes: Linux stamps files on a coarse clock, so files written ms apart can tie, and ls -t
# then sorts them by name.
touch -t 202001010000 "$box/rmpg-100000-1.log"
touch -t 202001010001 "$box/rmpg-110000-2.log"
touch -t 202001010002 "$box/rmpg-120000-3.log"
echo rmpg-110000-2 >"$FAKE_TMUX_WINDOWS"
"$repo/cli/rmpg" jobs >"$tmp/out" 2>&1
row() { awk -v n="$1" '$1 == n' "$tmp/out" | tr -s ' '; }
check 'jobs: header' 'JOB STATE LAST OUT COMMAND' "$(head -n 1 "$tmp/out" | tr -s ' ' | sed 's/ $//')"
check 'jobs: finished job, exit code, command' 'exit 1|python a.py' "$(row rmpg-100000-1 | awk '{print $2" "$3"|"$6" "$7}')"
check 'jobs: running job, command with args' 'running|python b.py --lr 1e-3' "$(row rmpg-110000-2 | awk '{print $2"|"$5" "$6" "$7" "$8}')"
check 'jobs: no exit line and no window' 'gone, no exit code' "$(row rmpg-120000-3 | awk '{print $2" "$3" "$4" "$5}')"
check 'jobs: newest first' 'rmpg-120000-3 rmpg-110000-2 rmpg-100000-1' "$(awk 'NR > 1 {print $1}' "$tmp/out" | paste -sd' ' -)"
reset
"$repo/cli/rmpg" jobs >"$tmp/out" 2>&1
check 'jobs: none' "no bg jobs in $box" "$(cat "$tmp/out")"

echo "== rmpg bg -> log -f -> jobs, end to end on the fake box"
reset
out=$("$repo/cli/rmpg" bg 'echo from-job; sleep 1; exit 4' 2>&1)
name=$(printf '%s\n' "$out" | sed -n 's/^started tmux window \(rmpg-[0-9-]*\) .*/\1/p')
check 'bg: started a job' yes "$([[ -n $name ]] && echo yes || echo "no: $out")"
check 'bg: recorded its command' 'echo from-job; sleep 1; exit 4' "$(cat "$box/$name.cmd" 2>&1)"
follow "$name"
check 'bg then log -f at once: job output, exit line' 'from-job|[rmpg exit 4]' "$(paste -sd'|' - <"$tmp/out")"
check 'bg then log -f: job exit code' 4 "$rc"
check 'bg: name cached for completion' "$name" "$(tail -n 1 "$proj/.rmpg/alpha.logs")"
"$repo/cli/rmpg" jobs >"$tmp/out" 2>&1
check 'bg then jobs: state and command' 'exit 4|echo from-job; sleep 1; exit 4' \
  "$(awk -v n="$name" '$1 == n' "$tmp/out" | tr -s ' ' | awk '{s=$2" "$3"|"; for (i = 6; i <= NF; i++) s = s (i > 6 ? " " : "") $i; print s}')"

echo
if [[ $fails -eq 0 ]]; then echo "all passed"; else echo "$fails FAILED"; fi
exit "$fails"
