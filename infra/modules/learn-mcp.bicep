// Scenario 2: an existing remote MCP server (Microsoft Learn) exposed and governed through APIM.
//   backend   — the remote MCP endpoint (Streamable HTTP, MCP 2025-06-18).
//   learn-mcp — MCP API (pass-through): APIM forwards MCP traffic to the backend and applies policies.
// Shape from Azure-Samples/AI-Gateway (MIT), labs/mcp-from-api/src/ms-learn/mcp-server.

param apimName string

@description('Remote MCP server BASE URL. APIM appends "/mcp" when forwarding (base + /mcp = real endpoint).')
param mcpServerUrl string = 'https://learn.microsoft.com/api'

resource apim 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimName
}

resource backend 'Microsoft.ApiManagement/service/backends@2024-06-01-preview' = {
  parent: apim
  name: 'learn-mcp-backend'
  properties: {
    description: 'Microsoft Learn MCP server'
    url: mcpServerUrl
    protocol: 'http'
  }
}

resource learnMcp 'Microsoft.ApiManagement/service/apis@2024-06-01-preview' = {
  parent: apim
  name: 'learn-mcp'
  properties: {
    type: 'mcp'
    displayName: 'Microsoft Learn MCP'
    description: 'Microsoft Learn MCP server, behind APIM with Auth0 + per-user rate limit'
    path: 'learn-mcp'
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

resource learnMcpPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-06-01-preview' = {
  parent: learnMcp
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/learn-mcp.xml')
  }
}

output mcpEndpoint string = '${apim.properties.gatewayUrl}/${learnMcp.properties.path}/mcp'
