import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
import { keycloakify } from 'keycloakify/vite-plugin';

export default defineConfig({
  plugins: [
    react(),
    tailwindcss(),
    keycloakify({
      themeName: 'corfedo',
      accountThemeImplementation: 'none',
      // The bundled account service is Keycloak 26.
      keycloakVersionTargets: { '22-to-25': false, 'all-other-versions': 'corfedo-keycloak-theme.jar' },
    }),
  ],
});
