// SPDX-License-Identifier: AGPL-3.0-only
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
