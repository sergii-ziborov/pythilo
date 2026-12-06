import { draftKey, draftRevision, keptDrafts, keepDraft, passedRevision, readProgressFrom, recordPass, type LearnStorage } from "./learn-progress.ts";

export const MAX_TRANSFER_BYTES = 8 * 1024 * 1024;
type Draft = { revision: number; code: string; sha256: string };
type Entry = { course: string; lesson: string; passed?: number; drafts: Draft[] };
export type LearnTransfer = { format: "pythilo.learn"; version: 1; lessons: Entry[] };
type Preview = { passes: number; drafts: number; unavailable: number };

const validRevision = (value: unknown): value is number => typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= 2147483647;

async function sha256(code: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(code));
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}

export async function decodeTransfer(file: Blob): Promise<LearnTransfer> {
  const invalid = () => new Error("Choose a valid Pythilo Learn transfer file (up to 8 MB).");
  if (file.size > MAX_TRANSFER_BYTES) throw invalid();
  const data = JSON.parse(await file.text());
  if (data?.format !== "pythilo.learn" || data.version !== 1 || !Array.isArray(data.lessons)) throw invalid();
  for (const row of data.lessons) {
    if (typeof row?.course !== "string" || !row.course || typeof row.lesson !== "string" || !row.lesson ||
        (row.passed != null && !validRevision(row.passed)) || !Array.isArray(row.drafts)) throw invalid();
    for (const draft of row.drafts) {
      if (!validRevision(draft?.revision) || typeof draft.code !== "string" || draft.sha256 !== await sha256(draft.code)) throw invalid();
    }
  }
  return data;
}

export function collectTransfer(storage: LearnStorage, known: ReadonlySet<string>) {
  const progress = readProgressFrom(storage);
  return [...known].flatMap(id => {
    const [course, lesson] = id.split("/");
    const passed = passedRevision(progress, course, lesson);
    const drafts = keptDrafts(storage, course, lesson).map(({ revision, code }) => ({ revision, code }));
    const code = storage.getItem(draftKey(course, lesson));
    if (code !== null) drafts.push({ revision: draftRevision(storage, course, lesson), code });
    return passed || drafts.length ? [{ course, lesson, passed: passed ?? undefined, drafts }] : [];
  });
}

export async function encodeTransfer(entries: ReturnType<typeof collectTransfer>): Promise<Blob> {
  const lessons: Entry[] = [];
  for (const entry of entries) {
    const drafts: Draft[] = [];
    for (const draft of entry.drafts) drafts.push({ ...draft, sha256: await sha256(draft.code) });
    lessons.push({ ...entry, drafts });
  }
  const transfer: LearnTransfer = { format: "pythilo.learn", version: 1, lessons };
  const file = new Blob([JSON.stringify(transfer, null, 2)], { type: "application/json" });
  if (file.size > MAX_TRANSFER_BYTES) throw new Error("The Learn transfer file exceeds 8 MB.");
  return file;
}

export function mergeTransfer(storage: LearnStorage, known: ReadonlySet<string>, transfer: LearnTransfer, apply: boolean): Preview {
  const summary = { passes: 0, drafts: 0, unavailable: 0 };
  const progress = readProgressFrom(storage), passes = new Map<string, Entry & { passed: number }>();
  const identities = new Map<string, Set<string>>();
  for (const entry of transfer.lessons) {
    const { course, lesson, passed } = entry, id = course + "/" + lesson;
    if (!known.has(id) || id.split("/").length !== 2) { summary.unavailable++; continue; }
    const prior = passes.get(id)?.passed ?? passedRevision(progress, course, lesson) ?? 0;
    if (passed && passed > prior) passes.set(id, { ...entry, passed });
    const identity = (revision: number, code: string) => revision + ":" + code;
    let local = identities.get(id);
    if (!local) {
      local = new Set(keptDrafts(storage, course, lesson).map(draft => identity(draft.revision, draft.code)));
      const active = storage.getItem(draftKey(course, lesson));
      if (active !== null) local.add(identity(draftRevision(storage, course, lesson), active));
      identities.set(id, local);
    }
    for (const draft of entry.drafts) {
      const key = identity(draft.revision, draft.code);
      if (local.has(key)) continue;
      local.add(key);
      if (apply) keepDraft(storage, course, lesson, draft.revision, draft.code);
      summary.drafts++;
    }
  }
  for (const { course, lesson, passed } of passes.values()) {
    if (apply) recordPass(storage, course, lesson, passed);
  }
  summary.passes = passes.size;
  return summary;
}
