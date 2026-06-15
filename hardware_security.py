"""
NDAGOTECH Hardware Security Module
Real implementation — hardware-rooted key derivation + anti-cloning.
Keys are NEVER written to disk. Derived fresh from hardware at every boot.
(c) 2026 NDAGOTECH, Inc. — Proprietary Trade Secret TS-002
"""

import hashlib
import hmac
import os
import platform
import re
import subprocess
import time
from pathlib import Path
from typing import Optional, Tuple

from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives import hashes as crypto_hashes


# ── Hardware Signal Collectors ────────────────────────────────────────────────

def _read_machine_id() -> str:
    """Read systemd persistent machine-id (/etc/machine-id)."""
    for path in ["/etc/machine-id", "/var/lib/dbus/machine-id"]:
        try:
            val = Path(path).read_text().strip()
            if val and len(val) >= 16:
                return val
        except Exception:
            pass
    return "no-machine-id"


def _read_cpu_id() -> str:
    """
    Read CPU microarchitecture identity from /proc/cpuinfo.
    Combines: vendor_id + cpu family + model + stepping + model name.
    """
    try:
        cpuinfo = Path("/proc/cpuinfo").read_text()
        fields  = {}
        for line in cpuinfo.splitlines():
            if ":" in line:
                key, _, val = line.partition(":")
                key = key.strip().lower().replace(" ", "_")
                val = val.strip()
                if key in ("vendor_id", "cpu_family", "model",
                           "stepping", "model_name") and key not in fields:
                    fields[key] = val
        return "|".join(f"{k}={v}" for k, v in sorted(fields.items()))
    except Exception:
        return platform.processor() or "no-cpu-id"


def _read_primary_mac() -> str:
    """Read primary network interface MAC address via ip or /sys/class/net."""
    # Try ip link
    try:
        result = subprocess.run(
            ["ip", "link", "show"], capture_output=True, text=True, timeout=3
        )
        for line in result.stdout.splitlines():
            line = line.strip()
            if line.startswith("link/ether"):
                mac = line.split()[1]
                # Exclude all-zeros and virtual MACs starting with 02
                if mac not in ("00:00:00:00:00:00",) and not mac.startswith("02:"):
                    return mac
    except Exception:
        pass

    # Fallback: read from /sys/class/net
    try:
        net_dir = Path("/sys/class/net")
        for iface in sorted(net_dir.iterdir()):
            mac_path = iface / "address"
            if mac_path.exists():
                mac = mac_path.read_text().strip()
                if mac and mac != "00:00:00:00:00:00" and not mac.startswith("02:"):
                    return mac
    except Exception:
        pass

    return "no-mac"


def _read_disk_serial() -> str:
    """
    Read root disk serial number via lsblk or /sys/block.
    Falls back to disk model if serial unavailable.
    """
    try:
        result = subprocess.run(
            ["lsblk", "-o", "NAME,SERIAL,MODEL", "--json"],
            capture_output=True, text=True, timeout=5
        )
        import json
        data = json.loads(result.stdout)
        for dev in data.get("blockdevices", []):
            serial = dev.get("serial") or ""
            model  = dev.get("model")  or ""
            if serial and serial.strip():
                return serial.strip()
            if model and model.strip():
                return model.strip()
    except Exception:
        pass

    # Fallback: read from /sys/block/sda/device/serial
    try:
        for block_dev in Path("/sys/block").iterdir():
            serial_path = block_dev / "device" / "serial"
            if serial_path.exists():
                serial = serial_path.read_text().strip()
                if serial:
                    return serial
    except Exception:
        pass

    return "no-disk-serial"


def _read_dmi_uuid() -> str:
    """Read DMI/SMBIOS system UUID (board-level unique ID)."""
    paths = [
        "/sys/class/dmi/id/product_uuid",
        "/sys/class/dmi/id/board_serial",
        "/sys/class/dmi/id/product_serial",
    ]
    for path in paths:
        try:
            val = Path(path).read_text().strip()
            if val and val not in ("", "None", "Not Specified", "To Be Filled By O.E.M."):
                return val
        except Exception:
            pass
    return "no-dmi-uuid"


# ── Fingerprint Construction ──────────────────────────────────────────────────

class HardwareFingerprint:
    """
    Collects hardware signals and constructs a stable, machine-unique fingerprint.
    The fingerprint is reproducible across reboots on the same hardware.
    A disk image moved to different hardware produces a different fingerprint.
    """

    def __init__(self):
        self._signals = {
            "machine_id":   _read_machine_id(),
            "cpu_id":       _read_cpu_id(),
            "primary_mac":  _read_primary_mac(),
            "disk_serial":  _read_disk_serial(),
            "dmi_uuid":     _read_dmi_uuid(),
        }
        self._raw = self._build_raw()
        self._fingerprint = self._compute()

    def _build_raw(self) -> str:
        """Canonical concatenation of all signals."""
        return "||".join(
            f"{k}={v}" for k, v in sorted(self._signals.items())
        )

    def _compute(self) -> bytes:
        """SHA-256 of the canonical signal string → 32-byte fingerprint."""
        return hashlib.sha256(self._raw.encode("utf-8")).digest()

    @property
    def hex(self) -> str:
        return self._fingerprint.hex()

    @property
    def short(self) -> str:
        return self._fingerprint.hex()[:16]

    @property
    def raw_bytes(self) -> bytes:
        return self._fingerprint

    def signals(self) -> dict:
        """Returns the hardware signals (for diagnostics — never log externally)."""
        return dict(self._signals)

    def __repr__(self):
        return f"HardwareFingerprint(short={self.short}, signals={list(self._signals.keys())})"


# ── Key Derivation ────────────────────────────────────────────────────────────

class NDagoKeyDerivation:
    """
    Derives AES-256 keys from hardware fingerprint using HKDF-SHA256.
    Different info strings produce different keys for different purposes.
    Keys are derived in-memory only — never written to disk.
    """

    # Standard info strings for key domain separation
    DOMAIN_MEMORY    = b"ndago-memory-encryption-v1"
    DOMAIN_SNAPSHOT  = b"ndago-snapshot-key-v1"
    DOMAIN_ENROLLMENT= b"ndago-enrollment-token-v1"
    DOMAIN_API       = b"ndago-api-signing-v1"

    def __init__(self, fingerprint: HardwareFingerprint):
        self._fp = fingerprint

    def derive_key(self, domain: bytes, length: int = 32) -> bytes:
        """
        Derive a key for a specific domain using HKDF-SHA256.
        salt = first 16 bytes of fingerprint (stable, non-secret)
        ikm  = full 32-byte fingerprint (acts as input key material)
        """
        salt = self._fp.raw_bytes[:16]
        hkdf = HKDF(
            algorithm = crypto_hashes.SHA256(),
            length    = length,
            salt      = salt,
            info      = domain,
        )
        return hkdf.derive(self._fp.raw_bytes)

    def memory_key(self) -> bytes:
        return self.derive_key(self.DOMAIN_MEMORY)

    def snapshot_key(self) -> bytes:
        return self.derive_key(self.DOMAIN_SNAPSHOT)

    def api_signing_key(self) -> bytes:
        return self.derive_key(self.DOMAIN_API)

    def enrollment_token(self, device_serial: str, timestamp: Optional[float] = None) -> str:
        """
        Generate a hardware-bound enrollment token.
        Token = HMAC-SHA256(enrollment_key, device_serial || timestamp)
        Non-transferable: recomputing on different hardware gives different result.
        """
        ts  = str(int(timestamp or time.time()))
        msg = f"{device_serial}||{ts}".encode("utf-8")
        key = self.derive_key(self.DOMAIN_ENROLLMENT)
        tok = hmac.new(key, msg, hashlib.sha256).hexdigest()
        return f"ndago-{self._fp.short}-{tok[:24]}"

    def verify_enrollment_token(
        self, token: str, device_serial: str, timestamp: float, tolerance_sec: int = 300
    ) -> bool:
        """Verify an enrollment token is valid for this hardware within time tolerance."""
        # Try timestamps within tolerance window
        ts_int = int(timestamp)
        for ts_offset in range(-tolerance_sec, tolerance_sec + 1, 30):
            expected = self.enrollment_token(device_serial, ts_int + ts_offset)
            if hmac.compare_digest(token, expected):
                return True
        return False


# ── Anti-Cloning Check ────────────────────────────────────────────────────────

class AntiCloneGuard:
    """
    Detects if this system is running on different hardware than it was
    provisioned for, by comparing stored fingerprint hash against current.

    The stored hash is written at provisioning time (USB build).
    On boot, the current fingerprint is recomputed and compared.
    Mismatch = image was cloned to a different machine.
    """

    LOCK_FILE = "/etc/ndago/.hardware_lock"

    def __init__(self, fingerprint: HardwareFingerprint):
        self._fp = fingerprint

    def provision(self) -> str:
        """
        Write hardware lock file at build/provision time.
        Call this during ndago-build-v3.sh inside the chroot.
        Returns the locked fingerprint hex.
        """
        lock_path = Path(self.LOCK_FILE)
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        # Store double-hashed fingerprint (prevents extracting original from lock file)
        locked = hashlib.sha256(self._fp.raw_bytes + b"ndago-anti-clone-v1").hexdigest()
        lock_path.write_text(locked + "\n")
        lock_path.chmod(0o400)  # read-only
        return self._fp.hex

    def verify(self) -> Tuple[bool, str]:
        """
        Verify this machine matches the provisioned hardware.
        Returns (is_valid, reason).
        """
        lock_path = Path(self.LOCK_FILE)
        if not lock_path.exists():
            # No lock file = unprovisioned device (first boot after build)
            return True, "unprovisioned"

        stored  = lock_path.read_text().strip()
        current = hashlib.sha256(
            self._fp.raw_bytes + b"ndago-anti-clone-v1"
        ).hexdigest()

        if hmac.compare_digest(stored, current):
            return True, "hardware_verified"
        else:
            return False, "hardware_mismatch_possible_clone"

    def status(self) -> dict:
        is_valid, reason = self.verify()
        return {
            "hardware_verified": is_valid,
            "reason":            reason,
            "fingerprint_short": self._fp.short,
            "lock_file_exists":  Path(self.LOCK_FILE).exists(),
        }


# ── Convenience Factory ───────────────────────────────────────────────────────

def build_security_context() -> Tuple[HardwareFingerprint, NDagoKeyDerivation, AntiCloneGuard]:
    """
    Build the complete security context for the running machine.
    Call this once at startup. Keys live in memory only.
    Returns (fingerprint, key_derivation, anti_clone_guard)
    """
    fp    = HardwareFingerprint()
    kd    = NDagoKeyDerivation(fp)
    guard = AntiCloneGuard(fp)
    return fp, kd, guard
