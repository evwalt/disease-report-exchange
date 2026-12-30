# Test report

## Locally runnable checks

The xUnit suite covers nondefault separators, escape decoding, field repetition, mixed line endings, alternative timestamps, validation aggregation, routing and manual review decisions, control ID conflict acknowledgment, and legacy parity. Spark tests exercise the reference transform against the supplied CSV and a fixture with invalid and missing values. ShellCheck, PowerShell parsing, and the Bicep compiler cover the operational source.

## Integration checks

| Area | Assertion | Measured evidence |
| --- | --- | --- |
| Schema changes | Apply, roll back, and reapply; refuse altered files | RESULT_PENDING |
| Intake | Correct HTTP and HL7 status, exact duplicate ACK, one persisted report, and one conflict item across retries | RESULT_PENDING |
| Replay | Unknown jurisdiction moves from backlog to assigned route and increments attempts | RESULT_PENDING |
| Security | Intake role can execute its procedure and cannot read intake data or replay; permission DDL enters the audit table | RESULT_PENDING |
| Reference | Blank counts and codes 1 and 2 survive; malformed records quarantine; state differences are reported | RESULT_PENDING |
| Tuning | Baseline and tuned query agree; capture and compare logical reads | RESULT_PENDING |
| Restore | Recover to the marked transaction boundary with matching rows and checksum and a clean integrity check | RESULT_PENDING |
| SQL Agent and health | Jobs register; a live full backup and health summary meet CI thresholds | RESULT_PENDING |
| Blocking | Real SQL lock, concurrent HTTP timeouts, evidence capture, and one persisted report per retried control ID | RESULT_PENDING |

The workflow writes SQL and HTTP evidence to the job summary and uploads the raw diagnostics as an artifact.
