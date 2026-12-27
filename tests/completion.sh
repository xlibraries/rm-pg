#!/usr/bin/env bash
# Tab-completion tests for cli/rmpg:
#   bash: the real completion function, fed COMP_LINE/COMP_POINT.
#   zsh:  the completion logic with zsh's completion builtins stubbed, then real TAB presses in an
#         interactive zsh on a pseudo-terminal (zsh/zpty).
#   log-name cache: background refresh against a fake ssh.
# Offline: a fake connection in tests/.tmp (host example.invalid, never contacted), deleted on exit.
# Run: tests/completion.sh   (exit code = number of failures)
set -o pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$repo/tests/.tmp
proj=$tmp/proj
rm -rf "$tmp"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$proj/.rmpg" "$proj/sub"
for m in alpha beta; do
  cat >"$proj/.rmpg/$m.env" <<EOF
RMPG_USER=root
RMPG_HOST=example.invalid
RMPG_PORT=22
RMPG_DIR=/workspace/proj
RMPG_SESSION=rmpg-proj-$m
RMPG_MACHINE=$m
RMPG_FOLLOW=any
RMPG_DIRECTION=two-way
EOF
done
printf '%s\n' rmpg-100000-1 rmpg-110000-2 >"$proj/.rmpg/alpha.logs" # as `rmpg bg` writes it, oldest first
touch "$proj/sub/train.py"

fails=0
check() { # NAME WANT GOT
  if [[ $3 == "$2" ]]; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s\n        want: %s\n        got:  %s\n' "$1" "$2" "$3"
    fails=$((fails + 1))
  fi
}
SUBS='bg completion disconnect help jobs log ls run sh status sync'
LOGS='rmpg-100000-1 rmpg-110000-2'

# ---- bash
echo "== bash $BASH_VERSION"
rmpg() { "$repo/cli/rmpg" "$@"; }
eval "$(rmpg completion bash)"
COMP_WORDBREAKS=$' \t\n"\'@><=;|&(:' # bash's interactive default: splits words at "@"
comp() {                             # LINE -> sorted unique candidates
  COMP_LINE=$1
  COMP_POINT=${#1}
  COMPREPLY=()
  _rmpg
  printf '%s\n' "${COMPREPLY[@]}" | sort -u | paste -sd' ' -
}
cd "$proj/sub" || exit 1 # a subfolder: the connection is found through the parents
check 'bash: subcommands' "$SUBS" "$(comp 'rmpg ')"
check 'bash: subcommand prefix' 'log ls' "$(comp 'rmpg l')"
check 'bash: machines ("@" left to bash)' 'alpha beta' "$(comp 'rmpg @')"
check 'bash: machine prefix' 'alpha' "$(comp 'rmpg @al')"
check 'bash: subcommand after @NAME' 'log' "$(comp 'rmpg @alpha lo')"
check 'bash: completion shells' 'bash zsh' "$(comp 'rmpg completion ')"
check 'bash: disconnect flags' '--all --force' "$(comp 'rmpg disconnect --')"
check 'bash: run CMD completes commands' 'bash' "$(comp 'rmpg run bas' | tr ' ' '\n' | grep -x bash)"
check 'bash: log names (offline, cache)' "$LOGS" "$(comp 'rmpg @alpha log ')"
check 'bash: log -<TAB> offers -f' '-f' "$(comp 'rmpg @alpha log -')"
check 'bash: log names after -f' "$LOGS" "$(comp 'rmpg @alpha log -f ')"
check 'bash: log with 2 machines, no @NAME' '' "$(comp 'rmpg log ')"
cd / || exit 1 # anywhere under rm-pg finds rm-pg's own connection; "/" has none (nothing is written)
check 'bash: outside a connected folder' '' "$(comp 'rmpg @')"

# ---- zsh logic: stubs record what _rmpg offers
echo "== zsh $(zsh -fc 'echo $ZSH_VERSION'): logic"
cat >"$tmp/logic.zsh" <<'EOF'
# zsh -f logic.zsh REPO LINE...  -> one sorted line of offers per LINE
repo=$1; shift
rmpg() { "$repo/cli/rmpg" "$@" }
compdef() { : }
eval "$(rmpg completion zsh)"
compadd() { [[ $1 == -- ]] && shift; got+=("$@") }
_describe() { got+=(${(@)${(P)4}%%:*}) }
_normal() { got+=("normal[${(j:,:)words}]@$CURRENT") }
for line in "$@"; do
  got=()
  words=(${(z)line})
  [[ $line == *' ' ]] && words+=('')
  CURRENT=$#words
  _rmpg
  print -r -- "${(j: :)${(@o)got}}" # (@): keep it an array inside quotes, or (o) sorts one joined string
done
EOF
zcases=('rmpg ' 'rmpg @' 'rmpg @alpha ' 'rmpg @alpha log ' 'rmpg @alpha log -f ' 'rmpg run python ' 'rmpg @beta bg pyth' 'rmpg completion ')
zwant=("$SUBS" '@alpha @beta' "$SUBS" "$LOGS" "$LOGS" 'normal[python,]@2' 'normal[pyth]@1' 'bash zsh')
cd "$proj/sub" || exit 1
i=0
while IFS= read -r got; do
  check "zsh: '${zcases[i]}'" "${zwant[i]}" "$got"
  i=$((i + 1))
done < <(zsh -f "$tmp/logic.zsh" "$repo" "${zcases[@]}")
[[ $i -eq ${#zcases[@]} ]] || check 'zsh: logic script ran every case' "${#zcases[@]}" "$i"

# ---- zsh real TAB: unique matches only, read back as the edited command line
echo "== zsh: real TAB on a pty"
cat >"$tmp/tty.zsh" <<'EOF'
# zsh -f tty.zsh REPO DIR LINE...  -> the command line after typing LINE and pressing TAB, one per LINE
zmodload zsh/zpty || { print -u2 'no zsh/zpty'; exit 3 }
repo=$1 dir=$2; shift 2
zpty z 'TERM=xterm COLUMNS=200 LINES=50 zsh -f -i'
zpty -w z 'stty rows 50 cols 200' # a zpty starts at 0x0; a real size keeps completion listings deterministic
zpty -w z 'PS1=; unsetopt beep; autoload -Uz compinit && compinit -u -D' # -D: no .zcompdump written
zpty -w z "rmpg() { ${(q)repo}/cli/rmpg \"\$@\" }; eval \"\$(rmpg completion zsh)\""
# Widgets on ^X sequences, never ^T/^U: macOS's tty driver owns ^T (STATUS) and ^U (KILL), so one that
# lands while zle isn't in raw mode is eaten by the kernel (the CI macOS flake: a "load: ... running" line).
zpty -w z 'show() { zle -I; print -r -- "BUF<$BUFFER>"; BUFFER= }; zle -N show; bindkey "^Xs" show'
zpty -w z 'clr() { BUFFER= }; zle -N clr; bindkey "^Xr" clr'
zpty -w z "cd ${(q)dir}"
out=
await() { # up to 20 s for the literal $1 to appear in the output (CI Macs can be slow)
  local l deadline=$(( SECONDS + 20 ))
  while (( SECONDS < deadline )); do
    while zpty -r -t z l; do out+=$l; done
    [[ $out == *"$1"* ]] && return 0
    sleep 0.1
  done
  return 1
}
drain() { local l; sleep 0.3; while zpty -r -t z l; do :; done; }
attempt() { # LINE -> prints the edited line; returns 1 on timeout
  zpty -w -n z $'\x18r' # ^X r: start from an empty line, whatever an earlier case left
  drain
  out=
  zpty -w -n z "$1"$'\t\x18s' # TAB, then ^X s = show the edited line
  await 'BUF<' && await '>' || return 1
  local l=${out##*BUF<}
  print -r -- "${l%%>*}"
}
zpty -w z "print RE''ADY" # the echo shows RE''ADY; only the output has READY
await READY || { print -u2 'interactive zsh did not start'; exit 3 }
for line in "$@"; do
  attempt "$line" && continue
  print -u2 "tty: '$line' timed out, retrying once; last pty output: ${(qqqq)out[-300,-1]}"
  attempt "$line" && continue
  print -u2 "tty: '$line' timed out again; last pty output: ${(qqqq)out[-300,-1]}"
  print -r -- '(timeout)'
done
zpty -d z
EOF
tcases=('rmpg comp' 'rmpg @al' 'rmpg @alpha lo' 'rmpg bg python tra' 'rmpg @alpha log rmpg-11' 'rmpg @alpha log -' 'rmpg @alpha log -f rmpg-10' 'rmpg jo')
twant=('rmpg completion ' 'rmpg @alpha ' 'rmpg @alpha log ' 'rmpg bg python train.py ' 'rmpg @alpha log rmpg-110000-2 ' 'rmpg @alpha log -f ' 'rmpg @alpha log -f rmpg-100000-1 ' 'rmpg jobs ')
i=0
while IFS= read -r got; do
  check "zsh TAB: '${tcases[i]}'" "${twant[i]}" "$got"
  i=$((i + 1))
done < <(zsh -f "$tmp/tty.zsh" "$repo" "$proj/sub" "${tcases[@]}")
[[ $i -eq ${#tcases[@]} ]] || check 'zsh: pty script ran every case' "${#tcases[@]}" "$i"

# ---- log-name cache: answered locally, refreshed from the box in the background
echo "== log-name cache (fake ssh on PATH)"
mkdir -p "$tmp/bin"
cat >"$tmp/bin/ssh" <<'EOF'
#!/bin/sh
# Fake ssh: records the call, waits FAKE_SSH_DELAY s, then answers like `ls -tr /tmp/rmpg` (or fails).
echo call >>"$FAKE_SSH_CALLS"
sleep "${FAKE_SSH_DELAY:-0}"
[ "${FAKE_SSH_FAIL:-0}" = 1 ] && exit 255
printf 'rmpg-090000-7.log\n$(touch pwned).log\nrmpg-120000-8.log\nnot-a-log.txt\n'
EOF
chmod +x "$tmp/bin/ssh"
export FAKE_SSH_CALLS=$tmp/ssh.calls FAKE_SSH_DELAY=0 FAKE_SSH_FAIL=0
cache=$proj/.rmpg/alpha.logs
calls() { if [[ -f $FAKE_SSH_CALLS ]]; then wc -l <"$FAKE_SSH_CALLS" | tr -d ' '; else echo 0; fi; }
names() { PATH=$tmp/bin:$PATH "$repo/cli/rmpg" @alpha __complete logs | paste -sd' ' -; }
settled() { # up to 10 s for the refresh lock to go away
  local i
  for i in $(seq 1 100); do [[ -d $cache.lock ]] || return 0; sleep 0.1; done
  return 1
}
cd "$proj/sub" || exit 1

names >/dev/null
sleep 0.5
check 'cache: fresh cache, no ssh' 0 "$(calls)"

touch -t 202001010000 "$cache" # over a minute old
export FAKE_SSH_DELAY=3
s=$SECONDS
got=$(names)
took=$((SECONDS - s))
names >/dev/null # a second TAB while the refresh runs
check 'cache: answers from the cache, newest first' 'rmpg-110000-2 rmpg-100000-1' "$got"
check 'cache: TAB does not wait for the slow ssh' 'yes' "$( ((took <= 1)) && echo yes || echo "no, ${took}s")"
settled
check 'cache: one ssh for both TABs' 1 "$(calls)"
check 'cache: refreshed from the box (non-.log, unsafe names dropped)' 'rmpg-090000-7 rmpg-120000-8' "$(paste -sd' ' - <"$cache")"
check 'cache: refreshed names, newest first' 'rmpg-120000-8 rmpg-090000-7' "$(names)"
echo '$(touch pwned)' >>"$cache" # planted directly: the read side must drop it too
check 'cache: unsafe cached name not offered' 'rmpg-120000-8 rmpg-090000-7' "$(names)"
comp 'rmpg @alpha log ' >/dev/null
check 'cache: bash TAB ran nothing from a name' 'no pwned' "$([[ -e pwned ]] && echo 'pwned created' || echo 'no pwned')"

before=$(paste -sd' ' - <"$cache")
touch -t 202001010000 "$cache"
export FAKE_SSH_DELAY=0 FAKE_SSH_FAIL=1
names >/dev/null
settled
check 'cache: failed refresh leaves the cache as it was' "$before" "$(paste -sd' ' - <"$cache")"
check 'cache: lock released after a failure' 'no lock' "$([[ -d $cache.lock ]] && echo 'lock left' || echo 'no lock')"

echo
if [[ $fails -eq 0 ]]; then echo "all passed"; else echo "$fails FAILED"; fi
exit "$fails"
