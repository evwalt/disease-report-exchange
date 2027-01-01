#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
umask 077
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
for tool in dotnet semgrep gitleaks; do
    directory=$(TF_BUILD=False scripts/pipeline/install-tools.sh "$tool")
    export PATH="$directory:$PATH"
done

# Copy the current source, including uncommitted edits, with Git's normal ignore rules.
mkdir "$scratch/source"
git ls-files --cached --others --exclude-standard -z | python3 -c '
from pathlib import Path
from shutil import copy2
import os, sys
destination = Path(sys.argv[1])
for item in sys.stdin.buffer.read().split(b"\0"):
    if not item:
        continue
    path = Path(os.fsdecode(item))
    if path.is_file():
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        copy2(path, target)
' "$scratch/source"
cd "$scratch/source"
# Capture the clean secret result before restore creates build output.
scripts/pipeline/gate.sh secrets
scripts/pipeline/gate.sh sast
scripts/pipeline/gate.sh dependencies
printf 'Clean source passed all three gates.\n'

expect_block() {
    local gate=$1 status=$2 finding=$3
    local actual=0
    shift 3
    scripts/pipeline/gate.sh "$gate" "$@" >"$scratch/$gate.log" 2>&1 || actual=$?
    if [[ $actual != "$status" ]] || ! grep -Fq "$finding" "$scratch/$gate.log"; then
        printf '%s expected status %s for %s, got %s\n' "$gate" "$status" "$finding" "$actual" >&2
        cat "$scratch/$gate.log" >&2
        exit 1
    fi
    printf '%s blocked its seeded defect (%s).\n' "$gate" "$finding"
}

# Emit only a fabricated generic token, outside the worktree and without committing it.
mkdir "$scratch/source/secret-fixture"
printf 'api_%s = "%s"\n' key "$(openssl rand -hex 24)" >"$scratch/source/secret-fixture/example.ini"
expect_block secrets 17 generic-api-key "$scratch/source/secret-fixture"

cat >src/Exchange.Core/ScannerFixture.cs <<'CS'
using Microsoft.Data.SqlClient;
internal static class ScannerFixture
{
    public static SqlCommand Query(string value) => new SqlCommand($"SELECT * FROM Example WHERE Name = '{value}'");
}
CS
expect_block sast 1 exchange-dynamic-sql

python3 - <<'PY'
from xml.etree import ElementTree as ET

path = "src/Exchange.Core/Exchange.Core.csproj"
project = ET.parse(path)
references = ET.SubElement(project.getroot(), "ItemGroup")
ET.SubElement(references, "PackageReference", Include="Newtonsoft.Json", Version="12.0.1")
project.write(path, encoding="utf-8")
PY
expect_block dependencies 1 GHSA-5crp-9r3c-p9vr
