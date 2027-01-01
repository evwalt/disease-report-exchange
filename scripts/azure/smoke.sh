#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
if [[ $# -ne 1 ]]; then echo 'Usage: scripts/azure/smoke.sh RESOURCE_GROUP' >&2; exit 2; fi
group=$1
: "${EXCHANGE_CLIENT_CERT:?Set the registered PEM client certificate}"
: "${EXCHANGE_CLIENT_KEY:?Set the PEM client private key}"
gateway=$(az deployment group show -g "$group" -n exchange --query properties.outputs.gatewayName.value -o tsv)
id=$(az apim show -g "$group" -n "$gateway" --query id -o tsv)
EXCHANGE_APIM_KEY=$(az rest --method post \
    --url "https://management.azure.com$id/subscriptions/exchange-smoke/listSecrets?api-version=2024-05-01" \
    --query primaryKey -o tsv)
: "${EXCHANGE_APIM_KEY:?APIM did not return a smoke key}"
export EXCHANGE_APIM_KEY
export EXCHANGE_URL="https://$gateway.azure-api.net/exchange"
for attempt in {1..18}; do
    if curl -fsS --max-time 15 -o /dev/null --cert "$EXCHANGE_CLIENT_CERT" --key "$EXCHANGE_CLIENT_KEY" -H "Ocp-Apim-Subscription-Key: $EXCHANGE_APIM_KEY" "$EXCHANGE_URL/health/ready"; then
        exec scripts/smoke.sh
    fi
    if [[ $attempt == 18 ]]; then exit 1; fi
    sleep 10
done
