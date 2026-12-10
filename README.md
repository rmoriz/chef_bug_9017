# Chef ssh_agent_signing repro (chef/chef#9017)

Reproduces the `knife bootstrap` failure with `ssh_agent_signing` against
microwave-server.

| Service | What it is |
| --- | --- |
| `chef-server` | `ghcr.io/rmoriz/microwave-server:0.9`, API on `127.0.0.1:18080` |
| `seed` | one-shot: org, `workstation` user, RSA key pair, knife config |
| `workstation` | Cinc Workstation; ssh-agent holds the key, knife signs with it |
| `node` | plain Debian trixie + sshd, no Chef client; you bootstrap it |

One key pair: the agent signs Chef requests, and the node allows root SSH with
the same key.

## Assumptions

- `ssh_agent_signing` is currently mainly used by workstation/knife users; this
  stack exercises that path.
- Using `ssh_agent_signing` on the node is out of scope. The node converges
  with the client key that `knife bootstrap` generates for it.

## Start

```sh
docker compose up -d --build
docker compose logs -f seed
```

The server image is pulled. The other images build locally; Cinc Workstation
26.4.0 comes from the cinc-mirror installer.

## Check signing

```sh
docker compose exec -it workstation bash
ssh-add -l
knife node list
ls /root/work
```

`knife node list` is empty until you bootstrap. The shell starts in
`/root/work`; knife is preconfigured.

## Bootstrap (reproduces the bug)

```sh
bootstrap-node
```

That runs `knife bootstrap node --node-name node -U root
--ssh-identity-file /root/work/.chef/workstation.key --bootstrap-url
https://cinc-mirror.github.io/install.sh --yes`. Extra arguments are passed
through, for example `bootstrap-node -VV`. Override the install script with
`CINC_INSTALL_URL`.

On Cinc Workstation 26.4.0 it fails:

```
Creating new client for node
Creating new node for node
ERROR: Mixlib::Authentication::AuthenticationError: Unable to sign request with ssh-agent. Make sure your key is loaded with ssh-add: Net::SSH::Authentication::AgentError agent could not sign data with requested identity)
```

Cause: knife creates a client key for the node but keeps `ssh_agent_signing`
on, so it asks the agent to sign with a key the agent does not hold. Same
failure as [chef/chef#9017](https://github.com/chef/chef/issues/9017). Add `-VV`
for the full trace.

## Apply the fix

- Issue: [chef/chef#9017](https://github.com/chef/chef/issues/9017)
- PR: [chef/chef#16585](https://github.com/chef/chef/pull/16585)
- Patch: <https://github.com/chef/chef/pull/16585.patch>

Inside the workstation:

```sh
apply-chef-patch
```

What the command does:

1. downloads the PR's `.patch` URL with `curl` to
   `/root/work/chef-pr-<PR>.patch`;
2. locates the installed Chef gem with the embedded Ruby (`gem_dir`);
3. runs `git apply -p1 --exclude='spec/*'` in that directory, so the source
   change is applied in place and the spec hunks are skipped (the omnibus
   package ships no test suite).

`apply-chef-patch` and `bootstrap-node` live in `/root/work` and are also on
`PATH`. The patch is only applied to this container's gem; recreating the
workstation restores the unpatched package. A second run reports
`chef/chef#16585 is already applied`. Pass a number to apply another PR:
`apply-chef-patch 16600`.

Rerun the bootstrap:

```sh
bootstrap-node
knife node list          # node
ssh node ls /etc/cinc
```

The seed records the node's SSH host key, so `ssh node …` verifies without a
prompt.

## Retry after a failed bootstrap

```sh
docker compose up -d seed
docker compose exec -it workstation bash
knife client list        # only e2e-validator
```

## Reset

```sh
docker compose down -v
```

Removes server data, key pair and agent identity.

## Config

| Variable | Default |
| --- | --- |
| `CHEF_SERVER_IMAGE` | `ghcr.io/rmoriz/microwave-server:0.9` |
| `CHEF_SERVER_PORT` | `18080` |
| `CHEF_ORG` | `e2e` |
| `CHEF_USER` | `workstation` |
| `CHEF_USER_PASSWORD` | `workstation-password` |
| `CHEF_USER_EMAIL` | `<CHEF_USER>@example.com` |
| `WORKSTATION_IMAGE` | `chef-workstation:e2e` |
| `NODE_NAME` | `node` |
| `DEBIAN_IMAGE` | `debian:trixie` |

## Notes

- **Every `docker compose up` re-runs the seed**, which deletes the `node`
  node/client objects.
- Server binds `chef-server:8000`; presigned `/bookshelf` URLs depend on it.
- Agent signing needs RSA (3072-bit, `rsa-sha2-256`).
- The key pair persists across runs; the agent imports it at container start.
- Node root login is key-only; password auth is disabled.
- `seed` and `workstation` install Cinc Workstation, and `bootstrap-node`
  installs Cinc Client on the node, through
  `https://cinc-mirror.github.io/install.sh`. The script still resolves the
  version metadata from omnitruck; the package bytes come from
  `ghcr.io/rmoriz/cinc-mirror`, with the upstream URL as fallback.
