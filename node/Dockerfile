# Target node image: plain Debian with systemd and sshd, and deliberately no
# Chef or Cinc client. The node is registered and converged by `knife
# bootstrap` from the workstation.
#
# systemd runs as PID 1 (see the compose service flags) and supervises sshd, so
# the container stays alive between the boot and the bootstrap.
ARG BASE_IMAGE=debian:trixie
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        openssh-server \
        procps \
        systemd \
        systemd-sysv \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Root logs in with the workstation's key only. The authorized keys live on the
# volume the seed fills before this container starts, so no key material is
# baked into the image. `%u` is `root` for the bootstrap login.
RUN printf '%s\n' \
        'AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u' \
        'PermitRootLogin prohibit-password' \
        'PasswordAuthentication no' \
        >/etc/ssh/sshd_config.d/10-e2e.conf \
    && install -d -m 0755 /etc/ssh/authorized_keys.d \
    && ssh-keygen -A

# Debian enables ssh.service by default; be explicit and keep socket
# activation out of the way so the service owns port 22.
RUN systemctl disable ssh.socket 2>/dev/null || true; \
    systemctl enable ssh.service

# Container images have no virtual terminals, so getty@tty1..6 fail and make
# systemd report "degraded". Mask them; console-getty on /dev/console still
# offers a login prompt when the container is attached to a TTY.
RUN systemctl mask getty@tty1.service getty@tty2.service getty@tty3.service \
                    getty@tty4.service getty@tty5.service getty@tty6.service \
                    getty-static.service

# systemd as PID 1: send the container stop signal systemd understands.
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
