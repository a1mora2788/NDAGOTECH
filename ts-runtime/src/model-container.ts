// SPDX-License-Identifier: AGPL-3.0-only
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
    this.tick(start); return {modelId:this.entry.modelId,task:req.task,output:`// deterministic\n// hash: ${h.slice(0,32)}\nfunction solution(){return "${h.slice(0,8)}";}`,route,latencyMs:this.lastExecMs!,deterministic:true};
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
