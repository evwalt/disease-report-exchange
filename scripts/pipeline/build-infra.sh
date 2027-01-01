#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
output=${1:?Pass a directory for compiled templates}
mkdir -p "$output"
export DOTNET_BUNDLE_EXTRACT_BASE_DIR="$PWD/.local/bicep-bundle"
for file in infra/*.bicep; do
    bicep lint "$file"
    bicep build "$file" --outfile "$output/$(basename "${file%.bicep}").json"
done
