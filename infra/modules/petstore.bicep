// Scenario 1: REST API exposed as an MCP server.
//   petstore      — REST API imported from the public Swagger Petstore OpenAPI 3 spec (Apache-2.0).
//   petstore-mcp  — MCP server whose tools map to selected petstore operations.
//
// MCP resource shape (type 'mcp' + mcpTools) is not yet in the Bicep type definitions,
// so Bicep warns BCP037 on `mcpTools`. Shape taken from Azure-Samples/AI-Gateway (MIT),
// labs/mcp-from-api/src/place-order/mcp-server/mcp.bicep, which uses 2024-06-01-preview.

param apimName string

@description('Petstore operations (operationId from the spec) exposed as MCP tools. Read-only on purpose.')
param tools array = [
  { op: 'findPetsByStatus', description: 'Find pets by status (available, pending, sold).' }
  { op: 'findPetsByTags', description: 'Find pets by tags.' }
  { op: 'getPetById', description: 'Get a single pet by its id.' }
  { op: 'getInventory', description: 'Get pet inventory counts by status.' }
  { op: 'getOrderById', description: 'Get a purchase order by its id.' }
]

resource apim 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimName
}

resource petstore 'Microsoft.ApiManagement/service/apis@2024-06-01-preview' = {
  parent: apim
  name: 'petstore'
  properties: {
    displayName: 'Swagger Petstore'
    path: 'petstore'
    protocols: [ 'https' ]
    // Spec has a relative server ('/api/v3'), so set the backend explicitly.
    serviceUrl: 'https://petstore3.swagger.io/api/v3'
    format: 'openapi+json-link'
    value: 'https://petstore3.swagger.io/api/v3/openapi.json'
    // No subscription key (POC decision). Auth comes from Auth0 in a later step.
    subscriptionRequired: false
  }
}

// Block direct REST calls; the API is reachable only through petstore-mcp.
resource petstorePolicy 'Microsoft.ApiManagement/service/apis/policies@2024-06-01-preview' = {
  parent: petstore
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/petstore.xml')
  }
}

resource petstoreMcp 'Microsoft.ApiManagement/service/apis@2024-06-01-preview' = {
  parent: apim
  name: 'petstore-mcp'
  properties: {
    type: 'mcp'
    displayName: 'Petstore MCP'
    description: 'Swagger Petstore read-only operations exposed as MCP tools'
    path: 'petstore-mcp'
    protocols: [ 'https' ]
    // Step 1 (smoke test): open. Step 2 adds Auth0 validate-jwt in the policy.
    subscriptionRequired: false
    #disable-next-line BCP037
    mcpTools: [for t in tools: {
      name: t.op
      operationId: '${petstore.id}/operations/${t.op}'
      description: t.description
    }]
  }
}

resource petstoreMcpPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-06-01-preview' = {
  parent: petstoreMcp
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/petstore-mcp.xml')
  }
}

output mcpEndpoint string = '${apim.properties.gatewayUrl}/${petstoreMcp.properties.path}/mcp'
