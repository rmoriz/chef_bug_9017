# Workstation image: Cinc Workstation with an ssh-agent, used to run knife
# against the stack without a private Chef key on disk.
#
# There is no init system here. The entrypoint starts ssh-agent, stages the
# credentials the seed wrote and imports the private key, then keeps the
# container alive for `docker compose exec` and `./shell`.
#
# Everything runs as root: the box is disposable and only talks to the local
# stack.
ARG BASE_IMAGE=debian:trixie
FROM ${BASE_IMAGE}

ARG CINC_WORKSTATION_VERSION=26.4.0
ARG CINC_WORKSTATION_URL=https://downloads.cinc.sh/files/stable/cinc-workstation

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        gnupg \
        less \
        openssh-client \
        procps \
        vim-tiny \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* \
    && install -d \
        /root/work \
        /root/work/.chef

# Pick the Debian architecture package (amd64 or arm64).
RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    url="${CINC_WORKSTATION_URL}/${CINC_WORKSTATION_VERSION}/debian/13/cinc-workstation_${CINC_WORKSTATION_VERSION}-1_${arch}.deb"; \
    curl -fsSL "$url" -o /tmp/cinc-workstation.deb; \
    dpkg -i /tmp/cinc-workstation.deb; \
    rm -f /tmp/cinc-workstation.deb; \
    knife --version

COPY workstation-prepare.sh /usr/local/bin/workstation-prepare
COPY entrypoint.sh /usr/local/bin/workstation-entrypoint
RUN chmod 0755 /usr/local/bin/workstation-prepare \
              /usr/local/bin/workstation-entrypoint

# Every exec session starts here.
WORKDIR /root/work

# knife 19 only reads knife.rb through KNIFE_HOME, not through HOME alone. The
# config lives in /root/work so it sits next to the project files and is
# visible in the interactive shell.
ENV KNIFE_HOME=/root/work/.chef

# Fixed socket path so `docker compose exec` sessions inherit a working
# SSH_AUTH_SOCK from the container environment, not from the entrypoint shell.
ENV SSH_AUTH_SOCK=/run/ssh-agent.sock

# Prepare once, then sleep so exec sessions have a container to attach to.
ENTRYPOINT ["/usr/local/bin/workstation-entrypoint"]
