# Seed image: knife from the Cinc Workstation package plus ssh-keygen. It
# creates the organization, the user the workstation authenticates as, and the
# SSH key pair that is used both for Chef request signing and for logging into
# the test node.
ARG BASE_IMAGE=debian:trixie
FROM ${BASE_IMAGE}

ARG CINC_WORKSTATION_VERSION=26.4.0
ARG CINC_WORKSTATION_URL=https://downloads.cinc.sh/files/stable/cinc-workstation

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        openssh-client \
    && rm -rf /var/lib/apt/lists/*

# Pick the Debian architecture package (amd64 or arm64).
RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    url="${CINC_WORKSTATION_URL}/${CINC_WORKSTATION_VERSION}/debian/13/cinc-workstation_${CINC_WORKSTATION_VERSION}-1_${arch}.deb"; \
    curl -fsSL "$url" -o /tmp/cinc-workstation.deb; \
    dpkg -i /tmp/cinc-workstation.deb; \
    rm -f /tmp/cinc-workstation.deb; \
    knife --version

WORKDIR /seed
COPY seed.sh /seed/seed.sh
RUN chmod 0755 /seed/seed.sh

ENTRYPOINT ["/seed/seed.sh"]
