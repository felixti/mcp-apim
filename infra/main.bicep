// Entry point: creates the POC resource group and the APIM instance in it.
// Deploy with scripts/deploy.sh (az CLI). Subscription scope so the RG is code too.
targetScope = 'subscription'

@description('Azure region for all POC resources (same region as aks-lab / kv-agentpoc-jt75).')
param location string = 'eastus'

@description('Resource group for the POC. Deleting it tears everything down.')
param resourceGroupName string = 'rg-mcp-apim-poc'

@description('APIM publisher email. Supplied at deploy time from an env var; never committed.')
@secure()
param publisherEmail string

@description('APIM publisher display name.')
param publisherName string = 'MCP APIM POC'

@description('Tags applied to every resource.')
param tags object = {
  project: 'mcp-apim'
  env: 'poc'
  lifecycle: 'delete-after-validation'
}

@description('API paths of every MCP server; each is its own OAuth protected resource / Auth0 API.')
var mcpServerPaths = [ 'petstore-mcp', 'learn-mcp', 'deepwiki-mcp', 'context7-mcp', 'cloudflare-docs-mcp' ]

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

module apim 'modules/apim.bicep' = {
  scope: rg
  name: 'apim'
  params: {
    location: location
    publisherEmail: publisherEmail
    publisherName: publisherName
    tags: tags
  }
}

// MCP authorization: Auth0 named values + Protected Resource Metadata endpoint.
module mcpAuth 'modules/mcp-auth.bicep' = {
  scope: rg
  name: 'mcp-auth'
  params: {
    apimName: apim.outputs.name
    mcpServerPaths: mcpServerPaths
  }
}

// Scenario 1: REST API (Swagger Petstore) exposed as an MCP server.
module petstore 'modules/petstore.bicep' = {
  scope: rg
  name: 'petstore'
  params: {
    apimName: apim.outputs.name
  }
  dependsOn: [ mcpAuth ] // policy uses the auth named values
}

// Scenario 2: existing remote MCP server (Microsoft Learn) governed by APIM.
module learnMcp 'modules/learn-mcp.bicep' = {
  scope: rg
  name: 'learn-mcp'
  params: {
    apimName: apim.outputs.name
  }
  dependsOn: [ mcpAuth ] // policy uses the auth fragments
}

// Scenario 3: public MCP servers, each restricted to one client registration method.
//   DeepWiki  -> CIMD clients only (Client ID Metadata Document).
//   Context7  -> pre-registered Auth0 client only (client id).
//   Cloudflare docs -> DCR clients only (Dynamic Client Registration).
module deepwikiMcp 'modules/mcp-passthrough.bicep' = {
  scope: rg
  name: 'deepwiki-mcp'
  params: {
    apimName: apim.outputs.name
    name: 'deepwiki-mcp'
    displayName: 'DeepWiki MCP (CIMD)'
    apiDescription: 'DeepWiki public MCP server; Auth0 token from a CIMD client required'
    mcpServerUrl: 'https://mcp.deepwiki.com'
    policyXml: loadTextContent('../policies/apis/deepwiki-mcp.xml')
  }
  dependsOn: [ mcpAuth ]
}

module context7Mcp 'modules/mcp-passthrough.bicep' = {
  scope: rg
  name: 'context7-mcp'
  params: {
    apimName: apim.outputs.name
    name: 'context7-mcp'
    displayName: 'Context7 MCP (pre-registered client)'
    apiDescription: 'Context7 public MCP server; Auth0 token from the pre-registered client required'
    mcpServerUrl: 'https://mcp.context7.com'
    policyXml: loadTextContent('../policies/apis/context7-mcp.xml')
  }
  dependsOn: [ mcpAuth ]
}

module cloudflareDocsMcp 'modules/mcp-passthrough.bicep' = {
  scope: rg
  name: 'cloudflare-docs-mcp'
  params: {
    apimName: apim.outputs.name
    name: 'cloudflare-docs-mcp'
    displayName: 'Cloudflare Docs MCP (DCR)'
    apiDescription: 'Cloudflare documentation public MCP server; Auth0 token from a DCR client required'
    mcpServerUrl: 'https://docs.mcp.cloudflare.com'
    policyXml: loadTextContent('../policies/apis/cloudflare-docs-mcp.xml')
  }
  dependsOn: [ mcpAuth ]
}

output resourceGroupName string = rg.name
output deepwikiMcpEndpoint string = deepwikiMcp.outputs.mcpEndpoint
output context7McpEndpoint string = context7Mcp.outputs.mcpEndpoint
output cloudflareDocsMcpEndpoint string = cloudflareDocsMcp.outputs.mcpEndpoint
output learnMcpEndpoint string = learnMcp.outputs.mcpEndpoint
output petstoreMcpEndpoint string = petstore.outputs.mcpEndpoint
output protectedResources array = mcpAuth.outputs.protectedResources
output apimName string = apim.outputs.name
output gatewayUrl string = apim.outputs.gatewayUrl
