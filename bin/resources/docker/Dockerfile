FROM entermediadb/emubuntu:eme
LABEL maintainer="EnterMedia <help@entermediadb.org>"

SHELL ["/bin/bash", "-euxo", "pipefail", "-c"]

#Environment
ENV CLIENT_NAME=entermedia
ENV INSTANCE_PORT=8080
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8
ENV JAVA_HOME=/usr/lib/jvm/default-java

ARG CACHE_BREAKER=1
COPY delegates.xml /opt/imei/share/ImageMagick-7/delegates.xml
COPY sysctl.conf /etc/sysctl.conf
COPY limits.conf /etc/security/limits.conf
COPY nproc.conf /etc/security/limits.d/20-nproc.conf

ARG CACHE_BREAKER
RUN mkdir -p /home/entermedia/eme-server/bin && wget -O - https://raw.githubusercontent.com/entermedia-community/eme-server/refs/heads/main/bin/eme.sh >> /home/entermedia/eme-server/bin/eme.sh && chmod +x /home/entermedia/eme-server/bin/eme.sh && ln -s /home/entermedia/eme-server/bin/eme.sh /usr/bin/eme


#remove user with id 1000 and group with id 1000 to avoid conflicts with host user when running with --user
RUN userdel -f $(getent passwd 1000 | cut -d: -f1) 2>/dev/null || true && \
    groupdel -f $(getent group 1000 | cut -d: -f1) 2>/dev/null || true

#-----------------------------------------------
# Flutter SDK (web builds), installed as the entermedia user.
# The SDK lives under /home/entermedia because `eme dockerstart` chowns
# that tree to the runtime entermedia user (host UID/GID) at startup.

# Flutter dependencies. The base image is Ubuntu, so the Debian version
# pins from the original flutter image do not apply here.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    # For generating coverage reports
    lcov \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Temporary build-time entermedia account (the uid-1000 cleanup above may
# have removed the base image's user). It is deleted again after the SDK
# install so `eme dockerstart` recreates it with the host UID/GID.
RUN if ! id -u entermedia >/dev/null 2>&1; then \
        groupadd -f entermedia && useradd -m -s /bin/bash -g entermedia entermedia; \
    fi \
    && mkdir -p /home/entermedia/sdks \
    && chown -R entermedia:entermedia /home/entermedia

ENV FLUTTER_ROOT=/home/entermedia/sdks/flutter
ENV PATH="$PATH:$FLUTTER_ROOT/bin:$FLUTTER_ROOT/bin/cache/dart-sdk/bin"

ARG flutter_version=stable

USER entermedia

# Disable every platform except web, then predownload the web engine
# artifacts so `flutter build web` runs without any runtime download.
RUN git clone \
    --depth 1 \
    --branch "$flutter_version" \
    https://github.com/flutter/flutter.git \
    "$FLUTTER_ROOT" \
    && dart --disable-analytics \
    && flutter config \
    --no-cli-animations \
    --no-analytics \
    --no-enable-android \
    --no-enable-linux-desktop \
    --no-enable-windows-desktop \
    --no-enable-fuchsia \
    --no-enable-custom-devices \
    --no-enable-ios \
    --no-enable-macos-desktop \
    && flutter config --enable-web \
    && flutter precache --web \
    --no-android \
    --no-ios \
    --no-linux \
    --no-windows \
    --no-macos \
    --no-fuchsia \
    --no-universal \
    && chmod -R a+rwX "$FLUTTER_ROOT"

# Back to root: `eme dockerstart` must run as root. Drop the build-time
# account so dockerstart creates entermedia with the host UID/GID; its
# startup `chown -R /home/entermedia` then re-owns the SDK.
USER root
RUN userdel -f entermedia 2>/dev/null || true && \
    groupdel -f entermedia 2>/dev/null || true

#default behavior is run bash but the run command can be overridden to run the eme start command
CMD ["/usr/bin/bash"]

#CMD ["/usr/bin/eme", "start", "/usr/share/eme-instance" ]
