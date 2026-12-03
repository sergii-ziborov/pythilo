/**
 * Learn progress and lesson code, kept in this browser's localStorage. Plain functions over a
 * Storage, so tests run them without a browser.
 *
 * - `pythilo.learn.progress.v1`: "course/lesson" → `{ passed, revision }`. `passed` is when the
 *   lesson was last passed, `revision` the revision of its task passed then. Records from before
 *   revisions have no `revision`: revision 1. A pass is never removed, except by Forget.
 * - `pythilo.learn.draft.v1.<course>/<lesson>`: the code in the editor, as plain text.
 * - `…@revision`: the revision of the task that code was written for. None: revision 1.
 * - `…@r<revision>`, then `…@r<revision>.<n>`: code kept from an earlier revision of the task, or
 *   replaced in the editor by code brought back. Kept code is never overwritten.
 *
 * Code written for an earlier revision is never checked against the new task and never
 * overwritten: opening or saving moves it aside first, and that move is safe to repeat.
 */
export type LearnStorage = Pick<Storage, "getItem" | "setItem" | "removeItem" | "key" | "length">;
export type PassRecord = { passed: number; revision?: number };
export type Progress = Record<string, PassRecord>;
export type KeptDraft = { key: string; revision: number; code: string };
export type Migration = { kind: "none" } | { kind: "moved"; kept: KeptDraft } | { kind: "failed"; kept: KeptDraft };
export type DraftLesson = { course: string; lesson: string; revision: number; starter: string };

export const PROGRESS_KEY = "pythilo.learn.progress.v1";
export const DRAFT_PREFIX = "pythilo.learn.draft.v1.";
export const draftKey = (course: string, lesson: string) => `${DRAFT_PREFIX}${course}/${lesson}`;
const revisionKey = (course: string, lesson: string) => `${draftKey(course, lesson)}@revision`;
const keptPrefix = (course: string, lesson: string) => `${draftKey(course, lesson)}@r`;

/** A lesson's revision: a whole number from 1. Anything else, or none, is 1. */
export const revisionOf = (value: unknown): number => typeof value === "number" && Number.isInteger(value) && value >= 1 ? value : 1;

export function readProgressFrom(storage: LearnStorage): Progress {
  try {
    const value = JSON.parse(storage.getItem(PROGRESS_KEY) ?? "{}");
    return value && typeof value === "object" && !Array.isArray(value) ? value : {};
  } catch { return {}; }
}

/** The revision a lesson was passed at; null when it was never passed. */
export function passedRevision(progress: Progress | null | undefined, course: string, lesson: string): number | null {
  const record = progress?.[`${course}/${lesson}`];
  return record ? revisionOf(record.revision) : null;
}

/** Records a pass at `revision`. The revision recorded never goes down. */
export function recordPass(storage: LearnStorage, course: string, lesson: string, revision: number, now = Date.now()) {
  const progress = readProgressFrom(storage), before = passedRevision(progress, course, lesson);
  progress[`${course}/${lesson}`] = { passed: now, revision: Math.max(before ?? 1, revisionOf(revision)) };
  storage.setItem(PROGRESS_KEY, JSON.stringify(progress));
}

function storedRevision(storage: LearnStorage, course: string, lesson: string): number | null {
  const value = storage.getItem(revisionKey(course, lesson));
  if (value === null) return null;
  const number = Number(value);
  return Number.isInteger(number) && number >= 1 ? number : null;
}

/** The revision the draft was written for: 1 when none is recorded. */
export const draftRevision = (storage: LearnStorage, course: string, lesson: string) => storedRevision(storage, course, lesson) ?? 1;

/** Everything kept for the lesson, oldest revision first. */
export function keptDrafts(storage: LearnStorage, course: string, lesson: string): KeptDraft[] {
  const prefix = keptPrefix(course, lesson), found: (KeptDraft & { copy: number })[] = [];
  for (let index = 0; index < storage.length; index++) {
    const key = storage.key(index);
    if (!key?.startsWith(prefix)) continue;
    const match = key.slice(prefix.length).match(/^(\d+)(?:\.(\d+))?$/), code = storage.getItem(key);
    if (match && code !== null) found.push({ key, revision: Number(match[1]), copy: match[2] ? Number(match[2]) : 1, code });
  }
  return found.sort((a, b) => a.revision - b.revision || a.copy - b.copy).map(({ key, revision, code }) => ({ key, revision, code }));
}

/** Keeps code as code written for `revision`. Code kept already is not kept twice. Throws when storage refuses. */
export function keepDraft(storage: LearnStorage, course: string, lesson: string, revision: number, code: string): KeptDraft {
  const same = keptDrafts(storage, course, lesson).find(item => item.revision === revision && item.code === code);
  if (same) return same;
  const base = `${keptPrefix(course, lesson)}${revision}`;
  let key = base;
  for (let copy = 2; storage.getItem(key) !== null; copy++) key = `${base}.${copy}`;
  storage.setItem(key, code);
  return { key, revision, code };
}

/** Moves a draft written for an earlier revision of the lesson aside. Safe to repeat. */
export function migrateDraft(storage: LearnStorage, { course, lesson, revision, starter }: DraftLesson): Migration {
  const current = revisionOf(revision), recorded = draftRevision(storage, course, lesson);
  if (recorded >= current) return { kind: "none" };
  const code = storage.getItem(draftKey(course, lesson));
  if (code === null) return { kind: "none" };
  // Nothing of the learner's in it: empty, or already the new starting code.
  if (code === "" || code === starter) {
    try { storage.setItem(revisionKey(course, lesson), String(current)); } catch {}
    return { kind: "none" };
  }
  let kept: KeptDraft;
  try { kept = keepDraft(storage, course, lesson, recorded, code); } catch { return { kind: "failed", kept: { key: draftKey(course, lesson), revision: recorded, code } }; }
  storage.removeItem(draftKey(course, lesson));
  try { storage.setItem(revisionKey(course, lesson), String(current)); } catch {}
  return { kind: "moved", kept };
}

/** The draft for the lesson's current revision, after moving one for an earlier revision aside. Null: start from the starter. */
export function openDraft(storage: LearnStorage, lesson: DraftLesson): { code: string | null; migration: Migration } {
  const migration = migrateDraft(storage, lesson);
  if (migration.kind === "failed") return { code: null, migration };
  return { code: storage.getItem(draftKey(lesson.course, lesson.lesson)) || null, migration };
}

/**
 * Saves the code in the editor as the draft for the lesson's current revision, or forgets the
 * draft (null) once the code is the starter again. Returns false, saving nothing, while code
 * for an earlier revision cannot be moved aside or storage refuses.
 */
export function saveDraft(storage: LearnStorage, lesson: DraftLesson, code: string | null): boolean {
  if (migrateDraft(storage, lesson).kind === "failed") return false;
  const { course, lesson: id } = lesson, current = revisionOf(lesson.revision);
  try {
    if (code === null) {
      storage.removeItem(draftKey(course, id));
      storage.removeItem(revisionKey(course, id));
      return true;
    }
    // The revision first: a draft is never left marked with an earlier one.
    if (storedRevision(storage, course, id) !== current) storage.setItem(revisionKey(course, id), String(current));
    storage.setItem(draftKey(course, id), code);
    return true;
  } catch { return false; }
}
