#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 2 ]]; then
    echo 'Usage: scripts/azure/review-smoke.sh APP_HOST JURISDICTION (callback URL on stdin)' >&2
    exit 2
fi
host=$1
jurisdiction=$2
[[ $host =~ ^[a-zA-Z0-9.-]+$ ]] || exit 2
status=$(curl -q --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --max-time 20 "https://$host/api/review/next")
[[ $status == 401 ]] || { echo "Expected 401 from the review API, got $status" >&2; exit 1; }

# Send the callback URL through stdin so its signature stays out of the process arguments.
if [[ -t 0 ]]; then
    read -rs -p 'Review callback URL: ' callback
    printf '\n' >&2
else
    IFS= read -r callback
fi
[[ $callback == https://* && $callback != *'"'* && $callback != *\\* && $callback != *[[:space:]]* ]] ||
    { echo 'Provide a valid HTTPS callback URL.' >&2; exit 2; }
body=$(python3 -c 'import json,sys; print(json.dumps({"jurisdiction":sys.argv[1]}))' "$jurisdiction")
printf 'url = "%s"\n' "$callback" | curl -q --silent --show-error --fail --max-time 20 \
    --proto '=https' --config - --header 'Content-Type: application/json' --data-binary "$body" --output /dev/null
echo 'Review API rejected unauthenticated access and the workflow accepted the callback.'
