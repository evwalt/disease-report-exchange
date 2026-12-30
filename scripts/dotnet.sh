#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export DOTNET_CLI_HOME="$root/.local/dotnet"
export NUGET_PACKAGES="$root/.local/nuget"
export TMPDIR="$root/.local/tmp"
export NUGET_HTTP_CACHE_PATH="$root/.local/nuget-http"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
mkdir -p "$DOTNET_CLI_HOME" "$NUGET_PACKAGES" "$TMPDIR"
if command -v dotnet >/dev/null; then
    exec dotnet "$@"
fi
exec "$HOME/.dotnet/dotnet" "$@"
