#!/usr/bin/env bash
set -euo pipefail

input="${1:?Pass the BIOS font zip}"
output="${2:?Pass the generated include path}"
xxd -i < "$input" > "$output"
