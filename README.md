<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/corfedo-logo-dark.svg">
    <img src="docs/images/corfedo-logo-light.svg" alt="Corfedo" width="280">
  </picture>
</p>

<h1 align="center">Corfedo installation</h1>

<p align="center">
  <a href="https://github.com/corfedo/corfedo-install/actions/workflows/ci.yml"><img src="https://github.com/corfedo/corfedo-install/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue.svg" alt="License: Apache-2.0"></a>
  <a href="https://docs.corfedo.ai/operate/single-host/"><img src="https://img.shields.io/badge/docs-docs.corfedo.ai-783B56.svg" alt="Documentation"></a>
</p>

<p align="center"><strong>Install, update and operate self-hosted Corfedo on one Docker host or on Kubernetes.</strong></p>

[Corfedo](https://corfedo.ai) is a self-hosted code search and AI service. It indexes the repositories you choose
across your code hosts and answers searches and questions across them, for people and coding agents.
This repository holds what runs it on your own infrastructure:

- **One Docker host:** `install.sh` installs Corfedo with its PostgreSQL database and HTTPS as one Docker Compose
  installation, optionally with Keycloak as the bundled account service.
- **Kubernetes:** the Helm chart in [`charts/corfedo`](charts/corfedo) runs Corfedo on your cluster, optionally with
  a bundled Keycloak.

## Install

```sh
curl -fsSL https://get.corfedo.ai | sh
```

The install command needs the first Corfedo release, which is not published yet.

Check the [requirements](https://docs.corfedo.ai/operate/single-host/#requirements) first. When the installer finishes,
open the address it prints and enter the setup secret. There you create the workspace, set up sign-in and add
repositories. To install without questions, pass the answers as flags:

```sh
curl -fsSL https://get.corfedo.ai | sh -s install --host corfedo.example.com --tls acme \
  --acme-email ops@example.com --identity bundled --admin-email ada@example.com --yes
```

The installer keeps a copy of itself in the installation directory, `~/corfedo` by default. Use it to update, check
status, renew Corfedo's internal certificates, take and restore recovery sets, clean up and uninstall:

```sh
sh ~/corfedo/install.sh update
sh ~/corfedo/install.sh status
```

## Documentation

- [Single-host installation](https://docs.corfedo.ai/operate/single-host/) and
  [requirements](https://docs.corfedo.ai/operate/single-host/#requirements)
- [Kubernetes](https://docs.corfedo.ai/operate/kubernetes/)
- [Installer reference](https://docs.corfedo.ai/reference/installer/)
- [Operating an installation](docs/operator.md): updates, certificates, recovery sets, cleanup and uninstall

## Repository layout

- `install.sh` - the installer (POSIX `sh`).
- `bundle/` - the static files of a release: `compose.yaml`, `Caddyfile`, `keycloak/realm.json`, `bundle.json` (version,
  supported starting versions, migration steps) and `release.env` (component images).
- `charts/corfedo/` - the Helm chart for Kubernetes.
- `keycloak/` - the Corfedo Keycloak image for the bundled account service: its Dockerfile and the Corfedo login theme
  (Keycloakify).
- `scripts/package.sh` and `.github/workflows/release.yml` - release packaging and publishing;
  `scripts/check-configuration.py` checks the bundle's platform configuration keys against a platform image.

## Related repositories

- [corfedo-platform](https://github.com/corfedo/corfedo-platform) and
  [corfedo-search](https://github.com/corfedo/corfedo-search): the platform and the search engine this repository
  installs
- [corfedo-dotnet-sdk](https://github.com/corfedo/corfedo-dotnet-sdk), [corfedo-python-sdk](https://github.com/corfedo/corfedo-python-sdk)
  and [corfedo-typescript-sdk](https://github.com/corfedo/corfedo-typescript-sdk): clients for Corfedo's public API
  and integrations for AI frameworks

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the checks, and [AGENTS.md](AGENTS.md) for the layout and the installer's
rules.

## License

Apache-2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE). The installed component images keep their own licenses:
the Corfedo platform and engine are Fair Source (FSL-1.1-ALv2), and Keycloak, Caddy and PostgreSQL keep their upstream
licenses. Corfedo names, logos and brand assets are reserved.
