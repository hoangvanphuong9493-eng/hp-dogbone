#!/usr/bin/env bash
# Đóng gói plugin thành dist/HP_Dogbone_v<VERSION>.rbz (VERSION lấy từ hp_dogbone.rb)
set -euo pipefail
cd "$(dirname "$0")/.."
ver=$(sed -n "s/.*VERSION = '\([^']*\)'.*/\1/p" hp_dogbone.rb)
build=$(sed -n "s/.*BUILD = '\([^']*\)'.*/\1/p" hp_dogbone/main.rb)
if [ "$ver" != "$build" ]; then
  echo "Lệch phiên bản: hp_dogbone.rb=$ver, main.rb=$build" >&2
  exit 1
fi
mkdir -p dist
out="dist/HP_Dogbone_v$ver.rbz"
rm -f "$out"
zip -q -r -X "$out" hp_dogbone.rb hp_dogbone
echo "Đã tạo $out"
