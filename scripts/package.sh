#!/bin/sh
# Builds a release into OUTPUT_DIRECTORY: corfedo-bundle.tar.gz (bundle/ with this commit's install.sh and the component
# images pinned by digest), its SHA-256 file, the Helm chart package corfedo-<version>.tgz, and site/ for get.corfedo.ai,
# which serves the same install.sh. It fails when a platform service in bundle/compose.yaml sets a CORFEDO_ key that the
# pinned platform image does not declare for it. The chart's version and appVersion are the bundle's version, the Corfedo
# Keycloak image's tag is <Keycloak version of keycloak/Dockerfile>-<that version>, and RELEASE_TAG, when set, names it.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:?Usage: scripts/package.sh OUTPUT_DIRECTORY}
[ ! -e "$out" ] || { echo "$out exists." >&2; exit 1; }
version=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$root/bundle/bundle.json")
[ -n "$version" ] || { echo 'bundle/bundle.json has no version.' >&2; exit 1; }
[ -z "${RELEASE_TAG:-}" ] || [ "$RELEASE_TAG" = "v$version" ] || { echo "Tag $RELEASE_TAG does not match version $version." >&2; exit 1; }
for field in version appVersion; do
    chart=$(sed -n "s/^$field: *//p" "$root/charts/corfedo/Chart.yaml")
    [ "$chart" = "$version" ] || { echo "The chart's $field is $chart, not $version." >&2; exit 1; }
done
# The Corfedo Keycloak image is tagged with the Keycloak version of keycloak/Dockerfile and the release version.
keycloak=$(sed -n 's|^FROM quay.io/keycloak/keycloak:\([^@ ]*\).*|\1|p' "$root/keycloak/Dockerfile")
keycloak_image=$(sed -n 's/^CORFEDO_KEYCLOAK_IMAGE=//p' "$root/bundle/release.env")
[ -n "$keycloak" ] && [ "${keycloak_image##*:}" = "$keycloak-$version" ] \
    || { echo "CORFEDO_KEYCLOAK_IMAGE is $keycloak_image; its tag must be $keycloak-$version." >&2; exit 1; }

mkdir -p "$out"
stage=$out/bundle
cp -R "$root/bundle" "$stage"
cp "$root/install.sh" "$stage/install.sh"
# Images without a digest are pinned to the digest their tag names now (the multi-architecture index).
while IFS= read -r line; do
    case "$line" in
        CORFEDO_*_IMAGE=*@sha256:*) printf '%s\n' "$line" ;;
        CORFEDO_*_IMAGE=*)
            digest=$(docker buildx imagetools inspect "${line#*=}" --format '{{json .Manifest}}' \
                | python3 -c 'import json, sys; print(json.load(sys.stdin)["digest"])')
            printf '%s@%s\n' "$line" "$digest" ;;
        *) printf '%s\n' "$line" ;;
    esac
done < "$root/bundle/release.env" > "$stage/release.env"
# The platform services' configuration keys are checked against the pinned platform image.
platform_image=$(sed -n 's/^CORFEDO_PLATFORM_IMAGE=//p' "$stage/release.env")
python3 "$root/scripts/check-configuration.py" "$platform_image"

tar -czf "$out/corfedo-bundle.tar.gz" -C "$stage" .
if command -v sha256sum >/dev/null 2>&1; then (cd "$out" && sha256sum corfedo-bundle.tar.gz > corfedo-bundle.tar.gz.sha256)
else (cd "$out" && shasum -a 256 corfedo-bundle.tar.gz > corfedo-bundle.tar.gz.sha256); fi
# The chart package holds the files its links in charts/corfedo/files point to.
helm package "$root/charts/corfedo" --destination "$out" >/dev/null

# get.corfedo.ai answers / with the installer as plain text.
mkdir "$out/site"
cp "$root/install.sh" "$out/site/install.sh"
printf '/ /install.sh 200\n' > "$out/site/_redirects"
printf '/*\n  Content-Type: text/plain; charset=utf-8\n  Cache-Control: no-cache\n' > "$out/site/_headers"
echo "Corfedo installation $version: $out/corfedo-bundle.tar.gz"
