# Requirements

| Use case | Acceptance criteria |
| --- | --- |
| Submit a synthetic laboratory report | An ORU R01 message in the project profile receives an AA and a committed canonical report with its observations. |
| Correct a rejected report | Required-field and structure errors are returned together with locations. Wrong message type or version returns AR. |
| Resolve a residence | City routing takes precedence in the corresponding county. Unknown residences enter manual review. |
| Retry after uncertainty | Identical sender and control ID with identical content returns the original acknowledgment. Changed content creates a conflict record for review. |
| Replay a held report | An operator can apply a recognized jurisdiction and record the attempt without duplicating intake. Rejected or conflicting messages require a corrected submission. |
| Publish public counts | The full batch is staged, invalid rows are quarantined, and the current snapshot is updated atomically. Blank numbers remain null, annotations are retained, and state discrepancies are reported. |
| Verify database reliability | CI checks migration history and checksums, least privilege, audit events, query results and reads, Agent registration, and point-in-time restore. |
| Detect and recover from an intake incident | The live stack exposes health, reports backlog and SQL conditions, and survives a blocking drill with exactly one committed report for each retry. |
| Provision a sandbox | Bicep compiles with managed identity, Entra-only Azure SQL, front-door throttling, the CSV pipeline, and monitoring. A resource-group deployment and teardown are scriptable. |
| Compare legacy formats and analytics | VB.NET and C# produce the same fixed-width outcomes, and the notebook publishes typed counts and reconciliation into Delta. |
