#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
sql=scripts/sqlcmd.sh
mkdir -p build
for attempt in {1..45}; do
    if "$sql" -l 2 -Q 'SET NOCOUNT ON; SELECT 1' >build/sql-ready.log 2>&1; then break; fi
    if [[ $attempt == 45 ]]; then cat build/sql-ready.log >&2; exit 1; fi
    sleep 2
done
"$sql" -d master < db/config/server.sql
"$sql" -d master < db/config/create.sql
cli() { scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- "$@"; }
cli migrate db
cli rollback db
cli rollback db
cli rollback db
cli migrate db
mkdir -p build/migration-check/changes build/migration-check/rollback
cp db/changes/*.sql build/migration-check/changes/
cp db/rollback/*.sql build/migration-check/rollback/
printf '\n-- CI checksum alteration\n' >> build/migration-check/changes/002-operations.sql
if cli migrate build/migration-check >build/migration-check/result.log 2>&1; then
    echo 'Edited migration incorrectly accepted' >&2
    exit 1
fi
grep -q 'file changed or disappeared' build/migration-check/result.log
cli load data/reference/idbcounts.csv | tee build/reference-load.log
cli load data/reference/idbcounts.csv | diff build/reference-load.log -
"$sql" -d Exchange < db/config/assertions.sql | tee build/sql-assertions.log
"$sql" -d Exchange < db/config/benchmark.sql 2>&1 | tee build/benchmark.log
awk '
    /BENCHMARK_BASELINE/ { phase="baseline" }
    /BENCHMARK_TUNED/ { phase="tuned" }
    /^Table .BenchmarkReport./ {
        for (i=1; i<NF; i++) if ($i=="logical" && $(i+1)=="reads") {
            value=$(i+2); sub(/,$/, "", value); reads[phase]+=value;
        }
    }
    END {
        printf "Baseline logical reads: %d\nTuned logical reads: %d\n", reads["baseline"], reads["tuned"];
        if (!reads["baseline"] || !reads["tuned"] || reads["baseline"] <= reads["tuned"]) exit 1;
    }
' build/benchmark.log | tee build/benchmark-reads.log
"$sql" -d master < db/drill/restore.sql 2>&1 | tee build/restore.log
"$sql" -d msdb < db/config/agent.sql
wait_for_backup() {
    local type=$1 count
    for attempt in {1..30}; do
        count=$("$sql" -d msdb -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM dbo.backupset WHERE database_name = 'Exchange' AND type = '$type';" | tr -d '[:space:]')
        if [[ $count =~ ^[1-9][0-9]*$ ]]; then return; fi
        sleep 2
    done
    "$sql" -d msdb -Q "EXEC dbo.sp_help_jobhistory @mode='FULL';" >&2
    return 1
}
wait_for_backup D
"$sql" -d msdb -Q "EXEC dbo.sp_start_job @job_name = N'Exchange log backup';"
wait_for_backup L
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    {
        printf '## SQL Server evidence\n\n```text\n'
        cat build/reference-load.log build/sql-assertions.log build/benchmark-reads.log build/restore.log
        printf '```\n'
    } >> "$GITHUB_STEP_SUMMARY"
fi
