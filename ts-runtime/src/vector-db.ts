// SPDX-License-Identifier: AGPL-3.0-only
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
