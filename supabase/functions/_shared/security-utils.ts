/**
 * Shared security, constant-time comparison, decimal-safe amount validation,
 * and PostgREST relation normalization helpers for Supabase Edge Functions.
 * Uses only Web/Deno standard APIs (no Node.js dependencies).
 */

const SHA512_HEX_RE = /^[0-9a-f]{128}$/i;
const DECIMAL_AMOUNT_RE = /^\d+(?:\.(\d{1,2}))?$/;

/**
 * Constant-time string comparison using UTF-8 byte arrays.
 * Avoids early return on content mismatch to mitigate timing side channels.
 */
export function constantTimeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const bytesA = encoder.encode(a);
  const bytesB = encoder.encode(b);

  const maxLen = Math.max(bytesA.length, bytesB.length);
  let diff = bytesA.length ^ bytesB.length;

  for (let i = 0; i < maxLen; i++) {
    const byteA = i < bytesA.length ? bytesA[i] : 0;
    const byteB = i < bytesB.length ? bytesB[i] : 0;
    diff |= byteA ^ byteB;
  }

  return diff === 0;
}

/**
 * Validates that a signature string is a 128-character hexadecimal SHA-512 digest.
 */
export function isValidSha512Hex(value: string): boolean {
  return SHA512_HEX_RE.test(value);
}

/**
 * Parses a decimal monetary value (string or finite number) into exact integer
 * minor units (scale = 2, e.g. "1500000.00" -> 150000000n) without floating-point
 * precision drift. Returns null if the value is missing, negative, non-finite,
 * or malformed.
 */
export function parseDecimalToMinorUnits(value: unknown): bigint | null {
  if (value === null || value === undefined) return null;

  let raw: string;
  if (typeof value === "number") {
    if (!Number.isFinite(value) || value < 0) return null;
    raw = value.toFixed(2);
  } else if (typeof value === "string") {
    raw = value.trim();
  } else {
    return null;
  }

  if (raw.length === 0) return null;
  const match = DECIMAL_AMOUNT_RE.exec(raw);
  if (!match) return null;

  const [wholePart, fracPart = ""] = raw.split(".");
  const paddedFrac = fracPart.padEnd(2, "0");
  return BigInt(wholePart) * 100n + BigInt(paddedFrac);
}

/**
 * Formats an exact minor-unit bigint (scale 2) back into a canonical decimal
 * string suitable for PostgreSQL NUMERIC(12,2) RPC arguments (e.g. "1500000.00").
 */
export function formatMinorUnitsToDecimal(minorUnits: bigint): string {
  const whole = minorUnits / 100n;
  const frac = (minorUnits % 100n).toString().padStart(2, "0");
  return `${whole.toString()}.${frac}`;
}

/**
 * Compares two positive monetary amounts using exact decimal minor units.
 * Returns false if either amount is invalid, zero/negative, or differs.
 */
export function amountsMatch(expected: unknown, actual: unknown): boolean {
  const expectedMinor = parseDecimalToMinorUnits(expected);
  const actualMinor = parseDecimalToMinorUnits(actual);
  if (expectedMinor === null || actualMinor === null) return false;
  if (expectedMinor <= 0n || actualMinor <= 0n) return false;
  return expectedMinor === actualMinor;
}

export interface PaymentRelationInfo {
  property_id: string;
  billing_period?: string;
  status?: string;
}

/**
 * Safely normalizes PostgREST embedded `payments` relation whether returned as
 * a single object or an array. Returns null if empty or missing `property_id`.
 */
export function normalizePaymentRelation(
  relation: unknown,
): PaymentRelationInfo | null {
  const candidate = Array.isArray(relation) ? relation[0] : relation;
  if (!candidate || typeof candidate !== "object") return null;

  const rec = candidate as Record<string, unknown>;
  const propertyId = typeof rec.property_id === "string"
    ? rec.property_id.trim()
    : "";
  if (!propertyId) return null;

  return {
    property_id: propertyId,
    billing_period: typeof rec.billing_period === "string"
      ? rec.billing_period
      : undefined,
    status: typeof rec.status === "string" ? rec.status : undefined,
  };
}
