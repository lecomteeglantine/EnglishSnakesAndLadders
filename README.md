# Snakes & Ladders — prototype 01

## Local demo
Open `index.html` next to `config.js`, choose Try local demo, add up to two further players, start. No Internet required. This is a shared-device demo, not cross-device play.

## Online pilot
1. Create a separate Supabase project; run `setup.sql` in its SQL Editor.
2. In `config.js`, enter the project URL and PUBLIC publishable key (or legacy anon key). Never use a secret/service-role key.
3. Create a new GitHub repository, upload `index.html`, `config.js`, `README.md`; enable GitHub Pages from the main branch root.
4. Open the published URL on different devices. Create an online room, share the 8-character room code, join and start (2–4 players). Refresh a tab to reconnect; closing a tab or clearing its session storage may lose that seat. No host migration in this prototype.

The prototype polls the authoritative database every 1.2 seconds; it does not yet use WebSocket Realtime. Each roll and movement is computed inside a locked server transaction; stale writes and out-of-turn actions are rejected. Animation runs locally after receiving the shared result; exact frame-level synchrony is not guaranteed. A 36-square board, six jumps, and twelve sample speaking prompts are included. A player reaches 36 even if the die overshoots; the speaking task must be completed before the win is confirmed. Self/peer validation is manual.

Before classroom rollout: test the live Supabase API and simultaneous devices, add rate limits and room cleanup, handle lost seats/host migration, and measure latency and capacity. Rooms expire from access after 24 hours of inactivity; automatic deletion is not configured. No real student names should be entered for the pilot.
