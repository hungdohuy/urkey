// urkey API Worker (docs/architecture/overview.md §8, api.md). Stores ciphertext only.
// Managed with the `cf` CLI. D1 migrations live in ./migrations and are applied with
// `cf d1 migrations apply` (package.json `migrate:local`).
import { bindings, defineConfig, triggers } from "cf/config";

/**
 * Fixed id for the local D1 simulation used by `cf dev`, Vitest and `migrate:local`.
 * It never reaches Cloudflare: `production` mode uses the id of the deployment (below).
 */
export const LOCAL_D1_ID = "00000000-0000-4000-8000-000000000001";

/**
 * The owner's deployment (origins, D1 id) comes from the environment: `scripts/deploy.sh` reads it from
 * the git-ignored `deploy.env`, because this repository is public. Without it a production build uses
 * placeholders that no real deployment can be reached at (dry runs, CI).
 */
const deployed = {
  api: process.env["URKEY_API_ORIGIN"] ?? "https://api.urkey.example",
  app: process.env["URKEY_APP_ORIGIN"] ?? "https://app.urkey.example",
  databaseId: process.env["URKEY_D1_ID"],
};

export default defineConfig(({ mode }) => {
  const production = mode === "production";
  return {
    worker: {
      name: "urkey-api",
      compatibilityDate: "2026-11-01",
      entrypoint: "src/index.ts",
      observability: {
        enabled: true,
      },
      // Only the custom domain: logins are signed for API_ORIGIN, so no second address may exist.
      ...(production ? { domains: [new URL(deployed.api).hostname], workersDev: false, previewUrls: false } : {}),
      triggers: [triggers.scheduled({ schedule: "17 4 * * *" })],
      env: {
        MIN_CLIENT_VERSION: bindings.text("0.0.0"),
        // ADR 0027 §4: production servers have no sign-up; users come from `urkey-admin` setup codes.
        // Only local development and tests allow open account creation.
        ACCOUNT_CREATION: bindings.text(production ? "setup_code" : "open"),
        // Local development and tests use the localhost values.
        API_ORIGIN: bindings.text(production ? deployed.api : "http://localhost:8787"),
        APP_ORIGIN: bindings.text(production ? deployed.app : "http://localhost:5173"),
        PRELOGIN_SECRET: bindings.secret(),
        DB: bindings.d1(production ? { name: "urkey", ...(deployed.databaseId ? { id: deployed.databaseId } : {}) } : { name: "urkey", id: LOCAL_D1_ID }),
      },
    },
  };
});
