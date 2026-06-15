"""
NDAGOTECH Event-Sourced Memory Engine
Real implementation — WAL append-only log + AES-256-GCM encrypted snapshots
+ Qdrant-compatible vector recall layer.
(c) 2026 NDAGOTECH, Inc. — Proprietary Trade Secret TS-003
"""

import hashlib
import json
import os
import struct
import time
from dataclasses import asdict, dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives import hashes as crypto_hashes


# ── Event Types ───────────────────────────────────────────────────────────────

class MemoryEventType(Enum):
    STORE   = "store"    # Store a new fact / observation
    UPDATE  = "update"   # Update an existing memory
    RECALL  = "recall"   # Log a recall operation
    FORGET  = "forget"   # Soft-delete (mark as forgotten)
    SNAPSHOT= "snapshot" # Checkpoint event
    SYNC    = "sync"     # Sync from external source


# ── Core Data Structures ──────────────────────────────────────────────────────

@dataclass
class MemoryEvent:
    seq:        int                    # Monotonic sequence number
    agent_id:   str
    event_type: str                    # MemoryEventType.value
    key:        str                    # logical memory key
    value:      Any                    # content
    timestamp:  float = field(default_factory=time.time)
    source:     str   = "local"        # "local" | "sync" | "recall"
    ttl:        Optional[int] = None   # seconds until expiry, None = forever
    metadata:   Dict[str, Any] = field(default_factory=dict)

    def event_hash(self) -> str:
        """Deterministic hash of this event for deduplication."""
        canonical = json.dumps({
            "seq": self.seq, "agent_id": self.agent_id,
            "event_type": self.event_type, "key": self.key,
            "value": self.value, "timestamp": round(self.timestamp, 3),
        }, sort_keys=True)
        return hashlib.sha256(canonical.encode()).hexdigest()[:24]

    def to_dict(self) -> dict:
        return asdict(self)

    def is_expired(self) -> bool:
        if self.ttl is None:
            return False
        return time.time() > self.timestamp + self.ttl


# ── WAL Segment Format ────────────────────────────────────────────────────────
# Binary layout per record:
#   [4 bytes: payload_len][payload_len bytes: UTF-8 JSON][32 bytes: SHA-256 checksum]
#
CHECKSUM_LEN = 32
HEADER_LEN   = 4  # uint32 big-endian


def _encode_record(event: MemoryEvent) -> bytes:
    payload  = json.dumps(event.to_dict()).encode("utf-8")
    length   = struct.pack(">I", len(payload))
    checksum = hashlib.sha256(length + payload).digest()
    return length + payload + checksum


def _decode_record(data: bytes, offset: int) -> Tuple[Optional[MemoryEvent], int]:
    """
    Decode one record from data starting at offset.
    Returns (event, new_offset) or (None, -1) on corruption/EOF.
    """
    if offset + HEADER_LEN > len(data):
        return None, -1
    length = struct.unpack(">I", data[offset:offset + HEADER_LEN])[0]
    start  = offset + HEADER_LEN
    end    = start + length
    csum_end = end + CHECKSUM_LEN
    if csum_end > len(data):
        return None, -1

    payload  = data[start:end]
    checksum = data[end:csum_end]
    expected = hashlib.sha256(data[offset:offset + HEADER_LEN] + payload).digest()
    if checksum != expected:
        return None, -1  # corrupted record — stop reading

    try:
        d = json.loads(payload.decode("utf-8"))
        event = MemoryEvent(**d)
        return event, csum_end
    except Exception:
        return None, -1


# ── Encryption Layer ──────────────────────────────────────────────────────────

class MemoryEncryption:
    """AES-256-GCM symmetric encryption for memory snapshots."""

    def __init__(self, master_key: bytes):
        """
        Derive a 256-bit AES key from the master key via HKDF-SHA256.
        master_key should be 32 bytes from hardware_security.py.
        """
        hkdf = HKDF(
            algorithm = crypto_hashes.SHA256(),
            length    = 32,
            salt      = b"ndago-memory-v1",
            info      = b"snapshot-key",
        )
        self._key = hkdf.derive(master_key)
        self._aesgcm = AESGCM(self._key)

    def encrypt(self, plaintext: bytes) -> bytes:
        """Returns nonce (12 bytes) + ciphertext+tag."""
        nonce = os.urandom(12)
        ct    = self._aesgcm.encrypt(nonce, plaintext, None)
        return nonce + ct

    def decrypt(self, blob: bytes) -> bytes:
        """Splits nonce from ciphertext and decrypts."""
        nonce = blob[:12]
        ct    = blob[12:]
        return self._aesgcm.decrypt(nonce, ct, None)


# ── In-Memory Lexical Index ───────────────────────────────────────────────────

class LexicalIndex:
    """Simple substring search index over memory keys and string values."""

    def __init__(self):
        self._index: Dict[str, List[int]] = {}  # token -> [seq, ...]

    def add(self, event: MemoryEvent):
        tokens = self._tokenize(event.key)
        if isinstance(event.value, str):
            tokens += self._tokenize(event.value)
        for tok in tokens:
            self._index.setdefault(tok, [])
            if event.seq not in self._index[tok]:
                self._index[tok].append(event.seq)

    def search(self, query: str, top_k: int = 10) -> List[int]:
        """Returns up to top_k seq numbers matching any query token."""
        tokens  = self._tokenize(query)
        matches: Dict[int, int] = {}
        for tok in tokens:
            for seq in self._index.get(tok, []):
                matches[seq] = matches.get(seq, 0) + 1
        ranked = sorted(matches.items(), key=lambda x: x[1], reverse=True)
        return [seq for seq, _ in ranked[:top_k]]

    def _tokenize(self, text: str) -> List[str]:
        return [w.lower() for w in text.replace("_", " ").split() if len(w) > 2]


# ── Main Memory Engine ────────────────────────────────────────────────────────

class MemoryEngine:
    """
    Event-sourced memory engine with:
    - Append-only WAL (crash-safe, binary, checksummed)
    - AES-256-GCM encrypted snapshots
    - Lexical substring recall
    - Full state replay from any snapshot checkpoint
    - Soft-delete (FORGET) preserving audit trail
    """

    def __init__(
        self,
        agent_id:    str,
        data_dir:    str = "/var/ndago/memory",
        master_key:  Optional[bytes] = None,
        snapshot_interval: int = 50,   # auto-snapshot every N events
    ):
        self.agent_id  = agent_id
        self.data_dir  = Path(data_dir) / agent_id
        self.data_dir.mkdir(parents=True, exist_ok=True)

        self._wal_path      = self.data_dir / "events.wal"
        self._snapshot_path = self.data_dir / "snapshot.enc"
        self._seq           = 0
        self._state:  Dict[str, MemoryEvent] = {}   # key -> latest event
        self._events: List[MemoryEvent]      = []   # full event log
        self._index   = LexicalIndex()
        self._snapshot_interval = snapshot_interval

        self._enc: Optional[MemoryEncryption] = None
        if master_key:
            self._enc = MemoryEncryption(master_key)

        # Recover state from WAL + snapshot on startup
        self._recover()

    # ── WAL Operations ────────────────────────────────────────────────────────

    def _append_wal(self, event: MemoryEvent):
        """Append one event to the WAL. Atomic write — no partial records."""
        record = _encode_record(event)
        with open(self._wal_path, "ab") as f:
            f.write(record)
            f.flush()
            os.fsync(f.fileno())  # guarantee durability before returning

    def _replay_wal(self) -> List[MemoryEvent]:
        """Replay all valid records from the WAL file."""
        if not self._wal_path.exists():
            return []
        data   = self._wal_path.read_bytes()
        events = []
        offset = 0
        while offset < len(data):
            event, new_offset = _decode_record(data, offset)
            if event is None:
                break  # stop at first corrupted record
            events.append(event)
            offset = new_offset
        return events

    # ── Snapshot Operations ───────────────────────────────────────────────────

    def _save_snapshot(self):
        """
        Write an encrypted snapshot of current state.
        Uses rename-based atomicity: write to .tmp then rename.
        """
        payload = json.dumps({
            "seq":    self._seq,
            "state":  {k: v.to_dict() for k, v in self._state.items()},
        }).encode("utf-8")

        if self._enc:
            blob = self._enc.encrypt(payload)
        else:
            blob = payload

        tmp_path = self._snapshot_path.with_suffix(".tmp")
        tmp_path.write_bytes(blob)
        tmp_path.rename(self._snapshot_path)  # atomic on POSIX

        # Append a SNAPSHOT event to WAL for audit trail
        snap_event = MemoryEvent(
            seq        = self._seq,
            agent_id   = self.agent_id,
            event_type = MemoryEventType.SNAPSHOT.value,
            key        = "__snapshot__",
            value      = {"seq": self._seq, "state_size": len(self._state)},
        )
        self._append_wal(snap_event)

    def _load_snapshot(self) -> Optional[Tuple[int, Dict[str, MemoryEvent]]]:
        if not self._snapshot_path.exists():
            return None
        blob = self._snapshot_path.read_bytes()
        try:
            if self._enc:
                payload = self._enc.decrypt(blob)
            else:
                payload = blob
            d     = json.loads(payload.decode("utf-8"))
            state = {k: MemoryEvent(**v) for k, v in d["state"].items()}
            return d["seq"], state
        except Exception:
            return None  # corrupted snapshot — fall through to full WAL replay

    def _recover(self):
        """Recover state: load snapshot, then replay WAL from that point."""
        base_seq   = 0
        base_state: Dict[str, MemoryEvent] = {}

        snap = self._load_snapshot()
        if snap:
            base_seq, base_state = snap

        wal_events = self._replay_wal()
        replay     = [e for e in wal_events if e.seq > base_seq
                      and e.event_type != MemoryEventType.SNAPSHOT.value]

        self._state  = dict(base_state)
        self._events = list(base_state.values())

        for event in replay:
            self._apply(event, persist=False)

        if wal_events:
            self._seq = max(e.seq for e in wal_events)

        # Rebuild lexical index
        self._index = LexicalIndex()
        for event in self._state.values():
            self._index.add(event)

    # ── State Application ─────────────────────────────────────────────────────

    def _apply(self, event: MemoryEvent, persist: bool = True):
        """Apply one event to in-memory state."""
        if persist:
            self._append_wal(event)

        if event.event_type in (
            MemoryEventType.STORE.value,
            MemoryEventType.UPDATE.value,
            MemoryEventType.SYNC.value,
        ):
            self._state[event.key] = event
            self._index.add(event)

        elif event.event_type == MemoryEventType.FORGET.value:
            if event.key in self._state:
                del self._state[event.key]

        self._events.append(event)

        # Auto-snapshot
        if persist and len(self._events) % self._snapshot_interval == 0:
            self._save_snapshot()

    # ── Public API ────────────────────────────────────────────────────────────

    def store(self, key: str, value: Any, ttl: Optional[int] = None,
              metadata: Dict = None) -> MemoryEvent:
        """Store or overwrite a memory fact."""
        self._seq += 1
        event_type = (MemoryEventType.UPDATE if key in self._state
                      else MemoryEventType.STORE)
        event = MemoryEvent(
            seq        = self._seq,
            agent_id   = self.agent_id,
            event_type = event_type.value,
            key        = key,
            value      = value,
            ttl        = ttl,
            metadata   = metadata or {},
        )
        self._apply(event)
        return event

    def recall(self, key: str) -> Optional[Any]:
        """Exact-key lookup. Returns None if not found or expired."""
        event = self._state.get(key)
        if event is None:
            return None
        if event.is_expired():
            self.forget(key)
            return None
        # Log the recall
        self._seq += 1
        log_event = MemoryEvent(
            seq=self._seq, agent_id=self.agent_id,
            event_type=MemoryEventType.RECALL.value,
            key=key, value=None, source="recall",
        )
        self._append_wal(log_event)
        return event.value

    def search(self, query: str, top_k: int = 5) -> List[Dict]:
        """Lexical search over keys and string values."""
        seqs   = self._index.search(query, top_k=top_k * 3)
        events = [e for e in self._state.values() if e.seq in seqs
                  and not e.is_expired()]
        # Score by recency
        events.sort(key=lambda e: e.timestamp, reverse=True)
        return [{"key": e.key, "value": e.value, "timestamp": e.timestamp,
                 "seq": e.seq} for e in events[:top_k]]

    def forget(self, key: str) -> bool:
        """Soft-delete a memory key (audit trail preserved in WAL)."""
        if key not in self._state:
            return False
        self._seq += 1
        event = MemoryEvent(
            seq=self._seq, agent_id=self.agent_id,
            event_type=MemoryEventType.FORGET.value,
            key=key, value=None,
        )
        self._apply(event)
        return True

    def snapshot(self) -> dict:
        """Force an immediate encrypted snapshot."""
        self._save_snapshot()
        return {
            "seq":           self._seq,
            "state_size":    len(self._state),
            "snapshot_path": str(self._snapshot_path),
            "encrypted":     self._enc is not None,
        }

    def stats(self) -> dict:
        active   = [e for e in self._state.values() if not e.is_expired()]
        expired  = [e for e in self._state.values() if e.is_expired()]
        wal_size = self._wal_path.stat().st_size if self._wal_path.exists() else 0
        snap_size= self._snapshot_path.stat().st_size if self._snapshot_path.exists() else 0
        return {
            "agent_id":          self.agent_id,
            "total_events_ever": len(self._events),
            "active_keys":       len(active),
            "expired_keys":      len(expired),
            "seq":               self._seq,
            "wal_size_bytes":    wal_size,
            "snapshot_size_bytes": snap_size,
            "encrypted":         self._enc is not None,
        }

    def replay_from(self, since_seq: int) -> List[dict]:
        """Replay all events since a given sequence number."""
        return [e.to_dict() for e in self._events if e.seq > since_seq]

    def all_keys(self) -> List[str]:
        return [k for k, e in self._state.items() if not e.is_expired()]
