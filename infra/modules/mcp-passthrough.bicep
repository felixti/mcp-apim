// Generic pass-through MCP server: an existing remote MCP server exposed and governed by APIM.
// Same shape as learn-mcp.bicep, parameterized so each new server is a few lines in main.bicep.
// The policy XML is loaded by the caller (loadTextContent needs a compile-time path).

param apimName string

@description('APIM API name and URL path. Client endpoint: <gateway>/<name>/mcp')
param name string

param displayName string
param apiDescription string

@description('Remote MCP server BASE URL, without the trailing /mcp: APIM appends "/mcp" when forwarding.')
param mcpServerUrl string

@description('Policy XML for this MCP server.')
param policyXml string

resource apim 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimName
}

resource backend 'Microsoft.ApiManagement/service/backends@2024-06-01-preview' = {
  parent: apim
  name: '${name}-backend'
  properties: {
    description: '${displayName} (remote MCP server)'
    url: mcpServerUrl
    protocol: 'http'
  }
}

resource mcp 'Microsoft.ApiManagement/service/apis@2024-06-01-preview' = {
  parent: apim
  name: name
  properties: {
    type: 'mcp'
    displayName: displayName
    description: apiDescription
    path: name
    protocols: [ 'https' ]
    subscriptionRequired: false
    #disable-next-line BCP037
    backendId: backend.name
    #disable-next-line BCP037
    mcpProperties: {
      transportType: 'streamable'
    }
  }
}

resource policy 'Microsoft.ApiManagement/service/apis/policies@2024-06-01-preview' = {
  parent: mcp
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: policyXml
  }
}

output mcpEndpoint string = '${apim.properties.gatewayUrl}/${mcp.properties.path}/mcp'
