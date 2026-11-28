import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: true,
    // "/" is the marketing landing page, served by the backend (src/landing).
    // Proxy it so the dev server matches production instead of redirecting to /login.
    proxy: {
      '^/$': 'http://127.0.0.1:5000',
      '/landing-assets': 'http://127.0.0.1:5000',
    },
  },
  build: {
    outDir: '../backend/src/public',  // build SPA into the backend web root (served by express.static)
    emptyOutDir: true,
  },
})
