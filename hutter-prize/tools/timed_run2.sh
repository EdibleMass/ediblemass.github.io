#!/bin/bash
# Runs the unmodified compressor, samples its position in the coder stream every 20 s,
# stops it about 3 MB into the article zone (or after CAP seconds) and prints zone timings.
CAP="${1:-9000}"; STOP_AT="${2:-22020096}"
./comp9 > run.out 2>&1 &
PID=$!; start=$(date +%s); echo "$start" > t0; : > pos.log
while kill -0 "$PID" 2>/dev/null; do
  now=$(date +%s); fd=""
  for f in /proc/$PID/fd/*; do
    [ "$(readlink "$f" 2>/dev/null)" = "$PWD/archive9.cmix.temp" ] && fd="${f##*/}"
  done
  pos=0; [ -n "$fd" ] && pos=$(awk '/^pos:/{print $2}' "/proc/$PID/fdinfo/$fd" 2>/dev/null)
  hwm=$(awk '/VmHWM/{print $2}' "/proc/$PID/status" 2>/dev/null)
  echo "$now ${pos:-0} ${hwm:-0}" >> pos.log
  if [ "${pos:-0}" -ge "$STOP_AT" ] || [ $((now - start)) -ge "$CAP" ]; then kill "$PID"; break; fi
  sleep 20
done
wait "$PID" 2>/dev/null
rm -f ppm.page .main .main_phda9prepr .main_reordered .ready4cmix archive9.cmix.temp
awk -v s="$start" '
  { t=$1-s; p=$2; if (p>0 && !t0) t0=t; if (p>=13107200 && !t1) {t1=t; p1=p} if (p>=19136512 && !t2) {t2=t; p2=p} last_t=t; last_p=p; if ($3>hw) hw=$3 }
  END { printf "coding began after %d s; stream position %.2f MB reached at %d s; %.2f MB at %d s; last sample %.2f MB at %d s; peak resident set %.2f GiB\n", t0, p1/1e6, t1, p2/1e6, t2, last_p/1e6, last_t, hw/1048576;
        if (t2 && last_p>p2) printf "article zone rate: %.0f B/s over %.2f MB\n", (last_p-p2)/(last_t-t2), (last_p-p2)/1e6;
        if (t1 && t2) printf "text-start and redirect zone rate: %.0f B/s\n", (p2-p1)/(t2-t1) }' pos.log
