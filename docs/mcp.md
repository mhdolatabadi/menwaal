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
