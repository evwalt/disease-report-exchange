USE msdb;
GO
SET NOCOUNT ON;
-- The instance's data directory keeps the script usable on Linux and Windows.
DECLARE @Path nvarchar(260) = CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath'));
DECLARE @Jobs table (Name sysname, Command nvarchar(max), Frequency int, Interval int, StartTime int);
INSERT @Jobs VALUES
(N'Exchange nightly full', N'BACKUP DATABASE Exchange TO DISK = ''' + @Path + N'exchange-agent-full.bak'' WITH INIT, CHECKSUM, COMPRESSION;', 1, 0, 10000),
(N'Exchange log backup', N'BACKUP LOG Exchange TO DISK = ''' + @Path + N'exchange-agent-log.trn'' WITH NOINIT, CHECKSUM, COMPRESSION;', 4, 15, 0),
(N'Exchange integrity check', N'DBCC CHECKDB (Exchange) WITH NO_INFOMSGS, ALL_ERRORMSGS;', 1, 0, 20000),
(N'Exchange statistics', N'EXEC sys.sp_updatestats;', 1, 0, 30000),
(N'Exchange dead-letter report', N'SELECT Reason, OpenCount, OldestAt, MaxAttempts FROM dbo.DeadLetterBacklog;', 1, 0, 40000);
DECLARE @Name sysname, @Command nvarchar(max), @Frequency int, @Interval int, @StartTime int, @Id uniqueidentifier;
DECLARE job_cursor CURSOR LOCAL FAST_FORWARD FOR SELECT Name, Command, Frequency, Interval, StartTime FROM @Jobs;
OPEN job_cursor;
FETCH NEXT FROM job_cursor INTO @Name,@Command,@Frequency,@Interval,@StartTime;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF EXISTS (SELECT 1 FROM dbo.sysjobs WHERE name = @Name) EXEC dbo.sp_delete_job @job_name = @Name;
    SET @Id = NULL; -- sp_add_job treats a supplied ID as a job from a master server.
    EXEC dbo.sp_add_job @job_name = @Name, @job_id = @Id OUTPUT;
    EXEC dbo.sp_add_jobstep @job_id = @Id, @step_name = @Name, @subsystem = 'TSQL',
        @database_name = 'Exchange', @command = @Command, @flags = 4;
    EXEC dbo.sp_add_jobschedule @job_id = @Id, @name = @Name, @freq_type = 4, @freq_interval = 1,
        @freq_subday_type = @Frequency, @freq_subday_interval = @Interval, @active_start_time = @StartTime;
    EXEC dbo.sp_add_jobserver @job_id = @Id;
    FETCH NEXT FROM job_cursor INTO @Name,@Command,@Frequency,@Interval,@StartTime;
END;
CLOSE job_cursor;
DEALLOCATE job_cursor;
IF (SELECT COUNT(*) FROM dbo.sysjobs WHERE name LIKE 'Exchange %') <> 5
    THROW 51100, 'SQL Agent job registration failed.', 1;
EXEC dbo.sp_start_job @job_name = N'Exchange nightly full';
