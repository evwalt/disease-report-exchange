# Manual jurisdiction review

The optional Consumption Logic App polls every five minutes for the oldest unresolved `UnknownJurisdiction` item. It sends the item ID and an individual callback URL to a reviewer receiver over HTTPS. When the reviewer supplies a jurisdiction, the workflow replays that item through the existing SQL procedure and audit trail. A callback without a jurisdiction leaves the item open. One run can wait for a decision at a time. A 30-minute timeout lets a later poll request a fresh decision.

## Enable the workflow

1. Apply the SQL migrations and grant the Functions managed identity the `exchange_review` role in the Exchange database. The role can query the next jurisdiction review and replay an open jurisdiction review. It grants no table access.
2. Create a single-tenant Microsoft Entra app registration for the review API. Set its Application ID URI to `api://<application-client-id>` and `api.requestedAccessTokenVersion` to `2` in the manifest. The API accepts only the workflow's system-assigned identity. If you require assignment on the API's enterprise application, assign an application role to that identity before polling.
3. Supply an HTTPS receiver that accepts an authenticated POST with `{"id":123,"callbackUrl":"…"}`. Configure the receiver to validate its own Entra token audience and permit the Logic App identity. The receiver should return HTTP 200 promptly, retain the callback privately, and deliver it to the intended reviewer through an authenticated channel. Only the review ID is sent. The callback URL authorizes the decision for that run, so keep it out of logs and tickets.
4. Deploy [the workflow template](../infra/review-workflow.bicep) in the exchange resource group using deployment name `exchange-review-workflow` with `enabled=true`, `workflowName`, the Function App hostname in `appHost`, the API's client ID in `apiAppId`, and the receiver's `receiverUrl` and `receiverAudience`. Set the Function App settings `EXCHANGE_REVIEW_TENANT_ID`, `EXCHANGE_REVIEW_APP_ID`, and `EXCHANGE_REVIEW_PRINCIPAL_ID` to the Entra tenant ID, API client ID, and workflow `principalId` deployment output. With incomplete settings, the review API returns 404. The endpoints use the Function App host directly.

With the variables below set for the exchange resource group and its Function App, provision the workflow and configure its identity allowlist.

```bash
principal_id=$(az deployment group create -g "$resource_group" -n exchange-review-workflow \
  --template-file infra/review-workflow.bicep --parameters enabled=true \
  workflowName="$workflow_name" appHost="$app_host" apiAppId="$api_app_id" \
  receiverUrl="$receiver_url" receiverAudience="$receiver_audience" \
  --query properties.outputs.principalId.value -o tsv)
az functionapp config appsettings set -g "$resource_group" -n "$function_app" \
  --settings EXCHANGE_REVIEW_TENANT_ID="$tenant_id" EXCHANGE_REVIEW_APP_ID="$api_app_id" \
  EXCHANGE_REVIEW_PRINCIPAL_ID="$principal_id" --output none
```

[Logic Apps managed identities](https://learn.microsoft.com/azure/logic-apps/authenticate-with-managed-identity) · [HTTP Webhook actions](https://learn.microsoft.com/azure/connectors/connectors-native-webhook) · [Entra app manifest](https://learn.microsoft.com/entra/identity-platform/reference-microsoft-graph-app-manifest)

## Exercise a decision

Send the synthetic report with an unmapped county and a fresh message control ID through the registered partner gateway. Check for HTTP 202. When the receiver delivers the callback, run the following command and paste the callback URL at the hidden prompt.

```bash
scripts/azure/review-smoke.sh APP_HOST Alameda
```

The script checks that an unauthenticated poll returns HTTP 401 and submits the decision over HTTPS. In the Logic App run, check that `Replay` succeeded with `Routed`, and confirm that the item is closed in SQL. An invalid jurisdiction receives HTTP 422 and leaves the item eligible for another poll. A stale callback for an item already resolved receives a conflict at replay. Disable the workflow before removing its application settings and the worker's SQL review role membership.

[Secure workflow run history](https://learn.microsoft.com/azure/logic-apps/set-up-security-permissions)
