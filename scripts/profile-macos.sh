#!/usr/bin/env bash
set -euo pipefail
seconds="${1:-60}"
[[ "$seconds" =~ ^[1-9][0-9]*$ ]] || { echo 'Uso: profile-macos.sh [segundos]'; exit 2; }
pid="$(pgrep -x NoiseMac | head -1 || true)"
[[ -n "$pid" ]] || { echo 'Abre NøiseCore primero.'; exit 1; }
printf 'hora,pid,cpu_pct,rss_mib\n'
for ((i=0;i<seconds;i+=2)); do
    sample="$(ps -p "$pid" -o pid=,pcpu=,rss= || true)"
    [[ -n "$sample" ]] || break
    printf '%s,%s\n' "$(date +%H:%M:%S)" "$(awk '{printf "%s,%s,%.1f",$1,$2,$3/1024}' <<< "$sample")"
    sleep 2
done
