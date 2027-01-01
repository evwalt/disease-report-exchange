param enabled bool = false
param location string = resourceGroup().location
param workflowName string
param appHost string
param apiAppId string
@description('HTTPS endpoint that delivers the callback URL to the reviewer.')
param receiverUrl string
@description('Entra application ID URI for the reviewer endpoint.')
param receiverAudience string

var apiAuthentication = {
  type: 'ManagedServiceIdentity'
  audience: 'api://${apiAppId}'
}

resource workflow 'Microsoft.Logic/workflows@2019-05-01' = if (enabled) {
  name: workflowName
  location: location
  identity: { type: 'SystemAssigned' }
  properties: {
    state: 'Enabled'
    definition: {
      '$schema': 'https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#'
      contentVersion: '1.0.0.0'
      triggers: {
        Poll: {
          type: 'Recurrence'
          recurrence: { frequency: 'Minute', interval: 5 }
          runtimeConfiguration: { concurrency: { runs: 1 } }
        }
      }
      actions: {
        Find_open_item: {
          type: 'Http'
          inputs: {
            method: 'GET'
            uri: 'https://${appHost}/api/review/next'
            authentication: apiAuthentication
          }
        }
        Has_open_item: {
          type: 'If'
          runAfter: { Find_open_item: ['Succeeded'] }
          expression: '@not(equals(body(\'Find_open_item\')?[\'id\'], null))'
          actions: {
            Request_decision: {
              type: 'HttpWebhook'
              limit: { timeout: 'PT30M' }
              runtimeConfiguration: { secureData: { properties: ['inputs', 'outputs'] } }
              inputs: {
                subscribe: {
                  method: 'POST'
                  uri: receiverUrl
                  authentication: {
                    type: 'ManagedServiceIdentity'
                    audience: receiverAudience
                  }
                  body: {
                    id: '@body(\'Find_open_item\')[\'id\']'
                    callbackUrl: '@listCallbackUrl()'
                  }
                }
              }
            }
            Has_jurisdiction: {
              type: 'If'
              runAfter: { Request_decision: ['Succeeded'] }
              expression: '@not(empty(body(\'Request_decision\')?[\'jurisdiction\']))'
              actions: {
                Replay: {
                  type: 'Http'
                  inputs: {
                    method: 'POST'
                    uri: 'https://${appHost}/api/review/@{body(\'Find_open_item\')[\'id\']}/replay'
                    authentication: apiAuthentication
                    body: { jurisdiction: '@body(\'Request_decision\')[\'jurisdiction\']' }
                  }
                }
              }
              else: { actions: {} }
            }
          }
          else: { actions: {} }
        }
      }
      outputs: {}
    }
  }
}

output principalId string = enabled ? workflow!.identity.principalId : ''
