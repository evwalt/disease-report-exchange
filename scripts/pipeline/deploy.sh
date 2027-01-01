#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
: "${idToken:?Use an Azure Resource Manager workload identity federation connection}"
: "${servicePrincipalId:?Missing federated principal}" "${tenantId:?Missing tenant}"
: "${EXCHANGE_GROUP:?Set the release resource group}" "${EXCHANGE_APP:?Set the release Functions app}"
: "${EXCHANGE_SQL_HOST:?Set the Azure SQL server DNS name}"
: "${RELEASE_TMP:?Pass the agent temporary directory}"
[[ $EXCHANGE_SQL_HOST =~ ^[a-z0-9-]+\.database\.windows\.net$ ]] || exit 2

umask 077
scratch=$(mktemp -d "$RELEASE_TMP/exchange-federated.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
printf '%s' "$idToken" >"$scratch/assertion"
unset idToken
export AZURE_TENANT_ID="$tenantId" AZURE_FEDERATED_TOKEN_FILE="$scratch/assertion"
export DOTNET_CLI_HOME="$scratch/dotnet" DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1
export DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_CLI_TELEMETRY_OPTOUT=1
export EXCHANGE_SQL="Server=tcp:$EXCHANGE_SQL_HOST,1433;Database=Exchange;Authentication=Active Directory Workload Identity;User Id=$servicePrincipalId;Encrypt=True;Connect Timeout=60;"
dotnet migrate/Exchange.Cli.dll migrate db
rm -f -- "$AZURE_FEDERATED_TOKEN_FILE"
unset AZURE_FEDERATED_TOKEN_FILE EXCHANGE_SQL

az functionapp deployment source config-zip --resource-group "$EXCHANGE_GROUP" \
    --name "$EXCHANGE_APP" --src function.zip --build-remote false --only-show-errors --output none
host=$(az functionapp show --resource-group "$EXCHANGE_GROUP" --name "$EXCHANGE_APP" \
    --query 'properties.defaultHostName || defaultHostName' --output tsv)
[[ -n $host ]]
for endpoint in live ready; do
    status=$(curl --fail --silent --show-error --retry 12 --retry-all-errors --retry-delay 5 \
        --max-time 15 --output /dev/null --write-out '%{http_code}' "https://$host/api/health/$endpoint")
    [[ $status == 200 ]]
    printf '%s returned HTTP %s\n' "$endpoint" "$status"
done
