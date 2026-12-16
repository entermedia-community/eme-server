---
name: create-flutter-app
description: Use whenever the user asks to create, scaffold, or build a new app on EME ("create an app for X", "build me an app that does Y", "start a new eme-app"). The Flutter SDK is available in the Docker environment, so OpenCode builds the app itself. Covers naming rules (plugins/APP-NAME, eme-app-SHORTNAME), uniqueness checks, the database-table planning and approval step, dashboard/backend and input-screen approval steps, publishing via a deploy link at webapp/site/APP-NAME, and Git version control of the app repo (single main branch, suggested commits, optional GitHub push using the git credentials from the general .env). Always consult this skill before scaffolding a Flutter project for EME.
---

# Create a Flutter App for EME

Scaffold and build a new Flutter app that runs on top of an EME server. The Flutter SDK is
available in the Docker environment, so the agent creates, builds and publishes the app
end to end.

App creation is a multi-stage, multi-session process. Do not rush to code: each stage below
ends with presenting the result to the user and getting approval before moving on.

## Stage 0: Name and path the project

1. Resolve the app name:
   - If the user gave a name, use it, but always normalize it to the format
     `eme-app-SHORTNAME` (lowercase, hyphens, short descriptive name).
   - If the user did not give a name, pick a shortname that reflects what the app is for and
     still respect the format, e.g. an inventory tracker becomes `eme-app-inventory`.
   - Tell the user the name you chose and let them override it.
2. The Flutter project lives at:
   ```
   /home/entermedia/eme-server/plugins/<APP-NAME>
   ```
3. **Uniqueness check:** before creating anything, verify no app with the same name already
   exists at that path (and check `webapp/site/` for a conflicting name):
   ```bash
   ls -d /home/entermedia/eme-server/plugins/eme-app-* 2>/dev/null
   ```
   If the name is taken, stop and ask the user for a different shortname — never overwrite or
   reuse an existing app folder.

## Stage 1: Plan the database tables (requires approval)

After reviewing the user's initial prompt for the app:

1. Plan the database tables the app requires.
2. Check what can be **reused from the eme catalog** instead of creating new tables — look at
   the existing tables under `plugins/catalog/html/data/fields/` (media assets, entities,
   users, comments, notifications, etc. often cover what a new app needs). Prefer reuse.
3. Present the proposed table structures to the user: table names, fields, types, and which
   existing catalog tables you plan to reuse vs. create new.
4. **Ask for the user's approval before creating any table.** When building the approved
   tables, follow the `catalog-table-creator` skill
   (`plugins/catalog/.agents/skills/catalog-table-creator/SKILL.md`) for the XML conventions,
   and reload/reset the affected lists per the `reload-list-data` skill so the running server
   picks them up.

## Stage 2: Dashboard / backend (requires approval)

Next, work on any dashboard or backend the app may require:

1. Ask the user for details about what the dashboard/backend should show and do (data sources,
   metrics, roles that may access it).
2. Present the plan (and, once built, the result) to the user.
3. Get the user's approval before proceeding.

Backend work that touches EME server code follows the existing conventions (see the root
`AGENTS.md`: Java classes under `plugins/*/code`, beans in `plugin.xml`, no Groovy, restart via
`bin/restart.sh` after Java changes; REST data access goes through the mediadb services API —
see the `mediadb-api` skill).

## Stage 3: Input screens (requires approval)

Then work on any input screens the app may need:

1. Confirm with the user which screens/forms are needed and what fields they contain.
2. Build the screens and verify the result with the user before finishing.

## Stage 4: Publish the app

When the app is built, the way to make it public is a link to the deploy path:

1. Build the Flutter web bundle inside the project, e.g.:
   ```bash
   cd /home/entermedia/eme-server/plugins/<APP-NAME>
   flutter build web
   ```
2. Create a link at the deploy path pointing at the build output:
   ```bash
   ln -sfn /home/entermedia/eme-server/plugins/<APP-NAME>/build/web \
     /home/entermedia/eme-server/webapp/site/<APP-NAME>
   ```
   (If the deploy convention in your instance is a copied bundle instead of a symlink, match
   what the existing `webapp/site/app` app does — inspect it first.)
3. Verify the app is reachable through the server, e.g.
   `http://localhost:8080/site/<APP-NAME>/`, and show the user.

## Stage 5: Version control (Git)

App creation can take several sessions to complete, so version-control the app from the start:

1. After finishing the **first interaction** (initial scaffold), make the app folder a Git
   repo:
   ```bash
   cd /home/entermedia/eme-server/plugins/<APP-NAME>
   git init
   git checkout -b main
   git add -A
   git commit -m "Initial scaffold for <APP-NAME>"
   ```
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
2. Table plan presented (reuse vs. new), user approved, tables created and reloaded.
3. Dashboard/backend details gathered, approved, built.
4. Input screens confirmed with the user and built.
5. App built and published via link at `webapp/site/<APP-NAME>`; URL verified.
6. Git repo initialized on `main` after the first interaction; commits suggested for
   significant changes; pushed to GitHub only on user request.

## Gotchas

- Never create the app outside `plugins/<APP-NAME>`; the deploy link and server conventions
  assume that path.
- Never skip an approval stage — table structures, dashboard/backend and input screens each
  need explicit user sign-off.
- The `.env` git variables live in the general (server-level) `.env`, not inside the app
  folder.
- If the Flutter SDK is missing in the environment, stop and tell the user instead of
  attempting to install system packages.