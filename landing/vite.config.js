import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { host: true },
  // Built into backend/src/landing (served at "/" by app.js), deliberately outside
  // src/public so a frontend build, which empties that folder, can't delete it.
  // assetsDir differs from the SPA's "assets" so the bundles can't collide.
  build: { outDir: '../backend/src/landing', emptyOutDir: true, assetsDir: 'landing-assets' },
})
