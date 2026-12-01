# TestFlight chat configuration

`kutana-chat-gateway` deploys from `index.production.ts`; the staging function uses `index.ts`. Supabase Auth validates session tokens before any request to CloudKit or the database. CloudKit uses an environment-scoped API token and a single-use native user token to look up that user’s proof. No administrative CloudKit key is required. Only the native app’s publishable Supabase key belongs in its bundle. No production message contents should be logged.
