---
name: create-flutter-app
description: Use whenever the user asks to create, scaffold, or build a new app on EME ("create an app for X", "build me an app that does Y", "start a new eme-app"). The Flutter SDK is available in the Docker environment, so OpenCode builds the app itself. Covers naming rules (plugins/APP-NAME, eme-app-SHORTNAME), uniqueness checks, the database-table planning and approval step (all app data lives in mediadb — never a separate database; field definitions follow the mediadb-field-definitions skill), dashboard/backend and input-screen approval steps, publishing via a deploy link at webapp/site/APP-NAME, and Git version control of the app repo (single main branch, suggested commits, optional GitHub push using the git credentials from the general .env). The app is scaffolded inside the plugins folder next to a cloned plugins/eme-app-sdk (path dependency), uses Riverpod for state, and starts with a login page built on the SDK's signed-header auth. Always consult this skill before scaffolding a Flutter project for EME.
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
   exists at that path (and check `webapp/site/` for a conflicting name). Note that
   `plugins/eme-app-sdk` is the SDK, not an app:
   ```bash
   ls -d /home/entermedia/eme-server/plugins/eme-app-* 2>/dev/null | grep -v '/eme-app-sdk$'
   ```
   If the name is taken, stop and ask the user for a different shortname — never overwrite or
   reuse an existing app folder. `eme-app-sdk` is reserved and can never be an app name.

## Stage 0b: Scaffold the project (SDK + Riverpod + login)

Every app lives in `plugins/<APP-NAME>` and depends on the shared SDK checked out as a sibling
folder, `plugins/eme-app-sdk`. All commands below run from `/home/entermedia/eme-server/plugins`
(on a developer machine use the repo's own `plugins` folder).

1. **Clone the SDK once** (skip if it already exists; if it does, `git pull --ff-only` it):
   ```bash
   cd /home/entermedia/eme-server/plugins
   [ -d eme-app-sdk ] || git clone https://github.com/entermedia-community/eme-app-sdk.git eme-app-sdk
   ```
   Read `plugins/eme-app-sdk/AGENTS.md` — its rules (no mock data, SDK-only authentication,
   Riverpod 3 conventions) apply to every app. Never edit the SDK from inside an app task;
   `plugins/eme-app-sdk` is its own git repo, separate from the app's.
2. **Create the Flutter project** (web plus the platforms the user needs; the package name is
   the folder name with underscores):
   ```bash
   flutter create --org world.eme --project-name eme_app_SHORTNAME --platforms web,android,ios <APP-NAME>
   cd <APP-NAME>
   ```
3. **`pubspec.yaml`** — add the SDK as a path dependency and Riverpod (same major version as the
   SDK, `^3.5.0`). The relative path `../eme-app-sdk` must be exactly this:
   ```yaml
   dependencies:
     flutter:
       sdk: flutter
     material_ui: ^1.1.0
     flutter_riverpod: ^3.5.0
     eme_app_sdk:
       path: ../eme-app-sdk
   ```
   Then `flutter pub get`. If the SDK's `environment` Dart constraint is newer than the
   installed Flutter, report it to the user instead of editing the SDK.
   **No `cupertino_icons`.** `flutter create` adds it; remove it from `dependencies`. Icons
   are Phosphor (vendored, MIT) — see step 3b.
   **Dio, not `http`.** All HTTP goes through Dio (the SDK's `DioUtil.dio` after
   `DioUtil.init()`, which `eme_app_sdk` re-exports along with `Dio`, `FormData` and
   `MultipartFile`). Do not add the `http` package. `Options`/`ResponseType` are not re-exported, so add `dio: ^5.11.0` to `dependencies` when the app builds Dio requests itself. Use `FormData`/`MultipartFile` for uploads
   and send the signed headers on every call with
   `Options(headers: await SignedTokenProvider.instance.headers())` (the SDK's Dio only adds a
   cookie manager, not the signature headers).
   **`material_ui`, not `package:flutter/material.dart`.** The Material import is deprecated:
   write `import 'package:material_ui/material_ui.dart';` in every file (lib and test) that uses
   Material widgets, and after `flutter create` replace the import in the generated
   `lib/main.dart` and `test/widget_test.dart` (or delete those stock files).
3b. **Icons: Phosphor, vendored — never `cupertino_icons`, `phosphor_flutter` (it no longer
   compiles) or ad-hoc icon packages.** Copy the generated code-point file and the fonts from
   the datamanager app (reference: `lib/core/ph.dart` and `lib/core/icons.dart` in
   https://github.com/entermedia-community/eme-app-datamanager):
   ```bash
   RAW=https://raw.githubusercontent.com/entermedia-community/eme-app-datamanager/main
   mkdir -p lib/core assets/fonts/phosphor
   curl -sfL $RAW/lib/core/ph.dart -o lib/core/ph.dart
   for f in Phosphor.ttf Phosphor-Fill.ttf LICENSE; do
     curl -sfL $RAW/assets/fonts/phosphor/$f -o assets/fonts/phosphor/$f
   done
   ```
   Check each download succeeded and is non-empty (`ph.dart` is ~5700 lines, the `.ttf` files
   ~450 KB). Declare the fonts in `pubspec.yaml` under `flutter:`:
   ```yaml
   flutter:
     uses-material-design: true
     fonts:
       # Phosphor Icons (MIT), vendored because phosphor_flutter no longer compiles; see lib/core/ph.dart.
       - family: PhosphorRegular
         fonts:
           - asset: assets/fonts/phosphor/Phosphor.ttf
       - family: PhosphorFill
         fonts:
           - asset: assets/fonts/phosphor/Phosphor-Fill.ttf
   ```
   Use `Ph.userCircle` (regular) and `PhFill.userCircle` (filled) wherever the app needs an
   icon; names match phosphoricons.com in camelCase. `import 'core/ph.dart';` — never
   `Icons.*` or `CupertinoIcons.*` in new code. `ph.dart` also exports `phosphorIconMap`
   (web name → regular/fill pair) for looking icons up by name from mediadb data; the
   datamanager's `lib/core/icons.dart` shows a `phosphorIcon(name, filled:)` helper — copy only
   that function, since the rest of the file depends on datamanager models. Don't edit `ph.dart`
   by hand (it is generated); re-copy it from the datamanager to update.

4. **Riverpod is the only state manager.** Wrap the app in `ProviderScope`; use `Notifier` /
   `AsyncNotifier` / `Provider` / `FutureProvider` for app state. `StateNotifier`,
   `StateNotifierProvider` and `StateProvider` come from `package:flutter_riverpod/legacy.dart`
   (the SDK itself uses them); read async values with `.value`, not `valueOrNull`. No `setState`
   for shared state, no GetX, no Provider package.
5. **Boilerplate layout** (replace the default counter app):
   ```
   lib/main.dart            // init + ProviderScope
   lib/app.dart             // MaterialApp + auth gate
   lib/config.dart          // server address
   lib/pages/login_page.dart
   lib/pages/home_page.dart // placeholder shown after sign-in; replaced in later stages
   lib/core/ph.dart         // vendored Phosphor icons (step 3b)
   ```
   `lib/config.dart` — on web the app is served from the same server (`/site/<APP-NAME>/`), so
   default to the page origin; native builds pass `--dart-define=EME_SERVER=https://host`:
   ```dart
   import 'package:flutter/foundation.dart';

   const _server = String.fromEnvironment('EME_SERVER');

   /// Server root, e.g. https://circles.eme.world (no trailing slash).
   String get emeServer =>
       _server.isNotEmpty ? _server : (kIsWeb ? Uri.base.origin : 'http://localhost:8080');
   ```
   `lib/main.dart`:
   ```dart
   import 'package:eme_app_sdk/eme_app_sdk.dart';
   import 'package:material_ui/material_ui.dart';
   import 'package:flutter_riverpod/flutter_riverpod.dart';

   import 'app.dart';
   import 'config.dart';

   Future<void> main() async {
     WidgetsFlutterBinding.ensureInitialized();
     await DioUtil.init();
     await OpenI().initialize({
       'mediadb': '$emeServer/site/mediadb',
       'siteroot': emeServer,
       'catalogid': 'site/catalog',
     });
     runApp(const ProviderScope(child: App()));
   }
   ```
   `lib/app.dart` — the gate watches the SDK's `authProvider` (`AuthStatus.initial` /
   `authenticating` while the stored session is being checked):
   ```dart
   import 'package:eme_app_sdk/eme_app_sdk.dart';
   import 'package:material_ui/material_ui.dart';
   import 'package:flutter_riverpod/flutter_riverpod.dart';

   import 'pages/home_page.dart';
   import 'pages/login_page.dart';

   class App extends ConsumerWidget {
     const App({super.key});

     @override
     Widget build(BuildContext context, WidgetRef ref) {
       final auth = ref.watch(authProvider);
       final Widget home;
       if (auth.isAuthenticated) {
         home = const HomePage();
       } else if (auth.status == AuthStatus.initial) {
         home = const Scaffold(body: Center(child: CircularProgressIndicator()));
       } else {
         home = const LoginPage();
       }
       return MaterialApp(
         title: 'APP TITLE',
         theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
         home: home,
       );
     }
   }
   ```
   `lib/pages/login_page.dart` — emailed one-time code, two steps. The SDK registers a device
   key on `loginWithCode` and signs every later request (`X-tokentype: signature` + `X-token`
   JSON) — the app never touches tokens or keys itself:
   ```dart
   import 'package:eme_app_sdk/eme_app_sdk.dart';
   import 'package:material_ui/material_ui.dart';
   import 'package:flutter_riverpod/flutter_riverpod.dart';

   class LoginPage extends ConsumerStatefulWidget {
     const LoginPage({super.key});
     @override
     ConsumerState<LoginPage> createState() => _LoginPageState();
   }

   class _LoginPageState extends ConsumerState<LoginPage> {
     final _email = TextEditingController();
     final _code = TextEditingController();

     @override
     void dispose() {
       _email.dispose();
       _code.dispose();
       super.dispose();
     }

     @override
     Widget build(BuildContext context) {
       final auth = ref.watch(authProvider);
       final notifier = ref.read(authProvider.notifier);
       final codeStep = auth.isCodeSent;
       final busy = auth.isLoading;

       return Scaffold(
         body: Center(
           child: ConstrainedBox(
             constraints: const BoxConstraints(maxWidth: 380),
             child: Padding(
               padding: const EdgeInsets.all(24),
               child: Column(
                 mainAxisSize: MainAxisSize.min,
                 crossAxisAlignment: CrossAxisAlignment.stretch,
                 children: [
                   Text('Sign in', style: Theme.of(context).textTheme.headlineMedium),
                   const SizedBox(height: 24),
                   if (!codeStep)
                     TextField(
                       controller: _email,
                       keyboardType: TextInputType.emailAddress,
                       autofillHints: const [AutofillHints.email],
                       decoration: const InputDecoration(labelText: 'Email'),
                       onSubmitted: (_) => _sendCode(notifier),
                     )
                   else ...[
                     Text('We emailed a code to ${auth.email ?? _email.text}'),
                     const SizedBox(height: 12),
                     TextField(
                       controller: _code,
                       keyboardType: TextInputType.number,
                       decoration: const InputDecoration(labelText: 'Verification code'),
                       onSubmitted: (_) => _login(notifier, auth.email),
                     ),
                   ],
                   if (auth.status == AuthStatus.needRegistration)
                     const Padding(
                       padding: EdgeInsets.only(top: 12),
                       child: Text('No account found for this email.'),
                     ),
                   if (auth.errorMessage != null)
                     Padding(
                       padding: const EdgeInsets.only(top: 12),
                       child: Text(auth.errorMessage!,
                           style: TextStyle(color: Theme.of(context).colorScheme.error)),
                     ),
                   const SizedBox(height: 20),
                   FilledButton(
                     onPressed: busy
                         ? null
                         : () => codeStep ? _login(notifier, auth.email) : _sendCode(notifier),
                     child: busy
                         ? const SizedBox(
                             height: 20, width: 20,
                             child: CircularProgressIndicator(strokeWidth: 2))
                         : Text(codeStep ? 'Sign in' : 'Email me a code'),
                   ),
                   if (codeStep)
                     TextButton(
                       onPressed: busy ? null : notifier.resetFlow,
                       child: const Text('Use a different email'),
                     ),
                 ],
               ),
             ),
           ),
         ),
       );
     }

     void _sendCode(AuthNotifier notifier) {
       final email = _email.text.trim();
       if (email.isNotEmpty) notifier.sendUserCode(email: email);
     }

     void _login(AuthNotifier notifier, String? email) {
       final code = _code.text.trim();
       if (code.isNotEmpty) notifier.loginWithCode(email: email ?? _email.text, code: code);
     }
   }
   ```
   `lib/pages/home_page.dart` — placeholder with the signed-in user and a logout button
   (`ref.read(authProvider.notifier).logout()`; `ref.watch(currentUserProvider)` for the user).
6. **Authenticated API calls** go through the SDK, never hand-built headers: use the SDK's
   services/Dio setup, or `await SignedTokenProvider.instance.headers()` for custom requests
   (empty map = signed out; on a 401 call `SignedTokenProvider.instance.clear()` and retry once).
   Never use `Authorization: Bearer`, app passwords, or a per-app token store. For sync callers
   such as `Image.network`, expose the headers through a Riverpod `FutureProvider`.
7. **Verify the scaffold**: `flutter analyze` clean, and add a widget test that pumps `App`
   inside a `ProviderScope` with `authProvider` overridden to an unauthenticated state and
   checks the login page shows (use the phone-sized viewport from Stage 3, and mocks only in
   `test/`). Do not call `main()` in tests — it needs a live server.
8. **Register the app as a plugin descriptor.** Create `plugins/<APP-NAME>.json` (next to
   `plugins/openedit.json`, same format; the filename is the project name):
   ```json
   {
   	"repo": "<git url>",
   	"branch": "main"
   }
   ```
   `repo` is the app's git URL (the `origin` remote, https or ssh as in the other descriptors)
   and `branch` is the branch the app tracks, normally `main`. The GitHub repo usually doesn't
   exist yet at scaffold time: ask the user for the URL, or if they don't have one yet write
   the expected `https://github.com/<owner>/<APP-NAME>.git` and tell them it is a placeholder.
   Update the file as soon as the real remote is set (Stage 5). Do the same for
   `plugins/eme-app-sdk.json` if it is missing:
   `{"repo": "https://github.com/entermedia-community/eme-app-sdk.git", "branch": "main"}`.
9. Do the Stage 5 first commit, then continue with Stage 1. Note that `plugins/<APP-NAME>` and
   `plugins/eme-app-sdk` are each their own git repo; the eme-server repo ignores both.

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
   - Keep `plugins/<APP-NAME>.json` in sync: set `repo` to the remote URL and `branch` to the
     pushed branch (`main`).
   - Never hardcode credentials in the repo or in docs; they come from the `.env` only.

## Workflow checklist

1. Name resolved to `eme-app-SHORTNAME`; uniqueness verified; project path
   `plugins/<APP-NAME>` confirmed free; `plugins/eme-app-sdk` cloned; project scaffolded with
   `eme_app_sdk` path dependency (`../eme-app-sdk`), Riverpod, and the SDK-based login page;
   `plugins/<APP-NAME>.json` descriptor (`repo`, `branch`) created.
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
  assume that path, and the `../eme-app-sdk` path dependency assumes the SDK is its sibling.
- Never write custom login, token storage or key handling: authentication is always
  `eme_app_sdk` (`authProvider`, `SignedTokenProvider`). Never add mock/fallback data in `lib/`.
- Never use another state manager than Riverpod.
- Never import `package:flutter/material.dart` (deprecated); use `package:material_ui/material_ui.dart`.
- Never add the `http` package; use Dio (`DioUtil.dio` from `eme_app_sdk`).
- Never use `cupertino_icons` / `CupertinoIcons` or `phosphor_flutter`; icons are the vendored
  Phosphor `Ph` / `PhFill` classes from `lib/core/ph.dart`.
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