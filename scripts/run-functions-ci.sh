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
    export EXCHANGE_BATCH_STORAGE=UseDevelopmentStorage=true
    export EXCHANGE_BATCH_PARTNERS='{"synthetic-partner":"SYNTHETIC-FACILITY"}'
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
certificates=$(mktemp -d "$PWD/build/partner-certs.XXXXXX")
scripts/partners/issue-test-certificates.sh "$certificates/keys" >build/partner-certificates.log 2>&1
for name in valid expired future renewed revoked; do
    scripts/partners/registry.sh register SYNTHETIC-FACILITY "$certificates/keys/$name.pem"
done
scripts/partners/registry.sh register SYNTHETIC-OTHER "$certificates/keys/wrong-partner.pem"
fingerprint() { openssl x509 -in "$1" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':'; }
scripts/partners/registry.sh revoke "$(fingerprint "$certificates/keys/revoked.pem")"
status=0
scripts/partners/registry.sh expiring 2 >build/partner-expiring.json || status=$?
[[ $status == 3 ]]
export EXCHANGE_CERT_SHA256
EXCHANGE_CERT_SHA256=$(fingerprint "$certificates/keys/valid.pem")
scripts/smoke.sh | tee build/smoke-results.log
scripts/partners/check-certificates.sh "$certificates/keys" | tee build/partner-results.log
npm install --prefix build/partner-ci --no-audit --no-fund @azure/storage-blob@12.30.0
NODE_PATH="$PWD/build/partner-ci/node_modules" node scripts/partners/check-batch.cjs | tee build/partner-batch.log
scripts/sqlcmd.sh -d Exchange -Q "IF (SELECT COUNT(*) FROM dbo.Intake WHERE ControlId IN ('CI-BATCH-1', 'CI-BATCH-2')) <> 2 OR EXISTS (SELECT 1 FROM dbo.Intake WHERE ControlId = 'CI-BATCH-WRONG') THROW 51008, 'Partner batch admission or deduplication failed.', 1;"
scripts/sqlcmd.sh -d Exchange <db/config/intake-assertions.sql
pwsh -NoProfile -NonInteractive -File scripts/Test-ExchangeHealth.ps1 | tee build/health.json
scripts/induce-blocking.sh
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    { printf '## Functions smoke and health\n\n```text\n'; cat build/smoke-results.log build/health.json; printf '```\n'; } >> "$GITHUB_STEP_SUMMARY"
fi
