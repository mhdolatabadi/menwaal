# Google Calendar two-way synchronization

Refs #221. This contract covers one selected writable Google calendar per
Menval account. Read-only calendar selection still works independently.

## Enrollment and ownership

An account owner explicitly upgrades Google consent to allow event writes,
chooses a writable calendar, and then enables synchronization for individual
Menval events or timed tasks. Menval discloses which title and timing details
will go to Google. Existing Google events arrive as read-only overlays unless
the owner links or imports an individual event. No other connected calendar,
historical task or event becomes writable by granting consent alone.

Keep a server-side mapping from an owner-scoped Menval item to the connection,
calendar and provider event ID. The mapping holds the last matching local
version and Google ETag. Uniqueness applies in both directions. Never match by
title or time. Provider IDs stay inside the server.

## Changes and conflicts

Synchronize the title, start, end and time zone. Leave Google attendees,
description, conferencing and reminders outside this mapping. For tasks,
completion, labels, project and priority remain Menval-only. An explicitly
linked task needs an end time or a duration before its first export. An
all-day Google event can link to a Menval event once Menval supports dates
with exclusive end bounds on the native record.

For initial delivery, support single events only. Skip Google recurring
masters, instances and exceptions for writable linking. Menval weekly event
series remain local until the same recurrence and exception semantics can be
preserved on both sides.

Commit the local edit and sync job in one database transaction. A stable
Google event ID derived from the mapping makes insert retries idempotent.
Verify the ID and Menval ownership marker before treating a duplicate insert
as success. Use a conditional Google update with the saved ETag. Apply
incoming updates with a conditional write on the local version. Advance the
baseline only after both writes or reads have been reconciled. A worker
rechecks connection generation and mapping state before each operation.

When both sides edited since the last baseline, preserve both revisions.
Pause writes and show the requester the two titles and time ranges with
actions to keep Menval, keep Google, or unlink. Refresh both revisions before
applying a choice. A changed ETag or version reopens the conflict. Do not
discard changes based on provider timestamps.

Google deletions and moves suspend the mapping and show an actionable
status. They do not delete the local item. Deleting a Menval item unlinks it
unless the user separately confirms deleting the corresponding Google
event. That explicit operation uses the current ETag and requires the same
owner and selected calendar. Disconnect or revoked consent stops queued
writes and leaves existing Google events intact. A new authorization
requires explicit relinking or resuming paused mappings.

## Delivery and verification

Ship the API and worker before enabling the Flutter write controls. Reuse
the existing OAuth broker with a separate write-consent upgrade. Confirm
permission downgrade, provider timeout after insert, webhook/poll replay,
expired cursors, cross-account isolation, stale revisions, simultaneous
edits, disconnect races, deletion confirmation and DST before enabling
writes against a sandbox Google account. Keep audit records to IDs,
operation, timestamp and outcome, with no event content or credentials.
