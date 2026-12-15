#!/bin/bash 
#
# Manage the per-plugin git checkouts under plugins/.
#
# Usage:
#   plugins.sh [status|update|pull|push|resetall] ["commit message"]
#   plugins.sh                 # defaults to "status"
#
#   status  read-only. Reports uncommitted changes, and whether local HEAD
#           differs from the last-known origin/<branch>.
#   update  fast path (shallow fetch + reset --hard). Skips a plugin with
#           uncommitted changes, but does NOT protect a locally-committed-
#           but-never-pushed commit - if you commit directly inside a
#           plugins/<name> checkout instead of using "push", update can
#           strand that commit. It tags the old HEAD first (pre-update-*)
#           so a stranded commit stays reachable instead of relying on
#           reflog, but the safety net is a tag, not prevention.
#   pull    fetch + fast-forward-only merge. Refuses (safely, no data
#           touched) if local history has diverged from origin.
#   push    commits any local changes (git add -A), then pulls (ff-only)
#           and pushes. Refuses to push if the ff-only merge fails.
#   resetall  DESTRUCTIVE sync. For each plugin: git reset --hard
#           origin/<branch> (discards uncommitted changes AND any local
#           commits that were never pushed - the old HEAD is tagged
#           pre-reset-* first so they stay reachable), then git pull to
#           bring in whatever origin has moved to. Use it to force every
#           plugin back onto the remote state.
#
# Each plugin is declared by dropping a plugins/<name>.json config file
# into the plugins/ folder, e.g.:
#   { "repo": "https://github.com/entermedia-community/eme-plugin-foo.git", "branch": "main" }
# "branch" is optional and defaults to "main". The set of plugins to manage
# is whatever plugins/*.json files exist - nothing is hardcoded here.

if [ -f ".env" ]; then
    export $(grep -v '^#' .env | xargs)
fi

SERVERHOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

CMD="${1:-status}"
COMMITMESSAGE="$2"

##track if any plugin needs attention (uncommitted changes, diverged history, a failed push, etc)
FOUNDPENDING=false

discover_plugins() {
    plugins=()
    for configfile in "$SERVERHOME"/plugins/*.json; do
        [ -e "$configfile" ] || continue
        plugins+=("$(basename "$configfile" .json)")
    done

    if [ "${#plugins[@]}" -eq 0 ]; then
        echo -e "\e[33mERROR: No plugins/*.json config files found.\e[0m" >&2
        exit 1
    fi
}

##sets $repo and $branch from plugins/<plugin>.json
load_plugin_config() {
    local plugin="$1"
    local configfile="$SERVERHOME/plugins/$plugin.json"

    repo=$(jq -r '.repo' "$configfile")
    branch=$(jq -r '.branch // "main"' "$configfile")

    if [ -z "$repo" ] || [ "$repo" == "null" ]; then
        echo "ERROR: plugins/$plugin.json is missing a \"repo\" field." >&2
        exit 1
    fi
}

plugin_clone_if_missing() {
    local plugin="$1" repo="$2" branch="$3"

    [ -d "$SERVERHOME/plugins/$plugin/.git" ] && return

    if ! grep -qxF "plugins/$plugin/" "$SERVERHOME/.gitignore" 2>/dev/null; then
        echo "Ignore plugin $plugin"
        echo "plugins/$plugin/" >> "$SERVERHOME/.gitignore"
    fi

    mkdir -p "$SERVERHOME/plugins/$plugin"
    cd "$SERVERHOME/plugins/$plugin"
    echo -e "\nCloning $plugin repo into $SERVERHOME/plugins/$plugin"
    git init
    git remote add origin "$repo"
    git fetch --depth=1 origin "$branch"
    # Switch to the configured branch, force tracking, and pull down remote history
    git checkout -B "$branch" "origin/$branch"
    FOUNDPENDING=true
}

##read-only: reports uncommitted changes, or local HEAD differing from origin/<branch>.
##does a plain SHA comparison rather than an ancestry walk (git log --branches --not --remotes),
##since ancestry is unreliable on a shallow repo - see plugin_update for the same reasoning.
plugin_status() {
    local plugin="$1" branch="$2"

    if [ -n "$(git status --porcelain)" ]; then
        git status
        echo "Run plugins.sh push \"Commit message\" to commit and push changes for $plugin"
        FOUNDPENDING=true
        return
    fi

    local local_sha remote_sha
    local_sha=$(git rev-parse HEAD)
    remote_sha=$(git rev-parse "origin/$branch" 2>/dev/null)

    if [ -n "$remote_sha" ] && [ "$local_sha" != "$remote_sha" ]; then
        echo -e "\n\e[34mplugins/$plugin\e[0m: local HEAD differs from last-known origin/$branch (run update/pull to sync, or push if this is your own work)."
        FOUNDPENDING=true
    fi
}

##fast path: shallow fetch + reset --hard. See the usage header for the safety tradeoff.
plugin_update() {
    local plugin="$1" branch="$2"

    if [ -n "$(git status --porcelain)" ]; then
        echo -e "\e[33mplugins/$plugin has uncommitted changes, skipping update. Run: git fetch origin $branch\e[0m\n"
        FOUNDPENDING=true
        return
    fi

    # Fast shallow fetch for speed. Shallow history has no parent chain, so it can't reliably
    # distinguish "local is just behind" from "local has real unpushed commits" - use pull/push
    # (which unshallow) for that protection. update only guards against a dirty working tree.
    git fetch --depth=1 origin "$branch"

    local local_sha remote_sha
    local_sha=$(git rev-parse HEAD)
    remote_sha=$(git rev-parse "origin/$branch")

    if [ "$local_sha" == "$remote_sha" ]; then
        #echo in color green or success
        echo -e "\e[32mplugins/$plugin is already up to date.\e[0m\n"
        
        return
    fi

    # In case local_sha turns out to be a real local commit (not just stale history), tag it
    # first so it stays reachable and easy to find instead of relying on reflog.
    git tag "pre-update-$(date +%Y%m%d%H%M%S)" "$local_sha" >/dev/null 2>&1
    git reset --hard "origin/$branch"
    #echo " plugins/$plugin updated to $remote_sha"
}

plugin_pull() {
    local plugin="$1" branch="$2"

    if [ -n "$(git status --porcelain)" ]; then
        echo -e "\n\e[34mplugins/$plugin has uncommitted changes, skipping pull. Run: git fetch origin $branch\e[0m"
        FOUNDPENDING=true
        return
    fi

    echo -e "\e[34mplugins/$plugin\e[0m: Pulling latest changes from origin/$branch"
    git fetch --depth=1 origin "$branch"

    if ! git merge --ff-only "origin/$branch"; then
        echo -e "\e[31mplugins/$plugin: Cannot fast-forward - local history has diverged from origin/$branch. Resolve manually.\e[0m"
        FOUNDPENDING=true
    fi
}

plugin_push() {
    local plugin="$1" branch="$2" commitmessage="$3"

    if [ -n "$(git status --porcelain)" ]; then
        echo -e "\e[31mplugins/$plugin has uncommitted changes:\e[0m"
        git status --short

        if [ -z "$commitmessage" ]; then
            commitmessage="Auto commit from plugins.sh"
        fi
        git add -A .
        git commit -m "$commitmessage"
        FOUNDPENDING=true
    fi

    echo -e "\e[34mplugins/$plugin\e[0m: Pulling & Pushing latest changes"
    git fetch --depth=1 origin "$branch"

    if ! git merge --ff-only "origin/$branch"; then
        echo -e "\e[31mplugins/$plugin: Cannot fast-forward - local history has diverged from origin/$branch. Push skipped, resolve manually.\e[0m"
        FOUNDPENDING=true
        return
    fi

    if ! git push origin "$branch"; then
        echo -e "\e[31mplugins/$plugin: Push failed - see error above.\e[0m"
        FOUNDPENDING=true
    fi
}

##destructive sync: reset --hard to origin/<branch>, then pull. Unlike update/pull it does NOT
##skip a dirty working tree - discarding local changes is the point of this command. The old
##HEAD is tagged pre-reset-* first so any unpushed commits stay reachable instead of relying
##on reflog.
plugin_resetall() {
    local plugin="$1" branch="$2"

    git fetch --depth=1 origin "$branch"

    local local_sha remote_sha
    local_sha=$(git rev-parse HEAD)
    remote_sha=$(git rev-parse "origin/$branch")

    if [ "$local_sha" == "$remote_sha" ] && [ -z "$(git status --porcelain)" ]; then
        echo -e "\e[32mplugins/$plugin is already up to date.\e[0m\n"
        return
    fi

    # Tag the current HEAD first so any unpushed commits stay reachable after the reset.
    git tag "pre-reset-$(date +%Y%m%d%H%M%S)" "$local_sha" >/dev/null 2>&1

    echo -e "\e[34mplugins/$plugin\e[0m: Resetting to origin/$branch and pulling"

    if ! git reset --hard "origin/$branch"; then
        echo -e "\e[31mplugins/$plugin: Reset failed - see error above.\e[0m"
        FOUNDPENDING=true
        return
    fi

    if ! git pull; then
        echo -e "\e[31mplugins/$plugin: Pull failed after reset - see error above.\e[0m"
        FOUNDPENDING=true
    fi
}

##make sure the webapp symlink is in place for any plugin that ships html/
plugin_link_webapp() {
    local plugin="$1"

    if [ -d "$SERVERHOME/plugins/$plugin/html" ]; then
        ln -nsf "../plugins/$plugin/html" "$SERVERHOME/webapp/$plugin"
    fi
}

discover_plugins

for plugin in "${plugins[@]}"; do
    cd "$SERVERHOME"

    load_plugin_config "$plugin"
    plugin_clone_if_missing "$plugin" "$repo" "$branch"

    if ! GIT_TERMINAL_PROMPT=0 git ls-remote "$repo" HEAD &> /dev/null; then
        echo "Repository: $repo does not exist (or is private)"
        continue
    fi

    cd "$SERVERHOME/plugins/$plugin"

    case "$CMD" in
        status) plugin_status "$plugin" "$branch" ;;
        update) plugin_update "$plugin" "$branch" ;;
        pull)   plugin_pull   "$plugin" "$branch" ;;
        push)   plugin_push   "$plugin" "$branch" "$COMMITMESSAGE" ;;
        resetall) plugin_resetall "$plugin" "$branch" ;;
        *)
            echo "ERROR: Unknown command '$CMD'. Use status, update, pull, push, or resetall." >&2
            exit 1
            ;;
    esac

    cd "$SERVERHOME"
    plugin_link_webapp "$plugin"
done

if [ "$FOUNDPENDING" = true ]; then
    echo -e "\e[33mWARNING: Some plugins have pending changes. Please review the output above.\e[0m"
else
    echo -e "\e[32mAll plugins are up to date and have no pending changes.\e[0m"
fi
