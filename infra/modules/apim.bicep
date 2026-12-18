// API Management, Developer tier (classic): cheapest tier that supports MCP servers.
// No SLA, single unit. Billing stops only when the instance is deleted.

param location string

@secure()
param publisherEmail string

param publisherName string
param tags object

@description('Globally unique APIM name.')
param name string = 'apim-mcppoc-${take(uniqueString(resourceGroup().id), 6)}'

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: 'Developer'
    capacity: 1
  }
  identity: {
    // Used later to read named values from kv-agentpoc-jt75 (no secrets in the repo).
    type: 'SystemAssigned'
  }
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
  }
}

// Global (all APIs) policy, versioned as XML in /policies.
resource globalPolicy 'Microsoft.ApiManagement/service/policies@2024-05-01' = {
  parent: apim
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/global.xml')
  }
}

output name string = apim.name
output gatewayUrl string = apim.properties.gatewayUrl
output principalId string = apim.identity.principalId
