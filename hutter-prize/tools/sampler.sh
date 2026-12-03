#!/bin/bash
# Samples the compressor's read position in its coder stream every 20 s.
# Stops when the position reaches TARGET bytes, the process exits, or CAP seconds pass.
PID="$1"; TARGET="$2"; CAP="$3"; OUT="$4"
start=$(date +%s)
while :; do
  now=$(date +%s)
  [ -d /proc/$PID ] || { echo "$now process gone" >> "$OUT"; break; }
  pos=$(awk '/^pos:/{print $2}' /proc/$PID/fdinfo/5 2>/dev/null)
  rss=$(awk '/VmRSS/{print $2}' /proc/$PID/status 2>/dev/null)
  hwm=$(awk '/VmHWM/{print $2}' /proc/$PID/status 2>/dev/null)
  cpu=$(awk '{print $14+$15}' /proc/$PID/stat 2>/dev/null)
  echo "$now pos=$pos rss_kb=$rss hwm_kb=$hwm cpu_ticks=$cpu" >> "$OUT"
  [ -n "$pos" ] && [ "$pos" -ge "$TARGET" ] && { echo "$now target reached" >> "$OUT"; break; }
  [ $((now - start)) -ge "$CAP" ] && { echo "$now cap reached" >> "$OUT"; break; }
  sleep 20
done
