# Operating a Corfedo installation

`install.sh` installs and operates a self-hosted Corfedo on one Docker host. It prepares and starts the installation;
the workspace, sign-in and sources are set up in the browser at `/setup`.

## Requirements

- Linux (`amd64` or `arm64`) for production; macOS with Docker Desktop for evaluation. Windows and WSL 2 are not
  supported.
- Docker Engine with Compose v2, `openssl`, `curl` and POSIX tools; a user that may run `docker`.
- 8 GiB of memory, 2 CPUs and 40 GiB of free disk are recommended; the installer warns below them, reading the
  container's limits when it runs inside one, and stops below 10 GiB of free disk. The databases alone take about 2 GiB
  per data generation, mostly the vulnerability advisory data the platform keeps.
- The search node may use half of that memory, at least 1 GiB, and holds the indexed repositories that fit it and its
  16 GiB disk. Install, `update` and `renew-certificates` set it from the memory Docker reports, and the node restarts
  when the value changed.

## Install

```sh
curl -fsSL https://get.corfedo.ai | sh
```

The installer asks for the installation directory (default `~/corfedo`), the host name, the certificates, the HTTPS
port and the sign-in choice. Every answer is also a flag (`install.sh --help`); `--yes` takes the flags and defaults
without asking:

```sh
sh install.sh install --host corfedo.example.com --tls acme --acme-email ops@example.com \
  --identity bundled --admin-email ada@example.com --yes
```

| Choice | Flags | Certificates |
| --- | --- | --- |
| This machine | `--host corfedo.localhost` (default) | Caddy's local CA; trust it as described under [Trust](#trust) |
| Public domain | `--tls acme --acme-email EMAIL` | Let's Encrypt; DNS for the host and `auth.{host}` points at the machine, ports 80 and 443 are reachable |
| Internal domain | `--tls files --certificate FILE --key FILE [--ca FILE]` | Your certificate covering the host and `auth.{host}`; `--ca` names its private CA |

`--ca FILE` takes one or more PEM certificates of private CAs that Corfedo trusts in addition to public ones: the CA of
`--certificate`, and the CA of your OIDC provider when it has a private certificate. The installer keeps them in
`generated/tls/ca.crt`; to change them later, edit that file and run `update` for the installed release.

Sign-in is either the bundled account service (`--identity bundled`, Keycloak on `auth.{host}`) or your organization's
OIDC provider (`--identity own`). With the bundled service the installer creates the first account (`--admin-email`)
and prints its temporary password once; it is replaced at the first sign-in. That account becomes Corfedo's
administrator in `/setup` and can create further accounts in the account service's administration console
(`https://auth.{host}/admin/corfedo/console/`). Its sign-in pages use the Corfedo login theme; the administration and
account consoles keep Keycloak's own look.

With your own provider, `/setup` shows the callback address to register for Corfedo as a confidential web client and
tests a sign-in before it is saved. The platform must reach the provider's issuer address from its container.

When it finishes, the installer prints the address, the setup secret and the next step. An interrupted install
continues where it stopped when run again, with the answers it stored in `.env`.

The answer flags (`--host` to `--instance` in `install.sh --help`) apply only to a new installation. Every other
command, `update` and `install` of an existing installation included, refuses them and names where the installation
keeps the setting: `.env`, `generated/tls/site.crt` and `site.key`, or `generated/tls/ca.crt`. Likewise every command
refuses an option it does not read; `install.sh --help` names the commands of each.

## Files

| Path | Contents |
| --- | --- |
| `.env` | Your answers, generated database passwords, `COMPOSE_PROFILES` and the data generation. Edit values here; the installer changes it only through a release's declared steps. |
| `VERSION` | The active release |
| `releases/<version>/` | The release's `install.sh`, `compose.yaml`, `Caddyfile`, `keycloak/realm.json`, `bundle.json` and `release.env` (images). Never edited. |
| `generated/` | Workload CA and certificates, the platform's trust file, signing and encryption keys, the setup secret, engine node configuration, the account service's client secrets |
| `compose.override.yaml` | Your local Compose changes; used when present, never written by the installer |
| `backups/` | Recovery sets taken by updates and by `backup` |
| `UPDATING` | Present while an update runs: the previous release, the target and the update's recovery set |
| `install.sh` | The installer of the active release. Each command runs the installer of the release it operates on: install and update the downloaded release's, the other commands `releases/<VERSION>/install.sh`. |

The data lives in Docker volumes named `corfedo-<instance>-<name>-<generation>`.

The indexer keeps a shallow copy of each repository it builds on its volume, so later builds fetch only what changed. The
copies take at most 10 GiB, are evicted while less than 5 GiB of the disk is free, and are dropped 30 days after their
last build or when the repository is deleted. Recovery sets leave them out; the next build fetches again.

`sh install.sh compose ARGS...` runs Docker Compose for the installation, for example `compose logs -f platform` or
`compose ps`.

## Status

```sh
sh ~/corfedo/install.sh status
```

Shows the release, address, data generation, the expiry of the workload CA and certificates, the services, engine node
readiness, artifact storage (budget, charged and free space, warnings) and whether the installation is ready: the
platform and engine nodes healthy, the address answering through Caddy, and with the bundled account service its issuer
discovery and the Corfedo client. A service that stops being ready shows as not ready within about 30 seconds.

## Update

```sh
sh ~/corfedo/install.sh update [--version VERSION]
```

The same command works through `curl -fsSL https://get.corfedo.ai | sh -s update`. Either way the installer downloads
and verifies the release and continues with that release's installer. Updates run in a maintenance window:

1. A release updates from every release of its own minor version and from the last release of the previous minor
   version: 0.3.2 updates from 0.3.0, 0.3.1 and the last 0.2 release. It refuses any other installed release before
   anything stops and names the releases it updates from. Update through one of them first with `--version`.
2. It pulls its images while Corfedo keeps running.
3. It stops every service and takes a recovery set in `backups/`.
4. It activates the release, applies its declared steps (configuration changes in `.env`, the database migration,
   account service migrations), renews workload certificates that expire within 90 days, and starts it.
5. If the release does not become ready, it restores the recovery set and starts the previous release with that
   release's installer.

An update that was interrupted (Ctrl-C, a lost connection, a reboot) continues when you run `update` again for the same
release. `status` names it until then. If it still fails, the installer restores the recovery set it took before the
interruption.

Running `update` for the installed release applies its configuration again; use it after changing `.env` or files in
`generated/`. With `--tls files`, it also makes Caddy read `generated/tls/site.crt` and `site.key` again, and stops if
the key does not match the certificate; Caddy then keeps serving the previous certificate.

## Audit log retention

The platform keeps its audit log, with the network address and browser of each sign-in and change, until you set a
limit. To keep 30 days, set `CORFEDO_AUDIT_RETENTION=30.00:00:00` in `.env` (`days.hh:mm:ss`, at least one day) and run
`update` for the installed release. Within an hour, older entries are deleted, and the address and browser stored with
older Corfedo AI answers are cleared; the answers stay. Administrators see the limit in **Settings › Privacy**.

## Database connections and memory

PostgreSQL accepts 120 connections. The platform opens at most 80 (`Database:MaxConnections`) and logs its split at
startup in a line starting with `Database connections:`. The bundled Keycloak opens at
most 20. The rest covers PostgreSQL's reserved connections, the deployment commands and administration. If you raise
the platform's limit (`CORFEDO_Database__MaxConnections`) in `compose.override.yaml`, raise
`CORFEDO_POSTGRES_MAX_CONNECTIONS` in `.env` by the same amount.

PostgreSQL keeps 512 MB of shared buffers. On a host with much more memory and many repositories, raise
`CORFEDO_POSTGRES_SHARED_BUFFERS` in `.env` (for example `2GB`). Run `update` for the installed release after changing
either value; it stops Corfedo, restarts PostgreSQL with the new value and starts Corfedo again.

## Workload certificates

Platform and engine nodes authenticate each other over mutual TLS with certificates of a workload CA in
`generated/workload/` (CA ten years, certificates one year). Each certificate's URI name is its workload identity: the
platform's `spiffe://corfedo.local/profile/combined` names the profile it serves, and the indexer's and search node's
`spiffe://corfedo.local/engine/indexer/<instance>-indexer` and `spiffe://corfedo.local/engine/search/<instance>-search`
name the nodes. A node is admitted when it first registers with its certificate. The platform and the nodes reread
their certificates and the CA every 60 seconds. The certificates are not renewed automatically between updates; `update`
also reissues a certificate without its URI name. `status` shows their expiry, and the platform and engine nodes log
`certificate_expiry` warnings within 30 days and fail readiness once a certificate has expired.

```sh
sh ~/corfedo/install.sh renew-certificates
```

reissues the three certificates, restarts the platform and the engine nodes together and checks readiness. It needs no
network access and also recovers an installation whose certificates have already expired.

To replace the workload CA before it expires, move `generated/workload` aside, then run `update` for the installed
release (it creates a new CA and certificates and rebuilds the trust file) and `renew-certificates`.

## Trust

With Caddy's local CA, every client of the two addresses needs to trust `generated/caddy-root.crt`:

- **Linux host and its browsers:** `sudo cp generated/caddy-root.crt /usr/local/share/ca-certificates/corfedo-local.crt && sudo update-ca-certificates`.
- **macOS:** `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain generated/caddy-root.crt`.
- **Firefox** keeps its own store: Settings › Privacy & Security › Certificates › View Certificates › Import.
- **The platform's containers** trust it already through `generated/trust.crt`.
- **CLI, SDKs and MCP clients** use their runtime's trust: the system store for .NET and Go on Linux, `NODE_EXTRA_CA_CERTS`
  for Node.js, `SSL_CERT_FILE` or `REQUESTS_CA_BUNDLE` for Python. These client settings are not yet covered by the
  installer's tests.

The installer prints these commands and never changes trust stores itself. Without trust, browsers warn and clients
cannot connect.

## Your own reverse proxy

To serve the workspace address and `auth.{host}` from a proxy you run on the Docker host instead of Caddy:

1. In `.env`, set `COMPOSE_PROFILES=keycloak` (empty with your own OIDC provider) and `CORFEDO_PROXY_ADDRESS` to the
   address the platform sees the proxy connect from. For a proxy on the Docker host that is the gateway of the
   installation's network:
   `docker network inspect corfedo-<instance> --format '{{range .IPAM.Config}}{{.Gateway}}{{end}}'`.
2. Publish the platform and Keycloak to the host in `compose.override.yaml`:

   ```yaml
   services:
     platform:
       ports: ["127.0.0.1:8081:8081"]   # HTTPS with the workload certificate (name "platform")
       extra_hosts: ["auth.corfedo.example.com:host-gateway"]
     keycloak:
       ports: ["127.0.0.1:8080:8080"]   # plain HTTP; the proxy sets X-Forwarded-* headers
       extra_hosts: ["auth.corfedo.example.com:host-gateway"]
     platform-setup:
       extra_hosts: ["auth.corfedo.example.com:host-gateway"]
   ```

   The platform reaches `auth.{host}` through your proxy at `host-gateway` (the Docker bridge address, usually
   `172.17.0.1`), so the proxy also listens there, not only on `127.0.0.1`. The `extra_hosts` lines are not needed with
   your own OIDC provider.
3. When your proxy's certificate comes from a private CA, put that CA in `generated/tls/ca.crt` so the platform trusts it.
4. Run `update` for the installed release. It stops and removes Caddy, recreates the platform when its trust changed
   and starts the rest.

The proxy forwards the `Host` header with the port, `X-Forwarded-For` and `X-Forwarded-Proto: https`, connects to the
platform with TLS, verifies its certificate against `generated/workload/ca.crt` under the name `platform`, and does not
buffer responses (answers stream). An nginx example:

```nginx
server {
    listen 127.0.0.1:443 ssl;
    listen 172.17.0.1:443 ssl;
    server_name corfedo.example.com;
    ssl_certificate /etc/nginx/corfedo/site.crt;
    ssl_certificate_key /etc/nginx/corfedo/site.key;
    location / {
        proxy_pass https://127.0.0.1:8081;
        proxy_ssl_trusted_certificate /opt/corfedo/generated/workload/ca.crt;
        proxy_ssl_verify on;
        proxy_ssl_name platform;
        proxy_ssl_server_name on;
        proxy_http_version 1.1;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_buffering off;
    }
}
server {
    listen 127.0.0.1:443 ssl;
    listen 172.17.0.1:443 ssl;
    server_name auth.corfedo.example.com;
    ssl_certificate /etc/nginx/corfedo/site.crt;
    ssl_certificate_key /etc/nginx/corfedo/site.key;
    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Port $server_port;
        proxy_buffer_size 16k;
        proxy_buffers 8 16k;
    }
}
```

`status` checks the platform, the engine nodes and the account service's client, not the addresses served by your proxy.

## Client addresses

The platform takes a request's client address from `X-Forwarded-For` only when the request comes from
`CORFEDO_PROXY_ADDRESS` (the platform's `Hosting:TrustedProxies`), and then uses the last address in the header. Caddy
has that address and replaces any `X-Forwarded-For` a client sends with the address that connected to it. Your own
proxy appends the address it sees, as `$proxy_add_x_forwarded_for` does in the example above.

Workspace network lists and recorded network addresses use this client address. When the platform sees a proxy's
address instead, every request appears to come from that proxy, and a workspace network list admits everyone or no
one. This happens when `CORFEDO_PROXY_ADDRESS` is not the address your proxy connects from, or when a load balancer or
NAT in front of Caddy or your proxy hides the client's address. **Settings › Network access** shows the address
Corfedo sees for your browser. Check it before a workspace administrator limits networks.

## Recovery

A recovery set holds the installation directory (without `backups/`) and the data volumes the installed release lists
(PostgreSQL for Corfedo and Keycloak, shared storage and Caddy), taken while every service is stopped. Engine caches are rebuilt.
Each update to another release takes one, and

```sh
sh ~/corfedo/install.sh backup
```

takes one of the running installation: it stops every service, writes the set and starts Corfedo again, also when an
archive fails. A set is written under `<name>.partial` and renamed when complete; `restore` refuses a `.partial`
directory and `cleanup` lists it for removal. `backup` refuses to run while an update is unfinished.

```sh
sh ~/corfedo/install.sh restore SET
```

restores a set from `backups/` into a new data generation, the next number no volume of the installation uses. The
restored release starts with its own installer, which the recovery set contains. The current directory is kept as
`<dir>.previous-<time>`, and its volumes stay. Restoring an older set loses every change made since it was taken, in
Corfedo and in the account service alike.

## Sign-in recovery

When sign-in breaks at the identity provider and no administrator can sign in, issue a recovery link on the Docker host:

```sh
sh ~/corfedo/install.sh recover-sign-in
```

It prints a single-use link, valid for 30 minutes, that opens `/setup` to repair the sign-in connections and appoint an
administrator. The audit log records the link's issue.

## Network lockout

A workspace administrator limits where the workspace can be used from in **Settings › Network access**. Corfedo
refuses a list that leaves out the saving administrator's own address, but a network change can still lock every
administrator out. Clear the list on the Docker host:

```sh
sh ~/corfedo/install.sh clear-network-list
```

It prints the removed list. The workspace can then be used from any network, and its audit log records the change as an
operator command.

## Cleanup

```sh
sh ~/corfedo/install.sh cleanup
sh ~/corfedo/install.sh cleanup --remove volume:corfedo-corfedo-postgres-1
```

lists earlier data generations, replaced installation directories, inactive releases and recovery sets, and removes
one listed item after you confirm it in a terminal. While an update is unfinished, its recovery set is not listed: the
update continues from it and rolls back to it.

## Uninstall

```sh
sh ~/corfedo/install.sh uninstall
```

stops Corfedo and removes its containers and network. Data volumes, the installation directory and recovery sets stay;
the command lists them. Deleting them is a separate, permanent step: `docker volume rm NAME` for each volume and
removing the directory.
