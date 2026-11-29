# Contributing

[AGENTS.md](AGENTS.md) describes the layout and the rules the installer follows. Run these checks before opening a pull
request:

```sh
dash -n install.sh
bash -n install.sh
for values in charts/corfedo/ci/*-values.yaml; do
  helm lint charts/corfedo -f "$values"
  helm template corfedo charts/corfedo -f "$values" > /dev/null
  helm template corfedo charts/corfedo -f "$values" --is-upgrade > /dev/null
done
(cd keycloak && npm ci && npm run build)
```

Changes to the bundle's platform configuration are checked with `scripts/check-configuration.py IMAGE` against a
platform image. Installer changes are tested end to end on a Linux Docker host with an isolated `--instance`, port and
network.

The release version is `version` in `bundle/bundle.json`. A `vX.Y.Z` tag publishes the release.

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) as described in the
[organization contributing guide](https://github.com/corfedo/.github/blob/main/CONTRIBUTING.md#commit-messages).
Pull requests and security reports follow the same guide.

Contributions are licensed under Apache-2.0, the license of this repository. No contributor license agreement is
required.
