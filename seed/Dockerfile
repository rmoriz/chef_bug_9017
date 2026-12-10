# Seed image: knife from the Cinc Workstation package plus ssh-keygen. It
# creates the organization, the user the workstation authenticates as, and the
# SSH key pair that is used both for Chef request signing and for logging into
# the test node.
ARG BASE_IMAGE=debian:trixie
FROM ${BASE_IMAGE}

ARG CINC_WORKSTATION_VERSION=26.4.0
# Mirror installer, same as the workstation: resolves the metadata upstream and
# fetches the package blob from ghcr.io/rmoriz/cinc-mirror.
ARG CINC_INSTALL_URL=https://cinc-mirror.github.io/install.sh

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        openssh-client \
    && rm -rf /var/lib/apt/lists/*

# Install the pinned Cinc Workstation release through the Cinc mirror script.
RUN set -eux; \
    export DEBIAN_FRONTEND=noninteractive; \
    curl -fsSL "$CINC_INSTALL_URL" -o /tmp/cinc-install.sh; \
    bash /tmp/cinc-install.sh \
        -P cinc-workstation \
        -c stable \
        -v "$CINC_WORKSTATION_VERSION"; \
    rm -f /tmp/cinc-install.sh; \
    knife --version

WORKDIR /seed
COPY seed.sh /seed/seed.sh
RUN chmod 0755 /seed/seed.sh

ENTRYPOINT ["/seed/seed.sh"]
