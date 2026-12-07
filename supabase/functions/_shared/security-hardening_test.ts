import {
  amountsMatch,
  constantTimeEqual,
  isValidSha512Hex,
  normalizePaymentRelation,
  parseDecimalToMinorUnits,
} from "./security-utils.ts";
import { buildCorsHeaders } from "./response-helper.ts";

Deno.test("constantTimeEqual and isValidSha512Hex behave accurately", () => {
  if (!constantTimeEqual("abc123", "abc123")) {
    throw new Error("Expected identical strings to match");
  }
  if (constantTimeEqual("abc123", "abc124") || constantTimeEqual("abc", "abcd")) {
    throw new Error("Expected different strings not to match");
  }
  const validHex = "a".repeat(128);
  if (!isValidSha512Hex(validHex)) {
    throw new Error("Expected 128-char hex to be valid SHA-512");
  }
  if (isValidSha512Hex("z".repeat(128)) || isValidSha512Hex("a".repeat(64))) {
    throw new Error("Expected non-hex or wrong-length string to fail");
  }
});

Deno.test("decimal-safe amount parsing and comparison reject mismatches and invalid values", () => {
  if (parseDecimalToMinorUnits("1500000.00") !== 150000000n) {
    throw new Error("Expected 1500000.00 -> 150000000n");
  }
  if (parseDecimalToMinorUnits(1500000) !== 150000000n) {
    throw new Error("Expected 1500000 -> 150000000n");
  }
  if (!amountsMatch(1500000, "1500000.00") || !amountsMatch("750000.5", "750000.50")) {
    throw new Error("Expected equivalent decimal amounts to match");
  }
  if (amountsMatch(1500000, "1499999.99") || amountsMatch(1500000, "1500000.01")) {
    throw new Error("Expected mismatched amounts to be rejected");
  }
  if (amountsMatch(0, "0.00") || amountsMatch(-100, "-100.00")) {
    throw new Error("Expected zero and negative amounts to be rejected");
  }
  if (amountsMatch(1500000, "1.5e6") || amountsMatch(1500000, NaN)) {
    throw new Error("Expected non-canonical/NaN amounts to be rejected");
  }
});

Deno.test("normalizePaymentRelation handles object, array, empty array, and null safely", () => {
  const fromObj = normalizePaymentRelation({ property_id: "prop-1", status: "unpaid" });
  if (!fromObj || fromObj.property_id !== "prop-1") {
    throw new Error("Object relation should normalize");
  }

  const fromArr = normalizePaymentRelation([{ property_id: "prop-2", status: "unpaid" }]);
  if (!fromArr || fromArr.property_id !== "prop-2") {
    throw new Error("Array relation should normalize");
  }

  if (normalizePaymentRelation([]) !== null) {
    throw new Error("Empty array relation must return null");
  }
  if (normalizePaymentRelation(null) !== null) {
    throw new Error("Null relation must return null");
  }
  if (normalizePaymentRelation({ property_id: "" }) !== null) {
    throw new Error("Blank property_id must return null");
  }
});

Deno.test("buildCorsHeaders uses allowlist and never emits wildcard *", () => {
  const env = (k: string) =>
    k === "ALLOWED_ORIGINS" ? "https://kosmanage.vercel.app,http://localhost:5173" : undefined;

  const allowedReq = new Request("https://example.com", {
    headers: { Origin: "https://kosmanage.vercel.app" },
  });
  const allowedHeaders = buildCorsHeaders(allowedReq, env);
  if (allowedHeaders["Access-Control-Allow-Origin"] !== "https://kosmanage.vercel.app") {
    throw new Error("Allowed origin must be echoed");
  }

  const evilReq = new Request("https://example.com", {
    headers: { Origin: "https://evil.example.com" },
  });
  const evilHeaders = buildCorsHeaders(evilReq, env);
  if ("Access-Control-Allow-Origin" in evilHeaders) {
    throw new Error("Disallowed origin must NOT receive Access-Control-Allow-Origin");
  }
});
