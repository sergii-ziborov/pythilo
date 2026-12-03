import { test, before } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { loadPyodide } from "pyodide";
import { LESSON_SHIM, RUNNER_SOURCE, SHIM_ROOT } from "../lib/python-runner.ts";
import { allLabs, labFiles, lessonLabLink, lessonLabLinks, lessonLinkHeader, readLabResult } from "../lib/browser-labs.ts";
import { carriesCode, composeLabCode, labDraftChanged } from "../lib/lab-handoff.ts";

// Lesson code in a Lab, as "Try my code in the Lab" makes it, run by the browser's Lab engine.
const site = fileURLToPath(new URL("..", import.meta.url));
const repository = new URL("../../", import.meta.url);
const source = JSON.parse(readFileSync(new URL("Pythilo/PythonRuntime/pythilo_runtime/labcode/lesson-links.json", repository), "utf8"));
const lessons = new Map(JSON.parse(readFileSync(new URL("../content/courses.json", import.meta.url), "utf8")).courses.flatMap(course => course.lessons.map(lesson => [lesson.id, lesson])));
const lock = new URL("../public/pyodide/pyodide-lock.json", import.meta.url);
let runner, out = "", err = "";

before(async () => {
  const pyodide = await loadPyodide({ indexURL: site + "node_modules/pyodide/", ...(existsSync(lock) ? { lockFileURL: fileURLToPath(lock), packageCacheDir: site + "public/pyodide/" } : {}) });
  pyodide.setStdout({ write: bytes => { out += new TextDecoder().decode(bytes); return bytes.length; } });
  pyodide.setStderr({ write: bytes => { err += new TextDecoder().decode(bytes); return bytes.length; } });
  pyodide.FS.mkdirTree(SHIM_ROOT + "/pythilo_runtime");
  pyodide.FS.writeFile(SHIM_ROOT + "/pythilo_runtime/__init__.py", LESSON_SHIM);
  pyodide.runPython(`import sys, types\nsys.path.append(${JSON.stringify(SHIM_ROOT)})\nm = types.ModuleType("_pythilo_links")\nexec(compile(${JSON.stringify(RUNNER_SOURCE)}, "<pythilo>", "exec"), m.__dict__)\nsys.modules["_pythilo_links"] = m`);
  runner = pyodide.pyimport("_pythilo_links");
});

function trace(lab, code) {
  out = err = "";
  const response = JSON.parse(runner.run(JSON.stringify(labFiles(lab, code)), "main.py"));
  assert.equal(response.exitCode, 0, err);
  return readLabResult(out);
}
const labCode = (link, code) => composeLabCode(lessonLinkHeader, link, lessons.get(link.lesson).title, code ?? lessons.get(link.lesson).solution);
const failing = report => report.checks.filter(check => !check.ok).map(check => check.name);

test("the site reads the same links as the app, and every Lab's lessons have one", () => {
  assert.deepEqual(lessonLabLinks, source.links);
  assert.deepEqual(lessonLinkHeader, source.header);
  for (const lab of allLabs) {
    for (const lesson of lab.lessons ?? []) assert.ok(lessonLabLink(lesson, lab.id), `${lesson}@${lab.id}`);
  }
  for (const link of lessonLabLinks) {
    assert.ok(lessons.has(link.lesson), link.id);
    const lab = allLabs.find(item => item.id === link.lab);
    if (lab) assert.ok(lab.lessons.includes(link.lesson), link.id);
    if (lab && carriesCode(link)) assert.ok(lab.variants.some(variant => variant.id === link.variant), link.id);
  }
  assert.deepEqual(lessonLabLinks.filter(link => link.contract === "adapter").map(link => link.id), ["topological-order@topological", "bellman-ford@bellmanford"]);
});

test("Lab code from a lesson has one fixed shape, with the adapter in plain sight", () => {
  // The same text is expected by scripts/verify-lab-links.py and PythiloTests/LessonLabLinkTests.swift.
  const link = lessonLabLink("bellman-ford", "bellmanford");
  assert.equal(composeLabCode(lessonLinkHeader, link, "Title", "x = 1\n\n\n"),
    `# From the lesson "Title".\n# Edits here stay in this Lab. Your lesson code does not change.\n\nx = 1\n\n\n${link.adapter.join("\n")}\n`);
  assert.equal(composeLabCode(lessonLinkHeader, lessonLabLink("dependency-order", "topological"), "Costs $& more", "x = 1\n"),
    `# From the lesson "Costs $& more".\n# Edits here stay in this Lab. Your lesson code does not change.\n\nx = 1\n`);
});

test("lesson code never silently replaces Lab code the learner changed", () => {
  const starter = "def f():\n    pass\n", incoming = "# lesson\n";
  assert.equal(labDraftChanged(null, starter, incoming, null), false, "nothing saved yet");
  assert.equal(labDraftChanged(starter, starter, incoming, null), false, "still the starter");
  assert.equal(labDraftChanged(incoming, starter, incoming, null), false, "already this code");
  assert.equal(labDraftChanged("# earlier lesson code\n", starter, incoming, "# earlier lesson code\n"), false, "lesson code not edited in the Lab");
  assert.equal(labDraftChanged("# mine\n", starter, incoming, "# earlier lesson code\n"), true);
  assert.equal(labDraftChanged("# mine\n", starter, incoming, null), true);
});

test("each adapted lesson solution traces and passes its Lab in the browser engine", () => {
  for (const link of lessonLabLinks.filter(item => item.contract === "adapter" || item.id === "dependency-order@topological")) {
    const report = trace(link.lab, labCode(link));
    assert.equal(report.correct, true, `${link.id}: ${report.message}`);
    assert.equal(report.truncated, false, link.id);
    assert.ok(report.frames.length >= 3, link.id);
    // The steps come from the learner's own function, not only from the adapter.
    const own = lessons.get(link.lesson).solution.split("\n").map(line => line.trim()).filter(Boolean);
    assert.ok(report.frames.some(frame => own.includes(frame.code) && !link.adapter?.includes(frame.code)), link.id);
  }
});

test("topological: the lesson's order passes, a cycle gives None, and wrong code fails visibly", () => {
  const link = lessonLabLink("topological-order", "topological");
  const report = trace("topological", labCode(link));
  assert.deepEqual(report.checks.map(check => check.name), ["dependency order", "cycle", "empty graph", "chain", "disconnected graph"]);
  const starter = trace("topological", labCode(link, lessons.get(link.lesson).starter));
  assert.equal(starter.correct, false);
  assert.ok(failing(starter).includes("dependency order"));
  const noCycleCheck = "def build_order(needs):\n    order, seen = [], set()\n    def visit(task):\n        if task in seen:\n            return\n        seen.add(task)\n        for dependency in needs.get(task, []):\n            visit(dependency)\n        order.append(task)\n    for task in needs:\n        visit(task)\n    return order\n";
  const wrong = trace("topological", labCode(link, noCycleCheck));
  assert.deepEqual(failing(wrong), ["cycle"]);
  assert.match(wrong.message, /expected None/);
});

test("Bellman-Ford: unreachable nodes become infinity and a missing cycle check fails visibly", () => {
  const link = lessonLabLink("bellman-ford", "bellmanford");
  const report = trace("bellmanford", labCode(link));
  assert.deepEqual(report.checks.map(check => check.name), ["negative edge", "reachable negative cycle", "unreachable cycle ignored", "single node"]);
  const solution = lessons.get(link.lesson).solution;
  const noCyclePass = solution.split("    for u, v, cost in edges:\n        if u in best")[0] + "    return best\n";
  const wrong = trace("bellmanford", labCode(link, noCyclePass));
  assert.deepEqual(failing(wrong), ["reachable negative cycle"]);
  assert.ok(wrong.message.length > 10);
});
