package calendar

import (
	"context"
	"errors"
	"time"
)

var (
	ErrWriteConsent = errors.New("calendar write consent required")
	ErrSyncConflict = errors.New("calendar has edits on both sides")
	ErrRemoteGone   = errors.New("linked Google event is missing")
)

type SyncFields struct {
	Title, TimeZone string
	Start, End      time.Time
}

func (f SyncFields) equal(other SyncFields) bool {
	return f.Title == other.Title && f.TimeZone == other.TimeZone &&
		f.Start.Equal(other.Start) && f.End.Equal(other.End)
}

type SyncEvent struct {
	SyncFields
	Version int64
}

type SyncBaseline struct {
	Version int64
	ETag    string
}

type GoogleSyncEvent struct {
	SyncFields
	ETag, Marker string
}

type syncRepository interface {
	ReconcileGoogleEvent(context.Context, Connection, string, string,
		func(SyncEvent, string, SyncBaseline) (SyncFields, string, error)) error
}

type syncProvider interface {
	FetchSyncEvent(context.Context, Token, string, string, string) (GoogleSyncEvent, error)
	InsertSyncEvent(context.Context, Token, string, string, SyncFields) (GoogleSyncEvent, error)
	PatchSyncEvent(context.Context, Token, string, string, string, SyncFields) (GoogleSyncEvent, error)
}

// SyncNativeEvent reconciles a single explicitly selected event. The repository
// locks the linked records until the new baseline is committed.
func (s *Service) SyncNativeEvent(ctx context.Context, owner, connectionID, calendarID, eventID string) error {
	repo, repoOK := s.Repo.(syncRepository)
	provider, providerOK := s.Provider.(syncProvider)
	if !s.Config.WriteConsentEnabled || !repoOK || !providerOK {
		return ErrWriteConsent
	}
	return s.withToken(ctx, owner, connectionID, func(c Connection, token Token) error {
		if !token.WriteAuthorized || !hasWriteScope(token.Scope) {
			return ErrWriteConsent
		}
		return repo.ReconcileGoogleEvent(ctx, c, calendarID, eventID, func(local SyncEvent, calendar string, baseline SyncBaseline) (SyncFields, string, error) {
			// Google permits hexadecimal event IDs. Stable IDs make a retry
			// after an ambiguous insert or database failure safe.
			id := Hash(owner + "\x00" + calendar + "\x00" + eventID)
			return reconcileNativeEvent(ctx, provider, token, calendar, id, local, baseline)
		})
	})
}

func reconcileNativeEvent(ctx context.Context, provider syncProvider, token Token, calendar, id string, local SyncEvent, baseline SyncBaseline) (SyncFields, string, error) {
	remote, err := provider.FetchSyncEvent(ctx, token, calendar, id, local.TimeZone)
	if err == ErrRemoteGone && baseline.ETag == "" {
		remote, err = provider.InsertSyncEvent(ctx, token, calendar, id, local.SyncFields)
	}
	if err != nil {
		return SyncFields{}, "", err
	}
	if remote.Marker != id {
		return SyncFields{}, "", ErrSyncConflict
	}
	if local.SyncFields.equal(remote.SyncFields) {
		return local.SyncFields, remote.ETag, nil
	}
	if baseline.ETag == "" {
		return SyncFields{}, "", ErrSyncConflict
	}
	localChanged := baseline.Version != local.Version
	remoteChanged := baseline.ETag != remote.ETag
	if localChanged && remoteChanged {
		return SyncFields{}, "", ErrSyncConflict
	}
	if localChanged {
		remote, err = provider.PatchSyncEvent(ctx, token, calendar, id, remote.ETag, local.SyncFields)
		if err != nil {
			return SyncFields{}, "", err
		}
		if remote.Marker != id || !local.SyncFields.equal(remote.SyncFields) {
			return SyncFields{}, "", ErrSyncConflict
		}
	}
	return remote.SyncFields, remote.ETag, nil
}
