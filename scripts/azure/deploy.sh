#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
if [[ $# -ne 2 ]]; then
    echo 'Usage: scripts/azure/deploy.sh RESOURCE_GROUP LOCATION' >&2
    exit 2
fi
group=$1
location=$2
: "${EXCHANGE_OPERATOR_EMAIL:?Set EXCHANGE_OPERATOR_EMAIL for APIM and alerts}"
: "${EXCHANGE_DEPLOY_IPV4:?Set EXCHANGE_DEPLOY_IPV4 to your workstation public IPv4 address}"
prefix=${EXCHANGE_AZURE_PREFIX:-dre}
[[ $prefix =~ ^[a-z0-9]{3,7}$ ]] || { echo 'Use a lowercase alphanumeric prefix, 3 to 7 characters.' >&2; exit 2; }
python3 -c 'import ipaddress, os; ipaddress.IPv4Address(os.environ["EXCHANGE_DEPLOY_IPV4"])'
command -v az >/dev/null
command -v zip >/dev/null
az account show --output none
echo 'Cost note: APIM, storage, Data Factory, monitoring, and outbound traffic can incur charges. Azure SQL pauses at its free allocation limit.'
umask 077
mkdir -p build
scratch=$(mktemp -d "$PWD/build/deploy.XXXXXX")
firewall=
sql_server=
cleanup() {
    rm -rf -- "$scratch"
    if [[ -n $firewall ]]; then
        az sql server firewall-rule delete -g "$group" -s "$sql_server" -n "$firewall" --only-show-errors --output none
    fi
}
trap cleanup EXIT

admin_id=$(az ad signed-in-user show --query id --output tsv)
admin_name=$(az ad signed-in-user show --query userPrincipalName --output tsv)
az group create -n "$group" -l "$location" --output none
sftp_parameters=()
if [[ -n ${EXCHANGE_SFTP_PARTNERS_FILE:-} ]]; then
    sftp_parameters=(enableSftp=true "sftpPartners=$(cat "$EXCHANGE_SFTP_PARTNERS_FILE")")
fi
az deployment group create -g "$group" -n exchange --template-file infra/main.bicep \
    --parameters "location=$location" "prefix=$prefix" "administratorName=$admin_name" \
    "administratorObjectId=$admin_id" "operatorEmail=$EXCHANGE_OPERATOR_EMAIL" ${sftp_parameters[@]+"${sftp_parameters[@]}"} \
    --query properties.outputs --output json >"$scratch/outputs.json"

value() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["value"])' "$scratch/outputs.json" "$1"; }
app=$(value appName)
app_host=$(value appHost)
sql_server=$(value sqlServer)
sql_fqdn=$(value sqlFqdn)
factory=$(value factoryName)
gateway=$(value gatewayName)
vault=$(value vaultName)
worker="${app%-app}-worker"
firewall="ExchangeDeploy-$$"
az sql server firewall-rule create -g "$group" -s "$sql_server" -n "$firewall" \
    --start-ip-address "$EXCHANGE_DEPLOY_IPV4" --end-ip-address "$EXCHANGE_DEPLOY_IPV4" --output none

export EXCHANGE_SQL="Server=tcp:$sql_fqdn,1433;Database=Exchange;Authentication=Active Directory Default;Encrypt=True;Connect Timeout=30;"
scripts/dotnet.sh run --project src/Exchange.Cli -- migrate db
cat >"$scratch/roles.sql" <<SQL
IF DATABASE_PRINCIPAL_ID(N'$worker') IS NULL CREATE USER [$worker] FROM EXTERNAL PROVIDER;
IF DATABASE_PRINCIPAL_ID(N'$factory') IS NULL CREATE USER [$factory] FROM EXTERNAL PROVIDER;
IF IS_ROLEMEMBER('exchange_intake', N'$worker') = 0 ALTER ROLE exchange_intake ADD MEMBER [$worker];
IF IS_ROLEMEMBER('exchange_reference_stage', N'$factory') = 0 ALTER ROLE exchange_reference_stage ADD MEMBER [$factory];
SQL
scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- sql "$scratch/roles.sql"

scripts/dotnet.sh publish src/Exchange.Functions -c Release -o "$scratch/app"
# ZIP entries keep their Unix modes. The Functions host runs as another user and must read them.
chmod -R a+rX "$scratch/app"
(cd "$scratch/app" && zip -qr "$scratch/function.zip" .)
az functionapp deployment source config-zip -g "$group" -n "$app" --src "$scratch/function.zip" --output none

app_id=$(az functionapp show -g "$group" -n "$app" --query id --output tsv)
key=$(openssl rand -hex 32)
printf '{"properties":{"name":"apim","value":"%s"}}\n' "$key" >"$scratch/key.json"
az rest --method put --url "https://management.azure.com$app_id/functions/ReceiveReport/keys/apim?api-version=2024-04-01" \
    --body "@$scratch/key.json" --output none
cat >"$scratch/gateway.json" <<JSON
{
    "\$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
    "contentVersion": "1.0.0.0",
    "parameters": { "functionKey": { "value": "$key" } }
}
JSON
unset key
az deployment group create -g "$group" -n exchange-gateway --template-file infra/gateway.bicep \
    --parameters "@$scratch/gateway.json" "gatewayName=$gateway" "vaultName=$vault" "appHost=$app_host" --output none
sftp_storage=$(value sftpStorageName)
if [[ -n $sftp_storage ]]; then
    az deployment group create -g "$group" -n exchange-partner-events --template-file infra/partner-sftp-events.bicep \
        --parameters "storageName=$sftp_storage" "appName=$app" --output none
fi
printf 'Gateway ready for smoke checks at https://%s.azure-api.net/exchange\n' "$gateway"
printf 'To run the public-file pipeline, use the LoadPublicReference pipeline in %s.\n' "$factory"
