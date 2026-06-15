# Ndagotech Spatial-Graph API Model Runtime

Offline-first TypeScript API runtime for AI models orchestrated by a deterministic Spatial Graph.
No external cloud inference. No outbound network calls. All outputs are deterministic.

## Install
```bash
npm install && cp .env.example .env && npm run build && npm start
```

## Endpoints
- GET  /health
- POST /model/load
- POST /model/run
- POST /model/embed
- POST /model/vector/search
- POST /model/state/save
- WS   ws://localhost:8080/ws/model/run

## License: AGPL-3.0 — commercial use requires a license from ndagotech@outlook.com
