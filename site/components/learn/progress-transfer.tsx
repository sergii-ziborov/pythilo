"use client";

import { useMemo, useState } from "react";
import { collectTransfer, decodeTransfer, encodeTransfer, mergeTransfer, type LearnTransfer } from "@/lib/learn-transfer";
import { withLearnStorage } from "./progress";

export function ProgressTransfer({ lessonIDs }: { lessonIDs: string[] }) {
  const known = useMemo(() => new Set(lessonIDs), [lessonIDs]);
  const [preview, setPreview] = useState<{ file: LearnTransfer; summary: ReturnType<typeof mergeTransfer> }>();
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);

  async function run(action: () => Promise<void>) {
    setStatus("");
    setBusy(true);
    try { await action(); }
    catch (error) { setStatus(error instanceof Error ? error.message : "The transfer could not be completed."); }
    finally { setBusy(false); }
  }

  async function exportFile() {
    const entries = await withLearnStorage(() => collectTransfer(localStorage, known));
    const file = await encodeTransfer(entries);
    const link = document.createElement("a");
    const url = URL.createObjectURL(file);
    link.href = url;
    link.download = "pythilo-learn.json";
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 30_000);
  }

  async function previewFile(file: File) {
    setPreview(undefined);
    const transfer = await decodeTransfer(file);
    const summary = await withLearnStorage(() => mergeTransfer(localStorage, known, transfer, false));
    setPreview({ file: transfer, summary });
  }

  async function mergeFile(transfer: LearnTransfer) {
    const result = await withLearnStorage(() => mergeTransfer(localStorage, known, transfer, true));
    window.dispatchEvent(new Event("pythilo-progress"));
    setPreview(undefined);
    setStatus(`Merged ${result.passes} pass records and ${result.drafts} draft copies.`);
  }

  return <details className="learn-transfer">
    <summary>Transfer learning progress</summary>
    <p>Move progress and lesson code between this browser and Pythilo using a JSON file. Imported drafts appear under Your earlier code in each lesson.</p>
    <p><button className="pill-button" type="button" disabled={busy} onClick={() => void run(exportFile)}>Export progress and drafts</button></p>
    <label>Choose a Pythilo transfer file <input type="file" accept=".json,application/json" disabled={busy} onChange={event => {
      const file = event.target.files?.[0];
      event.target.value = "";
      if (file) void run(() => previewFile(file));
    }} /></label>
    {preview ? <div>
      <p>{preview.summary.passes} pass records to add or update · {preview.summary.drafts} draft copies to keep</p>
      {preview.summary.unavailable > 0 ? <p>{preview.summary.unavailable} lesson records are unavailable in this version.</p> : null}
      <button className="pill-button" type="button" disabled={busy} onClick={() => void run(() => mergeFile(preview.file))}>Merge progress and drafts</button>
    </div> : null}
    {status ? <p role="status">{status}</p> : null}
  </details>;
}
