#!/usr/bin/env bash
# Experiment round 2 for #8 against the separate rmpg-dialer-exp Worker. Needs RMPG_SPIKE_TOKEN in the
# environment (never printed).
#   bash exp.sh URL BOX_IP SOCK_PORT HTTP_PORT e2            # placement: apac vs apac-ne vs apac-se
#   bash exp.sh URL BOX_IP SOCK_PORT HTTP_PORT e1e3 HINT     # sockets per object, then HTTP dial-in
# Results: .tmp/exp-<set>-<time>.tsv, one line per request: label <TAB> JSON from the Durable Object.
set -u
[ $# -ge 5 ] || { echo "usage: bash exp.sh URL BOX_IP SOCK_PORT HTTP_PORT e2|e1e3 [HINT]" >&2; exit 2; }
url=$1 ip=$2 sport=$3 hport=$4 set=$5 hint=${6:-}
[ -n "${RMPG_SPIKE_TOKEN:-}" ] || { echo "RMPG_SPIKE_TOKEN is not set: use the terminal where you set the Worker secret" >&2; exit 2; }
[ "$set" != e1e3 ] || [ -n "$hint" ] || { echo "e1e3 needs the HINT chosen from e2" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$here/.tmp"
out=$here/.tmp/exp-$set-$(date +%H%M%S).tsv
stamp=$(date +%s)
dns=$(printf '%s' "$ip" | tr . -).sslip.io # fetch() can't target an IP literal; sslip.io resolves it back

post() { curl -sS -m 900 -X POST "$url/$1" -H "Authorization: Bearer $RMPG_SPIKE_TOKEN" -H 'content-type: application/json' -d "$2" 2>&1 | tr -d '\n'; }

sock() { # LABEL REQUESTS SOCKS HINT same|distinct: REQUESTS concurrent requests, each opening SOCKS sockets
  local label=$1 n=$2 socks=$3 h=$4 mode=$5 i run body extra=
  [ -n "$h" ] && extra=",\"hint\":\"$h\""
  echo "== $label: $n request(s) x $socks socket(s), $mode object(s)${h:+, hint $h}" >&2
  for i in $(seq 1 "$n"); do
    run=$label-$stamp-$i
    [ "$mode" = same ] && run=$label-$stamp
    body="{\"host\":\"$ip\",\"port\":$sport,\"run\":\"$run\",\"socks\":$socks$extra}"
    (r=$(post sock "$body"); printf '%s\t%s\n' "$label" "$r" >>"$out") &
  done
  wait
}

http() { # LABEL STREAMS HINT
  local label=$1 streams=$2 h=$3 body extra=
  [ -n "$h" ] && extra=",\"hint\":\"$h\""
  echo "== $label: HTTP dial-in, $streams stream(s) to $dns${h:+, hint $h}" >&2
  body="{\"host\":\"$dns\",\"port\":$hport,\"run\":\"$label-$stamp\",\"streams\":$streams,\"key\":\"spike/256m.bin\",\"chunk\":16777216,\"seconds\":20$extra}"
  r=$(post http "$body")
  printf '%s\t%s\n' "$label" "$r" >>"$out"
}

case $set in
  e2)
    for h in apac apac-ne apac-se; do sock "e2-$h" 4 1 "$h" distinct; done
    ;;
  e1e3)
    for k in 1 2 4 6 8 12; do sock "e1-k$k" 1 "$k" "$hint" distinct; done
    sock e1-m4x5 4 5 "$hint" same # 4 invocations x 5 sockets inside ONE Durable Object
    http e3-st1 1 "$hint"
    http e3-st4 4 "$hint"
    ;;
  *) echo "unknown set: $set" >&2; exit 2 ;;
esac
echo "done: $out" >&2
