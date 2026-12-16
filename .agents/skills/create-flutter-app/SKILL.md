---
name: create-flutter-app
description: Use whenever the user asks to create, scaffold, or build a new app on EME ("create an app for X", "build me an app that does Y", "start a new eme-app"). The Flutter SDK is available in the Docker environment, so OpenCode builds the app itself. Covers naming rules (plugins/APP-NAME, eme-app-SHORTNAME), uniqueness checks, the database-table planning and approval step (all app data lives in mediadb — never a separate database; field definitions follow the mediadb-field-definitions skill), dashboard/backend and input-screen approval steps, publishing via a deploy link at webapp/site/APP-NAME, and Git version control of the app repo (single main branch, suggested commits, optional GitHub push using the git credentials from the general .env). Always consult this skill before scaffolding a Flutter project for EME.
---

# Create a Flutter App for EME

Scaffold and build a new Flutter app that runs on top of an EME server. The Flutter SDK is
available in the Docker environment, so the agent creates, builds and publishes the app
end to end.

App creation is a multi-stage, multi-session process. Do not rush to code: each stage below
ends with presenting the result to the user and getting approval before moving on.

## Stage 0: Name and path the project

1. **Locate the Flutter SDK first.** `flutter` may be installed but not on `PATH`:
   ```bash
   which flutter || ls -d ~/sdks/flutter /opt/flutter /usr/local/flutter 2>/dev/null
   export PATH="$HOME/sdks/flutter/bin:$PATH"   # adjust to the found location
   flutter --version
   ```
   Only stop and tell the user if the SDK is genuinely missing from all of these.
2. Resolve the app name:
   - If the user gave a name, use it, but always normalize it to the format
     `eme-app-SHORTNAME` (lowercase, hyphens, short descriptive name).
   - If the user did not give a name, pick a shortname that reflects what the app is for and
     still respect the format, e.g. an inventory tracker becomes `eme-app-inventory`.
   - Tell the user the name you chose and let them override it.
3. The Flutter project lives at:
   ```
   /home/entermedia/eme-server/plugins/<APP-NAME>
   ```
4. **Uniqueness check:** before creating anything, verify no app with the same name already
   exists at that path (and check `webapp/site/` for a conflicting name):
   ```bash
   ls -d /home/entermedia/eme-server/plugins/eme-app-* 2>/dev/null
   ```
   If the name is taken, stop and ask the user for a different shortname — never overwrite or
   reuse an existing app folder.

## Stage 1: Plan the database tables (requires approval)

After reviewing the user's initial prompt for the app:

1. **All app data must live in mediadb.** mediadb is the EME server's embedded Elasticsearch
   database, accessed over the `/site/mediadb/services` JSON REST API. Never introduce a
   separate database (no SQLite, no MySQL/Postgres, no external service, no local JSON file
   as the source of truth) — if the app needs persistence, it gets a mediadb table. The app
   reads and writes its data through the REST API; see the `mediadb-api` skill for the
   endpoints (table discovery, search, GET/PUT/DELETE rows, field management, scheduled
   events) and the `mediadb-auth` skill for how the app authenticates (signed login headers
   via `bin/refreshtoken.sh`, public keys / application passwords).
2. Plan the database tables the app requires.
3. Check what can be **reused from the eme catalog** instead of creating new tables — look at
   the existing tables under `plugins/catalog/html/data/fields/` (media assets, entities,
   users, comments, notifications, etc. often cover what a new app needs). Prefer reuse.
4. Present the proposed table structures to the user: table names, fields, types, and which
   existing catalog tables you plan to reuse vs. create new.
5. **Ask for the user's approval before creating any table.** When building the approved
   tables, follow the `catalog-table-creator` skill
   (`plugins/catalog/.agents/skills/catalog-table-creator/SKILL.md`) for the XML conventions,
   and reload/reset the affected lists per the `reload-list-data` skill so the running server
   picks them up.
6. **Define fields following the `mediadb-field-definitions` skill** (folder
   `webapp/system/workspaces/skills/mediadb-field-definitions`): it defines the canonical
   attribute order for field XML, the base-entity identity rule, the site→plugin merge
   semantics, and the `audit_fields.py` audit. Apply those rules when writing new field
   definitions under `plugins/catalog/html/data/fields/`, and when adding site-level fields
   (they land in `webapp/WEB-INF/data/site/catalog/fields/` — know when they shadow or drift
   from the base definitions, and promote them up when they should be permanent).

## Stage 2: Dashboard / backend (requires approval)

Next, work on any dashboard or backend the app may require:

1. Ask the user for details about what the dashboard/backend should show and do (data sources,
   metrics, roles that may access it).
2. Present the plan (and, once built, the result) to the user.
3. Get the user's approval before proceeding.

Backend work that touches EME server code follows the existing conventions (see the root
`AGENTS.md`: Java classes under `plugins/*/code`, beans in `plugin.xml`, no Groovy, restart via
`bin/restart.sh` after Java changes; REST data access goes through the mediadb services API —
see the `mediadb-api` skill, and `mediadb-auth` for authentication).

## Stage 3: Input screens (requires approval)

Then work on any input screens the app may need:

1. Confirm with the user which screens/forms are needed and what fields they contain.
2. Build the screens and verify the result with the user before finishing.
3. **Verify before publishing** — do not move to Stage 4 until both are clean:
   - `flutter analyze` — no errors or warnings (info-level deprecation notices from the
     stock scaffold import are acceptable).
   - `flutter test` — add widget tests for the app's core behavior. Run them in a
     phone-like viewport, because the default 800×600 test window overflows most
     real UIs and taps silently miss buttons below the fold:
     ```dart
     tester.view.physicalSize = const Size(480, 900);
     tester.view.devicePixelRatio = 1.0;
     addTearDown(tester.view.reset);
     ```
     Note: a top-level `setUp` callback cannot receive the `WidgetTester` — set the
     viewport inside each test (e.g. via a helper called from every `testWidgets`).
   - Fix any layout overflow errors the tests surface before publishing.

## Stage 4: Publish the app

When the app is built, the way to make it public is a link to the deploy path:

1. **Check the existing deploy convention first:** inspect `webapp/site/app` — is it a
   symlink or a real directory, and what `<base href>` does its `index.html` use? Match it.
2. Build the Flutter web bundle inside the project **with the app's base href** — without
   it the page returns 200 but every asset 404s and the app renders blank:
   ```bash
   cd /home/entermedia/eme-server/plugins/eme-app-calculator
   flutter build web --base-href /site/<APP-NAME>/
   ```
3. Verify the built `index.html` carries the right base href:
   ```bash
   grep '<base href' build/web/index.html   # must be /site/<APP-NAME>/
   ```
4. Create a link at the deploy path pointing at the build output:
   ```bash
   ln -sfn /home/entermedia/eme-server/plugins/<APP-NAME>/build/web \
     /home/entermedia/eme-server/webapp/site/<APP-NAME>
   ```
   (Symlinks are preferred — they track rebuilds automatically. If the server refuses to
   serve through a symlink, copy the bundle instead, matching what `webapp/site/app` does.)
5. Verify locally — the index **and** the JS bundle must both return 200:
   ```bash
   curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/site/<APP-NAME>/
   curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/site/<APP-NAME>/main.dart.js
   ```
6. **Work out the public address and show the user that instead of (or alongside) the
   localhost URL.** The server does not store its own public hostname, so derive and verify it:
   ```bash
   # 1. Candidate hostname from the server .env: BRANCH=circles -> circles.eme.world
   #    (if BRANCH is unset, fall back to INSTANCE, e.g. eme-server-circles4 -> circles)
   source /home/entermedia/eme-server/.env   # or: grep '^BRANCH=' .env

   # 2. This server's public IP
   PUBIP=$(curl -s --max-time 5 ifconfig.me)

   # 3. The candidate is this server's address only if its DNS resolves to that IP
   getent hosts "$BRANCH.eme.world"
   ```
   If the resolved IP matches `PUBIP`, present the app as
   `https://<BRANCH>.eme.world/site/<APP-NAME>/` (http will 301 to https). If DNS does not
   match, or the child domain is not under `eme.world` (some children use their own TLD,
   e.g. `impactbank.world`), ask the user for the public domain — never guess it in the
   final report.

## Stage 5: Version control (Git)

App creation can take several sessions to complete, so version-control the app from the start:

1. After finishing the **first interaction** (initial scaffold), make the app folder a Git
   repo. **Never invent a commit identity** — check what is already configured first:
   ```bash
   git config --global user.name; git config --global user.email
   # If unset, take the identity from the server .env (GIT_USER_NAME / GIT_USER_EMAIL):
   #   git config user.name "$GIT_USER_NAME" && git config user.email "$GIT_USER_EMAIL"
   cd /home/entermedia/eme-server/plugins/<APP-NAME>
   git init
   git checkout -b main
   git add -A
   git commit -m "Initial scaffold for <APP-NAME>"
   ```
   If you already committed with a wrong identity, fix it with
   `git commit --amend --reset-author` before doing anything else.
2. Keep a **single `main` branch**. Do not create feature branches unless the user asks.
3. Commit significant changes as you work. If the user doesn't ask about commits, **always
   suggest committing** at the end of each significant change ("Should I commit this?").
4. On request, check the repo into a GitHub project:
   - The git user must be set in the general `.env` (the same `GIT_USER_NAME`,
     `GIT_USER_EMAIL`, `GIT_USERNAME`, `GIT_APP_PASSWORD`, optional `GIT_HOST` variables that
     `bin/eme.sh setupgit` configures), and that user must be able to pull and push.
   - Wire credentials per `bin/eme.sh setupgit`: global `user.name`/`user.email`, credential
     helper `store`, and `~/.git-credentials` with the app-password entry.
   - Create the GitHub repo and push `main`, then set the remote:
     ```bash
     git remote add origin git@github.com:<owner>/<APP-NAME>.git   # or https URL
     git push -u origin main
     ```
   - Never hardcode credentials in the repo or in docs; they come from the `.env` only.

## Workflow checklist

1. Name resolved to `eme-app-SHORTNAME`; uniqueness verified; project path
   `plugins/<APP-NAME>` confirmed free.
2. Table plan presented (reuse vs. new, all in mediadb), user approved, tables created and reloaded, field definitions compliant with the `mediadb-field-definitions` skill.
3. Dashboard/backend details gathered, approved, built.
4. Input screens confirmed with the user and built.
5. App built and published via link at `webapp/site/<APP-NAME>`; local URL verified, and the
   public address (derived from `.env` + DNS, verified against the server's own IP) reported
   to the user.
6. Git repo initialized on `main` after the first interaction; commits suggested for
   significant changes; pushed to GitHub only on user request.

## Gotchas

- Never create the app outside `plugins/<APP-NAME>`; the deploy link and server conventions
  assume that path.
- Never add a database that isn't mediadb. All app data goes in mediadb tables and is reached
  through the `/site/mediadb/services` REST API (`mediadb-api` skill, auth per
  `mediadb-auth` skill) — no SQLite, no external DB, no flat files as storage.
- Never hand-roll field-definition XML: follow the `mediadb-field-definitions` skill for
  attribute order, base-entity identity, and site-vs-plugin field placement, and run its
  `audit_fields.py` after adding or changing fields.
- Never skip an approval stage — table structures, dashboard/backend and input screens each
  need explicit user sign-off.
- The `.env` git variables live in the general (server-level) `.env`, not inside the app
  folder.
- If the Flutter SDK is missing in the environment, stop and tell the user instead of
  attempting to install system packages. But look for it first (`~/sdks/flutter`, `/opt/flutter`)
  — "not on PATH" is not the same as "missing".
- A Flutter web build without `--base-href /site/<APP-NAME>/` returns 200 on the index but
  renders a blank page (assets resolve to `/`). Always verify the `<base href>` in the built
  `index.html`.
- The default 800×600 widget-test viewport is too small for real UIs — expect overflow errors
  and missed taps; use a phone-like viewport in tests.