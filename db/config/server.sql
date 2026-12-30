EXEC sys.sp_configure 'show advanced options', 1;
RECONFIGURE;
-- Leave memory for the OS and tools on the CI runner; size this for each host.
EXEC sys.sp_configure 'max server memory (MB)', 2048;
-- Verify pages during backup and store backup checksums.
EXEC sys.sp_configure 'backup checksum default', 1;
-- Reduce backup storage and I/O.
EXEC sys.sp_configure 'backup compression default', 1;
-- Store a stub on the first execution of an ad hoc statement.
EXEC sys.sp_configure 'optimize for ad hoc workloads', 1;
-- Reserve parallel plans for statements with higher estimated cost.
EXEC sys.sp_configure 'cost threshold for parallelism', 40;
RECONFIGURE;
