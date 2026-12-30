SET NOCOUNT ON;
DECLARE @Backlog bigint = (SELECT COALESCE(SUM(OpenCount), 0) FROM dbo.DeadLetterBacklog);
DECLARE @BackupAge bigint = (SELECT DATEDIFF_BIG(minute, MAX(backup_finish_date), GETDATE())
    FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D');
DECLARE @LogBackupAge bigint = (SELECT DATEDIFF_BIG(minute, MAX(backup_finish_date), GETDATE())
    FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'L');
DECLARE @FailedJobs int = (SELECT COUNT(*) FROM (
    SELECT j.job_id, h.run_status, ROW_NUMBER() OVER (PARTITION BY j.job_id ORDER BY h.instance_id DESC) AS RowNumber
    FROM msdb.dbo.sysjobs j JOIN msdb.dbo.sysjobhistory h ON j.job_id = h.job_id
    WHERE j.name LIKE 'Exchange %' AND h.step_id = 0) lastRun WHERE RowNumber = 1 AND run_status = 0);
DECLARE @DiskPercent decimal(5,2) = (SELECT MAX(CONVERT(decimal(5,2), 100.0 * (v.total_bytes-v.available_bytes)
    / NULLIF(v.total_bytes, 0))) FROM sys.database_files f
    CROSS APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) v);
DECLARE @LogPercent decimal(5,2) = (SELECT CONVERT(decimal(5,2),used_log_space_in_percent) FROM sys.dm_db_log_space_usage);
SELECT @Backlog AS backlog, @BackupAge AS fullBackupAgeMinutes, @LogBackupAge AS logBackupAgeMinutes, @FailedJobs AS failedJobs,
    @DiskPercent AS diskUsedPercent, @LogPercent AS logUsedPercent
FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES;
