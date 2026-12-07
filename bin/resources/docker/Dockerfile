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
# Flutter SDK (web builds), merged from Dockerfile-flutter.
# Installed system-wide instead of under a dedicated uid-1001 flutter user:
# this image runs as the host user (--user / eme dockerstart), so a fixed
# uid would conflict the same way uid 1000 does above.

# Flutter dependencies. The base image is Ubuntu, so the Debian version
# pins from the original flutter image do not apply here.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    # For generating coverage reports
    lcov \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

ENV FLUTTER_ROOT=/opt/flutter
ENV PATH="$PATH:$FLUTTER_ROOT/bin:$FLUTTER_ROOT/bin/cache/dart-sdk/bin"

ARG flutter_version=stable

# Disable every platform except web, then predownload the web engine
# artifacts so `flutter build web` runs without any runtime download.
RUN git clone \
    --depth 1 \
    --branch "$flutter_version" \
    https://github.com/flutter/flutter.git \
    "$FLUTTER_ROOT" \
    && flutter --version \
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
    && flutter doctor \
    && chmod -R a+rwX "$FLUTTER_ROOT"

#default behavior is run bash but the run command can be overridden to run the eme start command
CMD ["/usr/bin/bash"]

#CMD ["/usr/bin/eme", "start", "/usr/share/eme-instance" ]
