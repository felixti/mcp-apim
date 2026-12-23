// MCP authorization with Auth0 as the authorization server; APIM is the resource server.
// One OAuth protected resource PER MCP server (no lateral token reuse):
//   resource = audience = Auth0 API identifier = <gateway>/<server path>/mcp
//   - Named values used by MCP server policies (validate-jwt, metadata, challenge).
//   - Protected Resource Metadata (RFC 9728, path-inserted form) at
//     /.well-known/oauth-protected-resource/<server path>/mcp, for allow-listed servers only.
// The MCP server policies return 401 + WWW-Authenticate: Bearer resource_metadata="<PRM url>",
// so MCP clients discover Auth0 and come back with a JWT for THAT server (RFC 8707 resource).

param apimName string

@description('Auth0 issuer, with trailing slash (as in the token "iss" claim).')
param auth0Issuer string = 'https://dev-felixti.us.auth0.com/'

@description('Scope required on access tokens.')
param mcpScope string = 'mcp:tools'

@description('API paths of the MCP servers behind this gateway (each one is its own protected resource).')
param mcpServerPaths array

@description('Auth0 pre-registered public client (PKCE, no secret). Public identifier, not a secret.')
param preregisteredClientId string = 'RphpY0yuPH6tmjbUBxMXB415ibFHFobx'

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: apimName
}

// Per-server audience is built in policy (fragment mcp-resource) as
// '{{mcp-gateway-url}}/' + context.Api.Path + '/mcp'. No trailing slash: the URL has a path,
// so clients don't canonicalize it (that only happens for origin-only URLs).
var gatewayUrl = apim.properties.gatewayUrl

resource nvIssuer 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'auth0-issuer'
  properties: {
    displayName: 'auth0-issuer'
    value: auth0Issuer
    secret: false
  }
}

resource nvGateway 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'mcp-gateway-url'
  properties: {
    displayName: 'mcp-gateway-url'
    value: gatewayUrl
    secret: false
  }
}

// Allow-list for the root PRM API (comma-separated API paths).
resource nvServers 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'mcp-server-paths'
  properties: {
    displayName: 'mcp-server-paths'
    value: join(mcpServerPaths, ',')
    secret: false
  }
}

resource nvScope 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'mcp-scope'
  properties: {
    displayName: 'mcp-scope'
    value: mcpScope
    secret: false
  }
}

resource nvPrereg 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'mcp-preregistered-client-id'
  properties: {
    displayName: 'mcp-preregistered-client-id'
    value: preregisteredClientId
    secret: false
  }
}

// --- Protected Resource Metadata (RFC 9728) ---
resource prm 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'oauth-protected-resource'
  properties: {
    displayName: 'OAuth Protected Resource Metadata'
    path: '.well-known/oauth-protected-resource'
    protocols: [ 'https' ]
    subscriptionRequired: false
  }
}

// RFC 9728 path-inserted form (/.well-known/oauth-protected-resource/<server path>/mcp).
// The bare root operation stays so it answers 404 (JSON) instead of APIM's generic error.
resource prmGet 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: prm
  name: 'get-metadata'
  properties: {
    displayName: 'Get metadata'
    method: 'GET'
    urlTemplate: '/'
  }
}

resource prmGetSuffixed 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: prm
  name: 'get-metadata-suffixed'
  properties: {
    displayName: 'Get metadata (path-suffixed)'
    method: 'GET'
    urlTemplate: '/*'
  }
}

resource prmPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: prm
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/oauth-protected-resource.xml')
  }
  dependsOn: [ fragPrm, nvGateway, nvServers ]
}

// --- Shared policy fragments used by every MCP server policy ---
resource fragResource 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-resource'
  properties: {
    description: 'Sets mcpResource = this MCP server canonical URI (= its Auth0 audience), from the API path'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-resource.xml')
  }
  dependsOn: [ nvGateway ]
}

resource fragPrm 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-protected-resource-metadata'
  properties: {
    description: 'RFC 9728 Protected Resource Metadata for one MCP server (resource = mcpResource)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-protected-resource-metadata.xml')
  }
  dependsOn: [ nvIssuer, nvScope ]
}

resource fragValidate 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-validate-jwt'
  properties: {
    description: 'Validate Auth0 access token for this MCP server only (audience = mcpResource)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-validate-jwt.xml')
  }
  dependsOn: [ nvIssuer, nvScope ]
}

resource fragChallenge 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-auth-challenge'
  properties: {
    description: '401 + WWW-Authenticate resource_metadata on JWT failure (on-error)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-auth-challenge.xml')
  }
  dependsOn: [ nvGateway, nvScope ]
}

// Client-type restrictions (checked on the "azp" claim after mcp-validate-jwt).
resource fragRequireCimd 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-require-cimd-client'
  properties: {
    description: 'Allow only CIMD clients (azp is an https URL); 403 otherwise'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-require-cimd-client.xml')
  }
}

resource fragRequireDcr 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-require-dcr-client'
  properties: {
    description: 'Allow only DCR clients (azp starts with tpc_); 403 otherwise'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-require-dcr-client.xml')
  }
}

resource fragRequirePrereg 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-require-preregistered-client'
  properties: {
    description: 'Allow only the pre-registered Auth0 client (azp); 403 otherwise'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-require-preregistered-client.xml')
  }
  dependsOn: [ nvPrereg ]
}

output namedValues array = [ nvIssuer.name, nvGateway.name, nvServers.name, nvScope.name, nvPrereg.name ]
output protectedResources array = [for p in mcpServerPaths: '${gatewayUrl}/${p}/mcp']
output metadataUrls array = [for p in mcpServerPaths: '${gatewayUrl}/.well-known/oauth-protected-resource/${p}/mcp']
