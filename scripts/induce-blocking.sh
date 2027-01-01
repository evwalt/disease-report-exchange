#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
dir=build/blocking
mkdir -p "$dir"
base=${EXCHANGE_URL:-http://127.0.0.1:7071/api}
sql=scripts/sqlcmd.sh
lock_pid=
blocker=
cleanup() {
    if [[ -n $blocker ]]; then "$sql" -d master -Q "KILL $blocker;" >/dev/null 2>&1 || true; fi
    if [[ -n $lock_pid ]]; then wait "$lock_pid" 2>/dev/null || true; fi
}
trap cleanup EXIT
started=$(date +%s)
lock_host="exchange-drill-$$"
"$sql" -H "$lock_host" -d Exchange -Q "SET NOCOUNT ON; BEGIN TRAN; SELECT COUNT_BIG(*) FROM dbo.Intake WITH (TABLOCKX, HOLDLOCK); WAITFOR DELAY '00:00:45'; ROLLBACK;" >"$dir/blocker.log" 2>&1 &
lock_pid=$!
for attempt in {1..30}; do
    blocker=$("$sql" -d Exchange -h -1 -W -Q "SET NOCOUNT ON; SELECT l.request_session_id FROM sys.dm_tran_locks l JOIN sys.dm_exec_sessions s ON s.session_id=l.request_session_id WHERE s.host_name = '$lock_host' AND resource_database_id=DB_ID() AND resource_type='OBJECT' AND resource_associated_entity_id=OBJECT_ID('dbo.Intake') AND request_mode='X' AND request_status='GRANT';" | tr -d '[:space:]')
    if [[ $blocker =~ ^[0-9]+$ ]]; then break; fi
    blocker=
    if [[ $attempt == 30 ]]; then echo "No blocking session found" >&2; cat "$dir/blocker.log" >&2; exit 1; fi
    sleep 0.3
done
printf 'Blocker session %s acquired intake lock at %s UTC\n' "$blocker" "$(date -u +%FT%TZ)" | tee "$dir/timeline"
auth=()
if [[ -n ${EXCHANGE_CERT_SHA256:-} ]]; then auth+=(-H "x-exchange-certificate-sha256: $EXCHANGE_CERT_SHA256"); fi
post() {
    curl -sS --max-time 20 -o "$dir/$1.ack" -w '%{http_code}\n' "${auth[@]}" -H 'Content-Type: application/hl7-v2' \
        --data-binary "@$dir/$2.hl7" "$base/reports"
}
for id in A B; do
    sed "s/SAMPLE-001/CI-BLOCK-$id/g" data/synthetic/report.hl7 >"$dir/$id.hl7"
done
post blocked-A A >"$dir/A.status" & wait_a=$!
post blocked-B B >"$dir/B.status" & wait_b=$!
captured=0
for _ in {1..12}; do
    "$sql" -d Exchange -h -1 -W -s '|' <db/config/blocking-evidence.sql >"$dir/evidence"
    if grep -q "|${blocker}|LCK_" "$dir/evidence"; then captured=1; break; fi
    sleep 0.2
done
wait "$wait_a"
wait "$wait_b"
[[ $captured == 1 ]]
[[ $(cat "$dir/A.status") == 503 && $(cat "$dir/B.status") == 503 ]]
printf 'Both blocked HTTP requests timed out at %s UTC\n' "$(date -u +%FT%TZ)" | tee -a "$dir/timeline"
"$sql" -d master -Q "KILL $blocker;"
blocker=
wait "$lock_pid" 2>/dev/null || true
lock_pid=
"$sql" -d Exchange -Q "IF EXISTS (SELECT 1 FROM dbo.Intake WHERE ControlId IN ('CI-BLOCK-A','CI-BLOCK-B')) THROW 51117, 'Blocked requests unexpectedly committed.', 1;"
for id in A B; do
    [[ $(post "recovered-$id" "$id") == 200 ]]
    [[ $(post "duplicate-$id" "$id") == 200 ]]
    cmp "$dir/recovered-$id.ack" "$dir/duplicate-$id.ack"
done
"$sql" -d Exchange -Q "SET NOCOUNT ON; IF (SELECT COUNT(*) FROM dbo.Report r JOIN dbo.Intake i ON i.IntakeId=r.IntakeId WHERE i.ControlId IN ('CI-BLOCK-A','CI-BLOCK-B')) <> 2 THROW 51117, 'Recovery lost or duplicated reports.', 1; SELECT ControlId, COUNT(*) AS Persisted FROM dbo.Intake WHERE ControlId IN ('CI-BLOCK-A','CI-BLOCK-B') GROUP BY ControlId;" | tee "$dir/recovery"
printf 'Retries recovered at %s UTC in %s seconds from induction\n' "$(date -u +%FT%TZ)" "$(( $(date +%s) - started ))" | tee -a "$dir/timeline"
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    { printf '## Blocked intake drill\n\n```text\n'; cat "$dir/timeline" "$dir/evidence" "$dir/recovery"; printf '```\n'; } >> "$GITHUB_STEP_SUMMARY"
fi
