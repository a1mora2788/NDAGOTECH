// SPDX-License-Identifier: AGPL-3.0-only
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
  console.log('\n'+'='.repeat(60));
  console.log('NDAGOTECH Spatial-Graph API Runtime v1.1.0');
  console.log(`[ndago-ts] ✅ ${graph.nodeCount()} nodes | REST :${PORT} | WS /ws/model/run`);
  console.log('='.repeat(60)+'\n');
});
export default app;
