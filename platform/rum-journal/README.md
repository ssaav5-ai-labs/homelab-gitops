# rum-journal

Tasting journal for the 24 Days of Rum (Green Edition) advent calendar: the original single-page journal plus a small Python standard-library server, so every device shares one journal.

For now the code lives here instead of in its own product repo: `app/` is packed into the `rum-journal-app` ConfigMap and runs on a pinned stock `python:3.13-slim` image. Changing any file under `app/` changes the ConfigMap hash, so Argo CD rolls the pod.

- `GET /` the journal page; `GET /api/journal` every saved day; `PUT /api/journal` with `{"days": [...]}` saves only the days sent, merged by day number.
- Data: `/data/journal.json` on the `rum-journal-data` PVC, with the last 50 saves in `/data/backups/`. The PVC is kept if the app is deleted.
- The page caches in `localStorage`, works offline and syncs when the server is back. A browser that already held notes uploads them the first time it opens the hosted app (if the server is still empty).
- LAN only: `http://rum.192.168.86.210.nip.io`.

Tests: `PYTHONPATH=platform/rum-journal/app python3 -m unittest discover -s platform/rum-journal/app/tests` (CI runs them).

Move to its own repo when it needs dependencies or a build: copy `app/` into `ssaav5-ai-labs/rum-journal`, add an image workflow, and point the Deployment at the published image.
