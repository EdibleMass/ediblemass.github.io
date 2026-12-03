#!/bin/bash
# Runs the diagnostic compressor in the current directory until CAP seconds, then stops it and removes its temp files.
# The compressor appends per-byte coded bits to cost.f32 (flushed every 64 KB), so stopping it loses at most 64 KB.
CAP="${1:-6840}"
./comp9 > run.out 2>&1 &
PID=$!; start=$(date +%s); echo "$start" > t0
while kill -0 "$PID" 2>/dev/null; do
  now=$(date +%s)
  if [ $((now - start)) -ge "$CAP" ]; then kill "$PID"; break; fi
  sleep 20
done
wait "$PID" 2>/dev/null
[ -f archive9.cmix.temp ] && cp -f .dict dict.keep 2>/dev/null
rm -f ppm.page .main .main_phda9prepr .main_reordered .ready4cmix archive9.cmix.temp
echo "elapsed $(( $(date +%s) - start )) s; cost entries $(( $(stat -c %s cost.f32 2>/dev/null || echo 0) / 4 ))"
