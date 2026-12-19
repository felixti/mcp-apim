// MCP authorization with Auth0 as the authorization server; APIM is the resource server.
//   - Named values used by MCP server policies (validate-jwt).
//   - Protected Resource Metadata (RFC 9728) served by APIM at /.well-known/oauth-protected-resource.
// The MCP server policies return 401 + WWW-Authenticate: Bearer resource_metadata="<PRM url>",
// so MCP clients discover Auth0, register via DCR and come back with a JWT.

param apimName string

@description('Auth0 issuer, with trailing slash (as in the token "iss" claim).')
param auth0Issuer string = 'https://dev-felixti.us.auth0.com/'

@description('Scope required on access tokens.')
param mcpScope string = 'mcp:tools'

@description('Auth0 pre-registered public client (PKCE, no secret). Public identifier, not a secret.')
param preregisteredClientId string = 'RphpY0yuPH6tmjbUBxMXB415ibFHFobx'

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: apimName
}

// One audience for every MCP server = gateway root WITH trailing slash (= Auth0 API identifier).
// MCP clients canonicalize the PRM "resource" URL, and an origin-only URL always serializes
// with "/" (https://host/). Without the slash Auth0 fails with "Service not found".
var audience = '${apim.properties.gatewayUrl}/'

resource nvIssuer 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'auth0-issuer'
  properties: {
    displayName: 'auth0-issuer'
    value: auth0Issuer
    secret: false
  }
}

resource nvAudience 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = {
  parent: apim
  name: 'mcp-audience'
  properties: {
    displayName: 'mcp-audience'
    value: audience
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

// Root document plus the RFC 9728 path-suffixed form (/.well-known/oauth-protected-resource/<server path>).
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
  dependsOn: [ fragPrm ]
}

// --- Shared policy fragments used by every MCP server policy ---
resource fragPrm 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-protected-resource-metadata'
  properties: {
    description: 'RFC 9728 Protected Resource Metadata response (Auth0 as authorization server)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-protected-resource-metadata.xml')
  }
  dependsOn: [ nvIssuer, nvAudience, nvScope ]
}

resource fragValidate 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-validate-jwt'
  properties: {
    description: 'Validate Auth0 access token for MCP servers (inbound)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-validate-jwt.xml')
  }
  dependsOn: [ nvIssuer, nvAudience, nvScope ]
}

resource fragChallenge 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'mcp-auth-challenge'
  properties: {
    description: '401 + WWW-Authenticate resource_metadata on JWT failure (on-error)'
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/mcp-auth-challenge.xml')
  }
  dependsOn: [ nvAudience ]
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

output namedValues array = [ nvIssuer.name, nvAudience.name, nvScope.name, nvPrereg.name ]
output metadataUrl string = '${audience}.well-known/oauth-protected-resource'
