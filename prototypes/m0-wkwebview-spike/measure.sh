#!/bin/bash
# 用法：measure.sh <label> <duration> -- <app args...>
# 启动 spike、找出新出现的 WebKit XPC 进程、用 M0 采样器统计 CPU/RSS。
set -u
cd "$(dirname "$0")"
label="$1"; duration="$2"; shift 2; [ "$1" = "--" ] && shift
out="artifacts/${label}-app.jsonl"; ext="artifacts/${label}-ext.jsonl"
rm -f "$out" "$ext"
before=$(pgrep -f 'com.apple.WebKit' | sort || true)
./m0-spike --label="$label" --stats="$out" "$@" &
pid=$!
sleep 3
after=$(pgrep -f 'com.apple.WebKit' | sort || true)
extra=$(comm -13 <(echo "$before") <(echo "$after") | paste -sd, -)
echo "app=$pid extra=[$extra]"
python3 ../m0-electron/tools/sampler.py --root "$pid" --extra "$extra" --out "$ext" --interval 3 --duration "$duration"
wait "$pid" 2>/dev/null
echo "done label=$label"
