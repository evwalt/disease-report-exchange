#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 1 ]]; then echo 'Usage: scripts/azure/teardown.sh RESOURCE_GROUP' >&2; exit 2; fi
group=$1
az group show -n "$group" --query id -o tsv
markers=$(az deployment group list -g "$group" \
    --query "[?name=='exchange' || name=='exchange-managed-instance' || name=='exchange-review-workflow'].name" -o tsv)
[[ -n $markers ]] || { echo 'No Exchange deployment found in this resource group.' >&2; exit 1; }
echo 'Cost note: Charges can accrue until deletion completes. Key Vault soft-delete retention still applies.'
printf 'Type the resource group name to delete the group and all its contents: '
IFS= read -r answer
[[ $answer == "$group" ]] || { echo 'Deletion cancelled'; exit 1; }

# Stop the SFTP hourly meter before waiting on managed instance cleanup.
accounts=$(az storage account list -g "$group" --query '[?isSftpEnabled].id' -o tsv)
while IFS= read -r account; do
    [[ -n $account ]] || continue
    az storage account update --ids "$account" --enable-sftp false --output none
done <<< "$accounts"

# The service removes the virtual cluster after the last instance is deleted.
# The delegated subnet cannot be removed until that operation completes.
instances=$(az resource list -g "$group" --resource-type Microsoft.Sql/managedInstances --query '[].id' -o tsv)
while IFS= read -r instance; do
    [[ -n $instance ]] || continue
    az sql mi delete --ids "$instance" --yes --output none
done <<< "$instances"
clusters=$(az resource list -g "$group" --resource-type Microsoft.Sql/virtualClusters --query '[].id' -o tsv)
while IFS= read -r cluster; do
    [[ -n $cluster ]] || continue
    az resource wait --deleted --ids "$cluster" --interval 30 --timeout 7200
done <<< "$clusters"

az group delete -n "$group" --yes
