CREATE TABLE mcp_oauth_codes (
    code_hash text PRIMARY KEY,
    owner_id text NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_id text NOT NULL,
    redirect_uri text NOT NULL,
    resource text NOT NULL,
    scope text NOT NULL,
    challenge text NOT NULL,
    expires_at timestamptz NOT NULL
);
CREATE INDEX mcp_oauth_codes_expiry ON mcp_oauth_codes(expires_at);

CREATE TABLE mcp_oauth_tokens (
    token_hash text PRIMARY KEY,
    owner_id text NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_id text NOT NULL,
    resource text NOT NULL,
    scope text NOT NULL,
    expires_at timestamptz NOT NULL
);
CREATE INDEX mcp_oauth_tokens_owner ON mcp_oauth_tokens(owner_id);
CREATE INDEX mcp_oauth_tokens_expiry ON mcp_oauth_tokens(expires_at);
