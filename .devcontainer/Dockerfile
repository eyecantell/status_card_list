# One image for two uses: a person's VS Code dev container, and the ShiftLead container node in
# which this repo's team works (ShiftLead mounts the checkout at its host path and drops the mounts
# that devcontainer.json names).
FROM python:3.12-slim

# The user's uid must be the uid of whoever owns the checkout on the host.
ARG DEV_UID=1000

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    chromium \
    chromium-sandbox \
    curl \
    fonts-dejavu-core \
    fonts-liberation \
    gh \
    git \
    jq \
    less \
    openssh-client \
    procps \
    sudo \
    tree \
    unzip \
    vim \
    xz-utils \
    zip \
    && rm -rf /var/lib/apt/lists/*

# Create the user before Flutter is cloned, so no later chown copies the SDK into a second layer.
RUN useradd --uid "${DEV_UID}" -s /bin/bash -m developer \
    && echo "developer ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/developer \
    && mkdir -p /flutter && chown developer:developer /flutter

USER developer

# The one Flutter pin. Keep it equal to contractmatch's .devcontainer/Dockerfile: the app builds this package.
RUN git clone https://github.com/flutter/flutter.git -b 3.41.6 --depth 1 /flutter
ENV PATH="/home/developer/.local/bin:/flutter/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
ENV CHROME_EXECUTABLE=/usr/bin/chromium
RUN flutter config --enable-web && flutter precache --web && flutter doctor

RUN curl -fsSL https://claude.ai/install.sh | bash
ENV ENABLE_LSP_TOOL=1
