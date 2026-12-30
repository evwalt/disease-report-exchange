# Recovery plan

## Targets

For the SQL Server deployment, target a recovery point within 15 minutes of the most recent recoverable log record and a recovery time within 60 minutes of incident declaration. These are operating targets. The CI drill records elapsed time for a small database and validates recovery mechanics.

## Restore procedure

1. Identify the incident, the last safe point, and the database backup chain. Preserve any recoverable tail log and the original database for investigation.
2. Restore the last applicable full backup to a new database with `NORECOVERY`; apply the differential based on that full backup.
3. Restore each transaction log in order. For a marked operation, use `STOPBEFOREMARK` on the log containing the mark, and finish with `RECOVERY`.
4. Compare expected row totals and a deterministic row checksum. Run `DBCC CHECKDB` and validate the restored application data before any cutover.
5. Redirect clients only after the recovered database is verified. Resend uncertain intake requests with their original sender, control ID, and content.

## CI drill

The drill inserts synthetic records before the full, differential, and log boundaries. It commits a marked delete and restores a second database to just before the mark. The row count and the total of the per-row SHA-256 checksums must both match. The drill checks both the committed deletion in the source and integrity in the restored database.

Elapsed time and restored checksum: 500,000 rows restored in 13.8 seconds, with row checksum total -7699550680910763179299 in both databases.

[Restore to a marked transaction](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/recovery-of-related-databases-that-contain-marked-transaction) · [Azure SQL point-in-time restore](https://learn.microsoft.com/en-us/azure/azure-sql/database/recovery-using-backups)
