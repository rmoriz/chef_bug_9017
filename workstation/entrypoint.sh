#!/bin/sh
#
# Boot the workstation: start ssh-agent, stage the credentials and import the
# signing key, then sleep so `docker compose exec` and `./shell` have a
# container to attach to.
#
# The agent uses a fixed socket path (SSH_AUTH_SOCK in the image), so every
# later exec session reaches the same agent. Nothing here needs an init system:
# SIGTERM ends `sleep` and the agent exits with the container.
set -eu

# Start the agent on the fixed socket path from the image. It forks into the
# background and stays reachable for every exec session in this container.
rm -f "$SSH_AUTH_SOCK"
ssh-agent -a "$SSH_AUTH_SOCK" >/dev/null

# The seed and the API can come up after this container does, so retry until
# the credentials are staged and the key is loaded. The prepare script is
# idempotent.
until /usr/local/bin/workstation-prepare; do
    echo "workstation: prepare failed, retrying in 5s" >&2
    sleep 5
done

exec sleep infinity
