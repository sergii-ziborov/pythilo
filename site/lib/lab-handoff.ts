/**
 * Lesson code on its way into a Lab: the link's contract, the Lab code made from the lesson's
 * code, and the rule that keeps a learner's own Lab code from being replaced without asking.
 * No content is imported here, so a lesson page can use it without loading every Lab.
 */

/** One side of a link whose contracts differ, in words a learner can compare. */
export type LinkSide = { call: string; inputs: string; result: string; errors: string; data: string; runtime: string };

/**
 * A lesson and a Lab that practise the same idea, as written in labcode/lesson-links.json.
 * "same": the lesson's code runs in the Lab as it is. "adapter": the two ask for different
 * functions, and the adapter lines go after the lesson's code, where the learner can read them.
 * "related": the Lab asks for different code, so no code moves.
 */
export type LessonLabLink = {
  id: string; lesson: string; lab: string; variant?: string; contract: 'same' | 'adapter' | 'related';
  lessonSide?: LinkSide; labSide?: LinkSide; adapter?: string[];
};

export const linkSideRows: [keyof LinkSide, string][] = [
  ['call', 'Function'], ['inputs', 'Input'], ['result', 'Result'], ['errors', 'Errors'], ['data', 'Data'], ['runtime', 'How it runs'],
];

export const carriesCode = (link: LessonLabLink | undefined): link is LessonLabLink => !!link && link.contract !== 'related' && !!link.variant;

/** Lab code made from a lesson's code, exactly as the app and scripts/verify-lab-links.py make it. */
export function composeLabCode(header: string[], link: LessonLabLink, lessonTitle: string, code: string): string {
  let text = header.join('\n').replaceAll('{lesson}', () => lessonTitle) + '\n\n' + code.trimEnd() + '\n';
  if (link.contract === 'adapter' && link.adapter) text += '\n\n' + link.adapter.join('\n') + '\n';
  return text;
}

/**
 * Whether the code saved in a Lab is the learner's own work, which lesson code never replaces
 * without asking: not the starter, not the code arriving now and not code received from a lesson before.
 */
export function labDraftChanged(saved: string | null, starter: string, incoming: string, received: string | null): boolean {
  return saved !== null && saved !== starter && saved !== incoming && saved !== received;
}

/** Kept in this tab's sessionStorage from the lesson page until the Lab page reads it. */
export type LabHandoff = { link: string; lab: string; lesson: string; code: string };
export const LAB_HANDOFF_KEY = 'pythilo:lab:handoff';
export const labDraftKey = (lab: string) => `pythilo:lab:${lab}:v1:draft`;
/** The Lab code last made from a lesson's code, so the next one may replace it without asking. */
export const labReceivedKey = (lab: string) => `pythilo:lab:${lab}:v1:from-lesson`;

export function sendToLab(handoff: LabHandoff): boolean {
  try { sessionStorage.setItem(LAB_HANDOFF_KEY, JSON.stringify(handoff)); return true; } catch { return false; }
}

/** The lesson code waiting for this Lab, taken once so a reload does not bring it in again. */
export function takeHandoff(lab: string): LabHandoff | null {
  try {
    const value = JSON.parse(sessionStorage.getItem(LAB_HANDOFF_KEY) ?? 'null') as LabHandoff | null;
    if (!value || value.lab !== lab || typeof value.code !== 'string') return null;
    sessionStorage.removeItem(LAB_HANDOFF_KEY);
    return value;
  } catch { return null; }
}
