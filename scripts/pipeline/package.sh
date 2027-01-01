#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
output=${1:?Pass an artifact directory}
mkdir -p "$output"
output=$(cd "$output" && pwd)
[[ -z $(ls -A "$output") ]] || { echo 'Use an empty artifact directory.' >&2; exit 2; }
mkdir "$output/db"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

scripts/dotnet.sh publish src/Exchange.Functions -c Release -r linux-x64 --no-self-contained -o "$scratch/worker"
test -f "$scratch/worker/host.json"
test -f "$scratch/worker/functions.metadata"
(cd "$scratch/worker" && zip -qr "$output/function.zip" .)
unzip -tq "$output/function.zip"
scripts/dotnet.sh publish src/Exchange.Cli -c Release -p:UseAppHost=false -o "$output/migrate"
cp -R db/changes db/rollback "$output/db/"
cp scripts/pipeline/deploy.sh scripts/pipeline/install-tools.sh "$output/"
scripts/pipeline/build-infra.sh "$output/infra"
git rev-parse HEAD >"$output/source-commit.txt"
(cd "$output" && find . -type f -print0 | xargs -0 shasum -a 256) >"$scratch/SHA256SUMS"
mv "$scratch/SHA256SUMS" "$output/"
