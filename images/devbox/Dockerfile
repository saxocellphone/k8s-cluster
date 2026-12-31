# Strix Halo agent devbox: SSH on 2222 as non-root `dev`, with Claude Code,
# Codex, Go, and Node.js for builds and tests.
FROM ubuntu:24.04

ARG GO_VERSION=1.24.13
ARG GO_SHA256=1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730
ARG NODE_VERSION=22.24.0
ARG NODE_SHA256=041b90ba23e6cdf953295aa9eb437e4eba1e161eb492d52b63c1860ae428a463

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    HOME=/home/dev \
    PATH=/usr/local/go/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN apt-get update && apt-get install -y --no-install-recommends \
        openssh-server \
        tmux \
        fish \
        git \
        curl \
        wget \
        ca-certificates \
        gnupg \
        jq \
        ripgrep \
        fd-find \
        build-essential \
        pkg-config \
        unzip \
        xvfb \
        xauth \
        libgl1 \
        libx11-dev \
        libxcursor-dev \
        libxrandr-dev \
        libxinerama-dev \
        libxi-dev \
        libasound2-dev \
        libxxf86vm-dev \
        python3 \
        python3-pip \
        python3-venv \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# GitHub CLI from the official apt repo.
RUN install -d -m 0755 /usr/share/keyrings \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && chmod 0644 /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/*

# Go 1.24.x (last 1.24 patch) and Node.js 22 LTS, both checksum-pinned.
RUN curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" -o /tmp/go.tgz \
    && echo "${GO_SHA256}  /tmp/go.tgz" | sha256sum -c - \
    && tar -C /usr/local -xzf /tmp/go.tgz \
    && rm /tmp/go.tgz \
    && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.gz" -o /tmp/node.tgz \
    && echo "${NODE_SHA256}  /tmp/node.tgz" | sha256sum -c - \
    && tar -C /usr/local --strip-components=1 -xzf /tmp/node.tgz \
    && rm /tmp/node.tgz \
    && npm install -g @anthropic-ai/claude-code @openai/codex \
    && npm cache clean --force

# Google Antigravity CLI. Install system-wide because the persistent home
# volume hides files placed in /home/dev during the build. /usr/local/bin is
# already on PATH for both bash and fish.
RUN set -eu; \
    if [ ! -x /usr/local/bin/agy ]; then \
        agy_tmp="$(mktemp -d)"; \
        trap 'rm -rf "$agy_tmp"' EXIT; \
        curl -fsSL https://antigravity.google/cli/install.sh -o "$agy_tmp/install.sh"; \
        mkdir -p "$agy_tmp/home"; \
        sed -i \
            -e 's@"$BINARY_PATH" install --dir "$CUSTOM_DIR" || true@"$BINARY_PATH" install --dir "$CUSTOM_DIR" --skip-path --skip-aliases@' \
            "$agy_tmp/install.sh"; \
        grep -Fq '"$BINARY_PATH" install --dir "$CUSTOM_DIR" --skip-path --skip-aliases' "$agy_tmp/install.sh"; \
        HOME="$agy_tmp/home" bash "$agy_tmp/install.sh" --dir /usr/local/bin; \
        rm -rf "$agy_tmp"; \
        trap - EXIT; \
    fi; \
    test -x /usr/local/bin/agy; \
    chmod 0755 /usr/local/bin/agy; \
    /usr/local/bin/agy --version

# The devbox has no desktop keyring; store sign-in credentials on the home PVC.
ENV AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1

# Official ubuntu:24.04 ships an `ubuntu` user at UID/GID 1000; replace it.
RUN if id -u ubuntu >/dev/null 2>&1; then userdel -r ubuntu; fi \
    && if getent group ubuntu >/dev/null 2>&1; then groupdel ubuntu; fi \
    && groupadd -g 1000 dev \
    && useradd -m -u 1000 -g 1000 -d /home/dev -s /usr/bin/fish dev \
    && mkdir -p /home/dev/.ssh /home/dev/.ssh-host-keys /run/sshd /etc/devbox-ssh \
    && chown -R dev:dev /home/dev \
    && chmod 0755 /home/dev /run/sshd \
    && chmod 0700 /home/dev/.ssh /home/dev/.ssh-host-keys

COPY sshd_config /etc/ssh/sshd_config_devbox
COPY entrypoint.sh /usr/local/bin/devbox-entrypoint.sh
RUN chmod 0644 /etc/ssh/sshd_config_devbox \
    && chmod 0755 /usr/local/bin/devbox-entrypoint.sh \
    && printf '%s\n' \
        'export PATH="/usr/local/go/bin:/usr/local/bin:$PATH"' \
        'export HOME="/home/dev"' \
        'export AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1' \
        > /etc/profile.d/devbox.sh \
    && printf '%s\n' \
        'set -gx PATH /usr/local/go/bin /usr/local/bin $PATH' \
        'set -gx AGY_CLI_FORCE_FILE_TOKEN_STORAGE 1' \
        > /etc/fish/conf.d/devbox.fish

EXPOSE 2222
USER 1000:1000
WORKDIR /home/dev
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD bash -c 'exec 3<>/dev/tcp/127.0.0.1/2222' || exit 1
ENTRYPOINT ["/usr/local/bin/devbox-entrypoint.sh"]
