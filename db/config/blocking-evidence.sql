SET NOCOUNT ON;
SELECT r.session_id AS WaitingSession, r.blocking_session_id AS Blocker, r.wait_type, r.wait_time AS WaitMs,
       l.resource_type, l.request_mode, l.request_status, s.program_name
FROM sys.dm_exec_requests r
JOIN sys.dm_exec_sessions s ON s.session_id = r.blocking_session_id
JOIN sys.dm_tran_locks l ON l.request_session_id = r.blocking_session_id AND l.resource_database_id = DB_ID()
WHERE r.database_id = DB_ID() AND s.program_name LIKE '%sqlcmd%'
    AND l.resource_type = 'OBJECT' AND l.resource_associated_entity_id = OBJECT_ID('dbo.Intake')
    AND l.request_mode = 'X' AND l.request_status = 'GRANT';
