// SPDX-License-Identifier: AGPL-3.0-only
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
