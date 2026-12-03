import Link from "next/link";
import { Fragment } from "react";
import type { CourseItem } from "@/lib/learn-catalog";

/** "Assumes what Python foundations covers", linking each course, from the course's prerequisites. */
export function Assumes({ course }: { course: Pick<CourseItem, "prerequisites"> }) {
  const list = course.prerequisites;
  if (!list.length) return <>No programming experience needed</>;
  return <>Assumes what {list.map((item, index) => <Fragment key={item.id}>
    {index === 0 ? null : index === list.length - 1 ? " and " : ", "}<Link href={`/learn/${item.id}/`}>{item.title}</Link>
  </Fragment>)} {list.length === 1 ? "covers" : "cover"}</>;
}

/** Where a course's exercises run, from the packages its lessons import. */
export function whereItRuns(course: Pick<CourseItem, "appCount" | "lessons" | "unit">): string {
  const total = course.lessons.length;
  if (!course.appCount) return "Runs in this browser";
  if (course.appCount === total) return "Runs in the Pythilo app";
  return `${total - course.appCount} of ${total} ${course.unit}s run in this browser, the rest in the app`;
}
