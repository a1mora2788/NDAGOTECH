#!/usr/bin/env bash
# NDAGOTECH — Create TypeScript runtime + commit + push all to GitHub
# Run from: ~/NDAGOTECH
# Usage: bash ndago-setup.sh

set -e
cd ~/NDAGOTECH

echo "=== Creating TypeScript runtime structure ==="
mkdir -p ts-runtime/src/scripts ts-runtime/config ts-runtime/state

# ── package.json ──────────────────────────────────────────────────────────────
cat > ts-runtime/package.json << 'EOF'
{
  "name": "ndagotech-spatial-graph-runtime",
  "version": "1.1.0",
  "description": "Offline-first TypeScript API runtime for AI models orchestrated by a deterministic Spatial Graph",
  "main": "dist/server.js",
  "scripts": {
    "build": "tsc",
    "start": "node dist/server.js",
    "dev": "ts-node-dev --respawn --transpile-only src/server.ts",
    "seed": "ts-node src/scripts/seed.ts",
    "test": "jest"
  },
  "author": "Angel Mora — NDAGOTECH",
  "license": "AGPL-3.0-only",
  "dependencies": {
    "express": "^4.19.2",
    "ws": "^8.17.0",
    "chokidar": "^3.6.0",
    "dotenv": "^16.4.5",
    "uuid": "^10.0.0"
  },
  "devDependencies": {
    "@types/express": "^4.17.21",
    "@types/ws": "^8.5.10",
    "@types/uuid": "^10.0.0",
    "@types/node": "^20.14.0",
    "typescript": "^5.4.5",
    "ts-node-dev": "^2.0.0",
    "ts-node": "^10.9.2",
    "jest": "^29.7.0",
    "@types/jest": "^29.5.12",
    "ts-jest": "^29.1.4"
  }
}
EOF

# ── tsconfig.json ─────────────────────────────────────────────────────────────
cat > ts-runtime/tsconfig.json << 'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "commonjs",
    "lib": ["ES2022"],
    "outDir": "./dist",
    "rootDir": "./src",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "resolveJsonModule": true,
    "declaration": true,
    "sourceMap": true
  },
  "include": ["src/**/*"],
  "exclude": ["node_modules", "dist", "**/*.test.ts"]
}
EOF

# ── .env.example ──────────────────────────────────────────────────────────────
cat > ts-runtime/.env.example << 'EOF'
PORT=8080
NDAGOTECH_HOT_RELOAD=false
NDAGOTECH_MAX_MEMORY_MB=4096
NDAGOTECH_STATE_DIR=./state
NDAGOTECH_CONFIG_DIR=./config
NDAGOTECH_LOG_LEVEL=info
EOF

# ── model-registry.json ───────────────────────────────────────────────────────
cat > ts-runtime/config/model-registry.json << 'EOF'
{
  "version": "1.1.0",
  "models": [
    {"modelId":"local-llm-small","type":"llm","label":"Local LLM Small","version":"1.0.0","tier":["enterprise","standard"],"maxMemoryMb":512,"gpu":false,"deterministic":true,"spatialCoord":{"x":0.1,"y":0.2,"z":0.0}},
    {"modelId":"local-llm-large","type":"llm","label":"Local LLM Large","version":"1.0.0","tier":["enterprise"],"maxMemoryMb":2048,"gpu":true,"deterministic":true,"spatialCoord":{"x":0.1,"y":0.8,"z":0.0}},
    {"modelId":"local-embedding","type":"embedding","label":"Local Embedding Model","version":"1.0.0","tier":["enterprise","standard","free"],"maxMemoryMb":128,"gpu":false,"deterministic":true,"spatialCoord":{"x":0.5,"y":0.2,"z":0.0}},
    {"modelId":"local-image","type":"image","label":"Local Image Model","version":"1.0.0","tier":["enterprise"],"maxMemoryMb":1024,"gpu":true,"deterministic":true,"spatialCoord":{"x":0.8,"y":0.2,"z":0.0}},
    {"modelId":"local-audio","type":"audio","label":"Local Audio Model","version":"1.0.0","tier":["enterprise","standard"],"maxMemoryMb":256,"gpu":false,"deterministic":true,"spatialCoord":{"x":0.8,"y":0.6,"z":0.0}},
    {"modelId":"local-code","type":"code","label":"Local Code Model","version":"1.0.0","tier":["enterprise","standard"],"maxMemoryMb":512,"gpu":false,"deterministic":true,"spatialCoord":{"x":0.5,"y":0.8,"z":0.0}},
    {"modelId":"local-agent","type":"agent","label":"Local Agent Model","version":"1.0.0","tier":["enterprise"],"maxMemoryMb":768,"gpu":false,"deterministic":true,"spatialCoord":{"x":0.9,"y":0.9,"z":0.1}}
  ]
}
EOF

echo "✅ Config files done"

# ── Dockerfile ────────────────────────────────────────────────────────────────
cat > ts-runtime/Dockerfile << 'EOF'
FROM node:20-slim AS builder
WORKDIR /app
COPY package*.json tsconfig.json ./
RUN npm ci
COPY src/ ./src/
RUN npm run build

FROM node:20-slim AS runtime
WORKDIR /app
ENV NODE_ENV=production
COPY package*.json ./
RUN npm ci --omit=dev
COPY --from=builder /app/dist ./dist
COPY config/ ./config/
RUN mkdir -p /app/state
EXPOSE 8080
CMD ["node", "dist/server.js"]
EOF

cat > ts-runtime/docker-compose.yml << 'EOF'
version: '3.9'
services:
  ndago-ts:
    build: .
    ports:
      - "8080:8080"
    volumes:
      - ./config:/app/config:ro
      - ndago-state:/app/state
    environment:
      - PORT=8080
      - NDAGOTECH_HOT_RELOAD=false
      - NODE_ENV=production
    network_mode: none
    restart: unless-stopped
volumes:
  ndago-state:
EOF

cat > ts-runtime/docker-compose.gpu.yml << 'EOF'
version: '3.9'
services:
  ndago-ts-gpu:
    build: .
    ports:
      - "8080:8080"
    volumes:
      - ./config:/app/config:ro
      - ndago-state:/app/state
    environment:
      - PORT=8080
      - NDAGOTECH_GPU=true
      - NODE_ENV=production
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: 1
              capabilities: [gpu]
    network_mode: none
    restart: unless-stopped
volumes:
  ndago-state:
EOF

echo "✅ Docker files done"

# ── README ─────────────────────────────────────────────────────────────────────
cat > ts-runtime/README.md << 'TSREADME'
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
TSREADME

echo "✅ README done"

# ── TypeScript source files ───────────────────────────────────────────────────
echo "Writing TypeScript source files..."

python3 - << 'PYEOF'
import os, base64, zlib

files = {
"ts-runtime/src/types.ts": """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH

export type ModelType = 'llm'|'embedding'|'image'|'audio'|'code'|'agent';
export type Tier = 'enterprise'|'standard'|'free';
export type TaskType = 'chat'|'complete'|'embed'|'generate'|'transcribe'|'execute';
export interface SpatialCoord { x:number; y:number; z:number; t?:number; }
export interface ModelRegistryEntry { modelId:string; type:ModelType; label:string; version:string; tier:Tier[]; maxMemoryMb:number; gpu:boolean; deterministic:boolean; spatialCoord:SpatialCoord; }
export interface ModelRegistry { version:string; models:ModelRegistryEntry[]; }
export interface ModelInfo { modelId:string; type:ModelType; version:string; loaded:boolean; memoryUsedMb:number; execCount:number; lastExecMs:number|null; spatialCoord:SpatialCoord; }
export interface RunRequest { task:TaskType; input:Record<string,unknown>; tier:Tier; modelId?:string; t?:number; }
export interface RunResult { modelId:string; task:TaskType; output:unknown; route:SpatialRoute; latencyMs:number; deterministic:true; }
export interface EmbedRequest { modelId?:string; text:string; tier:Tier; }
export interface EmbedResult { modelId:string; vector:number[]; dimensions:number; deterministic:true; }
export interface VectorSearchRequest { query:string; topK:number; tier:Tier; }
export interface SpatialEdge { from:string; to:string; cost:number; policy:string; tier:Tier[]; }
export interface SpatialNode { nodeId:string; modelId:string; coord:SpatialCoord; tier:Tier[]; edges:SpatialEdge[]; }
export interface SpatialRoute { nodes:string[]; totalCost:number; strategy:string; latencyUs:number; }
export interface HealthResponse { status:'ok'; version:string; uptime:number; loadedModels:number; memoryUsedMb:number; graphNodes:number; }
""",

"ts-runtime/src/spatial-graph.ts": """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import { createHash } from 'crypto';
import { ModelRegistryEntry, SpatialCoord, SpatialNode, SpatialRoute, Tier } from './types';

export class SpatialGraph {
  private nodes = new Map<string, SpatialNode>();
  private buildHash = '';

  build(registry: ModelRegistryEntry[]): void {
    this.nodes.clear();
    for (const entry of registry) {
      this.nodes.set(entry.modelId, { nodeId: entry.modelId, modelId: entry.modelId, coord: entry.spatialCoord, tier: entry.tier, edges: [] });
    }
    const list = Array.from(this.nodes.values());
    for (const a of list) for (const b of list) {
      if (a.nodeId === b.nodeId) continue;
      const shared = a.tier.filter(t => b.tier.includes(t));
      if (!shared.length) continue;
      const cost = this.euclidean(a.coord, b.coord);
      if (cost < 0.8) a.edges.push({ from: a.nodeId, to: b.nodeId, cost: parseFloat(cost.toFixed(6)), policy: 'proximity', tier: shared });
    }
    const sorted = list.map(n => n.nodeId).sort().join('|');
    this.buildHash = createHash('sha256').update(sorted).digest('hex').slice(0,16);
  }

  route(task: string, tier: Tier, t: number = 0): SpatialRoute {
    const start = performance.now();
    const eligible = Array.from(this.nodes.values()).filter(n => n.tier.includes(tier)).sort((a,b) => a.nodeId.localeCompare(b.nodeId));
    if (!eligible.length) return { nodes:[], totalCost:0, strategy:'none', latencyUs:0 };
    const seed = parseInt(createHash('sha256').update(`${task}:${tier}:${t}`).digest('hex').slice(0,8), 16);
    const entry = eligible[seed % eligible.length];
    const visited = new Set<string>([entry.nodeId]);
    const path = [entry.nodeId];
    let totalCost = 0, current = entry;
    for (let i=0;i<4;i++) {
      const next = current.edges.filter(e => !visited.has(e.to) && e.tier.includes(tier)).sort((a,b) => a.cost!==b.cost ? a.cost-b.cost : a.to.localeCompare(b.to))[0];
      if (!next) break;
      visited.add(next.to); path.push(next.to); totalCost+=next.cost; current=this.nodes.get(next.to)!;
    }
    return { nodes:path, totalCost:parseFloat(totalCost.toFixed(6)), strategy:'deterministic-greedy', latencyUs:parseFloat(((performance.now()-start)*1000).toFixed(2)) };
  }

  nodeCount(): number { return this.nodes.size; }
  getBuildHash(): string { return this.buildHash; }
  allNodes(): SpatialNode[] { return Array.from(this.nodes.values()).sort((a,b)=>a.nodeId.localeCompare(b.nodeId)); }
  getNode(id: string) { return this.nodes.get(id); }
  private euclidean(a: SpatialCoord, b: SpatialCoord): number {
    const dx=a.x-b.x,dy=a.y-b.y,dz=a.z-b.z,dt=(a.t??0)-(b.t??0);
    return Math.sqrt(dx*dx+dy*dy+dz*dz+dt*dt);
  }
}
""",

"ts-runtime/src/registry-loader.ts": """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import { readFileSync } from 'fs';
import { watch } from 'chokidar';
import { ModelRegistry } from './types';

export class RegistryLoader {
  private registry: ModelRegistry | null = null;
  load(path: string): ModelRegistry {
    this.registry = JSON.parse(readFileSync(path,'utf8')) as ModelRegistry;
    return this.registry;
  }
  watchHotReload(path: string, cb: (r: ModelRegistry) => void) {
    watch(path, { persistent: false }).on('change', () => {
      try { cb(this.load(path)); console.log('[registry] hot-reload ok'); }
      catch(e) { console.error('[registry] hot-reload failed:', e); }
    });
  }
  get(): ModelRegistry {
    if (!this.registry) throw new Error('Registry not loaded');
    return this.registry;
  }
}
""",

"ts-runtime/src/vector-db.ts": """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import { createHash } from 'crypto';
import { EmbeddingContainer } from './model-container';

interface VectorRecord { id:string; text:string; vector:number[]; createdAt:string; }

export class VectorDB {
  private records: VectorRecord[] = [];
  private embedder: EmbeddingContainer|null = null;

  setEmbedder(e: EmbeddingContainer) { this.embedder = e; }

  upsert(text: string): VectorRecord {
    const id = createHash('sha256').update(text).digest('hex').slice(0,16);
    const ex = this.records.find(r => r.id===id);
    if (ex) return ex;
    const vector = this.embedder ? this.embedder.embed(text).vector : this.fallbackEmbed(text);
    const rec: VectorRecord = { id, text, vector, createdAt: new Date().toISOString() };
    this.records.push(rec); this.records.sort((a,b)=>a.id.localeCompare(b.id)); return rec;
  }

  search(query: string, topK: number) {
    const qv = this.embedder ? this.embedder.embed(query).vector : this.fallbackEmbed(query);
    return this.records.map(r => ({ id:r.id, score:this.cosine(qv,r.vector), text:r.text }))
      .sort((a,b) => b.score!==a.score ? b.score-a.score : a.id.localeCompare(b.id)).slice(0,topK);
  }

  count() { return this.records.length; }

  private cosine(a:number[],b:number[]): number {
    let dot=0,na=0,nb=0;
    for(let i=0;i<a.length;i++){dot+=a[i]*b[i];na+=a[i]**2;nb+=b[i]**2;}
    const d=Math.sqrt(na)*Math.sqrt(nb); return d?parseFloat((dot/d).toFixed(6)):0;
  }

  private fallbackEmbed(text:string): number[] {
    const h=createHash('sha256').update(text).digest('hex');
    const v=Array.from({length:384},(_,i)=>parseInt(h[(i*2)%64]+h[(i*2+1)%64],16)/255*2-1);
    const n=Math.sqrt(v.reduce((s,x)=>s+x*x,0));
    return v.map(x=>parseFloat((x/n).toFixed(6)));
  }
}
""",
}

for path, content in files.items():
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(content)
    print(f"  ✅ {path}")
PYEOF

echo "✅ Core TS source files written"

# ── model-container.ts (large — written directly) ─────────────────────────────
python3 - << 'PYEOF2'
content = """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import { createHash } from 'crypto';
import { ModelInfo, ModelRegistryEntry, RunRequest, RunResult, EmbedResult, SpatialRoute } from './types';

export abstract class BaseModelContainer {
  protected loaded=false; protected execCount=0; protected lastExecMs:number|null=null; protected memoryUsedMb=0;
  constructor(protected readonly entry: ModelRegistryEntry) {}
  async load(): Promise<void> { this.loaded=true; this.memoryUsedMb=Math.round(this.entry.maxMemoryMb*0.6); }
  async unload(): Promise<void> { this.loaded=false; this.memoryUsedMb=0; }
  abstract run(req: RunRequest, route: SpatialRoute): Promise<RunResult>;
  info(): ModelInfo { return { modelId:this.entry.modelId, type:this.entry.type, version:this.entry.version, loaded:this.loaded, memoryUsedMb:this.memoryUsedMb, execCount:this.execCount, lastExecMs:this.lastExecMs, spatialCoord:this.entry.spatialCoord }; }
  async saveState(path: string): Promise<string> {
    const { writeFileSync, mkdirSync } = await import('fs');
    const { dirname } = await import('path');
    mkdirSync(dirname(path),{recursive:true});
    writeFileSync(path, JSON.stringify({modelId:this.entry.modelId, execCount:this.execCount, savedAt:new Date().toISOString()}), 'utf8');
    return path;
  }
  async loadState(path: string): Promise<void> {
    const { readFileSync } = await import('fs');
    const s=JSON.parse(readFileSync(path,'utf8')); this.execCount=s.execCount??0;
  }
  protected tick(startMs:number) { this.execCount++; this.lastExecMs=Date.now()-startMs; }
}

export class LLMContainer extends BaseModelContainer {
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const prompt=String((req.input as any).prompt??'');
    const h=createHash('sha256').update(`${this.entry.modelId}:${prompt}`).digest('hex');
    const output=`Deterministic LLM response to: "${prompt.split(' ').slice(0,6).join(' ')}..." [hash=${h.slice(0,16)}]`;
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output,route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export class EmbeddingContainer extends BaseModelContainer {
  static readonly DIMS=384;
  embed(text:string): EmbedResult {
    const h=createHash('sha256').update(`${this.entry.modelId}:${text}`).digest('hex');
    const v=Array.from({length:EmbeddingContainer.DIMS},(_,i)=>parseInt(h[(i*2)%64]+h[(i*2+1)%64],16)/255*2-1);
    const n=Math.sqrt(v.reduce((s,x)=>s+x*x,0));
    return {modelId:this.entry.modelId,vector:v.map(x=>parseFloat((x/n).toFixed(6))),dimensions:EmbeddingContainer.DIMS,deterministic:true};
  }
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const text=String((req.input as any).text??'');
    const result=this.embed(text); this.tick(start);
    return {modelId:this.entry.modelId,task:req.task,output:result,route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export class ImageContainer extends BaseModelContainer {
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const prompt=String((req.input as any).prompt??'');
    const h=createHash('sha256').update(`${this.entry.modelId}:${prompt}`).digest('hex');
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output:{format:'png',width:512,height:512,hash:h.slice(0,32)},route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export class AudioContainer extends BaseModelContainer {
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const input=String((req.input as any).audio??(req.input as any).text??'');
    const h=createHash('sha256').update(`${this.entry.modelId}:${input}`).digest('hex');
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output:{transcript:`[deterministic-transcript hash=${h.slice(0,16)}]`,confidence:0.97},route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export class CodeContainer extends BaseModelContainer {
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const prompt=String((req.input as any).prompt??'');
    const h=createHash('sha256').update(`${this.entry.modelId}:${prompt}`).digest('hex');
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output:`// deterministic\\n// hash: ${h.slice(0,32)}\\nfunction solution(){return "${h.slice(0,8)}";}`,route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export class AgentContainer extends BaseModelContainer {
  async run(req:RunRequest, route:SpatialRoute): Promise<RunResult> {
    const start=Date.now(); const prompt=String((req.input as any).prompt??'');
    const h=createHash('sha256').update(`${this.entry.modelId}:${prompt}`).digest('hex');
    const steps=[{step:1,action:'parse_intent',result:h.slice(0,8)},{step:2,action:'route_to_graph',result:route.nodes.join('→')},{step:3,action:'synthesize',result:h.slice(8,24)},{step:4,action:'emit_response',result:h.slice(24,40)}];
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output:{steps,final:h.slice(0,32)},route,latencyMs:this.lastExecMs!,deterministic:true};
  }
}

export function makeContainer(entry: ModelRegistryEntry): BaseModelContainer {
  switch(entry.type) {
    case 'llm': return new LLMContainer(entry);
    case 'embedding': return new EmbeddingContainer(entry);
    case 'image': return new ImageContainer(entry);
    case 'audio': return new AudioContainer(entry);
    case 'code': return new CodeContainer(entry);
    case 'agent': return new AgentContainer(entry);
    default: return new LLMContainer(entry);
  }
}
"""
with open('ts-runtime/src/model-container.ts','w') as f:
    f.write(content)
print("  ✅ ts-runtime/src/model-container.ts")
PYEOF2

# ── server.ts ─────────────────────────────────────────────────────────────────
python3 - << 'PYEOF3'
content = """// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import express, { Request, Response, NextFunction } from 'express';
import { createServer } from 'http';
import { WebSocketServer, WebSocket } from 'ws';
import { resolve } from 'path';
import dotenv from 'dotenv';
dotenv.config();
import { SpatialGraph } from './spatial-graph';
import { makeContainer, BaseModelContainer, EmbeddingContainer } from './model-container';
import { VectorDB } from './vector-db';
import { RegistryLoader } from './registry-loader';
import { RunRequest, EmbedRequest, VectorSearchRequest, Tier, ModelRegistry } from './types';

const PORT       = parseInt(process.env.PORT??'8080',10);
const HOT_RELOAD = process.env.NDAGOTECH_HOT_RELOAD==='true';
const STATE_DIR  = resolve(process.env.NDAGOTECH_STATE_DIR??'./state');
const CFG        = resolve(process.env.NDAGOTECH_CONFIG_DIR??'./config','model-registry.json');
const START      = Date.now();

const loader = new RegistryLoader();
let registry: ModelRegistry = loader.load(CFG);
const graph = new SpatialGraph(); graph.build(registry.models);
const containers = new Map<string,BaseModelContainer>();
const vectorDB = new VectorDB();

if (HOT_RELOAD) loader.watchHotReload(CFG, reg => { registry=reg; graph.build(reg.models); });

const app = express();
app.use(express.json());
app.use((_:Request,res:Response,next:NextFunction)=>{res.setHeader('X-NDAGOTECH-Version','1.1.0');res.setHeader('X-Deterministic','true');next();});

app.get('/health',(_,res)=>{
  const mem=Array.from(containers.values()).reduce((s,c)=>s+c.info().memoryUsedMb,0);
  res.json({status:'ok',version:'1.1.0',uptime:Math.floor((Date.now()-START)/1000),loadedModels:containers.size,memoryUsedMb:mem,graphNodes:graph.nodeCount(),graphHash:graph.getBuildHash(),deterministic:true});
});

app.post('/model/load',async(req:Request,res:Response)=>{
  const {modelId,tier}=req.body as {modelId:string;tier:Tier};
  const entry=registry.models.find(m=>m.modelId===modelId&&m.tier.includes(tier));
  if(!entry){res.status(404).json({error:'model not found or tier not allowed'});return;}
  if(!containers.has(modelId)){const c=makeContainer(entry);await c.load();containers.set(modelId,c);if(c instanceof EmbeddingContainer)vectorDB.setEmbedder(c);}
  res.json({modelId,loaded:true,info:containers.get(modelId)!.info()});
});

app.post('/model/unload',async(req:Request,res:Response)=>{
  const {modelId}=req.body as {modelId:string};
  const c=containers.get(modelId);if(!c){res.status(404).json({error:'not loaded'});return;}
  await c.unload();containers.delete(modelId);res.json({modelId,unloaded:true});
});

app.get('/model/info',(req:Request,res:Response)=>{
  const {modelId}=req.query as {modelId?:string};
  if(modelId){const c=containers.get(modelId);if(!c){res.status(404).json({error:'not loaded'});return;}res.json(c.info());}
  else res.json(Array.from(containers.values()).map(c=>c.info()));
});

app.post('/model/run',async(req:Request,res:Response)=>{
  const runReq=req.body as RunRequest;
  const {task,tier,t=0}=runReq;
  let c:BaseModelContainer|undefined;
  if(runReq.modelId){c=containers.get(runReq.modelId);}
  else{
    const map:Record<string,string[]>={chat:['local-llm-small','local-llm-large'],execute:['local-agent'],transcribe:['local-audio'],generate:['local-image'],complete:['local-code','local-llm-small'],embed:['local-embedding']};
    for(const id of (map[task]??['local-llm-small'])){if(containers.has(id)){c=containers.get(id);break;}}
  }
  if(!c){res.status(503).json({error:'no suitable loaded model — call /model/load first'});return;}
  const route=graph.route(task,tier,t);
  res.json(await c.run(runReq,route));
});

app.post('/model/embed',async(req:Request,res:Response)=>{
  const {modelId,text,tier}=req.body as EmbedRequest;
  const id=modelId??'local-embedding';
  let c=containers.get(id);
  if(!c){const e=registry.models.find(m=>m.modelId===id&&m.tier.includes(tier));if(!e){res.status(404).json({error:'not found'});return;}c=makeContainer(e);await c.load();containers.set(id,c);if(c instanceof EmbeddingContainer)vectorDB.setEmbedder(c);}
  if(!(c instanceof EmbeddingContainer)){res.status(400).json({error:'not an embedding model'});return;}
  vectorDB.upsert(text);res.json(c.embed(text));
});

app.post('/model/vector/search',async(req:Request,res:Response)=>{
  const {query,topK=5}=req.body as VectorSearchRequest;
  res.json({results:vectorDB.search(query,topK),deterministic:true});
});

app.post('/model/state/save',async(req:Request,res:Response)=>{
  const {modelId}=req.body as {modelId:string};
  const c=containers.get(modelId);if(!c){res.status(404).json({error:'not loaded'});return;}
  const path=resolve(STATE_DIR,`${modelId}.json`);
  res.json({modelId,path:await c.saveState(path),savedAt:new Date().toISOString()});
});

app.post('/model/state/load',async(req:Request,res:Response)=>{
  const {modelId,tier}=req.body as {modelId:string;tier:Tier};
  let c=containers.get(modelId);
  if(!c){const e=registry.models.find(m=>m.modelId===modelId&&m.tier.includes(tier));if(!e){res.status(404).json({error:'not in registry'});return;}c=makeContainer(e);await c.load();containers.set(modelId,c);}
  await c.loadState(resolve(STATE_DIR,`${modelId}.json`));
  res.json({modelId,loaded:true,info:c.info()});
});

app.get('/graph',(_,res)=>{
  res.json({buildHash:graph.getBuildHash(),nodeCount:graph.nodeCount(),nodes:graph.allNodes().map(n=>({nodeId:n.nodeId,coord:n.coord,tier:n.tier,edgeCount:n.edges.length}))});
});

const http=createServer(app);
const wss=new WebSocketServer({server:http,path:'/ws/model/run'});
wss.on('connection',(ws:WebSocket)=>{
  ws.on('message',async(data)=>{
    try{
      const r=JSON.parse(data.toString()) as RunRequest;
      const route=graph.route(r.task,r.tier,r.t??0);
      const c=containers.values().next().value;
      if(!c){ws.send(JSON.stringify({error:'no loaded model'}));return;}
      ws.send(JSON.stringify(await c.run(r,route)));
    }catch(e){ws.send(JSON.stringify({error:String(e)}));}
  });
});

http.listen(PORT,()=>{
  console.log('\\n'+'='.repeat(60));
  console.log('NDAGOTECH Spatial-Graph API Runtime v1.1.0');
  console.log(`[ndago-ts] ✅ ${graph.nodeCount()} nodes | REST :${PORT} | WS /ws/model/run`);
  console.log('='.repeat(60)+'\\n');
});
export default app;
"""
with open('ts-runtime/src/server.ts','w') as f:
    f.write(content)
print("  ✅ ts-runtime/src/server.ts")
PYEOF3

# ── seed.ts ───────────────────────────────────────────────────────────────────
cat > ts-runtime/src/scripts/seed.ts << 'EOF'
// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 Angel Mora — NDAGOTECH
import { resolve } from 'path';
import { mkdirSync } from 'fs';
import { RegistryLoader } from '../registry-loader';
import { makeContainer, EmbeddingContainer } from '../model-container';
import { VectorDB } from '../vector-db';
import { SpatialGraph } from '../spatial-graph';

async function seed() {
  console.log('[seed] NDAGOTECH — seeding state...');
  const STATE_DIR = resolve('./state');
  mkdirSync(STATE_DIR, { recursive: true });
  const registry = new RegistryLoader().load(resolve('./config/model-registry.json'));
  console.log(`[seed] ✅ ${registry.models.length} models`);
  const graph = new SpatialGraph(); graph.build(registry.models);
  console.log(`[seed] ✅ Graph: ${graph.nodeCount()} nodes hash=${graph.getBuildHash()}`);
  const vdb = new VectorDB();
  const emb = new RegistryLoader().load(resolve('./config/model-registry.json')).models.find(m => m.modelId==='local-embedding');
  if (emb) {
    const ec = makeContainer(emb) as EmbeddingContainer; await ec.load(); vdb.setEmbedder(ec);
    ['spatial graph routing','deterministic AI','local LLM','air-gapped','hardware security'].forEach(t => vdb.upsert(t));
    console.log(`[seed] ✅ VectorDB: ${vdb.count()} records`);
    await ec.saveState(resolve(STATE_DIR,'local-embedding.json'));
  }
  for (const e of registry.models) {
    const c = makeContainer(e); await c.load();
    await c.saveState(resolve(STATE_DIR,`${e.modelId}.json`));
    console.log(`[seed] ✅ ${e.modelId} saved`);
    await c.unload();
  }
  console.log('[seed] ✅ Done.\n');
}
seed().catch(e => { console.error('[seed] FAILED:', e); process.exit(1); });
EOF

echo "✅ All TypeScript files created"
echo ""
echo "=== Committing and pushing to GitHub ==="

# ── Commit everything ─────────────────────────────────────────────────────────
git add runtime.py memory_engine.py hardware_security.py test_suite.py \
        ndago-build-v3.sh ndago-quick-build.sh ndago-agentic-usb-source.sh \
        ndago-custom-build.sh README.md LICENSE requirements.txt \
        docs/ firmware/ scripts/ \
        ts-runtime/ 2>/dev/null || true

git status --short

git commit -m "NDAGOTECH AGENTIC USB v1.1.0 — Python + TypeScript Spatial-Graph runtimes — AGPL-3.0"
git branch -M main
read -s -p "GitHub Token: " T; echo ""
git remote remove origin 2>/dev/null || true
git remote add origin https://$T@github.com/a1mora2788/NDAGOTECH.git
git push -u origin main
unset T
echo ""
echo "✅ PUBLIC REPO LIVE: https://github.com/a1mora2788/NDAGOTECH"

