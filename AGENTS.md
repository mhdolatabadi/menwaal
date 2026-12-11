# AGENTS.md

This file defines the standing rules for every contributor and coding agent working on Menval.

## Product Identity And Scope

- The product name is **Menval** (منوال). Do not introduce other names in code, copy, package names, artifacts, infrastructure, or documentation.
- Menval is a self-hosted, cross-platform to-do and planning app inspired by Todoist and TickTick.
- The supported first clients are **Web/PWA and Android**. Do not add, restore, build, test, or maintain iOS-specific code or workflows unless the owner explicitly changes this rule.
- The Android application ID is `ir.mhdolatabadi.menwaal`. The owner approved a separate install from the legacy `ir.mhdolatabadi.farash` app.
- Product-facing text and identity must say **Menval** (منوال). Do not rename existing storage keys, Google OAuth routes, deployment environment variables, database identifiers, GitHub/GHCR names or Android app IDs without a separate migration.
- Keep Web and Android behavior consistent where platform capabilities allow it.
- User-facing copy is Persian-first and the primary layout direction is RTL. English support comes through settings.

## Issue-First Delivery

- Every independently deliverable change starts with a GitHub issue before implementation.
- Break broad requests into focused issues with a clear outcome and acceptance criteria.
- Use a dedicated branch and pull request for each issue or tightly related issue set. Reference and close the issue from the pull request.
- Do not mix unrelated cleanup or features into the same pull request.
- Keep the issue and pull request updated when scope, risks, or rollout requirements change.
- Follow the roadmap issue order unless the owner explicitly reprioritizes.

## UI And UX

- Menval should feel calm, fast, and serious enough for daily planning. Avoid noisy dashboards and marketing-style screens inside the app.
- Mobile layouts need generous breathing room, safe-area awareness, and touch targets of at least 48 logical pixels.
- Floating controls, bottom sheets, snackbars, notification prompts, browser chrome, and system insets must never cover the last task or a primary action.
- Persian, Arabic, and Latin task text must wrap or truncate gracefully without overflow.
- Desktop content should use a readable max width and must not stick to the viewport edges.
- Preserve accessibility semantics, visible focus, useful tooltips, and adequate contrast.
- Before making substantial UI changes, inspect and follow the relevant guidance stored under `.skill/`.

## Surface Depth

- Choose depth from the element's role before styling it. Use a flat surface for the page ground, headings, labels, metadata, dividers, and passive groupings.
- Raise controls that initiate an action and rows or cards that open or edit an item. Keep repeated cards at the same shallow elevation. Show pressed feedback inside the same shape.
- Recess wells that contain a collection or accept input. A persistent toggle may sit inset to show its active state when it is on a flat background.
- Inside an inset well, show selection with a flat theme tint, outline, or state icon. Avoid stacking inset shadows or making passive content look clickable. Keep the active state readable without relying on shading alone.
- Reuse the surface and corner tokens. Match the sizes and corner radii of peer controls and align them with their content. Use a different shape only when it communicates a distinct role, such as a circular completion mark.
- Review depth and state in both light and dark, on wide and narrow layouts, including long scrolled lists. Apply this mapping to new UI and to adjacent elements when editing an existing surface.

## Spacing and Padding

- Use the shared `Space` scale for gutters, gaps, and padding. Align related surfaces to the same content edges using directional insets.
- Leave padding between a container edge and its content. Use a consistent gap between peer items and a larger gap between groups. Check the first and last item as well as interior rows.
- Preserve separation at narrow widths, with large text, and around focused or pressed controls. Wrap or reflow when space runs out. Keep safe areas and touch target sizes intact.
- Check these relationships in review captures and assert critical gaps in layout tests when changing shared or repeated components.

## Typography

- Use the bundled type family and theme text roles. Give each screen a clear reading order with a page heading, item titles or body copy, and secondary metadata. Keep labels and control text at their role's size across related surfaces.
- Set weight and line height by role. Use normal or medium weight for dense reading and reserve bold for headings and purposeful emphasis. Use muted theme text for secondary information while preserving contrast.
- Preserve system text scaling. Check mixed Persian and Latin strings, multiline titles, metadata, actions, and narrow layouts at default and enlarged text sizes. Wrap or reflow before reducing legibility.

## Recurring UI and Performance Review

- For visual changes, use [DESIGN.md](DESIGN.md) and review the affected entry point, its shared components, and their callers. Apply the review matrix in [docs/design/ui-review.md](docs/design/ui-review.md) to releases and changes that affect the whole shell.
- Compare captures from the base revision and the change at the same viewport, device pixel ratio, theme, font scale, and fixture data. Check geometry, RTL alignment, depth, typography, clipping, focus, and contrast. Treat loaded, empty, loading, error, and interaction states as separate review cases when affected.
- Run the existing visual fixture and CI Android capture groups. Keep evidence in PR artifacts and refresh checked-in reference screenshots when the approved appearance changes. Capture with synthetic data.
- For changes to navigation, scrolling, or rendering, record before/after timings on the same release/profile fixture and device. Report build/raster and first-frame timings separately from browser frame intervals, alongside device, sample count, and any unmeasured scenarios.
- When a brand asset changes, update the SVG, in-app mark, loading mark, favicon, PWA icons, and Android launcher assets together. Verify at their smallest rendered sizes.

## Task And Planning Behavior

- Capture must stay fast: adding a task should be possible with one field and one clear action.
- Every account has one undeletable Inbox. Project/list, section, label, filter, and shared-object queries must be owner-scoped unless sharing explicitly grants access.
- Another user's private object must answer `404`, not `403`, to avoid leaking existence.
- Dates must support Jalali-first UX, Persian digits where appropriate, and predictable time-zone behavior.
- Recurring tasks, reminders, notifications, and calendar/time-blocking changes must define exact edge-case behavior before implementation.
- Completion, deletion, archival, and history should be auditable and reversible where the product model allows it.
- Offline behavior must preserve user intent and reconcile safely once sync exists. The server remains the source of truth.

## Backend, Storage, And Abuse Protection

- Keep all user data private by default and scope every query by authenticated user ID.
- Store passwords only as bcrypt hashes. Never log passwords, tokens, signing material, private URLs, or sensitive task content.
- JWT settings, token TTLs, CORS origins, database URLs, and deployment secrets must come from configuration.
- Validate request bodies with explicit errors and stable machine-readable error codes.
- Rate-limit abuse-sensitive endpoints such as register, login, quick-add parsing, imports, and attachment uploads.
- Database migrations must be small, ordered, idempotent through the migration table, and safe for existing data.
- Attachment support, when added, must keep PostgreSQL records and object storage consistent during failures and deletion.

## Testing And Quality Gates

- Add or update tests for every behavior change and regression fix.
- At minimum, run formatting, static analysis, unit/widget tests, the web release build, and the Android build checks relevant to the change.
- API changes require tests for validation, authorization, ownership, rate limits, and failure responses.
- Mobile UI changes must include a narrow-screen regression check and must verify that controls do not obscure content.
- Do not merge while required CI checks are failing.
- If a local environment lacks Android SDK, Docker, PostgreSQL, Flutter, or another required tool, state exactly which checks could not be run and rely on CI for the missing gate.

## Deployment And Releases

- Production deployment happens through repository workflows after CI succeeds; avoid undocumented manual server mutations.
- Keep secrets in GitHub Actions secrets or the server environment. Never commit them.
- Validate Docker Compose and Caddy changes before deployment and preserve any documented external network contracts.
- Android releases must be signed **release** builds, never debug/test APKs.
- Release workflows must publish installable APK and store-ready AAB artifacts with an unambiguous version.
- Sideloaded APKs may still trigger Android's unknown-source confirmation; do not confuse that OS warning with a debug build.
- Cafe Bazaar and other stores are separate distribution targets and require an explicit issue and rollout plan.

## Safe Collaboration

- Preserve unrelated user changes and the current repository state.
- Prefer small, reversible changes and migrations.
- Diagnose production incidents with read-only checks first.
- Confirm exact destructive targets before deleting database rows, object-storage prefixes, Docker data, or user content.
- Document operational commands and rollback notes in the relevant issue or pull request.
