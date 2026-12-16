# Read-only MCP development endpoint

This is a disabled-by-default, single-account development transport, not a
production ChatGPT connector. It does not accept normal Menwaal access tokens.

Endpoint: POST /api/v1/mcp (stateless JSON-RPC over HTTP). Tools:
list_calendar_events (RFC3339 window, native, feeds and selected connected
calendars with per-source failure reporting), list_due_tasks (inclusive ISO
dates, open dated tasks only), list_habits. Windows are limited to 31 days.
Results are separate sources and may include duplicates. No mutation tools.

For an isolated development environment only, set MENWAAL_MCP_OWNER_ID to
the existing account ID and MENWAAL_MCP_TOKEN_SHA256 to the lowercase SHA-256
hex digest of a randomly generated secret with at least 32 characters. Pass
the original secret as an Authorization: Bearer header. Keep it outside
source control. Unset the variables and restart to disable. Never publish an
unauthenticated personal-data endpoint.

Production follow-up: OAuth 2.1 authorization-code + PKCE, protected-resource
metadata, short-lived audience-bound read-scoped tokens, consent, revocation
and end-to-end ChatGPT connection testing. The development bearer transport
is not a substitute for that flow. No deployment configuration is changed.

Run: cd server && go test ./internal/httpapi -run TestReadOnlyMCP

## OAuth authorization-code transport (candidate, off by default)

Configure the four MENWAAL_MCP_OAUTH_* / MENWAAL_MCP_PUBLIC_ORIGIN / MENWAAL_MCP_CLIENT_ID / MENWAAL_MCP_REDIRECT_URI settings in deploy/.env.example. Use the actual public HTTPS origin, exact pre-registered public client ID and exact callback URI displayed by ChatGPT (no client secret; PKCE S256). No dynamic client registration is advertised. The resource is <origin>/api/v1/mcp/oauth; scope menwaal:read. Metadata is at /.well-known/oauth-authorization-server and /.well-known/oauth-protected-resource/api/v1/mcp/oauth. The public proxy must forward both metadata paths to the API. Apply the updated proxy configuration in the actual deployment and verify it; the repository sample alone is not proof of deployment.

Consent uses the existing Menwaal account password, entered only on the Menwaal HTTPS origin. Codes expire in five minutes; only their hashes are persisted. Exchange binds client, redirect, resource and PKCE challenge, and consumes each code atomically. Access tokens are opaque, valid for one hour, persisted only as digests, and cannot authenticate to the regular Menwaal API. No refresh token is issued in this version: the client must reauthorize after expiry. Revoke a token at POST /api/v1/mcp-auth/revoke with client_id and token; the owner can revoke all MCP grants using their regular API session at POST /api/v1/mcp-auth/revoke-all. Disable the OAuth flag to close all OAuth routes.

Before enabling: verify exact-head CI and real PostgreSQL integration tests, security review, correct HTTPS proxy routing, supported ChatGPT preconfigured-client setup, actual user consent and a real tools/list and tools/call. No deployment or activation is implied by this change.

## Task-write OAuth resource

Set MENWAAL_MCP_TASK_WRITE_ENABLED=true in addition to the OAuth settings to enable <origin>/api/v1/mcp/tasks with scope tasks:write. The read-only resource and tokens cannot invoke these tools; a fresh consent flow is required. Task-write grants can read the owner's projects and project tasks and create/update tasks, but cannot delete or mutate calendar/habits. Use a stable create request key per import row. Estimates without a timed due and dependency IDs belong in the task description. The static development task route is not required for this OAuth resource and should remain disabled. No refresh token is issued; reauthorize when the one-hour token expires.
