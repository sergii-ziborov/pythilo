"use client";
import { useEffect, useState } from "react";
import { DRAFT_PREFIX, PROGRESS_KEY, keepDraft, keptDrafts, openDraft, readProgressFrom, recordPass, saveDraft, type DraftLesson, type KeptDraft, type Migration, type Progress } from "@/lib/learn-progress";

// Progress and lesson drafts live in this browser's localStorage only. Formats: lib/learn-progress.ts.

export function readProgress(): Progress {
  try { return readProgressFrom(localStorage); } catch { return {}; }
}
/** Records a pass of the lesson at its current revision. */
export function markPassed(course: string, lesson: string, revision = 1) {
  return withLearnStorage(() => {
    recordPass(localStorage, course, lesson, revision);
    window.dispatchEvent(new Event("pythilo-progress"));
  });
}
/** Serializes edits and migrations across tabs on this origin. */
export function withLearnStorage<T>(operation: () => T): Promise<T> {
  return navigator.locks?.request("pythilo.learn", operation) ?? Promise.resolve().then(operation);
}
/**
 * Opens the lesson's draft: code written for an earlier revision of the task is moved aside
 * first. `kept` lists the code kept for the lesson, with code that could not be moved first.
 */
export async function openLessonDraft(lesson: DraftLesson): Promise<{ code: string | null; migration: Migration; kept: KeptDraft[] }> {
  return withLearnStorage(() => {
    const opened = openDraft(localStorage, lesson), kept = keptDrafts(localStorage, lesson.course, lesson.lesson);
    return { ...opened, kept: opened.migration.kind === "failed" ? [opened.migration.kept, ...kept] : kept };
  });
}
export async function writeDraft(lesson: DraftLesson, code: string | null): Promise<boolean> {
  try { return await withLearnStorage(() => saveDraft(localStorage, lesson, code)); } catch { return false; }
}
export function lessonKeptDrafts(course: string, lesson: string): KeptDraft[] {
  try { return keptDrafts(localStorage, course, lesson); } catch { return []; }
}
export async function keepLessonDraft(course: string, lesson: string, revision: number, code: string): Promise<boolean> {
  try { await withLearnStorage(() => keepDraft(localStorage, course, lesson, revision, code)); return true; } catch { return false; }
}
export function forgetAll() {
  void withLearnStorage(() => {
    for (const key of Object.keys(localStorage)) if (key === PROGRESS_KEY || key.startsWith(DRAFT_PREFIX)) localStorage.removeItem(key);
    window.dispatchEvent(new Event("pythilo-progress"));
  }).catch(() => {});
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
