// SPDX-License-Identifier: AGPL-3.0-only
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
