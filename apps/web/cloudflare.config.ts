// urkey web app: an assets-only Worker on its own hostname, separate from the API (R-SEC-13,
// ADR 0002). Security headers come from the generated `_headers` file (vite.config.ts).
import { defineConfig } from "cf/config";

// Set by scripts/deploy.sh from the git-ignored deploy.env; a placeholder for dry runs and CI.
const appOrigin = process.env["URKEY_APP_ORIGIN"] ?? "https://app.urkey.example";

export default defineConfig({
  worker: {
    name: "urkey-app",
    domains: [new URL(appOrigin).hostname],
    workersDev: false,
    previewUrls: false,
    compatibilityDate: "2026-11-01",
    assets: {
      // The app has one page and no paths of its own. A missing file must be a 404, never the page: during
      // a deployment old and new files are mixed for a few seconds.
      notFoundHandling: "none",
      htmlHandling: "auto-trailing-slash",
    },
  },
});
