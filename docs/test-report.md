# Test report

## Locally runnable checks

The xUnit suite covers nondefault separators, escape decoding, field repetition, mixed line endings, alternative timestamps, validation aggregation, routing and manual review decisions, control ID conflict acknowledgment, and legacy parity. Spark tests exercise the reference transform against the supplied CSV and a fixture with invalid and missing values. ShellCheck, PowerShell parsing, and the Bicep compiler cover the operational source.

## Integration checks

| Area | Assertion | Measured evidence |
| --- | --- | --- |
| Schema changes | Apply, roll back, and reapply; refuse altered files | Passed. An altered file was refused. |
| Intake | Correct HTTP and HL7 status, exact duplicate ACK, one persisted report, and one conflict item across retries | Passed. Statuses 200, 202, 400, 409, and 422 matched their acknowledgments. |
| Replay | Unknown jurisdiction moves from backlog to assigned route and increments attempts | Passed. Routed to Alameda on the second attempt. |
| Security | Intake role can execute its procedure and cannot read intake data or replay; permission DDL enters the audit table | Passed |
| Reference | Blank counts and codes 1 and 2 survive; malformed records quarantine; state differences are reported | Passed. 4,550 rows published, 2,283 with blank counts. |
| Tuning | Baseline and tuned query agree; capture and compare logical reads | Passed. 5,427 to 5 logical reads. |
| Restore | Recover to the marked transaction boundary with matching rows and checksum and a clean integrity check | Passed. 500,000 rows in 13.8 seconds. |
| SQL Agent and health | Jobs register; a live full backup and health summary meet CI thresholds | Passed. Five jobs registered, and the full and log backups completed. |
| Blocking | Real SQL lock, concurrent HTTP timeouts, evidence capture, and one persisted report per retried control ID | Passed. Recovered in 9 seconds. |

The workflow writes SQL and HTTP evidence to the job summary and uploads the raw diagnostics as an artifact.
