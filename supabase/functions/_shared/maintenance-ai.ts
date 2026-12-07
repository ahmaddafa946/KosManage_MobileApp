export const MAINTENANCE_CATEGORIES = [
  "AC",
  "electrical",
  "plumbing",
  "furniture",
  "internet",
  "other",
] as const;

export const MAINTENANCE_PRIORITIES = ["low", "medium", "high"] as const;

export interface MaintenanceAiInput {
  title: string;
  description: string;
  category: (typeof MAINTENANCE_CATEGORIES)[number];
  priority: (typeof MAINTENANCE_PRIORITIES)[number];
}

export interface MaintenanceAiSuggestion {
  suggested_title: string;
  improved_description: string;
  suggested_category: MaintenanceAiInput["category"];
  suggested_priority: MaintenanceAiInput["priority"];
  reason: string;
  safety_note: string;
}

export function parseMaintenanceAiInput(value: unknown): MaintenanceAiInput {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("INVALID_INPUT");
  }
  const body = value as Record<string, unknown>;
  const title = typeof body.title === "string" ? body.title.trim() : "";
  const description =
    typeof body.description === "string" ? body.description.trim() : "";
  const category = body.category;
  const priority = body.priority;

  if (!title || title.length > 120 || !description || description.length > 2000) {
    throw new Error("INVALID_INPUT");
  }
  if (
    typeof category !== "string" ||
    !MAINTENANCE_CATEGORIES.includes(category as MaintenanceAiInput["category"]) ||
    typeof priority !== "string" ||
    !MAINTENANCE_PRIORITIES.includes(priority as MaintenanceAiInput["priority"])
  ) {
    throw new Error("INVALID_INPUT");
  }

  return {
    title,
    description,
    category: category as MaintenanceAiInput["category"],
    priority: priority as MaintenanceAiInput["priority"],
  };
}

export function sanitizeMaintenanceText(value: string): string {
  return value
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, "[email disamarkan]")
    .replace(/(?:\+?62|0)8[1-9][0-9]{6,11}/g, "[nomor telepon disamarkan]")
    .replace(/\b\d{12,}\b/g, "[nomor disamarkan]");
}

function limitedText(value: unknown, maxLength: number): string {
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

export function normalizeMaintenanceAiSuggestion(
  value: unknown,
): MaintenanceAiSuggestion {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("INVALID_AI_RESPONSE");
  }

  const body = value as Record<string, unknown>;
  const title = limitedText(body.suggested_title, 120);
  const description = limitedText(body.improved_description, 2000);
  const reason = limitedText(body.reason, 400);
  const safetyNote = limitedText(body.safety_note, 400);

  if (
    !title ||
    !description ||
    typeof body.suggested_category !== "string" ||
    !MAINTENANCE_CATEGORIES.includes(
      body.suggested_category as MaintenanceAiInput["category"],
    ) ||
    typeof body.suggested_priority !== "string" ||
    !MAINTENANCE_PRIORITIES.includes(
      body.suggested_priority as MaintenanceAiInput["priority"],
    ) ||
    !reason ||
    !safetyNote
  ) {
    throw new Error("INVALID_AI_RESPONSE");
  }

  return {
    suggested_title: title,
    improved_description: description,
    suggested_category: body.suggested_category as MaintenanceAiInput["category"],
    suggested_priority: body.suggested_priority as MaintenanceAiInput["priority"],
    reason,
    safety_note: safetyNote,
  };
}
