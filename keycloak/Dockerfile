# The bundled account service: Keycloak with the Corfedo login theme, built for PostgreSQL so that `start --optimized`
# skips the build step. Node and Maven only build the theme, once on the build platform (the jar is the same for every
# architecture); the final image is Keycloak plus the theme jar.
# Build from this directory: docker build -t corfedo-keycloak .
FROM --platform=$BUILDPLATFORM maven:3.9.16-eclipse-temurin-21@sha256:99e61abcff91a9b1333463bd8451fb18495d6eba9250ac66a338b518f8278320 AS maven
FROM --platform=$BUILDPLATFORM node:26.10.0-trixie-slim@sha256:930557a230abacbc3f4fd9b8648abf8f4bee1e17cb72195dcdfb2f709bc85b33 AS theme
COPY --from=maven /opt/java/openjdk /opt/java/openjdk
COPY --from=maven /usr/share/maven /usr/share/maven
ENV JAVA_HOME=/opt/java/openjdk PATH=/opt/java/openjdk/bin:/usr/share/maven/bin:$PATH
WORKDIR /theme
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
RUN npm run build-theme
# The license texts of the packages compiled into the theme: its runtime dependencies and Tailwind CSS, whose base styles
# are part of the stylesheet.
RUN { npm ls --omit=dev --all --parseable | tail -n +2; echo "$PWD/node_modules/tailwindcss"; } | sort -u | while read -r d; do \
      f=$(ls "$d" | grep -i -m1 '^licen[cs]e') || { echo "No license file in $d" >&2; exit 1; }; \
      node -p "const p = require('$d/package.json'); '== ' + p.name + ' ' + p.version + ' (' + p.license + ')\\n'"; \
      cat "$d/$f"; echo; \
    done > THIRD-PARTY-LICENSES.txt

FROM quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43
COPY --from=theme /theme/dist_keycloak/corfedo-keycloak-theme.jar /opt/keycloak/providers/
COPY --from=theme /theme/THIRD-PARTY-LICENSES.txt /licenses/corfedo-keycloak-theme.txt
RUN /opt/keycloak/bin/kc.sh build --db=postgres
