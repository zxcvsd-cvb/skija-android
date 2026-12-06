#!/bin/bash
# robust chunked downloader: append only exact-size chunks
URL="$1"; OUT="$2"; TOTAL="$3"; CHUNK="${4:-8388608}"
cd /root/askink/build
[ -f "$OUT" ] || : > "$OUT"
while :; do
  CUR=$(stat -c%s "$OUT")
  if [ "$CUR" -ge "$TOTAL" ]; then echo "DONE $CUR"; exit 0; fi
  END=$((CUR+CHUNK-1)); [ "$END" -ge "$TOTAL" ] && END=$((TOTAL-1))
  WANT=$((END-CUR+1))
  rm -f .chunk.part
  curl -sS --max-time 240 -r "$CUR-$END" -o .chunk.part "$URL" 2>/dev/null
  GOT=$(stat -c%s .chunk.part 2>/dev/null || echo 0)
  if [ "$GOT" -eq "$WANT" ]; then
    cat .chunk.part >> "$OUT"
  else
    echo "chunk fail at $CUR want=$WANT got=$GOT"
    sleep 2
  fi
done
