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

## Live Azure checks

Unless noted, these checks ran on January 1, 2027 in temporary Azure resource groups with synthetic reports and the public disease counts.

| Area | Measured evidence |
| --- | --- |
| Partner certificates at the gateway | Valid and renewed certificates returned 200. Expired, future, unknown, wrong-sender, and revoked certificates returned 403 with their reason. The gateway refused requests without a certificate, including one with a forged fingerprint header. |
| Intake smoke suite | Accepted, duplicate, invalid, wrong-type, manual-review, and conflict cases matched their expected HTTP status and acknowledgment. |
| SFTP batch | A key-authenticated upload was processed through Event Grid and acknowledged with `AA`. The partner account could not list the results container. |
| Data Factory | 4,550 public rows were copied, staged, and published. |
| Failure drill | Removing the worker's database role made all eight reports return 503. The intake failure alert fired about four minutes later, the logs tied each refused report to an operation ID, and a resent report succeeded after the role was restored. |
| Databricks notebook | On Databricks Free Edition, the notebook loaded 4,550 public rows from a Unity Catalog volume into Delta tables. Its 2,283 blank counts, 650 comparison groups, 20 nonzero differences, and 616 indeterminate groups matched the SQL Server results. |
| Manual review | The Logic App found an open item, requested a decision, received the callback, and replayed the report. Unauthenticated calls to the review API and the test receiver returned 401. |
| SQL Server VM restore | 500,000 rows were backed up to Blob Storage and restored in 6.2 seconds with matching row counts and checksums. `DBCC CHECKDB` and three SQL Server Agent jobs succeeded. |
| Azure DevOps release | One artifact passed the build, tests, and three security gates, deployed to test with federated sign-in, waited for manual approval, and then deployed to production. Both health checks returned 200 in each environment. |

The live run exposed defects that local checks had missed:

- The deployment package kept owner-only file permissions, so the Functions host could not read it.
- The Data Factory storage connection named an authentication type that the service rejects.
- Bulk copy needed read access to the staging table.
- The release script read the app host name from a field that Flex Consumption leaves empty.

SQL Managed Instance was not deployed because the subscription had no quota for it.
