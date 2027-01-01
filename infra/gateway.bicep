param gatewayName string
param vaultName string
param appHost string
@secure()
param functionKey string

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: vaultName
}

resource secret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: vault
  name: 'exchange-intake-key'
  properties: { value: functionKey }
}

resource gateway 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: gatewayName
}

resource backendKey 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: gateway
  name: 'exchange-intake-key'
  properties: {
    displayName: 'exchange-intake-key'
    secret: true
    keyVault: { secretIdentifier: uri(vault.properties.vaultUri, 'secrets/${secret.name}') }
  }
}

resource api 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: gateway
  name: 'exchange'
  properties: {
    displayName: 'Disease report exchange'
    path: 'exchange'
    protocols: ['https']
    subscriptionRequired: true
    serviceUrl: 'https://${appHost}/api'
  }
}

var routes = [
  { name: 'reports', display: 'Receive report', method: 'POST', path: '/reports' }
  { name: 'live', display: 'Liveness', method: 'GET', path: '/health/live' }
  { name: 'ready', display: 'Readiness', method: 'GET', path: '/health/ready' }
]

resource operation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = [for route in routes: {
  parent: api
  name: route.name
  properties: {
    displayName: route.display
    method: route.method
    urlTemplate: route.path
  }
}]

resource policy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: api
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '''
      <policies>
        <inbound>
          <base />
          <rate-limit calls="60" renewal-period="60" />
          <choose>
            <when condition="@(context.Request.Certificate == null)">
              <set-header name="x-exchange-certificate-sha256" exists-action="delete" />
            </when>
            <otherwise>
              <set-header name="x-exchange-certificate-sha256" exists-action="override">
                <value>@(BitConverter.ToString(new SHA256Managed().ComputeHash(context.Request.Certificate.RawData)).Replace("-", ""))</value>
              </set-header>
            </otherwise>
          </choose>
          <set-query-parameter name="code" exists-action="delete" />
          <set-header name="x-functions-key" exists-action="override">
            <value>{{exchange-intake-key}}</value>
          </set-header>
          <set-header name="Ocp-Apim-Subscription-Key" exists-action="delete" />
          <set-query-parameter name="subscription-key" exists-action="delete" />
        </inbound>
        <backend><base /></backend>
        <outbound><base /></outbound>
        <on-error><base /></on-error>
      </policies>
    '''
  }
  dependsOn: [backendKey]
}

resource smokeSubscription 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' = {
  parent: gateway
  name: 'exchange-smoke'
  properties: {
    scope: '/apis/${api.name}'
    displayName: 'Exchange synthetic smoke tests'
    state: 'active'
  }
}
