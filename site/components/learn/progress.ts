"use client";
import { useEffect, useState } from "react";
import { DRAFT_PREFIX, PROGRESS_KEY, draftKey, keepDraft, keptDrafts, openDraft, readProgressFrom, recordPass, saveDraft, type DraftLesson, type KeptDraft, type Migration, type Progress } from "@/lib/learn-progress";

// Progress and lesson drafts live in this browser's localStorage only. Formats: lib/learn-progress.ts.

export function readProgress(): Progress {
  try { return readProgressFrom(localStorage); } catch { return {}; }
}
/** Records a pass of the lesson at its current revision. */
export function markPassed(course: string, lesson: string, revision = 1) {
  try { recordPass(localStorage, course, lesson, revision); window.dispatchEvent(new Event("pythilo-progress")); } catch {}
}
/** The code in the editor as last saved, whatever revision it was written for. */
export function readDraft(course: string, lesson: string): string | null {
  try { return localStorage.getItem(draftKey(course, lesson)); } catch { return null; }
}
/**
 * Opens the lesson's draft: code written for an earlier revision of the task is moved aside
 * first. `kept` lists the code kept for the lesson, with code that could not be moved first.
 */
export function openLessonDraft(lesson: DraftLesson): { code: string | null; migration: Migration; kept: KeptDraft[] } {
  try {
    const opened = openDraft(localStorage, lesson), kept = keptDrafts(localStorage, lesson.course, lesson.lesson);
    return { ...opened, kept: opened.migration.kind === "failed" ? [opened.migration.kept, ...kept] : kept };
  } catch { return { code: null, migration: { kind: "none" }, kept: [] }; }
}
/** Saves the code in the editor, or forgets it (null). False when nothing was saved. */
export function writeDraft(lesson: DraftLesson, code: string | null): boolean {
  try { return saveDraft(localStorage, lesson, code); } catch { return false; }
}
export function lessonKeptDrafts(course: string, lesson: string): KeptDraft[] {
  try { return keptDrafts(localStorage, course, lesson); } catch { return []; }
}
/** Keeps code beside the draft. False when this browser refused it. */
export function keepLessonDraft(course: string, lesson: string, revision: number, code: string): boolean {
  try { keepDraft(localStorage, course, lesson, revision, code); return true; } catch { return false; }
}
export function forgetAll() {
  try { for (const key of Object.keys(localStorage)) if (key === PROGRESS_KEY || key.startsWith(DRAFT_PREFIX)) localStorage.removeItem(key); window.dispatchEvent(new Event("pythilo-progress")); } catch {}
}

export function useProgress(): Progress | null {
  const [progress, setProgress] = useState<Progress | null>(null);
  useEffect(() => {
    const update = () => setProgress(readProgress());
    update(); window.addEventListener("pythilo-progress", update); window.addEventListener("storage", update);
    return () => { window.removeEventListener("pythilo-progress", update); window.removeEventListener("storage", update); };
  }, []);
  return progress;
}
