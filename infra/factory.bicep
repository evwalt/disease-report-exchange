param location string
param factoryName string
param storageName string
param sqlFqdn string
param databaseName string
param publicCsvUrl string

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    allowSharedKeyAccess: false
    allowBlobPublicAccess: false
    supportsHttpsTrafficOnly: true
    minimumTlsVersion: 'TLS1_2'
  }
}

resource blobs 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource landing 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobs
  name: 'public-reference'
  properties: { publicAccess: 'None' }
}

resource factory 'Microsoft.DataFactory/factories@2018-06-01' = {
  name: factoryName
  location: location
  identity: { type: 'SystemAssigned' }
  properties: { publicNetworkAccess: 'Enabled' }
}

var blobContributor = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
resource landingRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(landing.id, factory.id, blobContributor)
  scope: landing
  properties: {
    principalId: factory.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: blobContributor
  }
}

resource publicHttp 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  parent: factory
  name: 'PublicCsv'
  properties: {
    type: 'HttpServer'
    typeProperties: { url: publicCsvUrl, authenticationType: 'Anonymous', enableServerCertificateValidation: true }
  }
}

resource blobLink 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  parent: factory
  name: 'LandedCsv'
  properties: {
    type: 'AzureBlobStorage'
    typeProperties: {
      serviceEndpoint: storage.properties.primaryEndpoints.blob
      // The Blob connector uses the factory identity when only the endpoint is given.
      accountKind: 'StorageV2'
    }
  }
  dependsOn: [landingRole]
}

resource sqlLink 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  parent: factory
  name: 'ExchangeSql'
  properties: {
    type: 'AzureSqlDatabase'
    typeProperties: {
      server: sqlFqdn
      database: databaseName
      authenticationType: 'SystemAssignedManagedIdentity'
      encrypt: 'mandatory'
      trustServerCertificate: false
    }
  }
}

resource source 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'SourceFile'
  properties: {
    linkedServiceName: { referenceName: publicHttp.name, type: 'LinkedServiceReference' }
    type: 'Binary'
    typeProperties: { location: { type: 'HttpServerLocation' } }
  }
}

var locationSpec = {
  type: 'AzureBlobStorageLocation'
  container: landing.name
  folderPath: { value: '@dataset().run', type: 'Expression' }
  fileName: 'idbcounts.csv'
}

resource landingBinary 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'LandedBinary'
  properties: {
    linkedServiceName: { referenceName: blobLink.name, type: 'LinkedServiceReference' }
    parameters: { run: { type: 'String' } }
    type: 'Binary'
    typeProperties: { location: locationSpec }
  }
}

resource landingCsv 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'LandedDelimited'
  properties: {
    linkedServiceName: { referenceName: blobLink.name, type: 'LinkedServiceReference' }
    parameters: { run: { type: 'String' } }
    type: 'DelimitedText'
    typeProperties: {
      location: locationSpec
      firstRowAsHeader: true
      columnDelimiter: ','
      quoteChar: '"'
      escapeChar: '"'
      encodingName: 'UTF-8'
    }
  }
}

resource staging 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  parent: factory
  name: 'ReferenceStage'
  properties: {
    linkedServiceName: { referenceName: sqlLink.name, type: 'LinkedServiceReference' }
    type: 'AzureSqlTable'
    typeProperties: { schema: 'dbo', table: 'ReferenceStage' }
  }
}

var fields = [
  ['LoadId', 'LoadId']
  ['DISEASE_NAME', 'Disease']
  ['YEAR', 'ReportYear']
  ['DATE_START', 'PeriodStart']
  ['DATE_END', 'PeriodEnd']
  ['DATE_TYPE', 'DateType']
  ['RPT_AS_OF_DATE', 'AsOfDate']
  ['LOCATION', 'Location']
  ['LOCATION_LEVEL', 'LocationLevel']
  ['METRIC_NAME', 'Metric']
  ['METRIC_VALUE', 'MetricValue']
  ['DATA_ANNOTATION', 'Annotation']
  ['STRAT_ID', 'StratId']
  ['STRAT_VALUE', 'StratValue']
]
var runId = { value: '@pipeline().RunId', type: 'Expression' }
var datasetRun = { run: runId }
var loadIdParameter = { value: runId, type: 'Guid' }

resource pipeline 'Microsoft.DataFactory/factories/pipelines@2018-06-01' = {
  parent: factory
  name: 'LoadPublicReference'
  properties: {
    concurrency: 1
    activities: [
      {
        name: 'Land public CSV'
        type: 'Copy'
        inputs: [{ referenceName: source.name, type: 'DatasetReference' }]
        outputs: [{ referenceName: landingBinary.name, type: 'DatasetReference', parameters: datasetRun }]
        typeProperties: {
          source: { type: 'BinarySource', storeSettings: { type: 'HttpReadSettings', requestMethod: 'GET' } }
          sink: { type: 'BinarySink', storeSettings: { type: 'AzureBlobStorageWriteSettings' } }
        }
      }
      {
        name: 'Open reference batch'
        type: 'SqlServerStoredProcedure'
        dependsOn: [{ activity: 'Land public CSV', dependencyConditions: ['Succeeded'] }]
        linkedServiceName: { referenceName: sqlLink.name, type: 'LinkedServiceReference' }
        typeProperties: {
          storedProcedureName: 'dbo.BeginReferenceLoad'
          storedProcedureParameters: {
            LoadId: loadIdParameter
            Source: { value: 'CDPH provisional counts CSV', type: 'String' }
          }
        }
      }
      {
        name: 'Stage reference rows'
        type: 'Copy'
        dependsOn: [{ activity: 'Open reference batch', dependencyConditions: ['Succeeded'] }]
        inputs: [{ referenceName: landingCsv.name, type: 'DatasetReference', parameters: datasetRun }]
        outputs: [{ referenceName: staging.name, type: 'DatasetReference' }]
        typeProperties: {
          source: {
            type: 'DelimitedTextSource'
            storeSettings: { type: 'AzureBlobStorageReadSettings', recursive: false }
            additionalColumns: [{ name: 'LoadId', value: runId }]
          }
          sink: { type: 'AzureSqlSink', writeBehavior: 'insert' }
          translator: {
            type: 'TabularTranslator'
            typeConversion: true
            mappings: [for pair in fields: { source: { name: pair[0] }, sink: { name: pair[1] } }]
          }
        }
      }
      {
        name: 'Publish reference snapshot'
        type: 'SqlServerStoredProcedure'
        dependsOn: [{ activity: 'Stage reference rows', dependencyConditions: ['Succeeded'] }]
        linkedServiceName: { referenceName: sqlLink.name, type: 'LinkedServiceReference' }
        typeProperties: {
          storedProcedureName: 'dbo.PublishReference'
          storedProcedureParameters: {
            LoadId: loadIdParameter
            RequireValid: { value: 'true', type: 'Boolean' }
          }
        }
      }
    ]
  }
}

output name string = factory.name
