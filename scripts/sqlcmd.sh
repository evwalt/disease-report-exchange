#!/usr/bin/env bash
set -euo pipefail
: "${SQL_CONTAINER:?Set SQL_CONTAINER to the SQL Server 2022 service container ID}"
: "${SQLCMDPASSWORD:?Set SQLCMDPASSWORD}"
exec docker exec -i -e SQLCMDPASSWORD "$SQL_CONTAINER" /opt/mssql-tools18/bin/sqlcmd \
    -S localhost -U "${SQLCMDUSER:-sa}" -C -I -b -r1 "$@"
