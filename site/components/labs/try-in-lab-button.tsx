"use client";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { useLessonCode } from "@/components/learn/lesson-workspace";
import { sendToLab } from "@/lib/lab-handoff";

/** Takes the code in the lesson's editor, as it is now, to the Lab. The lesson's draft stays where it is. */
export function TryInLabButton({ link, lab, lesson, note }: { link: string; lab: string; lesson: string; note: string }) {
  const router = useRouter(), code = useLessonCode(), [blocked, setBlocked] = useState(false);
  if (!code) return null;
  return <>{" "}<button type="button" className="pill-button try-in-lab" onClick={() => {
    if (sendToLab({ link, lab, lesson, code: code() })) router.push(`/labs/${lab}/`); else setBlocked(true);
  }}>Try my code in the Lab →</button>
    {note ? <small className="try-in-lab-note">{note}</small> : null}
    {blocked ? <small className="try-in-lab-note" role="alert">This browser does not let the page pass your code to the Lab. Copy it from the editor into the Lab instead.</small> : null}</>;
}
