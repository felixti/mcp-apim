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

output resourceGroupName string = rg.name
output learnMcpEndpoint string = learnMcp.outputs.mcpEndpoint
output petstoreMcpEndpoint string = petstore.outputs.mcpEndpoint
output apimName string = apim.outputs.name
output gatewayUrl string = apim.outputs.gatewayUrl
