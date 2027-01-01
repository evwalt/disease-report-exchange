param storageName string
param appName string

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageName
}

resource app 'Microsoft.Web/sites@2024-04-01' existing = {
  name: appName
}

resource handler 'Microsoft.Web/sites/functions@2024-04-01' existing = {
  parent: app
  name: 'ReceivePartnerBatch'
}

resource events 'Microsoft.EventGrid/eventSubscriptions@2022-06-15' = {
  scope: storage
  name: 'partner-sftp-uploads'
  properties: {
    destination: {
      endpointType: 'AzureFunction'
      properties: { resourceId: handler.id }
    }
    filter: {
      includedEventTypes: ['Microsoft.Storage.BlobCreated']
      subjectEndsWith: '.hl7'
      advancedFilters: [{
        operatorType: 'StringIn'
        key: 'data.api'
        values: ['SftpCommit']
      }]
    }
  }
}
