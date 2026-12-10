#!/usr/bin/env bash
#
# Seed the Chef server (microwave-server) for the ssh_agent_signing stack:
#   1. wait for the server and its bootstrap superuser key
#   2. create (or reuse) the organization
#   3. generate the workstation's SSH key pair, once, on the shared volume
#   4. create the workstation user with the public half as its Chef key
#   5. remove node/client leftovers from an earlier bootstrap attempt
#   6. install the public half as root's authorized key on the node
#   7. learn the node's SSH host key for the workstation
#   8. write the knife config the workstation stages at boot
#
# The private key stays on the shared volume; the workstation imports it into
# its ssh-agent and never needs knife to read a private Chef key.
set -euo pipefail

SERVER="${CHEF_SERVER_URL:-http://chef-server:8000}"
ORG="${CHEF_ORG:-e2e}"
ORG_FULL_NAME="${CHEF_ORG_FULL_NAME:-Chef E2E}"

# User the workstation signs as. Fixture credentials, not production.
WS_USER="${CHEF_USER:-workstation}"
WS_PASSWORD="${CHEF_USER_PASSWORD:-workstation-password}"
WS_EMAIL="${CHEF_USER_EMAIL:-${WS_USER}@example.com}"

# Client name the node registers as. The seed removes leftovers from a failed
# bootstrap so the next attempt starts clean.
NODE_NAME="${NODE_NAME:-node}"

SHARED=/shared
DATA=/server-data
NODE_SSH=/node-ssh
# The organization validator is not used by this stack: bootstrap is
# validatorless. Keep its key under a name that says so.
VALIDATOR_KEY="$SHARED/validator.pem-disabled"

# OpenSSH and the Cinc Workstation tools ask for license acceptance.
export CHEF_LICENSE=accept-no-persist

log() { printf 'seed: %s\n' "$*" >&2; }

mkdir -p "$SHARED" "$NODE_SSH"

# ---- 1. Wait for the Chef server -------------------------------------------
log "waiting for $SERVER/_status and $DATA/pivotal.pem"
for _ in $(seq 1 150); do
    if curl -fsS "$SERVER/_status" >/dev/null 2>&1 && [ -s "$DATA/pivotal.pem" ]; then
        break
    fi
    sleep 2
done
if ! curl -fsS "$SERVER/_status" >/dev/null 2>&1; then
    log "error: chef-server did not become ready"
    exit 1
fi
if [ ! -s "$DATA/pivotal.pem" ]; then
    log "error: $DATA/pivotal.pem is missing"
    exit 1
fi

cp "$DATA/pivotal.pem" "$SHARED/pivotal.pem"
chmod 0600 "$SHARED/pivotal.pem"

# ---- 2. Organization -------------------------------------------------------
# Server-level config: no organization in the URL.
cat >"$SHARED/knife-server.rb" <<EOF
current_dir = File.dirname(__FILE__)
log_level :info
log_location STDERR
node_name "pivotal"
client_key "$SHARED/pivotal.pem"
chef_server_url "$SERVER"
ssl_verify_mode :verify_none
EOF

# Volumes created before the file was renamed still carry validator.pem.
# Move it instead of failing the stale-volume check below.
if [ -s "$SHARED/validator.pem" ] && [ ! -s "$VALIDATOR_KEY" ]; then
    mv "$SHARED/validator.pem" "$VALIDATOR_KEY"
fi

log "creating organization $ORG"
if knife org show "$ORG" --config "$SHARED/knife-server.rb" >/dev/null 2>&1; then
    log "organization $ORG already exists"
    if [ ! -s "$VALIDATOR_KEY" ]; then
        log "error: $ORG exists but $VALIDATOR_KEY is missing;"
        log "       remove the volumes (docker compose down -v) and start over"
        exit 1
    fi
else
    knife org create "$ORG" "$ORG_FULL_NAME" \
        --filename "$VALIDATOR_KEY" \
        --config "$SHARED/knife-server.rb"
fi
chmod 0600 "$VALIDATOR_KEY"

# Organization-level config for the remaining knife commands.
cat >"$SHARED/knife.rb" <<EOF
current_dir = File.dirname(__FILE__)
log_level :info
log_location STDERR
node_name "pivotal"
client_key "$SHARED/pivotal.pem"
chef_server_url "$SERVER/organizations/$ORG"
ssl_verify_mode :verify_none
EOF

# ---- 3. Workstation key pair ----------------------------------------------
# The key must survive restarts: the workstation imports it into its ssh-agent
# once, so regenerating it on every seed run would break the running agent.
# Everything is wiped together with `docker compose down -v`.
SSH_KEY="$SHARED/workstation.key"
SSH_PUB="$SHARED/workstation.key.pub"
SIGN_PUB="$SHARED/workstation.pem"
if [ ! -s "$SSH_KEY" ]; then
    log "generating the workstation SSH key pair"
    rm -f "$SSH_KEY" "$SSH_PUB" "$SIGN_PUB"
    # ssh-agent signing requires RSA; the same key is used for SSH login.
    ssh-keygen -q -t rsa -b 3072 -m PEM -N '' \
        -C "$WS_USER chef-9017" \
        -f "$SSH_KEY"
fi
if [ ! -s "$SSH_PUB" ]; then
    # Recover the OpenSSH public key if only the private half survived.
    ssh-keygen -q -y -f "$SSH_KEY" >"$SSH_PUB"
fi
if [ ! -s "$SIGN_PUB" ]; then
    # Chef reads the public key in PKCS#1 PEM form, not OpenSSH one-line form.
    ssh-keygen -q -f "$SSH_PUB" -e -m pem >"$SIGN_PUB"
fi
chmod 0600 "$SSH_KEY"
chmod 0644 "$SSH_PUB" "$SIGN_PUB"

# ---- 4. Workstation user --------------------------------------------------
# Create once and keep it: the key pair lives on the shared volume, so the
# public key stays valid across `up` runs. knife refuses to delete the only
# admin of an organization, and recreating on every run would trip that guard.
# `docker compose down -v` removes the user and the key together.
if knife user show "$WS_USER" --config "$SHARED/knife-server.rb" >/dev/null 2>&1; then
    log "workstation user $WS_USER already exists; keeping it"
else
    log "creating workstation user $WS_USER"
    knife user create "$WS_USER" \
        --email "$WS_EMAIL" \
        --password "$WS_PASSWORD" \
        --user-key "$SIGN_PUB" \
        --config "$SHARED/knife-server.rb"
fi
# Both are idempotent: the server reports an existing membership or group
# entry without failing the command.
knife org user add "$ORG" "$WS_USER" --config "$SHARED/knife.rb"
knife group add user "$WS_USER" admins --config "$SHARED/knife.rb"

# ---- 5. Remove bootstrap leftovers ----------------------------------------
# A failed `knife bootstrap` leaves a client object behind, and an earlier
# successful one leaves a node; either breaks the next attempt. Absence is not
# an error.
for object in $NODE_NAME; do
    knife node delete "$object" --yes --config "$SHARED/knife.rb" >/dev/null 2>&1 || true
    knife client delete "$object" --yes --config "$SHARED/knife.rb" >/dev/null 2>&1 || true
done

# ---- 6. SSH access to the node --------------------------------------------
# The node mounts this volume at /etc/ssh/authorized_keys.d and reads
# /etc/ssh/authorized_keys.d/%u; the node logs in as root.
install -m 0644 "$SSH_PUB" "$NODE_SSH/root"

# ---- 7. Learn the node's SSH host key -------------------------------------
# The node starts alongside the seed, so retry until sshd answers. The
# workstation stages this file as /root/.ssh/known_hosts, which keeps `ssh
# node …` and knife's host key check from prompting.
KNOWN_HOSTS="$SHARED/known_hosts"
: >"$KNOWN_HOSTS"
for _ in $(seq 1 45); do
    if ssh-keyscan -T 3 -t ed25519,ecdsa,rsa node 2>/dev/null >"$KNOWN_HOSTS" &&
        [ -s "$KNOWN_HOSTS" ]; then
        break
    fi
    sleep 2
done
if [ ! -s "$KNOWN_HOSTS" ]; then
    log "warning: could not learn the node SSH host key; ssh will prompt"
fi
chmod 0644 "$KNOWN_HOSTS"

# ---- 8. Workstation knife config ------------------------------------------
# The workstation copies this file, rewrites client_key to its staged copy and
# appends chef_repo_path. The key file is the *public* half: ssh-agent does the
# signing. authentication_protocol_version 1.3 is implied by ssh_agent_signing
# but pinned here so the protocol is explicit.
cat >"$SHARED/workstation-knife.rb" <<EOF
log_level :info
log_location STDERR
node_name "$WS_USER"
client_key "$SIGN_PUB"
ssh_agent_signing true
authentication_protocol_version "1.3"
chef_server_url "$SERVER/organizations/$ORG"
ssl_verify_mode :verify_none
EOF

cat >"$SHARED/seed-summary.txt" <<EOF
server: $SERVER
organization: $ORG
workstation_user: $WS_USER
workstation_password: $WS_PASSWORD
signing_public_key: $SIGN_PUB
ssh_private_key: $SSH_KEY
org_validator_key: $VALIDATOR_KEY (unused; bootstrap is validatorless)
node_known_hosts: $KNOWN_HOSTS
node_login: root (key only)
EOF

log "done"
cat "$SHARED/seed-summary.txt" >&2
