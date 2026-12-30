# Database standards

## Schema and naming

Use singular PascalCase table names and explicit columns. Surrogate identifiers anchor foreign keys. The sender facility and message control ID form the deduplication key. Orders and observations retain their positional identifiers and values in child tables. The canonical documents preserve the ingress representation for review and export, and replay updates the jurisdiction in both representations.

Counts have a separate load identity, raw staging rows, quarantine reasons, typed publication, and a current-pointer table. Local CSV loading stages and publishes in one transaction. Data Factory uses the pipeline run ID to isolate its staging batch and calls publication after the copy succeeds. The reconciliation view reports the state count, the sum of known jurisdiction values, and the number of missing jurisdiction values at the same disease, reporting interval, as-of date, metric, and stratification.

## Change control

Name changes `NNN-name.sql` and supply a matching rollback. Run the CLI migration against the target database. It takes a transaction-owned application lock, checks both checksums against the history, and applies pending scripts in order. Use a new migration for a later change. The log records application and rollback with the login and UTC execution time. Roll back the latest applied version only after evaluating its data impact.

## Backup and maintenance

The SQL Server Agent schedule takes a nightly full backup, appends transaction-log backups every 15 minutes, and runs an integrity check, statistics refresh, and backlog report. Keep backup chains together and use `CHECKSUM`. The paths in the CI job scripts use the container's data directory. For a persistent installation, configure independent backup storage, retention, and restore drills before relying on a schedule. Azure SQL uses its managed backup and point-in-time restore facilities.

[SQL Server backup and restore](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/back-up-and-restore-of-sql-server-databases)

## Security and auditing

| Role | Access |
| --- | --- |
| `exchange_intake` | Execute intake, readiness, and backlog-count procedures |
| `exchange_reporting` | Read aggregated case, latency, backlog, and reference views |
| `exchange_operator` | Read backlog and execute dead-letter replay |
| `exchange_reference` | Execute reference begin, stage, and publish procedures |
| `exchange_reference_stage` | Insert into reference staging and execute begin and publish procedures |

Audit events record application changes and database security DDL in the same database. Restrict writes to the audit table to the owning procedures, the database security trigger, and database administrators. SQL Server fleet health reads backup history, Agent history, and storage/log DMVs with a privileged diagnostic identity in CI. Grant the corresponding monitoring access separately if you run the health script against a persistent SQL Server host. The Azure SQL firewall allows Azure services for this sandbox deployment. Entra-only SQL authentication and contained roles enforce database access.
