# menwaal rebrand — compatibility and rollout

The product formerly known as **Farash (فراش)** is now **menwaal (منوال)**. The Web/PWA and Android user-facing title must show the new brand.

## Android and domain cutover
- Android uses `ir.mhdolatabadi.menwaal` for the application ID and Kotlin namespace. It installs alongside `ir.mhdolatabadi.farash`. Users sign in again to recover server data. Preferences, unsynced cached data and scheduled reminders belong to the old install and are not copied.
- The approved web hostname is `menwaal.mhdolatabadi.ir`. Provision DNS and TLS, serve the same backend on both hosts during cutover, and verify login, API health and Google Calendar consent callbacks before changing the production environment or publishing the signed Android release.
- Keep the old host and Google callback registered during cutover. Add the new HTTPS callback and return URLs to Google OAuth configuration before updating deployment settings.

## Repository and deployment
- Old persistent storage keys (if they include `farash`): do not rename without a data migration.
- The GitHub repository and Go module use `mhdolatabadi/menwaal`. Keep legacy runtime image aliases, Docker networks, containers, volume names, database credentials, deployment paths and `FARASH_*` server variables until a coordinated infrastructure migration.
- Retain the existing release signing key.

## Validation
- Check Web tab title, PWA install name, Android launcher label and in-app branding.
- Run Flutter analyze and tests, server Go tests, Android release checks.
- Verify the signed app installs alongside the original app and can sign in to existing user data. Verify the web hostname and the production backend before publishing.
- Repo rename, domain move, package/containers renames, and asset redesign require separate migrations and smoke tests.

The current icon artwork remains intentionally unchanged; this step changes naming, not visual identity.
