#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 1 ]]; then echo 'Usage: scripts/azure/teardown.sh RESOURCE_GROUP' >&2; exit 2; fi
group=$1
az deployment group show -g "$group" -n exchange --query name --output tsv >/dev/null
az group show -n "$group" --query id -o tsv
echo 'Cost note: Charges can accrue until deletion completes. Key Vault soft-delete retention still applies.'
printf 'Type the resource group name to delete the group and all its contents: '
read -r answer
[[ $answer == "$group" ]] || { echo 'Deletion cancelled'; exit 1; }
az group delete -n "$group" --yes
