# microwave ssh_agent_signing reproduction

A minimal Compose stack for reproducing Chef workstation problems around
`ssh_agent_signing` against microwave-server:

1. **microwave** — `ghcr.io/rmoriz/microwave-server:0.9`, SQLite, embedded
   search, local `/bookshelf` store. Published on `127.0.0.1:18080`.
2. **seed** — one-shot provisioning: creates the organization, creates the
   workstation user with the public half of an SSH key pair, installs the same
   public key for root on the node, and writes the knife config.
3. **workstation** — Cinc Workstation. Its entrypoint starts `ssh-agent`,
   imports the private key, and stages a `knife.rb` with `ssh_agent_signing
   true`. Knife signs every Chef request with the agent; no private Chef key
   is stored.
4. **node** — plain Debian trixie with systemd and sshd, and **no** Chef or
   Cinc client. The stack does not register or converge it. You bootstrap it
   from the workstation.

The workstation and the node share one key pair: the agent signs Chef requests
with it, and the node authorizes it for the root SSH login that `knife
bootstrap` needs.

## Usage

```sh
docker compose up -d --build
docker compose logs -f seed
```

`docker compose up` builds the seed, workstation and node images (Cinc
Workstation is downloaded once per image build); the microwave image is pulled.

Check that the workstation agent is up and knife can sign:

```sh
./shell
ssh-add -l
knife node list
```

`knife node list` is empty after a fresh start: the node exists and is
reachable over SSH, but it is not a Chef node yet.

## Bootstrapping the node

From the workstation:

```sh
knife bootstrap node \
  --node-name node \
  -U root \
  --ssh-identity-file /root/work/.chef/workstation.key \
  --yes
```

The SSH login uses the staged copy of the key; the Chef API calls that create
the client and node objects are signed by the agent.

### Expected failure

With the pinned Cinc Workstation 26.4.0 this fails after the client object is
created:

```
Creating new client for node
Creating new node for node
ERROR: Mixlib::Authentication::AuthenticationError: Unable to sign request
with ssh-agent. Make sure your key is loaded with ssh-add:
Net::SSH::Authentication::AgentError agent could not sign data with requested
identity)
```

Knife created a fresh client key for the node and then configured its
`ServerAPI` with the global `ssh_agent_signing` setting, so it asks the agent
to sign with a key the agent does not hold. That is the bug this stack
reproduces; the failure signature matches [chef/chef#9017](https://github.com/chef/chef/issues/9017).

A failed bootstrap leaves the `node` client behind. The seed removes it on the
next run, so retry with:

```sh
docker compose up -d seed
./shell
knife client list
```

After a fixed knife (or after disabling agent signing for the bootstrap's
internal client), the bootstrap completes and:

```sh
knife node list          # node
ssh root@node 'hostname' # works with the same key from the agent
```

Add `-VV` to the bootstrap command for the full knife log, including the
request signing and the generated client key, when collecting a bug report.

## What the seed does

`seed/seed.sh`:

1. waits for `http://microwave:8000/_status` and the `pivotal.pem` the server
   creates on first start;
2. creates the organization with `knife org create e2e` (or reuses it) and
   keeps the generated `e2e-validator` key on the shared volume;
3. generates an RSA key pair on the shared volume if it is not there yet;
4. creates the `workstation` user once, with the public key in PKCS#1 PEM form
   (`ssh-keygen -e -m pem`), and adds it to the organization and the `admins`
   group;
5. deletes the `node` node and client objects left behind by an earlier
   bootstrap attempt;
6. writes the public key to the node's `authorized_keys` volume;
7. writes `workstation-knife.rb` with `ssh_agent_signing true`.

The workstation copies the config to `/root/work/.chef/knife.rb` (rewriting
`client_key` to its staged copy), imports `workstation.key` into the agent and
verifies the setup with `knife node list`.

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `MW_IMAGE` | `ghcr.io/rmoriz/microwave-server:0.9` | Server image |
| `MW_E2E_PORT` | `18080` | Loopback host port for the API |
| `MW_ORG` | `e2e` | Organization name |
| `MW_USER` | `workstation` | User knife signs as |
| `MW_USER_PASSWORD` | `workstation-password` | Password for that user |
| `MW_USER_EMAIL` | `<MW_USER>@example.com` | Email for that user |
| `MW_WORKSTATION_IMAGE` | `microwave-workstation:e2e` | Workstation image tag |
| `NODE_NAME` | `node` | Node/client name the seed resets before a bootstrap attempt |
| `DEBIAN_IMAGE` | `debian:trixie` | Node base image |

## Notes

- **Pinned server.** The image is `0.9`, not `latest`, so a reproduction run
  stays comparable. Override `MW_IMAGE` to test another build or digest.
- **Cinc install source.** The `seed` and `workstation` images install the
  pinned Cinc Workstation `26.4.0` through
  [cinc-mirror.github.io/install.sh](https://cinc-mirror.github.io/install.sh)
  (`-P cinc-workstation -c stable -v 26.4.0`). The script resolves the release
  metadata upstream and fetches the package blob from
  `ghcr.io/rmoriz/cinc-mirror`, falling back to the upstream URL if the mirror
  cannot serve it.
- **Listener address.** `microwave/microwave.toml` binds to `microwave:8000`,
  not `0.0.0.0:8000`. microwave-server builds the presigned `/bookshelf` URLs
  from `server.bind`, so binding to `0.0.0.0` would hand knife and the node
  URLs they cannot reach.
- **Why RSA.** Chef's ssh-agent mode requires an RSA key and asks the agent for
  an `rsa-sha2-256` signature. The seed generates a 3072-bit RSA key.
- **Key lifetime.** The key pair is reused across `up` runs because the
  workstation imports it only at container start. `docker compose down -v`
  removes the volumes and therefore the key, the user key on the server and the
  agent's identity together.
- **Node access.** The node runs `root` login with key authentication only;
  password authentication is disabled. Its authorized key comes from the
  `node-ssh` volume, so nothing is baked into the image.
- **No init system in the workstation.** The workstation entrypoint starts the
  agent, runs the prepare script and then `sleep infinity`. `seed` and
  `workstation` are the only containers that need no privileges; the node runs
  systemd as PID 1 with `privileged: true`, a shared cgroup mount and a TTY.
- **Teardown.** `docker compose down -v` removes the server data, the key pair
  and the agent state.

## Inspecting the server

```sh
curl -fsS http://127.0.0.1:18080/_status | jq .

docker compose exec workstation cat /shared/seed-summary.txt
```
