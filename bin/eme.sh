#!/bin/bash

# Exit on unexpected errors if needed (uncomment for strictness)
set -e

CMD="${1:-help}"
SERVERHOME="$2"
SERVERNAME="$(basename "${SERVERHOME:-}")"
VERSION="$3"

ENV_FILE="$SERVERHOME/.env"
if [ -f "$ENV_FILE" ]; then
    set -a
    source "$ENV_FILE"
    set +a
fi


 # Verify not running as root if CMD is not dockerstart
if [[ "$CMD" != "dockerstart" ]]; then
    if [[ $(id -u) -eq 0 ]]; then
        echo "ERROR: Don't run this script as root directly." >&2
        exit 1
    fi
fi

if [ "$CMD" = "restart" ]; then
    "$0" stop "$SERVERHOME"
    exec "$0" start "$SERVERHOME"
    
fi

case "$CMD" in
  developer | init | dockerbuild | dockerstart | update | branchpush | tag)

    # Check if SERVERHOME is set
    if [ -z "$SERVERHOME" ]; then
        echo "ERROR: SERVERHOME is not set. Please provide a server path as the second argument." >&2
        exit 1
    fi

    mkdir -p "$SERVERHOME"
    cd "$SERVERHOME" || exit 1
    SERVERHOME=$(pwd)

    NODENUMBER="${3:-1}"

    # Create .env file if missing
    if [ ! -f "$SERVERHOME/.env" ]; then
        echo "Creating $SERVERHOME/.env file"
        if [ -f "$SERVERHOME/.env.default" ]; then
            cat "$SERVERHOME/.env.default" >> "$SERVERHOME/.env"
        fi
        {
          
          echo "INSTANCE=$SERVERNAME$NODENUMBER"
          echo "SITE=$SERVERNAME"
          echo "NODENUMBER=$NODENUMBER"
        } > "$SERVERHOME/.env"
    fi
  ;;
esac

case "$CMD" in
  init | developer | dockerbuild)

    USERID="${SUDO_USER:-$(id -un)}"

    if GROUPNAME=$(id -gn "$USERID" 2>/dev/null); then
        GROUPID="$GROUPNAME"
    else
        GROUPID="$USERID"
    fi

    sudo chown "$USERID:$GROUPID" "$SERVERHOME"

    if [ ! -d "$SERVERHOME/.git" ]; then
        echo "Cloning eme-server repo into $SERVERHOME"
        git init
        git remote add origin https://github.com/entermedia-community/eme-server.git
        git fetch origin
        git checkout -t origin/"${BRANCH:-main}"
    fi

    # check for the PRIVATEKEY in the .env file and create it if missing
    if ! grep -q "^PRIVATEKEY=" "$SERVERHOME/.env" 2>/dev/null; then
        echo "Adding PRIVATEKEY to $SERVERHOME/.env"
        PRIVATEKEY=$(openssl rand -hex 16)
        echo "PRIVATEKEY=$PRIVATEKEY" >> "$SERVERHOME/.env"
    fi

    "$SERVERHOME/bin/plugins.sh" update

    ## Copy default site if missing
    if [ ! -d "$SERVERHOME/webapp/site" ]; then
        echo "*** Copying default site to $SERVERHOME/webapp/site"
        cp -rp "$SERVERHOME/webapp/system/templates/webapp/site" "$SERVERHOME/webapp/site"
    fi

  ;;
esac

if [ "$CMD" = "start" ]; then

    #if $SERVERHOME does not exist, exit with error
    if [ ! -d "$SERVERHOME" ]; then
        echo "ERROR: $SERVERHOME does not exist. Run: eme.sh init <server-path>" >&2
        exit 1
    fi

    if [ -z "$JAVA_HOME" ]; then
        if [ -d "$HOME/.sdkman/candidates/java/current" ]; then
            JAVA_HOME="$HOME/.sdkman/candidates/java/current"
        elif [ -d "/usr/lib/jvm/default-java" ]; then
            JAVA_HOME="/usr/lib/jvm/default-java"
        else
            echo "ERROR: JAVA_HOME is not set and fallback JRE paths do not exist." >&2
            echo "Install JDK via SDKMAN: curl -s \"https://get.sdkman.io\" | bash && sdk install java 26.0.1-open" >&2
            exit 1
        fi
    fi

    echo "*** Compiling $SERVERNAME using JAVA_HOME = $JAVA_HOME"

    "$SERVERHOME/bin/compile.sh"

    mkdir -p "$SERVERHOME/tomcat/work"

    # FIXED SYNTAX BUG: [[ ... ]] used for compound condition
    if [[ ! -L "$SERVERHOME/data" || ! -d "$SERVERHOME/webapp/WEB-INF/data" ]]; then
        mkdir -p "$SERVERHOME/webapp/WEB-INF/data"
        ln -nsf "$SERVERHOME/webapp/WEB-INF/data" "$SERVERHOME/data"
    fi

    ARGS_TEMPLATE="$SERVERHOME/bin/resources/tomcat.args"

    if [ ! -f "$ARGS_TEMPLATE" ]; then
        echo "ERROR: $ARGS_TEMPLATE not found. Run: eme.sh init <server-path>" >&2
        exit 1
    fi

    echo "*** Starting server: $SERVERHOME"

    EXPANDED_ARGS="$SERVERHOME/tomcat/work/tomcat-args.txt"
    sed -e "s|\$SERVERHOME|$SERVERHOME|g" "$ARGS_TEMPLATE" > "$EXPANDED_ARGS"
    chmod 600 "$EXPANDED_ARGS"

    JAVA="$JAVA_HOME/bin/java"

    echo "$JAVA -Dappname=$SERVERNAME $(cat "$EXPANDED_ARGS") org.apache.catalina.startup.Bootstrap start"

    PIDFILE="$SERVERHOME/tomcat/work/eme.pid"

    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
        echo "ERROR: Server already running (PID $(cat "$PIDFILE")). Run: eme.sh stop $SERVERHOME" >&2
        exit 1
    fi

    # Run Tomcat in the background so this script can trap signals and shut it down gracefully
    "$JAVA" -Dappname="$SERVERNAME" "@$EXPANDED_ARGS" org.apache.catalina.startup.Bootstrap start &
    TOMCATPID=$!
    echo "$TOMCATPID" > "$PIDFILE"

    stop_tomcat() {
        trap - TERM INT
        echo "*** Shutdown requested, stopping Tomcat (PID: $TOMCATPID)"
        # Tomcat's JVM shutdown hook stops webapps and connectors cleanly on SIGTERM
        kill -TERM "$TOMCATPID" 2>/dev/null || true
        for _ in $(seq 1 100); do
            kill -0 "$TOMCATPID" 2>/dev/null || break
            sleep 0.6
        done
        if kill -0 "$TOMCATPID" 2>/dev/null; then
            echo "Tomcat did not stop in time, forcing shutdown"
            kill -KILL "$TOMCATPID" 2>/dev/null || true
        fi
        rm -f "$PIDFILE"
        echo "*** Tomcat stopped"
        exit 143
    }
    trap stop_tomcat TERM INT

    #run other background tasks if needed
    restartopencode
    setupgit

    wait "$TOMCATPID" || true
    rm -f "$PIDFILE"
fi

if [ "$CMD" = "stop" ]; then

    if [ -z "$SERVERHOME" ] || [ ! -d "$SERVERHOME" ]; then
        echo "ERROR: Please provide an existing server path. Usage: eme.sh stop <server-path>" >&2
        exit 1
    fi
    SERVERHOME="$(cd "$SERVERHOME" && pwd)"
    PIDFILE="$SERVERHOME/tomcat/work/eme.pid"

    if [ ! -f "$PIDFILE" ]; then
        echo "Server is not running (no $PIDFILE)"
        exit 0
    fi

    TOMCATPID="$(cat "$PIDFILE")"
    if [[ ! "$TOMCATPID" =~ ^[0-9]+$ ]] || ! kill -0 "$TOMCATPID" 2>/dev/null; then
        echo "Server is not running (stale PID file removed)"
        rm -f "$PIDFILE"
        exit 0
    fi

    echo "*** Stopping server: $SERVERHOME (PID: $TOMCATPID)"
    kill -TERM "$TOMCATPID"
    for _ in $(seq 1 300); do
        kill -0 "$TOMCATPID" 2>/dev/null || break
        printf "."
        sleep 0.6
    done
    echo
    if kill -0 "$TOMCATPID" 2>/dev/null; then
        echo "Tomcat did not stop in time, forcing shutdown"
        kill -KILL "$TOMCATPID" 2>/dev/null || true
    fi
    rm -f "$PIDFILE"
    echo "*** Server stopped"
fi

# Restarts OPENCODE if enabled inside docker instance
restartopencode() {
    if [[ "$OPENCODE_ENABLED" = "true" ]]; then
        if ! command -v opencode >/dev/null 2>&1 && [ ! -x "$HOME/.opencode/bin/opencode" ]; then
            echo "opencode not found. Installing..."
            curl -fsSL https://opencode.ai/v2/install | bash
        fi

        echo "*** Starting OPENCODE"
        cd "$SERVERHOME" && bin/opencodeglobal.sh start
    else
        echo "*** OPENCODE is not enabled"
    fi
}

# Configures Git identity and credentials if GIT_USER_NAME is set
setupgit() {
    if [[ -n "${GIT_USER_NAME:-}" ]]; then
        # Validate required variables
        : "${GIT_USER_EMAIL:?GIT_USER_EMAIL is missing in $ENV_FILE}"
        : "${GIT_USERNAME:?GIT_USERNAME is missing in $ENV_FILE}"
        : "${GIT_APP_PASSWORD:?GIT_APP_PASSWORD is missing in $ENV_FILE}"

        GIT_HOST="${GIT_HOST:-github.com}"

        # Configure Git identity
        git config --global user.name "$GIT_USER_NAME"
        git config --global user.email "$GIT_USER_EMAIL"

        # Configure credential helper and write credentials
        git config --global credential.helper store

        CRED_FILE="$HOME/.git-credentials"
        printf "https://%s:%s@%s\n" "$GIT_USERNAME" "$GIT_APP_PASSWORD" "$GIT_HOST" > "$CRED_FILE"
        chmod 600 "$CRED_FILE"

        echo "Git configured successfully for $GIT_USERNAME@$GIT_HOST."
    fi
}



case "$CMD" in
  tag)
    if [ -z "$3" ]; then
        echo "ERROR: Please provide a tag name as the third argument."
        exit 1
    fi

    TAG_NAME="v${VERSION#v}"
    echo "Tagging eme-server repo with $TAG_NAME"

    git add -A .
    git commit -m "Tagging $TAG_NAME" || true
    git tag "$TAG_NAME"
    git push origin "$TAG_NAME"
    
  ;;

  update)
    git stash || true
    if [ -z "$3" ]; then
        echo -e "\nUpdating eme-server repo to branch: ${BRANCH:-main}"
        git checkout "${BRANCH:-main}" || true
        git pull --no-rebase origin "${BRANCH:-main}" || true
    else 
        TAG_NAME="v${VERSION#v}"
        echo -e "\nUpdating eme-server repo to tag $TAG_NAME"
        git fetch --tags origin || git fetch origin || true
        git checkout "$TAG_NAME"
    fi
    
    git stash pop || true

    echo -e "\nUpdating Plugins"
    "$SERVERHOME/bin/plugins.sh" update
    

   ;;

  branchpush)
    echo "Pushing eme-server repo to the remote repository"
    COMMITMESSAGE="${3:-Update from Client}"
   
    git add -A .
    git commit -m "$COMMITMESSAGE" || true
    git pull --no-rebase origin "${BRANCH:-main}"
    git push origin "${BRANCH:-main}"

  ;;
  
  updatefork)
    echo "Pulling from upstream"

    if ! git remote | grep -q upstream; then
        git remote add upstream https://github.com/entermedia-community/eme-server.git
    fi
    git fetch upstream
    git merge upstream/"${BRANCH:-main}" --allow-unrelated-histories -X theirs
    #git checkout upstream/main -- .

    # Fix any conflicts that may arise during the merge
    #git checkout upstream/main -- .gitignore

  ;;

  developer)
    echo "Opening default workspace in VS Code for development"
    code workspace.code-workspace

  ;;

  dockerbuild)

    if [ -z "$2" ] || [ -z "$3" ] || [ -z "$4" ]; then
        echo "Usage: eme.sh dockerbuild <server-path> <nodenumber> <ownedby>"
        exit 1
    fi
    
    USERNAME="$4"
    USERID=$(id -u "$USERNAME")
    GROUPID=$(id -g "$USERNAME")

    echo "*** Creating Docker instance for $SERVERHOME with node number $NODENUMBER owned by $USERNAME (UID: $USERID, GID: $GROUPID)"
    
    #curl -s https://raw.githubusercontent.com/entermedia-community/eme-server/refs/heads/main/bin/resources/docker/scripts/eme-docker-init.sh | bash -s -- "$SERVERHOME" "$NODENUMBER" "$USERID" "$GROUPID"
    
    $SERVERHOME/bin/resources/docker/scripts/eme-docker-init.sh "$SERVERHOME" "$NODENUMBER" "$USERID" "$GROUPID"

  ;;

  dockerstart)

    if [[ $EUID -ne 0 ]]; then
       echo "ERROR: This script must be run as root" >&2
       exit 1
    fi

    # Moved USERID validation up
    if [ -z "$USERID" ]; then
       echo "ERROR: USERID environment variable is missing" >&2
       exit 1
    fi

    if [[ ! $(id entermedia 2>/dev/null) ]]; then
        groupadd -g "$GROUPID" "entermedia"
        useradd -m -s /bin/bash -u "$USERID" -g "entermedia" "entermedia"
        echo "entermedia ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/entermedia
        chmod 0440 /etc/sudoers.d/"entermedia"
    fi

    chown -R entermedia:entermedia /home/entermedia/ 

    echo "Starting Tomcat in foreground (PID: $$)"

    sudo -u "entermedia" /usr/bin/eme start "$2" &
    launcherpid=$!

    term_handler() {
        trap - TERM INT
        echo "Signal received, stopping Tomcat (launcher PID: $launcherpid)"
        sudo -u "entermedia" /usr/bin/eme stop "$SERVERHOME" || true
        # Reap the launcher, which exits once Tomcat is down
        wait "$launcherpid" 2>/dev/null || true
        echo "Tomcat shutdown complete, exiting (143)"
        exit 143
    }

    trap term_handler TERM INT

    #if OPEN_CODE_ENABLED install OpenCode client
    if [ "$OPEN_CODE_ENABLED" = "true" ]; then
        #install opencode inside the Docker container with entermedia user
        sudo -u entermedia curl -fsSL https://opencode.ai/v2/install | bash
    fi

    wait "$launcherpid"
    echo "Launcher process $launcherpid exited"

  ;;

  init | start | stop | restart)
    # Work already done in preflight blocks above.
  ;;

  help|*)
        echo "Eme Server Management Script"
        echo ""
        echo "*Run this script from the command line with a sudoer account. Do not run as root directly."
        echo ""
        echo "General usage:"
        echo "  eme.sh <command> [server-path] [args]"
        echo ""
        echo "Core commands:"
        echo "  init         <server-path>              Prepare local server files without starting server"
        echo "  start        <server-path>              Start Tomcat server (Ctrl-C/SIGTERM shuts down gracefully)"
        echo "  stop         <server-path>              Gracefully stop a running Tomcat server"
        echo "  restart      <server-path>              Gracefully stop, then start Tomcat server"
        echo ""
        echo "Developer commands:"
        echo "  developer    <server-path>                     Clone/setup workspace and open VS Code"
        echo "  update       <server-path> [version/tag]       Pull latest changes or checkout a specific tag"
        echo "  tag          <server-path> <version/tag>       Commit, tag, and push a specific version"
        echo "  updatefork   <server-path>                     Update from upstream remote"
        echo "  branchpush   <server-path> [commit message]    Commit and push local changes"
        echo ""
        echo ""
        echo "Docker commands:"
        echo "  dockerbuild  <server-path> <nodenumber> <ownedby>"
        echo "                                                 Build new Docker instance"
        echo "  dockerstart  <server-path>                     Start inside Docker container"
        echo ""
        exit 0
    ;;
esac