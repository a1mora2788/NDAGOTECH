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
