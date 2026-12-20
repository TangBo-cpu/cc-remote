import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { createHash, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { dirname, join } from 'node:path';

const TOKEN_BYTES = 32;
const SECRET_BYTES = 32;
const PAIRING_TTL_MS = 5 * 60 * 1000;
const MAX_CODE_ATTEMPTS = 5;
const DEVICE_ID_BYTES = 8;
const DEVICE_NAME_MAX_CHARS = 64;
const LAST_SEEN_THROTTLE_MS = 60 * 1000;

export const DEFAULT_MAX_PAIRED_DEVICES = 8;

const PAIRING_TYPE = 'cc-remote-pair' as const;
const PAIRING_VERSION = 1 as const;

export type StoredDevice = {
  id: string;
  name: string;
  tokenHash: string;
  pairedAt: number;
  lastSeen?: number;
};

export type PublicDevice = {
  id: string;
  name: string;
  pairedAt: number;
  lastSeen?: number;
};

type StoredState = {
  stateSecret: string;
  devices: StoredDevice[];
  // Legacy mirror of devices[0].tokenHash: a daemon downgraded to the
  // single-token build still accepts the first paired device.
  tokenHash?: string;
  authGeneration: number;
};

type PairingCode = {
  nonceHash: string;
  codeHash: string;
  codeAttempts: number;
  expiresAt: number;
  used: boolean;
};

export type PairingPayload = {
  type: typeof PAIRING_TYPE;
  version: typeof PAIRING_VERSION;
  origin: string;
  nonce: string;
  code: string;
  deviceName: string;
  expiresAt: number;
};

export type PairSuccess = { token: string; deviceId: string };
export type PairFailure = { error: 'invalid_pairing_code' | 'pairing_code_locked' | 'device_limit' };

export type AuthStatus = {
  paired: boolean;
  deviceCount: number;
};

export type AuthState = {
  createPairingPayload(publicOrigin: string, deviceName: string): PairingPayload;
  pair(credential: string, deviceName?: string, method?: 'qr' | 'code'): Promise<PairSuccess | PairFailure>;
  verifyBearerToken(authHeader: string | undefined): string | null;
  verifyToken(token: string | undefined): string | null;
  /** Revokes one device, or every device when deviceId is omitted. Returns how many were revoked. */
  logout(deviceId?: string): Promise<number>;
  listDevices(): PublicDevice[];
  touchDevice(deviceId: string | null): void;
  isDeviceActive(deviceId: string | null): boolean;
  status(): AuthStatus;
  getAuthGeneration(): number;
};

export async function createAuthState(
  statePath = join(process.cwd(), '.data', 'state.json'),
  maxDevices = DEFAULT_MAX_PAIRED_DEVICES,
): Promise<AuthState> {
  let state = await loadOrCreateState(statePath);
  let pairing: PairingCode | undefined;
  let activeWrite: Promise<void> | undefined;
  let dirty = false;
  let dirEnsured = false;
  let tmpCounter = 0;
  const MAX_VERIFIED_TOKEN_CACHE = 64;
  const verifiedTokenCache = new Map<string, string>();
  const devicesById = new Map<string, StoredDevice>();
  const syncDeviceIndexes = () => {
    verifiedTokenCache.clear();
    devicesById.clear();
    for (const device of state.devices) devicesById.set(device.id, device);
  };
  syncDeviceIndexes();

  async function save(next = state): Promise<void> {
    state = next;
    dirty = true;
    while (true) {
      if (activeWrite) {
        await activeWrite.catch(() => undefined);
      }
      if (!dirty) return;
      dirty = false;
      const snapshot: StoredState = {
        ...state,
        tokenHash: state.devices[0]?.tokenHash,
      };
      const serialized = JSON.stringify(snapshot, null, 2) + '\n';
      const tmp = `${statePath}.${process.pid}.${tmpCounter += 1}.tmp`;
      const run = (async () => {
        let renamed = false;
        try {
          if (!dirEnsured) {
            await mkdir(dirname(statePath), { recursive: true });
            dirEnsured = true;
          }
          await writeFile(tmp, serialized, 'utf8');
          await rename(tmp, statePath);
          renamed = true;
        } catch (error) {
          dirEnsured = false;
          dirty = true;
          throw error;
        } finally {
          if (!renamed) await rm(tmp, { force: true }).catch(() => undefined);
        }
      })();
      activeWrite = run;
      try {
        await run;
      } finally {
        if (activeWrite === run) activeWrite = undefined;
      }
    }
  }

  function verifyToken(token: string | undefined): string | null {
    if (!token) return null;
    const trimmed = token.trim();
    if (!trimmed) return null;
    const cachedDeviceId = verifiedTokenCache.get(trimmed);
    if (cachedDeviceId !== undefined) return cachedDeviceId;
    const hash = sha256(trimmed);
    for (const device of state.devices) {
      if (safeEqual(hash, device.tokenHash)) {
        verifiedTokenCache.set(trimmed, device.id);
        if (verifiedTokenCache.size > MAX_VERIFIED_TOKEN_CACHE) {
          const oldest = verifiedTokenCache.keys().next().value as string | undefined;
          if (oldest !== undefined) verifiedTokenCache.delete(oldest);
        }
        return device.id;
      }
    }
    return null;
  }

  return {
    createPairingPayload(publicOrigin: string, deviceName: string): PairingPayload {
      const nonce = randomToken(TOKEN_BYTES);
      let code: string;
      do {
        code = randomInt(100_000_000).toString().padStart(8, '0');
      } while (pairing && safeEqual(sha256(code), pairing.codeHash));
      const expiresAt = Date.now() + PAIRING_TTL_MS;
      pairing = {
        nonceHash: sha256(nonce),
        codeHash: sha256(code),
        codeAttempts: 0,
        expiresAt,
        used: false,
      };
      return {
        type: PAIRING_TYPE,
        version: PAIRING_VERSION,
        origin: publicOrigin.replace(/\/+$/, ''),
        nonce,
        code,
        deviceName,
        expiresAt,
      };
    },

    async pair(credential: string, deviceName?: string, method = 'qr'): Promise<PairSuccess | PairFailure> {
      const clean = credential.trim();
      if (!pairing || pairing.used || Date.now() >= pairing.expiresAt) {
        return { error: 'invalid_pairing_code' };
      }
      if (method === 'code') {
        // Count globally for this code, so changing IP addresses cannot reset the limit.
        if (pairing.codeAttempts >= MAX_CODE_ATTEMPTS) return { error: 'pairing_code_locked' };
        if (!/^\d{8}$/.test(clean) || !safeEqual(sha256(clean), pairing.codeHash)) {
          pairing.codeAttempts += 1;
          return { error: pairing.codeAttempts >= MAX_CODE_ATTEMPTS ? 'pairing_code_locked' : 'invalid_pairing_code' };
        }
      } else if (!safeEqual(sha256(clean), pairing.nonceHash)) {
        return { error: 'invalid_pairing_code' };
      }
      if (state.devices.length >= maxDevices) return { error: 'device_limit' };

      pairing.used = true;
      const token = randomToken(TOKEN_BYTES);
      const device: StoredDevice = {
        id: freshDeviceId(state.devices),
        name: sanitizeDeviceName(deviceName),
        tokenHash: sha256(token),
        pairedAt: Date.now(),
      };
      state.devices = [...state.devices, device];
      state.authGeneration += 1;
      syncDeviceIndexes();
      await save();
      return { token, deviceId: device.id };
    },

    verifyBearerToken(authHeader: string | undefined): string | null {
      if (!authHeader?.startsWith('Bearer ')) return null;
      return verifyToken(authHeader.slice('Bearer '.length));
    },

    verifyToken,

    async logout(deviceId?: string): Promise<number> {
      const before = state.devices.length;
      state.devices = deviceId
        ? state.devices.filter(device => device.id !== deviceId)
        : [];
      if (state.devices.length === before) return 0;
      state.authGeneration += 1;
      syncDeviceIndexes();
      await save();
      return before - state.devices.length;
    },

    listDevices(): PublicDevice[] {
      return state.devices.map(({ id, name, pairedAt, lastSeen }) => ({ id, name, pairedAt, lastSeen }));
    },

    touchDevice(deviceId: string | null): void {
      if (!deviceId) return;
      const device = devicesById.get(deviceId);
      if (!device) return;
      const now = Date.now();
      if (device.lastSeen && now - device.lastSeen < LAST_SEEN_THROTTLE_MS) return;
      device.lastSeen = now;
      void save().catch(() => undefined);
    },

    isDeviceActive(deviceId: string | null): boolean {
      return deviceId !== null && devicesById.has(deviceId);
    },

    status(): AuthStatus {
      return {
        paired: state.devices.length > 0,
        deviceCount: state.devices.length,
      };
    },

    getAuthGeneration(): number {
      return state.authGeneration;
    },
  };
}

async function loadOrCreateState(statePath: string): Promise<StoredState> {
  try {
    const parsed = JSON.parse(await readFile(statePath, 'utf8')) as Partial<StoredState> & { cookieSecret?: string };
    const stateSecret = typeof parsed.stateSecret === 'string' && parsed.stateSecret.length > 0
      ? parsed.stateSecret
      : typeof parsed.cookieSecret === 'string' && parsed.cookieSecret.length > 0
        ? parsed.cookieSecret
        : undefined;
    if (stateSecret) {
      return {
        stateSecret,
        devices: parsed.devices !== undefined
          ? parsed.devices.filter(isStoredDevice)
          : migrateLegacyToken(parsed.tokenHash),
        tokenHash: typeof parsed.tokenHash === 'string' ? parsed.tokenHash : undefined,
        authGeneration: typeof parsed.authGeneration === 'number' ? parsed.authGeneration : 0,
      };
    }
  } catch {
    // create a new state below
  }
  const state: StoredState = { stateSecret: randomToken(SECRET_BYTES), devices: [], authGeneration: 0 };
  await mkdir(dirname(statePath), { recursive: true });
  await writeFile(statePath, JSON.stringify(state, null, 2) + '\n', 'utf8');
  return state;
}

function migrateLegacyToken(tokenHash: unknown): StoredDevice[] {
  if (typeof tokenHash !== 'string' || tokenHash.length === 0) return [];
  return [{
    id: randomToken(DEVICE_ID_BYTES),
    name: '已配对手机',
    tokenHash,
    pairedAt: 0,
  }];
}

function isStoredDevice(value: unknown): value is StoredDevice {
  if (typeof value !== 'object' || value === null) return false;
  const device = value as StoredDevice;
  return typeof device.id === 'string' && device.id.length > 0
    && typeof device.name === 'string'
    && typeof device.tokenHash === 'string' && device.tokenHash.length > 0
    && typeof device.pairedAt === 'number';
}

function freshDeviceId(existing: StoredDevice[]): string {
  let id = randomToken(DEVICE_ID_BYTES);
  while (existing.some(device => device.id === id)) {
    id = randomToken(DEVICE_ID_BYTES);
  }
  return id;
}

function sanitizeDeviceName(name: string | undefined): string {
  const clean = (name || '')
    .replace(/[\u0000-\u001f\u007f]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, DEVICE_NAME_MAX_CHARS)
    .trim();
  return clean || 'Android 设备';
}

function randomToken(bytes: number): string {
  return randomBytes(bytes).toString('base64url');
}

function sha256(input: string): string {
  return createHash('sha256').update(input).digest('base64url');
}

function safeEqual(a: string, b: string): boolean {
  const aa = Buffer.from(a);
  const bb = Buffer.from(b);
  return aa.length === bb.length && timingSafeEqual(aa, bb);
}
