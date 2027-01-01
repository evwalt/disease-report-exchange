#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
case "${1:-}" in
    register) [[ $# == 3 ]] && command=partner-register ;;
    revoke) [[ $# == 2 ]] && command=partner-revoke ;;
    expiring) [[ $# == 2 ]] && command=partner-expiring ;;
esac
if [[ -z ${command:-} ]]; then
    echo 'Usage: registry.sh register FACILITY PEM | revoke SHA256 | expiring DAYS' >&2
    exit 2
fi
shift
exec scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- "$command" "$@"
