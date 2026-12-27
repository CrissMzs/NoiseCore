#!/bin/bash
set -euo pipefail
version=1.23.2
name="onnxruntime-osx-arm64-$version"
root="$PWD/.build/noise-ort"
mkdir -p "$root"
if [[ ! -f "$root/$name/include/onnxruntime_c_api.h" ]]; then
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  digest=b4d513ab2b26f088c66891dbbc1408166708773d7cc4163de7bdca0e9bbb7856
  echo "Expected SHA256 $digest" >&2
  curl --fail --retry 3 --show-error --location --progress-bar "https://github.com/microsoft/onnxruntime/releases/download/v$version/$name.tgz" -o "$work/ort.tgz"
  echo "$digest  $work/ort.tgz" | shasum -a 256 -c - >&2
  tar -xzf "$work/ort.tgz" -C "$root"
fi
echo "$root/$name"
