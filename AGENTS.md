# corfedo-install

The installer and release bundle of self-hosted Corfedo: `install.sh` installs, updates, renews certificates, reports
status, restores, cleans up and uninstalls a Docker Compose installation; `bundle/` holds the static files of a release.
Operator behavior is in `docs/operator.md`.

## Layout

- `install.sh` - one POSIX `sh` script (`dash` and `bash --posix` compatible). Answers come from `/dev/tty` or flags.
- `bundle/compose.yaml`, `bundle/Caddyfile`, `bundle/sites/`, `bundle/identity/`, `bundle/keycloak/realm.json` - static
  definitions; values come from the installation's `.env` and the release's `release.env` through environment
  placeholders. A choice selects a file by its `.env` value: `CORFEDO_IDENTITY_PROVIDER` selects Caddy's
  `sites/auth-<choice>.caddy` and the platform's `identity/<choice>.env`.
- `bundle/bundle.json` - release version, supported starting versions, the data volumes of a recovery set
  (`recoveryVolumes`) and the ordered, cumulative migration steps.
- `bundle/release.env` - the release's component images; tags are pinned to digests when a release is packaged.
- `keycloak/` - the Corfedo Keycloak image: `Dockerfile` (Keycloak with the theme jar, built for PostgreSQL) and the
  login theme of the bundled Keycloak (Keycloakify, React, Tailwind; login pages only). Preview pages with `npm run dev`
  (`/?page=login.ftl`); the theme follows the platform UI's visual design.
- `scripts/package.sh` - builds a release: the bundle archive with this commit's `install.sh` (installations keep it as
  their local installer), its SHA-256 file, the Helm chart package, and the `get.corfedo.ai` site serving the same
  `install.sh`. The bundle's version is the chart's `version` and `appVersion`, the release tag's and the suffix of the
  Corfedo Keycloak image's tag. It runs
  `scripts/check-configuration.py` against the pinned platform image first.
- `wrangler.jsonc` - the `get.corfedo.ai` site: a Cloudflare Worker named `corfedo-get` serving `dist/site` (static assets
  only). The release workflow deploys it for a release tag without a prerelease suffix.
- `scripts/check-configuration.py IMAGE` - runs the image's `describe-configuration` and fails when a platform service in
  `bundle/compose.yaml` sets a `CORFEDO_` key that is not under a section the image declares for the service's
  `serve --profile` or, for `platform-setup`, for the operator commands. Each offender is reported as
  `SERVICE: KEY is not under a section declared for profile NAME; nearest: SECTION`.
- `charts/corfedo/` - the Helm chart for Kubernetes: a Deployment,
  ServiceAccount, Service and NetworkPolicy per platform profile, the setup Job (`migrate`, `artifact-storage configure`,
  `serving-policy configure`; a pre-upgrade hook on upgrades; `migrate --rolling` unless `setup.update` is `Stopped`
  for a stopped update, and a `podFailurePolicy` fails the Job at once when `migrate` refuses, exit code 3, or rejects its
  arguments, exit code 2), the toolbox
  (`toolbox.enabled`: a waiting pod of the platform image with the deployment login, in which the operator commands run
  with `kubectl exec`), the Ingress, and
  a StatefulSet per pool of search nodes and of indexers (`search.pools`, `indexer.pools`), each kind with its
  NetworkPolicy. `files/roles.yaml` lists what each
  profile's process is given; `values.yaml` references existing Secrets, and the `installation-secrets` hook Job
  (`templates/installation-secrets.yaml`, `installation-secrets generate --kubernetes-secrets`) creates the keys, OAuth
  and setup Secrets whose name is left empty when they are missing. A profile's workload
  certificate is a cert-manager `Certificate`, an engine pod takes its own from cert-manager's CSI driver, and
  `templates/_workload.tpl` lists the three families of certificates with their requesters, for which the chart renders
  the approval policies (`CertificateRequestPolicy`, the chart's only objects outside the namespace) and their bindings.
  An engine pod's `CORFEDO_` variables are the engine's own (the engine's runtime configuration): the engine refuses
  a variable its role does not read, so `templates/_engine.tpl` sets each role only its own. Check with `helm lint` and
  `helm template` (also with `--is-upgrade`) for each `ci/*-values.yaml`, and pipe the render to
  `scripts/check-configuration.py --description FILE --manifest -`, which checks each profile's container, each
  command of the setup Job and the toolbox's container (against the sections of every operator command) and leaves the
  engine containers out. The chart's Keycloak (`keycloak.enabled`) is the
  bundle's: `files/keycloak` and `files/bundle.json` are links to `bundle/keycloak` and `bundle/bundle.json`, so the
  pod imports the bundle's realm and its second container (`files/keycloak-setup.sh`, `kcadm.sh` over the pod's loopback
  address as the deployment migration client) applies the bundle's `keycloak.migration` steps at every start of the pod,
  which is ready afterwards. Helm follows the links, and a packaged chart holds the files.
- `.github/workflows/release.yml` - on a `vX.Y.Z` tag, publishes the Corfedo Keycloak image (tag
  `<Keycloak version>-<release version>`, which `scripts/package.sh` checks against `keycloak/Dockerfile` and
  `bundle/bundle.json`; a rerun keeps a published tag), packages, pushes the chart to `oci://ghcr.io/corfedo/charts`,
  publishes the GitHub release and deploys the site (prerelease tags skip the site).

## Rules

- Never render or template Compose, Caddy or Keycloak definitions. A choice is a value in `.env` or a Compose profile.
- Each command runs in the installer of the release it operates on:
  release-specific logic runs only against its own release. The entry role, stopping and snapshotting the installed
  release and unpacking a recovery set read another release's state only through the contract between releases,
  which stays compatible after the first public release:
  - the entry command line: the command, `--dir`, `--version`, `--bundle`, `CORFEDO_DIR`, `CORFEDO_INSTALLER_RELEASE`
    and the `converge` command;
  - the bundle's `install.sh` and `bundle.json` with `version` and `supportedStartingVersions`, and the release assets
    `corfedo-bundle.tar.gz` and `corfedo-bundle.tar.gz.sha256`;
  - the layout: `VERSION`, `UPDATING` (`PREVIOUS`, `TARGET`, `RECOVERY_SET`), `.env` with `CORFEDO_INSTANCE` and
    `CORFEDO_DATA_GENERATION`, `releases/<version>/`, `generated/`, `compose.override.yaml`, `backups/<set>/` with
    `installation.tar.gz` and one `<volume>.tar.gz` per data volume, and the volume names
    `corfedo-<instance>-<volume>-<generation>`;
  - what the target reads to stop the installation and take its set: the Compose project name `corfedo-<instance>`,
    `recoveryVolumes` in the installed release's `bundle.json` and `CORFEDO_POSTGRES_IMAGE` in its `release.env`.
  `restore` takes any set without a starting-version check, so the recovery set format stays readable for every set an
  operator keeps.
- Every step is repeatable; an interrupted install or update continues where it stopped. A new kind of migration step
  gets one implementation in `install.sh` and is declared as data in `bundle.json`.
- The installer never creates workspaces, sign-in connections or sources; `/setup` does.
- Corfedo product code never calls the Keycloak administration API; realm migrations run here through `kcadm.sh` with the
  deployment migration client.
- The installer deletes nothing on its own: `cleanup --remove` removes one listed item after confirmation, and uninstall
  keeps data, configuration and recovery sets. It never changes system trust stores; it prints the commands.
- Keep the installer free of dependencies beyond `docker` (Compose v2), `openssl`, `curl` and POSIX tools.

## Checks

- `dash -n install.sh` and `bash -n install.sh`.
- `scripts/package.sh DIR` for packaging changes; it reads registries to resolve digests and runs the pinned platform
  image's `describe-configuration`. For bundle changes ahead of a platform release, run
  `scripts/check-configuration.py IMAGE` with a locally built platform image.
- End to end on a Linux Docker host with locally built images under experiment-only names, an isolated `--instance`,
  port and network. Report results in the pull request or conversation, not in files in this repository.

## Licensing

This repository is Apache-2.0 (`LICENSE`, `NOTICE`). The component images it installs keep their own licenses: the
Corfedo platform and engine are Fair Source (FSL-1.1-ALv2); Keycloak, Caddy and PostgreSQL keep their upstream licenses.
Corfedo names, logos and brand assets are reserved and not covered by the Apache license.
