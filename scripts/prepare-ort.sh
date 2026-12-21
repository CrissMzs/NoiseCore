#!/bin/bash
set -euo pipefail
version=1.23.2
name="onnxruntime-osx-arm64-$version"
root="$PWD/.build/noise-ort"
mkdir -p "$root"
if [[ ! -f "$root/$name/include/onnxruntime_c_api.h" ]]; then
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  echo "Reading Microsoft release digest for $name" >&2
  curl --fail --retry 3 -sSL "https://api.github.com/repos/microsoft/onnxruntime/releases/tags/v$version" -o "$work/release.json"
  digest="$(python3 - "$work/release.json" "$name.tgz" <<'PY'
import json,sys,re
asset=next(a for a in json.load(open(sys.argv[1]))['assets'] if a['name']==sys.argv[2])
assert re.fullmatch(r'sha256:[a-f0-9]{64}',asset['digest'])
print(asset['digest'][7:])
PY
)"
  echo "Expected SHA256 $digest" >&2
  curl --fail --retry 3 -sSL "https://github.com/microsoft/onnxruntime/releases/download/v$version/$name.tgz" -o "$work/ort.tgz"
  echo "$digest  $work/ort.tgz" | shasum -a 256 -c - >&2
  tar -xzf "$work/ort.tgz" -C "$root"
fi
echo "$root/$name"
