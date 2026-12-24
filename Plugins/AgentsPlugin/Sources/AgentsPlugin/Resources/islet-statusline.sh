#!/bin/sh
input=$(cat)
dir=$(dirname "$0")
printf '%s' "$input" | curl -q --noproxy '*' -sf --connect-timeout 1 -m 2 -K /dev/fd/3 -X POST "http://127.0.0.1:@PORT@/statusline" \
  -H "Content-Type: application/json" \
  -H "Expect:" \
  -H "X-Islet-Agent: @AGENT@" \
  --data-binary @->/dev/null 2>&1 3<<'ISLET_CONFIG' &
header = "Authorization: Bearer @TOKEN@"
ISLET_CONFIG
if [ -f "$dir/islet-statusline.original" ]; then
  shell=$(command -v bash || echo sh)
  printf '%s' "$input" | "$shell" -c "$(cat "$dir/islet-statusline.original")"
fi
