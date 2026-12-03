import { allLabs, lessonLabLink } from "@/lib/browser-labs";
import { carriesCode } from "@/lib/lab-handoff";
import { TryInLabButton } from "./try-in-lab-button";

/**
 * "Try my code in the Lab" beside a lesson's Lab link, when the lesson's code can run in that
 * Lab in this browser. Where the Lab asks for a different function, the note says which.
 */
export function TryInLab({ lesson, lab }: { lesson: string; lab: string }) {
  const link = lessonLabLink(lesson, lab), info = allLabs.find(item => item.id === lab);
  if (!carriesCode(link) || !info || info.runtime === "pytorch") return null;
  const note = link.contract === "adapter" && link.labSide && link.lessonSide
    ? `The Lab calls ${link.labSide.call}. An adapter you can read calls your ${link.lessonSide.call}.` : "";
  return <TryInLabButton link={link.id} lab={lab} lesson={lesson} note={note} />;
}
