targetScope = 'resourceGroup'

param location string = resourceGroup().location
@minLength(3)
@maxLength(7)
param prefix string = 'dre'
param administratorName string
param administratorObjectId string
param operatorEmail string
param enableSftp bool = false
@description('Each entry has container, username, facility, and sshPublicKey fields.')
param sftpPartners array = []
param publicCsvUrl string = 'https://data.chhs.ca.gov/dataset/16f9c02c-cf2a-4d46-b772-68cdaaeeea7a/resource/b83a64db-31fe-4c54-806c-edbeb61c7b7d/download/idbcounts.csv'

var suffix = uniqueString(subscription().id, resourceGroup().id)
var stem = '${prefix}-${suffix}'
var databaseName = 'Exchange'

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${stem}-worker'
  location: location
}

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: '${stem}-kv'
  location: location
  properties: {
    tenantId: subscription().tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    accessPolicies: []
  }
}

resource sql 'Microsoft.Sql/servers@2023-08-01' = {
  name: '${stem}-sql'
  location: location
  properties: {
    version: '12.0'
    minimalTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled'
    administrators: {
      administratorType: 'ActiveDirectory'
      azureADOnlyAuthentication: true
      login: administratorName
      sid: administratorObjectId
      tenantId: subscription().tenantId
    }
  }
}

resource azureFirewall 'Microsoft.Sql/servers/firewallRules@2023-08-01' = {
  parent: sql
  name: 'AzureServices'
  properties: { startIpAddress: '0.0.0.0', endIpAddress: '0.0.0.0' }
}

resource database 'Microsoft.Sql/servers/databases@2024-05-01-preview' = {
  parent: sql
  name: databaseName
  location: location
  sku: { name: 'GP_S_Gen5', tier: 'GeneralPurpose', family: 'Gen5', capacity: 2 }
  properties: {
    minCapacity: json('0.5')
    autoPauseDelay: 60
    maxSizeBytes: 34359738368
    useFreeLimit: true
    freeLimitExhaustionBehavior: 'AutoPause'
    requestedBackupStorageRedundancy: 'Local'
  }
}

resource hostStorage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: '${prefix}h${suffix}'
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    allowSharedKeyAccess: false
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobs 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: hostStorage
  name: 'default'
}

resource packages 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobs
  name: 'deployments'
  properties: { publicAccess: 'None' }
}

var blobOwner = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'b7e6dc6d-f1e8-4753-8033-0f276bb0955b')
resource hostStorageRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(hostStorage.id, identity.id, blobOwner)
  scope: hostStorage
  properties: {
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: blobOwner
  }
}

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${stem}-logs'
  location: location
  properties: { sku: { name: 'PerGB2018' }, retentionInDays: 30 }
}

resource insights 'Microsoft.Insights/components@2020-02-02' = {
  name: '${stem}-insights'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
    DisableLocalAuth: true
  }
}

var metricsPublisher = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')
resource insightsRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(insights.id, identity.id, metricsPublisher)
  scope: insights
  properties: {
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: metricsPublisher
  }
}

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: '${stem}-flex'
  location: location
  kind: 'linux'
  sku: { name: 'FC1', tier: 'FlexConsumption' }
  properties: { reserved: true }
}

resource app 'Microsoft.Web/sites@2024-04-01' = {
  name: '${stem}-app'
  location: location
  kind: 'functionapp,linux'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    siteConfig: {
      minTlsVersion: '1.2'
      ftpsState: 'Disabled'
      appSettings: concat([
        { name: 'AzureWebJobsStorage__accountName', value: hostStorage.name }
        { name: 'AzureWebJobsStorage__credential', value: 'managedidentity' }
        { name: 'AzureWebJobsStorage__clientId', value: identity.properties.clientId }
        { name: 'EXCHANGE_IDENTITY_CLIENT_ID', value: identity.properties.clientId }
        { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: insights.properties.ConnectionString }
        { name: 'APPLICATIONINSIGHTS_AUTHENTICATION_STRING', value: 'Authorization=AAD;ClientId=${identity.properties.clientId}' }
        { name: 'EXCHANGE_SQL', value: 'Server=tcp:${sql.properties.fullyQualifiedDomainName},1433;Database=${database.name};Authentication=Active Directory Managed Identity;User Id=${identity.properties.clientId};Encrypt=True;Connect Timeout=15;' }
        // Azure uses the current public feed from ADF. Local Functions exercise the bundled snapshot.
        { name: 'AzureWebJobs.LoadReference.Disabled', value: 'true' }
        { name: 'EXCHANGE_REQUIRE_PARTNER_CERTIFICATE', value: 'true' }
      ], enableSftp ? [
        { name: 'EXCHANGE_BATCH_BLOB_URI', value: sftp!.outputs.blobUri }
        { name: 'EXCHANGE_BATCH_PARTNERS', value: string(toObject(sftpPartners, partner => partner.container, partner => partner.facility)) }
      ] : [
        { name: 'AzureWebJobs.ReceivePartnerBatch.Disabled', value: 'true' }
      ])
    }
    functionAppConfig: {
      runtime: { name: 'dotnet-isolated', version: '10.0' }
      scaleAndConcurrency: { maximumInstanceCount: 40, instanceMemoryMB: 2048 }
      deployment: {
        storage: {
          type: 'blobContainer'
          value: '${hostStorage.properties.primaryEndpoints.blob}${packages.name}'
          authentication: { type: 'UserAssignedIdentity', userAssignedIdentityResourceId: identity.id }
        }
      }
    }
  }
  dependsOn: [hostStorageRole, insightsRole]
}

resource gateway 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: '${stem}-api'
  location: location
  sku: { name: 'Consumption', capacity: 0 }
  identity: { type: 'SystemAssigned' }
  properties: { publisherEmail: operatorEmail, publisherName: 'Disease report exchange', enableClientCertificate: true }
}

var secretsUser = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6')
resource gatewayVaultRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(vault.id, gateway.id, secretsUser)
  scope: vault
  properties: {
    principalId: gateway.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: secretsUser
  }
}

module factory 'factory.bicep' = {
  name: 'reference-factory'
  params: {
    location: location
    factoryName: '${stem}-adf'
    storageName: '${prefix}r${suffix}'
    sqlFqdn: sql.properties.fullyQualifiedDomainName
    databaseName: database.name
    publicCsvUrl: publicCsvUrl
  }
}

module sftp 'partner-sftp.bicep' = if (enableSftp) {
  name: 'partner-sftp'
  params: {
    location: location
    storageName: '${prefix}s${suffix}'
    workerPrincipalId: identity.properties.principalId
    partners: sftpPartners
  }
}

module operations 'monitoring.bicep' = {
  name: 'exchange-monitoring'
  params: {
    location: location
    workspaceId: workspace.id
    operatorEmail: operatorEmail
  }
}

output appName string = app.name
output appHost string = app.properties.defaultHostName
output sqlServer string = sql.name
output sqlFqdn string = sql.properties.fullyQualifiedDomainName
output gatewayName string = gateway.name
output vaultName string = vault.name
output workerClientId string = identity.properties.clientId
output factoryName string = factory.outputs.name
output sftpStorageName string = enableSftp ? sftp!.outputs.storageName : ''
