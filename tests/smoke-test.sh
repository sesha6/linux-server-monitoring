#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

bash -n "$ROOT/monitor.sh"

OUTPUT="$(bash "$ROOT/monitor.sh" --once --log-file "$TEMP_DIR/monitor.csv")"

grep -q "CPU usage" <<< "$OUTPUT"
grep -q "Memory usage" <<< "$OUTPUT"
grep -q "Disk usage" <<< "$OUTPUT"
grep -q "STATUS:" <<< "$OUTPUT"
grep -q "timestamp,cpu_percent,memory_percent,disk_percent" "$TEMP_DIR/monitor.csv"

if bash "$ROOT/monitor.sh" --interval 2 >/dev/null 2>&1; then
  echo "Expected invalid interval to fail, but it succeeded." >&2
  exit 1
fi

echo "Smoke tests passed."
