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


## Separate task-write development transport

POST /api/v1/mcp/tasks-dev is disabled unless MENWAAL_MCP_WRITE_OWNER_ID
and MENWAAL_MCP_WRITE_TOKEN_SHA256 are configured. Its dedicated secret must
differ from the read-only secret. Never expose this static-token development
transport publicly or reuse normal account credentials.

Tools: list_projects, list_project_tasks (including undated tasks), create_task,
update_task. No deletion, habit or calendar mutation. The server derives owner
from its own credential configuration, not from tool arguments.
Create requires an explicit project ID, title and stable request_key.
Reuse the same request_key and payload on retry; the existing store provides
atomic deduplication. Use the existing project's ID. Task deadlines are
YYYY-MM-DD, planned due dates may be date-only or timed with IANA timezone.
Duration is valid only with a timed due; unscheduled estimates can be recorded
in the description. Dependency references can likewise be recorded in the
description until the app has a native dependency model. Updates modify only
provided fields. A null due/deadline/duration clears that field.

Before production use: implement OAuth authorization-code + PKCE, resource and
audience validation, explicit consent and separate tasks:write scope,
short-lived tokens and revocation. Test real owner isolation and retry behavior
against PostgreSQL, CI and a real ChatGPT connection. Never grant writes to
existing read-only clients automatically. Do not deploy this development route.

Test: cd server && go test ./internal/httpapi -run 'Test(ReadOnlyMCP|MCPTaskWrite)'
