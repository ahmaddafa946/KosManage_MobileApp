import {
  normalizeMaintenanceAiSuggestion,
  parseMaintenanceAiInput,
  sanitizeMaintenanceText,
} from "./maintenance-ai.ts";

Deno.test("accepts bounded maintenance report input", () => {
  const parsed = parseMaintenanceAiInput({
    title: "Pipa bocor",
    description: "Air menetes dari sambungan kamar mandi.",
    category: "plumbing",
    priority: "medium",
  });
  if (parsed.category !== "plumbing") throw new Error("category should be retained");
});

Deno.test("rejects missing or oversized report input", () => {
  let rejected = false;
  try {
    parseMaintenanceAiInput({
      title: "",
      description: "x",
      category: "other",
      priority: "medium",
    });
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("empty title must be rejected");

  rejected = false;
  try {
    parseMaintenanceAiInput({
      title: "x",
      description: "x".repeat(2001),
      category: "other",
      priority: "medium",
    });
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("oversized description must be rejected");
});

Deno.test("masks email and phone before text is sent to AI provider", () => {
  const safe = sanitizeMaintenanceText(
    "Hubungi saya dafa@example.com di 081234567890 jika AC rusak",
  );
  if (safe.includes("dafa@example.com") || safe.includes("081234567890")) {
    throw new Error("personal contact information should be masked");
  }
});

Deno.test("normalizes only allowed category and priority values", () => {
  const result = normalizeMaintenanceAiSuggestion({
    suggested_title: "Kebocoran pipa",
    improved_description: "Air menetes dari sambungan pipa.",
    suggested_category: "plumbing",
    suggested_priority: "high",
    reason: "Laporan menyebut kebocoran yang terus terjadi.",
    safety_note: "Hindari area licin dan hubungi pengelola.",
  });
  if (result.suggested_priority !== "high") throw new Error("priority should be retained");

  let rejected = false;
  try {
    normalizeMaintenanceAiSuggestion({
      suggested_title: "T",
      improved_description: "D",
      suggested_category: "unknown",
      suggested_priority: "high",
      reason: "reason",
      safety_note: "note",
    });
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("unknown category must be rejected");
});
