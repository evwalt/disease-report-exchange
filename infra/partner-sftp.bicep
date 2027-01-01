param location string
param storageName string
param workerPrincipalId string
param partners array

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    isHnsEnabled: true
    isSftpEnabled: true
    isLocalUserEnabled: true
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobs 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource incoming 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [for partner in partners: {
  parent: blobs
  name: partner.container
  properties: { publicAccess: 'None' }
}]

resource results 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobs
  name: 'batch-results'
  properties: { publicAccess: 'None' }
}

resource users 'Microsoft.Storage/storageAccounts/localUsers@2023-05-01' = [for (partner, index) in partners: {
  parent: storage
  name: partner.username
  properties: {
    homeDirectory: incoming[index].name
    hasSshKey: true
    hasSshPassword: false
    hasSharedKey: false
    permissionScopes: [{
      service: 'blob'
      resourceName: incoming[index].name
      permissions: 'crlw'
    }]
    sshAuthorizedKeys: [{ key: partner.sshPublicKey }]
  }
}]

var blobReader = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '2a2b9908-6ea1-4ae2-8e65-a410df84e7d1')
resource incomingReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for index in range(0, length(partners)): {
  scope: incoming[index]
  name: guid(storage.id, partners[index].container, workerPrincipalId, blobReader)
  properties: {
    principalId: workerPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: blobReader
  }
}]

var blobContributor = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
resource workerRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: results
  name: guid(results.id, workerPrincipalId, blobContributor)
  properties: {
    principalId: workerPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: blobContributor
  }
}

output blobUri string = storage.properties.primaryEndpoints.blob
output storageName string = storage.name
