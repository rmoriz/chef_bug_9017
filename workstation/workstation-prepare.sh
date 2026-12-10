#!/usr/bin/env bash
#
# Stage the credentials the seed wrote on the read-only hand-over volume, load
# the private key into ssh-agent, and prove that knife can sign a request with
# it. Started by the entrypoint; the container stays up afterwards.
#
# The knife config points client_key at the *public* key; Chef signs requests
# with the matching key in ssh-agent (ssh_agent_signing).
set -euo pipefail

SHARED=/shared
CHEF_DIR=/root/work/.chef

SHARED_KNIFE="$SHARED/workstation-knife.rb"
SHARED_PUB="$SHARED/workstation.pem"
SHARED_KEY="$SHARED/workstation.key"

echo "workstation: waiting for the seed to write the workstation credentials"
for _ in $(seq 1 300); do
    if [ -s "$SHARED_KNIFE" ] && [ -s "$SHARED_PUB" ] && [ -s "$SHARED_KEY" ]; then
        break
    fi
    sleep 2
done
if [ ! -s "$SHARED_KNIFE" ] || [ ! -s "$SHARED_PUB" ] || [ ! -s "$SHARED_KEY" ]; then
    echo "workstation: error: the seed did not write the workstation credentials" >&2
    exit 1
fi

install -d -m 0700 "$CHEF_DIR"
cp "$SHARED_KNIFE" "$CHEF_DIR/knife.rb"
cp "$SHARED_PUB" "$CHEF_DIR/workstation.pem"
cp "$SHARED_KEY" "$CHEF_DIR/workstation.key"
chmod 0600 "$CHEF_DIR/knife.rb" "$CHEF_DIR/workstation.pem" "$CHEF_DIR/workstation.key"
# The shared volume is read-only here; point the config at the staged key.
sed -i "s|client_key \"$SHARED_PUB\"|client_key \"$CHEF_DIR/workstation.pem\"|" \
    "$CHEF_DIR/knife.rb"

# knife infers a chef repo from the config directory and then rejects relative
# paths when the working directory is outside it, so pin the repo root to the
# workspace, which is where the shell starts.
printf '%s\n' 'chef_repo_path "/root/work"' >>"$CHEF_DIR/knife.rb"

# Trust the node's host key up front; the seed learned it while scanning.
install -d -m 0700 /root/.ssh
if [ -s "$SHARED/known_hosts" ]; then
    cp "$SHARED/known_hosts" /root/.ssh/known_hosts
    chmod 0644 /root/.ssh/known_hosts
fi

if [ -z "${SSH_AUTH_SOCK:-}" ]; then
    echo "workstation: error: SSH_AUTH_SOCK is not set" >&2
    exit 1
fi

# ssh-add is idempotent; re-running it after a failed prepare is harmless.
ssh-add "$CHEF_DIR/workstation.key" >/dev/null
echo "workstation: ssh-agent identities:"
ssh-add -l

# Signed as the workstation user with the agent key. A 401 or a signing error
# here means the stack is not usable; let the entrypoint retry and surface it.
# JSON keeps the "no nodes yet" case distinguishable from an empty newline.
nodes="$(knife node list -F json | tr -d '[:space:]')"
echo "workstation: knife signs with ssh-agent; nodes: $nodes"
