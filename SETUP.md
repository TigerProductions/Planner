# Planner setup

1. Create a Supabase project (or use existing).
2. Paste the project URL and anon key into SUPABASE_URL and SUPABASE_ANON_KEY at the top of index.html.
3. Run the SQL in supabase/migrations/20261231093000_planner.sql on the project.
4. Enable anonymous sign-ins under Authentication settings.
5. Add the planner schema under Data API, then Exposed schemas.
6. Enable Realtime on the planner tables (groups, members, busy_slots, options, votes, events).
7. After editing index.html, update the sha256 hashes in the _headers file to match the new file content.
8. Commit and push to main.

The service key must never be used in client code.
