package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

var ErrMCPGrantInvalid = errors.New("invalid MCP grant")

type MCPGrant struct {
	OwnerID  string
	ClientID string
	Resource string
	Scope    string
}

type MCPCode struct {
	MCPGrant
	RedirectURI string
	Challenge   string
	ExpiresAt   time.Time
}

// Store only digests of the randomly generated authorization codes and tokens.
func (s *Store) CreateMCPCode(ctx context.Context, hash string, code MCPCode) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, "DELETE FROM mcp_oauth_codes WHERE expires_at <= now()"); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO mcp_oauth_codes
			(code_hash, owner_id, client_id, redirect_uri, resource, scope, challenge, expires_at)
			VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`,
			hash, code.OwnerID, code.ClientID, code.RedirectURI, code.Resource, code.Scope, code.Challenge, code.ExpiresAt)
		return err
	})
}

// Code consumption and token issuance are a single transaction. A mismatch
// does not consume the code, and concurrent valid exchanges cannot both win.
func (s *Store) ExchangeMCPCode(ctx context.Context, codeHash, clientID, redirect, resource, challenge, tokenHash string, expires time.Time) (MCPGrant, error) {
	var grant MCPGrant
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `DELETE FROM mcp_oauth_codes WHERE code_hash=$1
			AND client_id=$2 AND redirect_uri=$3 AND resource=$4 AND challenge=$5 AND expires_at>now()
			RETURNING owner_id,client_id,resource,scope`, codeHash, clientID, redirect, resource, challenge).
			Scan(&grant.OwnerID, &grant.ClientID, &grant.Resource, &grant.Scope)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrMCPGrantInvalid
		}
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "DELETE FROM mcp_oauth_tokens WHERE expires_at <= now()"); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `INSERT INTO mcp_oauth_tokens
			(token_hash,owner_id,client_id,resource,scope,expires_at) VALUES ($1,$2,$3,$4,$5,$6)`,
			tokenHash, grant.OwnerID, grant.ClientID, grant.Resource, grant.Scope, expires)
		return err
	})
	return grant, err
}

func (s *Store) MCPGrantByToken(ctx context.Context, hash string) (MCPGrant, error) {
	var grant MCPGrant
	err := s.pool.QueryRow(ctx, `SELECT owner_id,client_id,resource,scope FROM mcp_oauth_tokens
		WHERE token_hash=$1 AND expires_at>now()`, hash).
		Scan(&grant.OwnerID, &grant.ClientID, &grant.Resource, &grant.Scope)
	if errors.Is(err, pgx.ErrNoRows) {
		return MCPGrant{}, ErrMCPGrantInvalid
	}
	return grant, err
}

func (s *Store) RevokeMCPToken(ctx context.Context, hash, clientID string) error {
	_, err := s.pool.Exec(ctx, "DELETE FROM mcp_oauth_tokens WHERE token_hash=$1 AND client_id=$2", hash, clientID)
	return err
}

func (s *Store) RevokeMCPGrants(ctx context.Context, ownerID string) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, "DELETE FROM mcp_oauth_codes WHERE owner_id=$1", ownerID); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, "DELETE FROM mcp_oauth_tokens WHERE owner_id=$1", ownerID)
		return err
	})
}
