#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build/azurite
export npm_config_cache="$PWD/build/npm"
# Build tools are already restored in the SQL verification step.
function_root="$PWD/src/Exchange.Functions/bin/Debug/net10.0"
engine=
storage=
cleanup() {
    if [[ -n $engine ]]; then kill -- "-$engine" 2>/dev/null || true; fi
    if [[ -n $storage ]]; then kill -- "-$storage" 2>/dev/null || true; fi
}
trap cleanup EXIT
setsid npx --yes --package azurite@3 azurite --location "$PWD/build/azurite" --silent >build/azurite.log 2>&1 &
storage=$!
# Read-only health checks still use the CI administrative connection through sqlcmd.
ci_password="Worker$(openssl rand -hex 12)!Sql9"
printf '::add-mask::%s\n' "$ci_password"
(
    scripts/sqlcmd.sh -d master -Q "CREATE LOGIN exchange_ci_worker WITH PASSWORD = '$ci_password';"
    scripts/sqlcmd.sh -d Exchange -Q 'CREATE USER exchange_ci_worker FOR LOGIN exchange_ci_worker; ALTER ROLE exchange_intake ADD MEMBER exchange_ci_worker; ALTER ROLE exchange_reference ADD MEMBER exchange_ci_worker;'
    export EXCHANGE_SQL="Server=127.0.0.1,1433;Database=Exchange;User ID=exchange_ci_worker;Password=$ci_password;Encrypt=True;TrustServerCertificate=True;Connect Timeout=5;"
    exec setsid npx --yes --package azure-functions-core-tools@4 func start --no-build --script-root "$function_root"
) >build/functions.log 2>&1 &
engine=$!
for attempt in {1..90}; do
    if curl -fsS -o /dev/null http://127.0.0.1:7071/api/health/ready 2>/dev/null; then break; fi
    if ! kill -0 "$engine" 2>/dev/null || [[ $attempt == 90 ]]; then
        tail -80 build/functions.log >&2
        exit 1
    fi
    sleep 2
done
scripts/smoke.sh | tee build/smoke-results.log
scripts/sqlcmd.sh -d Exchange <db/config/intake-assertions.sql
pwsh -NoProfile -NonInteractive -File scripts/Test-ExchangeHealth.ps1 | tee build/health.json
scripts/induce-blocking.sh
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    { printf '## Functions smoke and health\n\n```text\n'; cat build/smoke-results.log build/health.json; printf '```\n'; } >> "$GITHUB_STEP_SUMMARY"
fi
