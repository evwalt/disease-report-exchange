targetScope = 'resourceGroup'

param location string = resourceGroup().location
param enableManagedInstance bool = false
@description('Set to false to reuse the subnet and service-managed network configuration on subsequent deployments.')
param createNetwork bool = true
param instanceName string = 'dre-mi-${uniqueString(resourceGroup().id)}'
param administratorName string = ''
param administratorObjectId string = ''
@secure()
@description('Bootstrap seed for the SQL administrator password required by the create API.')
param bootstrapSeed string = newGuid()
@description('Optional single client public IPv4 address, without a CIDR suffix. Empty keeps the public endpoint disabled.')
param clientIpv4 string = ''

var provisionNetwork = enableManagedInstance && createNetwork
var subnetRange = '10.61.0.0/27'

resource securityGroup 'Microsoft.Network/networkSecurityGroups@2024-07-01' = if (provisionNetwork) {
  name: '${instanceName}-nsg'
  location: location
  properties: {}
}

resource clientAccess 'Microsoft.Network/networkSecurityGroups/securityRules@2024-07-01' = if (enableManagedInstance && !empty(clientIpv4)) {
  parent: securityGroup
  name: 'AllowClientSql'
  properties: {
    access: 'Allow'
    direction: 'Inbound'
    priority: 100
    protocol: 'Tcp'
    sourcePortRange: '*'
    sourceAddressPrefix: '${clientIpv4}/32'
    destinationPortRange: '3342'
    destinationAddressPrefix: subnetRange
  }
}

resource routeTable 'Microsoft.Network/routeTables@2024-07-01' = if (provisionNetwork) {
  name: '${instanceName}-routes'
  location: location
  properties: {}
}

resource network 'Microsoft.Network/virtualNetworks@2024-07-01' = if (provisionNetwork) {
  name: '${instanceName}-vnet'
  location: location
  properties: {
    addressSpace: { addressPrefixes: ['10.61.0.0/24'] }
  }
}

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2024-07-01' = if (provisionNetwork) {
  parent: network
  name: 'ManagedInstance'
  properties: {
    addressPrefix: subnetRange
    networkSecurityGroup: { id: securityGroup.id }
    routeTable: { id: routeTable.id }
    delegations: [{
      name: 'ManagedInstance'
      properties: { serviceName: 'Microsoft.Sql/managedInstances' }
    }]
  }
}

resource instance 'Microsoft.Sql/managedInstances@2025-01-01' = if (enableManagedInstance) {
  name: instanceName
  location: location
  sku: { name: 'GP_Gen5' }
  properties: {
    administratorLogin: 'exchange_bootstrap'
    administratorLoginPassword: 'Aa1!${bootstrapSeed}'
    administrators: {
      administratorType: 'ActiveDirectory'
      login: administratorName
      principalType: 'User'
      sid: administratorObjectId
      tenantId: tenant().tenantId
    }
    isGeneralPurposeV2: true
    licenseType: 'LicenseIncluded'
    minimalTlsVersion: '1.2'
    pricingModel: 'Freemium'
    publicDataEndpointEnabled: !empty(clientIpv4)
    requestedBackupStorageRedundancy: 'Local'
    storageSizeInGB: 64
    subnetId: subnet.id
    vCores: 4
  }
  dependsOn: [clientAccess]
}

resource entraOnly 'Microsoft.Sql/managedInstances/azureADOnlyAuthentications@2025-01-01' = if (enableManagedInstance) {
  parent: instance
  name: 'Default'
  properties: { azureADOnlyAuthentication: true }
}

output managedInstanceName string = enableManagedInstance ? instance.name : ''
output managedInstanceFqdn string = enableManagedInstance ? instance!.properties.fullyQualifiedDomainName : ''
