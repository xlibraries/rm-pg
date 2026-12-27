#!/usr/bin/env bash
# The #8 ceiling experiments against the deployed dialer (see README). Needs RMPG_SPIKE_TOKEN in the
# environment (the terminal where you set the Worker secret); never prints it.
#   bash experiments.sh URL BOX_HOST BOX_PORT
# Each "dial" experiment fires N parallel triggers: N independent Durable Objects, each dialing the box.
# Results: one line per Durable Object in .tmp/results-<time>.tsv (label <TAB> JSON from the dialer).
set -u
[ $# -eq 3 ] || { echo "usage: bash experiments.sh URL BOX_HOST BOX_PORT" >&2; exit 2; }
url=$1 host=$2 port=$3
[ -n "${RMPG_SPIKE_TOKEN:-}" ] || { echo "RMPG_SPIKE_TOKEN is not set: use the terminal where you set the Worker secret" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$here/.tmp"
out=$here/.tmp/results-$(date +%H%M%S).tsv
stamp=$(date +%s) # fresh run ids: a locationHint only applies to newly created Durable Objects

post() { curl -sS -m 600 -X POST "$url/$1" -H "Authorization: Bearer $RMPG_SPIKE_TOKEN" -H 'content-type: application/json' -d "$2" 2>&1 | tr -d '\n'; }

dial() { # LABEL MODE N [HINT]
  local label=$1 mode=$2 n=$3 hint=${4:-} extra=
  [ -n "$hint" ] && extra=",\"hint\":\"$hint\""
  echo "== $label: $n x $mode${hint:+, hint $hint}" >&2
  for i in $(seq 1 "$n"); do
    (printf '%s\t%s\n' "$label" "$(post dial "{\"host\":\"$host\",\"port\":$port,\"run\":\"$label-$stamp-$i\",\"mode\":\"$mode\"$extra}")" >>"$out") &
  done
  wait
}

bench() { # LABEL N [HINT]: R2 read ceiling inside Cloudflare, no box involved
  local label=$1 n=$2 hint=${3:-} extra=
  [ -n "$hint" ] && extra=",\"hint\":\"$hint\""
  echo "== $label: $n x r2bench${hint:+, hint $hint}" >&2
  for i in $(seq 1 "$n"); do
    (printf '%s\t%s\n' "$label" "$(post r2bench "{\"run\":\"$label-$stamp-$i\",\"key\":\"spike/256m.bin\",\"bytes\":1073741824,\"chunk\":33554432$extra}")" >>"$out") &
  done
  wait
}

dial s1 synthetic 1
dial s4 synthetic 4
dial s16 synthetic 16
dial r1 r2 1
dial r4 r2 4
dial r16 r2 16
dial s1-apac synthetic 1 apac
dial r4-apac r2 4 apac
bench b1 1
bench b4 4
echo "done: $out" >&2
