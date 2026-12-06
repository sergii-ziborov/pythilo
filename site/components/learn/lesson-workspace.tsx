"use client";

import Link from "next/link";
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { usePythonRuntime, type PythonRuntime } from "@/components/python/use-python-runtime";
import { PlainEditor } from "@/components/python/plain-editor";
import { InputLine, RunFooter, Transcript } from "@/components/python/run-output";
import { BROWSER_RUNTIME, PYODIDE_VERSION, explainRuntimeError, type LessonCheckResult } from "@/lib/python-runtime";
import { keepLessonDraft, lessonKeptDrafts, markPassed, openLessonDraft, readProgress, writeDraft } from "./progress";
import { passedRevision, type KeptDraft } from "@/lib/learn-progress";
import { browserSourceMissing } from "@/lib/python-source-support";

type Owner = "solution" | `example:${number}`;
type LessonContextValue = { python: PythonRuntime; owner: Owner | null; run: (owner: Owner, code: string) => void; code: () => string };
const LessonContext = createContext<LessonContextValue | null>(null);
/** Reads the code in the lesson's editor at the moment it is called, for "Try my code in the Lab". */
export const useLessonCode = () => useContext(LessonContext)?.code;

export type LessonSection = { chip: string; title: string; content: ReactNode };
type Props = {
  course: string; lesson: string; breadcrumb: { courseTitle: string; lessonTitle: string }; position: string;
  /** The revision of the lesson's task. Code written for an earlier one is kept aside. */
  revision: number;
  sections: LessonSection[]; task: ReactNode; starter: string; checks: { name: string; code: string }[]; hints: ReactNode[]; explanation: ReactNode;
  next: { href: string; title: string } | null; missing: string[]; packages: string[];
  practice?: ReactNode;
};

/** "Run example" under a code block in the reading. Its output appears under the block. */
export function ExampleBlock({ code, index, children }: { code: string; index: number; children: ReactNode }) {
  const context = useContext(LessonContext)!, mine = context.owner === `example:${index}`, python = context.python;
  const missing = useMemo(() => browserSourceMissing(code), [code]);
  return <figure className="example">
    {children}
    <button type="button" className="example-run" disabled={context.python.busy || missing.length > 0} onClick={() => context.run(`example:${index}`, code)}><svg width="12" height="14" viewBox="0 0 14 16" fill="currentColor" aria-hidden="true"><path d="M1 1.8c0-.8.9-1.3 1.6-.9l10 6.2c.6.4.6 1.4 0 1.8l-10 6.2c-.7.4-1.6-.1-1.6-.9z" /></svg>{missing.length ? "App required" : mine && python.busy ? python.stage || "Running…" : "Run example"}</button>
    {missing.length ? <figcaption className="example-output">This example uses {missing.join(" and ")}. Run it in the Pythilo app, where these features are available.</figcaption> : null}
    {mine && !missing.length && (python.transcript.length || python.result) ? <figcaption className="example-output">
      <Transcript parts={python.transcript} empty="(no output)" />
      {python.waitingForInput ? <InputLine onSubmit={python.provideInput} /> : null}
      {python.result && !python.busy ? <RunFooter result={python.result} /> : null}
    </figcaption> : null}
  </figure>;
}

export function LessonWorkspace({ course, lesson, revision, breadcrumb, position, sections, task, starter, checks, hints, explanation, next, missing, packages, practice }: Props) {
  const python = usePythonRuntime();
  const [section, setSection] = useState(0), [owner, setOwner] = useState<Owner | null>(null);
  const [code, setCode] = useState(starter), [version, setVersion] = useState(0), [restored, setRestored] = useState(false);
  const [hintsShown, setHintsShown] = useState(0), [checked, setChecked] = useState<LessonCheckResult | null>(null), [failure, setFailure] = useState("");
  // The code the results shown ran on; code kept from earlier versions of the lesson; the revision passed.
  const [checkedCode, setCheckedCode] = useState<string | null>(null), [kept, setKept] = useState<KeptDraft[]>([]), [passedAt, setPassedAt] = useState<number | null>(null);
  const [changed, setChanged] = useState(false), [earlierOpen, setEarlierOpen] = useState(false), [copied, setCopied] = useState("");
  const [saveFailure, setSaveFailure] = useState("");
  const [ready, setReady] = useState(false);
  const blocked = missing.length > 0;
  const taskIndex = sections.length;
  const draft = useMemo(() => ({ course, lesson, revision, starter }), [course, lesson, revision, starter]);

  useEffect(() => {
    let active = true;
    setReady(false);
    void openLessonDraft(draft).then(opened => {
      if (!active) return;
      const own = opened.code !== null && opened.code !== starter;
      setCode(opened.code ?? starter);
      setVersion(value => value + 1);
      setRestored(own);
      setKept(opened.kept);
      setChanged(opened.migration.kind !== "none" || (!own && opened.kept.some(item => item.revision < draft.revision)));
      if (opened.migration.kind === "failed") setSaveFailure("This browser could not move your earlier draft.");
      setPassedAt(passedRevision(readProgress(), draft.course, draft.lesson));
    }).catch(() => {
      if (active) setSaveFailure("This browser could not open your saved draft.");
    }).finally(() => {
      if (active) setReady(true);
    });
    return () => { active = false; };
  }, [draft, starter]);
  const save = useCallback(async (value: string) => {
    const saved = await writeDraft(draft, value === starter ? null : value);
    setSaveFailure(saved ? "" : "This browser could not save to this lesson version. Your existing draft was protected.");
    if (!saved) setKept(lessonKeptDrafts(draft.course, draft.lesson));
    return saved;
  }, [draft, starter]);
  const change = useCallback((value: string) => {
    if (!ready) return;
    setCode(value);
    void save(value);
  }, [ready, save]);
  const run = useCallback((who: Owner, source: string) => {
    setOwner(who); setFailure("");
    if (who === "solution") setChecked(null);
    void python.run("run", { "solution.py": source }, "solution.py", "").catch(error => { if (!/^Stopped/.test(error.message)) setFailure(error.message); });
  }, [python]);
  const check = async () => {
    const source = code;
    setOwner("solution"); setFailure(""); setChecked(null); setCheckedCode(null);
    try {
      const result = await python.checkLesson(source, checks);
      setChecked(result); setCheckedCode(source);
      if (!result.stopped && !result.error && result.results.length && result.results.every(item => item.ok)) { await markPassed(course, lesson, revision); setPassedAt(passedRevision(readProgress(), course, lesson)); setSection(taskIndex); }
    } catch (error) { if (!/^Stopped/.test(error instanceof Error ? error.message : "")) setFailure(error instanceof Error ? error.message : String(error)); }
  };
  const codeNow = useRef(code); codeNow.current = code;
  const context = useMemo(() => ({ python, owner, run, code: () => codeNow.current }), [python, owner, run]);
  const passed = checked && !checked.stopped && !checked.error && checked.results.length > 0 && checked.results.every(item => item.ok);
  const failed = checked?.results.filter(item => !item.ok) ?? [];
  const solutionOutput = owner === "solution";
  const missingText = missing.join(" and ");
  const stale = checked !== null && checkedCode !== null && checkedCode !== code;
  const passedEarlier = passedAt !== null && passedAt < revision;
  const copy = (item: KeptDraft) => { void navigator.clipboard?.writeText(item.code).then(() => setCopied(item.key), () => {}); };
  /** Puts kept code back in the editor. Code of the learner's own there is kept first. */
  const putBack = async (item: KeptDraft) => {
    const own = code !== starter && code !== item.code;
    if (!window.confirm(`Put this code back in the editor? Check runs it against the lesson as it is now.${own ? " The code in the editor now is kept here, so you can come back to it." : ""}`)) return;
    if (own && !await keepLessonDraft(course, lesson, revision, code)) { window.alert("The code in the editor could not be kept in this browser, so nothing was replaced."); return; }
    if (!await save(item.code)) return;
    setCode(item.code); setVersion(value => value + 1); setChanged(false);
    setKept(lessonKeptDrafts(course, lesson));
  };

  return <LessonContext.Provider value={context}>
    <div className="lesson-shell">
      <header className="lesson-header">
        <Link href="/" className="brand"><span aria-hidden="true" className="brand-mark" style={{ width: 28, height: 28, fontSize: 12 }}>py</span>Pythilo</Link>
        <nav aria-label="Breadcrumb" className="lesson-breadcrumb"><Link href="/learn/">Learn</Link> / <Link href={`/learn/${course}/`}>{breadcrumb.courseTitle}</Link> / <span>{breadcrumb.lessonTitle}</span></nav>
        <span className="lesson-position">{position} · progress kept in this browser</span>
      </header>
      <div className="lesson">
        <article className="lesson-reading">
          {practice}
          <nav aria-label="Lesson parts" className="lesson-chips">
            {sections.map((item, index) => <button key={index} type="button" aria-current={section === index ? "step" : undefined} onClick={() => setSection(index)}><span>{index + 1}</span>{item.chip}</button>)}
            <button type="button" aria-current={section === taskIndex ? "step" : undefined} onClick={() => setSection(taskIndex)}>Your task</button>
          </nav>
          {sections.map((item, index) => <section key={index} hidden={section !== index} aria-labelledby={`part-${index}`}>
            {/* One h1 per page: the first part carries the lesson's title. */}
            {index === 0 ? <h1 id="part-0">{item.title}</h1> : <h2 id={`part-${index}`} className="lesson-part-title">{item.title}</h2>}
            <div className="lesson-prose">{item.content}</div>
            <div className="lesson-continue"><button type="button" className="pill-button" onClick={() => setSection(index + 1)}>{index + 1 < sections.length ? `Next: ${sections[index + 1].chip}` : "Next: Your task"}</button></div>
          </section>)}
          <section hidden={section !== taskIndex} aria-labelledby="part-task">
            <h2 id="part-task" className="lesson-part-title">Your task</h2>
            <div className="lesson-prose"><p>{task}</p>
              {hintsShown ? <><h2>Hints</h2><ol>{hints.slice(0, hintsShown).map((hint, index) => <li key={index}>{hint}</li>)}</ol></> : null}
              {passed ? <><h2>Why it works</h2>{explanation}</> : <p className="storage-note">The explanation opens here once every check passes.</p>}
            </div>
          </section>
        </article>
        <section aria-label="Your solution" className="lesson-solution">
          <div className="lesson-task">
            <div className="label">Your task</div>
            <p>{task}</p>
            {blocked ? <p className="lesson-blocked" role="note">This lesson uses {missingText}, which Python in this browser does not include. Read it here, and run and check it in the Pythilo app on iPhone or iPad.</p>
              : packages.length ? <p className="field-note">The first run loads {packages.map(name => name === "numpy" ? "NumPy" : name).join(", ")} into this browser.</p> : null}
            {restored ? <p className="field-note">Your code from an earlier visit, kept in this browser. <button type="button" className="link-button" onClick={async () => { if (!await save(starter)) return; setCode(starter); setVersion(value => value + 1); setRestored(false); setChecked(null); }}>Start over</button></p> : null}
            {changed && kept.length ? <div className="lesson-notice" role="note">
              <p>This lesson changed since you last worked on it. Your earlier code is kept{passedEarlier ? ", and your pass of the earlier version still counts" : ""}.</p>
              <p><button type="button" className="link-button" aria-expanded={earlierOpen} onClick={() => setEarlierOpen(open => !open)}>{earlierOpen ? "Hide earlier code" : "View earlier code"}</button> · <button type="button" className="link-button" onClick={() => setChanged(false)}>Hide this note</button></p>
            </div> : <>
              {passedEarlier && !passed ? <p className="field-note">You passed an earlier version of this lesson, and that still counts. <button type="button" className="link-button" disabled={!ready || blocked || python.busy} onClick={() => void check()}>Check again</button></p> : null}
              {kept.length ? <p className="field-note"><button type="button" className="link-button" aria-expanded={earlierOpen} onClick={() => setEarlierOpen(open => !open)}>{earlierOpen ? "Hide your earlier code" : "Your earlier code"}</button></p> : null}
            </>}
            {earlierOpen && kept.length ? <div className="lesson-earlier">{kept.map(item => <figure key={item.key}>
              <figcaption>{item.revision < revision ? "Written for an earlier version of this lesson" : "Replaced in the editor"}</figcaption>
              <pre className="code-block"><code>{item.code}</code></pre>
              <div className="lesson-earlier-actions">
                <button type="button" className="pill-button" onClick={() => copy(item)}>{copied === item.key ? "Copied" : "Copy"}</button>
                <button type="button" className="pill-button" disabled={item.code === code} onClick={() => putBack(item)}>Put back in the editor</button>
              </div>
            </figure>)}</div> : null}
          </div>
          <div className="lesson-editor">{ready ? <PlainEditor value={code} onChange={change} label="Your solution" version={version} /> : <p role="status">Opening your draft…</p>}</div>
          <div className="lesson-results" aria-live="polite">
            {hintsShown ? <div className="lesson-hint"><strong>Hint {hintsShown} of {hints.length}</strong><p>{hints[hintsShown - 1]}</p></div> : null}
            {solutionOutput && python.busy ? <p className="output-stage" role="status">{python.stage}</p> : null}
            {saveFailure ? <p className="output-error" role="alert">{saveFailure}</p> : null}
            {failure ? <p className="output-error" role="alert">{failure}</p> : null}
            {checked && stale ? <p className="check-stale">Your code changed since this check. These results are for the earlier code. <button type="button" className="link-button" disabled={!ready || blocked || python.busy} onClick={() => void check()}>Check again</button></p> : null}
            {checked ? passed ? <div role="status" className={`check-card ok${stale ? " stale" : ""}`}>
              <strong>All {checked.results.length} checks passed</strong>
              <span>{checked.results.map(item => item.name).join(" · ")}</span>
              <small>Checked in this browser · Pyodide {PYODIDE_VERSION} · {(checked.durationMs / 1000).toFixed(2)} s</small>
            </div> : checked.stopped ? <div role="status" className="check-card">Stopped.</div> : <div role="status" className={`check-card fail${stale ? " stale" : ""}`}>
              <strong>{checked.error ? "Your code did not finish loading" : `${checked.results.length - failed.length} of ${checked.results.length} checks passed`}</strong>
              {checked.error ? <span className="check-message">{checked.error}</span> : <ul>{failed.map(item => <li key={item.name}><b>{item.name}</b><span className="check-message">{item.message}</span></li>)}</ul>}
              {explainRuntimeError([checked.error ?? "", ...failed.map(item => item.message)].join("\n")) ? <span>{explainRuntimeError([checked.error ?? "", ...failed.map(item => item.message)].join("\n"))}</span> : null}
              <small>Checked in this browser · {BROWSER_RUNTIME}</small>
            </div> : null}
            {solutionOutput && (python.transcript.length || (python.result && !checked)) ? <div className="lesson-output"><div className="label">Output</div><Transcript parts={python.transcript} empty="(no output)" />{python.result && !checked && !python.busy ? <RunFooter result={python.result} /> : null}</div> : null}
            {solutionOutput && python.waitingForInput ? <InputLine onSubmit={python.provideInput} /> : null}
          </div>
          <div className="lesson-bar">
            <button type="button" className="pill-button hint" disabled={hintsShown >= hints.length} onClick={() => setHintsShown(count => Math.min(hints.length, count + 1))}>Hint</button>
            {python.busy ? <button type="button" className="pill-button danger" onClick={python.stop}>Stop</button> : <button type="button" className="pill-button" disabled={!ready || blocked} onClick={() => run("solution", code)}>Run</button>}
            {next ? <Link href={next.href} className="lesson-next">Next: {next.title}</Link> : <Link href={`/learn/${course}/`} className="lesson-next">All lessons</Link>}
            <button type="button" className="lesson-check" disabled={!ready || blocked || python.busy} onClick={() => void check()}><svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12l5 5 9-10" /></svg>Check</button>
          </div>
        </section>
      </div>
    </div>
  </LessonContext.Provider>;
}
