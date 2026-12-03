#!/usr/bin/env python3
"""Checks the links between lessons and Labs, and runs lesson code in the Labs.

The links live in Pythilo/PythonRuntime/pythilo_runtime/labcode/lesson-links.json,
which the app and the website both read. This script keeps that file in step with
the courses, the Lab catalogue and each Lab's "lessons" list, then runs every
lesson's official solution as Lab code: unchanged where the contract is the same,
and with its visible adapter where it is not.

The Labs run on their own engine (labs_engine.run, the "lab_run" job that
PythiloTests/LabsTests.swift submits on a device), here in python3 with the app's
native event hook replaced by a list. Nothing is installed. Labs that need PyTorch
run only when python3 can import torch; otherwise their answer must equal the
lesson's solution, as LabsTests checks on a device.

Usage: python3 scripts/verify-lab-links.py [-v]
"""

import json
import re
import sys
import types
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "Pythilo" / "PythonRuntime"
LABCODE = RUNTIME / "pythilo_runtime" / "labcode"
COURSES = ROOT / "Pythilo" / "Resources" / "Courses"
CATALOG_SWIFT = ROOT / "Pythilo" / "UI" / "Labs" / "LabCatalog.swift"
SIDE_FIELDS = ("call", "inputs", "result", "errors", "data", "runtime")

EVENTS = []
_hook = types.ModuleType("_pythilo")
_hook.emit = lambda kind, text: EVENTS.append((kind, json.loads(text)))
sys.modules["_pythilo"] = _hook
sys.path.insert(0, str(RUNTIME))

from pythilo_runtime import labs_engine  # noqa: E402
from pythilo_runtime import labs_extended  # noqa: E402

LINKS_FILE = json.loads((LABCODE / "lesson-links.json").read_text(encoding="utf-8"))
LINKS = LINKS_FILE["links"]
LESSONS = {}
for _path in sorted(COURSES.glob("*.json")):
    _course = json.loads(_path.read_text(encoding="utf-8"))
    for _lesson in _course["lessons"]:
        LESSONS.setdefault(_lesson["id"], []).append((_course["id"], _lesson))
EXPANDED = {lab["id"]: lab for lab in json.loads((LABCODE / "catalog-expansion.json").read_text(encoding="utf-8"))}
_swift = CATALOG_SWIFT.read_text(encoding="utf-8")
_block = _swift.split("private static let classicLessons")[1].split("static let all")[0]
CLASSIC_LESSONS = {m.group(1): re.findall(r'"([^"]+)"', m.group(2)) for m in re.finditer(r'"(\w+)": \[([^\]]*)\]', _block)}
CLASSIC_VARIANTS = {
    m.group(1): re.findall(r'LabVariant\(id: "(\w+)"', m.group(2))
    for m in re.finditer(r'LabInfo\(id: "(\w+)"(.*?)(?=\n\s*LabInfo\(id:|\n\s*// |\n    \]\n)', _swift, re.S)
}
try:
    import torch  # noqa: F401
    HAS_TORCH = True
except ImportError:
    HAS_TORCH = False


def lesson(lesson_id):
    return LESSONS[lesson_id][0][1]


def link(link_id):
    return next(item for item in LINKS if item["id"] == link_id)


def variants(lab_id):
    if lab_id in EXPANDED:
        return [variant["id"] for variant in EXPANDED[lab_id]["variants"]]
    return CLASSIC_VARIANTS.get(lab_id, [])


def compose(item, title, code):
    """Lab code made from a lesson's code, exactly as the app and the website make it."""
    header = "\n".join(LINKS_FILE["header"]).replace("{lesson}", title)
    text = header + "\n\n" + code.rstrip() + "\n"
    if item["contract"] == "adapter":
        text += "\n\n" + "\n".join(item["adapter"]) + "\n"
    return text


def lab_code(item, code=None):
    found = lesson(item["lesson"])
    return compose(item, found["title"], found["solution"] if code is None else code)


def run_lab(lab_id, variant, source):
    """One "lab_run" job on the Lab engine; returns its lab_frames payload."""
    EVENTS.clear()
    labs_engine.run({"id": "verify", "lab": lab_id, "variant": variant, "source": source})
    frames = [payload for kind, payload in EVENTS if kind == "lab_frames"]
    assert frames, f"{lab_id}.{variant}: the engine sent no lab_frames"
    return frames[-1]


def namespace(item, code=None):
    """The Lab file's names after loading, as the engine loads it."""
    spec = labs_engine.spec(item["lab"], item["variant"])
    return labs_engine.load(lab_code(item, code), spec["file"], spec["names"], spec.get("inject", {}).copy())


def lab_answer(lab_id, variant="practice"):
    source = (LABCODE / f"{lab_id}.{variant}.answer.py").read_text(encoding="utf-8")
    spec = labs_engine.spec(lab_id, variant)
    return labs_engine.load(source, spec["file"], spec["names"])


def failed(payload):
    return {check["name"]: check["message"] for check in payload["checks"] if not check["ok"]}


class Metadata(unittest.TestCase):
    def test_ids_are_unique_and_name_both_ends(self):
        ids = [item["id"] for item in LINKS]
        self.assertEqual(len(ids), len(set(ids)))
        for item in LINKS:
            self.assertEqual(item["id"], f'{item["lesson"]}@{item["lab"]}')

    def test_links_and_lessons_lists_name_the_same_pairs(self):
        listed = {(name, lab) for lab, names in CLASSIC_LESSONS.items() for name in names}
        listed |= {(name, lab_id) for lab_id, lab in EXPANDED.items() for name in lab.get("lessons", [])}
        self.assertEqual({(item["lesson"], item["lab"]) for item in LINKS}, listed)

    def test_every_lesson_lab_and_variant_exists(self):
        for item in LINKS:
            self.assertIn(item["lesson"], LESSONS, item["id"])
            self.assertEqual(len(LESSONS[item["lesson"]]), 1, f'{item["lesson"]} is in more than one course')
            self.assertTrue(item["lab"] in EXPANDED or item["lab"] in CLASSIC_LESSONS, item["id"])
            if "variant" in item:
                self.assertIn(item["variant"], variants(item["lab"]), item["id"])

    def test_each_contract_carries_what_it_needs(self):
        for item in LINKS:
            self.assertIn(item["contract"], ("same", "adapter", "related"), item["id"])
            if item["contract"] == "related":
                self.assertFalse({"variant", "adapter", "lessonSide", "labSide"} & set(item), item["id"])
                continue
            self.assertIn("variant", item, item["id"])
            if item["contract"] == "same":
                self.assertFalse({"adapter", "lessonSide", "labSide"} & set(item), item["id"])
                continue
            for side in ("lessonSide", "labSide"):
                self.assertEqual(set(item[side]), set(SIDE_FIELDS), item["id"])
                for field in SIDE_FIELDS:
                    self.assertGreater(len(item[side][field]), 10, f'{item["id"]} {side}.{field}')
            self.assertNotEqual(item["lessonSide"]["call"], item["labSide"]["call"])
            names = [name for name, _ in labs_engine.spec(item["lab"], item["variant"])["names"]]
            self.assertTrue(any(line.startswith(f"def {name}(") for line in item["adapter"] for name in names), item["id"])

    def test_the_adapter_and_the_lesson_code_stay_visible(self):
        for item in LINKS:
            if item["contract"] == "related":
                continue
            code = lab_code(item)
            self.assertIn(lesson(item["lesson"])["solution"].rstrip(), code)
            self.assertIn(f'"{lesson(item["lesson"])["title"]}"', code.splitlines()[0])
            for line in item.get("adapter", []):
                self.assertIn(line, code.splitlines())

    def test_lab_code_has_one_fixed_shape(self):
        # The same text is expected by site/tests/lab-links.test.mjs and PythiloTests/LessonLabLinkTests.swift.
        expected = (
            '# From the lesson "Title".\n'
            "# Edits here stay in this Lab. Your lesson code does not change.\n"
            "\n"
            "x = 1\n"
            "\n"
            "\n"
            + "\n".join(link("bellman-ford@bellmanford")["adapter"])
            + "\n"
        )
        self.assertEqual(compose(link("bellman-ford@bellmanford"), "Title", "x = 1\n\n\n"), expected)
        self.assertEqual(compose(link("dependency-order@topological"), "Costs $& more", "x = 1\n"),
                         '# From the lesson "Costs $& more".\n# Edits here stay in this Lab. Your lesson code does not change.\n\nx = 1\n')


class LessonCodeRunsInItsLab(unittest.TestCase):
    def test_every_official_solution_passes_and_traces(self):
        problems, skipped = [], []
        for item in LINKS:
            if item["contract"] == "related":
                continue
            if EXPANDED.get(item["lab"], {}).get("runtime") == "pytorch" and not HAS_TORCH:
                answer = (LABCODE / f'{item["lab"]}.{item["variant"]}.answer.py').read_text(encoding="utf-8")
                if answer != lesson(item["lesson"])["solution"]:
                    problems.append(f'{item["id"]}: the Lab answer differs from the lesson solution')
                skipped.append(item["id"])
                continue
            payload = run_lab(item["lab"], item["variant"], lab_code(item))
            if not payload["correct"]:
                problems.append(f'{item["id"]}: {payload["message"]}')
            if len(payload["frames"]) < 3:
                problems.append(f'{item["id"]}: only {len(payload["frames"])} trace steps')
        if skipped:
            print(f"\n{len(skipped)} PyTorch links checked by text only; python3 here cannot import torch.", file=sys.stderr)
        self.assertEqual(problems, [], "\n".join(problems))

    def test_related_lessons_really_ask_for_other_code(self):
        # A lesson marked "related" whose code passes a variant should be "same" instead.
        for item in LINKS:
            if item["contract"] != "related" or item["lab"] not in labs_engine.MODULES:
                continue
            for variant in variants(item["lab"]):
                payload = run_lab(item["lab"], variant, lesson(item["lesson"])["solution"])
                self.assertFalse(payload["correct"], f'{item["id"]} passes {item["lab"]}.{variant}')


class TopologicalThroughTheAdapter(unittest.TestCase):
    item = link("topological-order@topological")

    def setUp(self):
        self.task_order = namespace(self.item)["task_order"]
        self.reference = lab_answer("topological")["task_order"]

    def assert_valid(self, graph, got):
        self.assertIsNone(labs_extended.topo_check(got, (graph,)), got)

    def test_a_dependency_chain(self):
        graph = {"fetch": ["build"], "build": ["test"], "test": []}
        self.assertEqual(self.task_order(graph), ["fetch", "build", "test"])
        self.assert_valid(graph, self.task_order(graph))

    def test_a_cycle_gives_none(self):
        self.assertIsNone(self.task_order({"a": ["b"], "b": ["a"]}))
        self.assertIsNone(self.task_order({"a": ["b"], "b": ["c"], "c": ["a"], "d": []}))
        self.assertIsNone(self.reference({"a": ["b"], "b": ["a"]}))

    def test_a_disconnected_graph(self):
        graph = {"a": ["b"], "b": [], "x": ["y"], "y": [], "solo": []}
        got = self.task_order(graph)
        self.assertEqual(sorted(got), sorted(graph))
        self.assert_valid(graph, got)

    def test_different_valid_orders_are_both_accepted(self):
        graph = {"x": [], "a": ["x"], "b": []}
        ours, theirs = self.task_order(graph), self.reference(graph)
        self.assertNotEqual(ours, theirs)
        self.assert_valid(graph, ours)
        self.assert_valid(graph, theirs)

    def test_edges_keep_their_meaning(self):
        # graph["a"] == ["b"]: a comes before b. The adapter must not turn that around.
        self.assertEqual(self.task_order({"b": [], "a": ["b"]}), ["a", "b"])

    def test_the_lab_checks_pass_and_the_tracer_follows_the_lesson_code(self):
        payload = run_lab("topological", "practice", lab_code(self.item))
        self.assertTrue(payload["correct"], payload["message"])
        self.assertEqual([check["name"] for check in payload["checks"]],
                         ["dependency order", "cycle", "empty graph", "chain", "disconnected graph"])
        self.assertGreaterEqual(len(payload["frames"]), 3)
        lines = lab_code(self.item).splitlines()
        body = lesson(self.item["lesson"])["solution"].splitlines()
        start = lines.index(body[0]) + 1
        inside = [frame for frame in payload["frames"] if frame["line"] and start <= frame["line"] < start + len(body)]
        self.assertTrue(inside, "no trace step falls inside the lesson's own code")
        self.assertTrue(any(frame["code"] == "order.append(task)" for frame in inside))
        self.assertTrue(any(panel.get("title") == "needs" for frame in payload["frames"] for panel in frame["panels"]))

    def test_a_wrong_build_order_fails_visibly(self):
        starter = lesson(self.item["lesson"])["starter"]
        payload = run_lab("topological", "practice", lab_code(self.item, starter))
        self.assertFalse(payload["correct"])
        self.assertIn("dependency order", failed(payload))
        self.assertTrue(payload["message"])

        no_cycle_check = (
            "def build_order(needs):\n"
            "    order, seen = [], set()\n"
            "    def visit(task):\n"
            "        if task in seen:\n"
            "            return\n"
            "        seen.add(task)\n"
            "        for dependency in needs.get(task, []):\n"
            "            visit(dependency)\n"
            "        order.append(task)\n"
            "    for task in needs:\n"
            "        visit(task)\n"
            "    return order\n"
        )
        payload = run_lab("topological", "practice", lab_code(self.item, no_cycle_check))
        self.assertEqual(list(failed(payload)), ["cycle"])
        self.assertIn("expected None", failed(payload)["cycle"])

        reversed_order = no_cycle_check.replace("return order", "return order[::-1]")
        payload = run_lab("topological", "practice", lab_code(self.item, reversed_order))
        self.assertIn("dependency order", failed(payload))
        self.assertIn("before its prerequisite", failed(payload)["dependency order"])


class BellmanFordThroughTheAdapter(unittest.TestCase):
    item = link("bellman-ford@bellmanford")
    inf = float("inf")

    def setUp(self):
        self.shortest = namespace(self.item)["shortest"]
        self.reference = lab_answer("bellmanford")["shortest"]

    def both(self, *args):
        ours, theirs = self.shortest(*args), self.reference(*args)
        self.assertEqual(ours, theirs, args)
        return ours

    def test_a_negative_edge(self):
        self.assertEqual(self.both(3, [(0, 1, 4), (0, 2, 2), (2, 1, -3)], 0), [0, -1, 2])

    def test_an_unreachable_node_is_infinite(self):
        self.assertEqual(self.both(4, [(0, 1, 2), (1, 2, -1), (3, 0, 1)], 0), [0, 2, 1, self.inf])

    def test_a_reachable_negative_cycle_gives_none(self):
        self.assertIsNone(self.both(3, [(0, 1, 1), (1, 2, -2), (2, 1, 1)], 0))

    def test_an_unreachable_negative_cycle_changes_nothing(self):
        self.assertEqual(self.both(4, [(0, 1, 5), (2, 3, -3), (3, 2, 1)], 0), [0, 5, self.inf, self.inf])

    def test_edges_keep_their_direction(self):
        # (1, 0, 1) leads from 1 to 0, so 1 stays unreachable from 0.
        self.assertEqual(self.both(2, [(1, 0, 1)], 0), [0, self.inf])

    def test_the_lab_checks_pass_and_the_tracer_follows_the_lesson_code(self):
        payload = run_lab("bellmanford", "practice", lab_code(self.item))
        self.assertTrue(payload["correct"], payload["message"])
        self.assertEqual([check["name"] for check in payload["checks"]],
                         ["negative edge", "reachable negative cycle", "unreachable cycle ignored", "single node"])
        self.assertGreaterEqual(len(payload["frames"]), 3)
        self.assertTrue(any(frame["code"] == "best[v] = best[u] + cost" for frame in payload["frames"]))
        self.assertTrue(any(panel.get("title") == "best" for frame in payload["frames"] for panel in frame["panels"]))

    def test_a_wrong_bellman_ford_fails_visibly(self):
        solution = lesson(self.item["lesson"])["solution"]
        no_cycle_pass = solution.split("    for u, v, cost in edges:\n        if u in best")[0] + "    return best\n"
        payload = run_lab("bellmanford", "practice", lab_code(self.item, no_cycle_pass))
        self.assertEqual(list(failed(payload)), ["reachable negative cycle"])

        big_number = solution.replace("best = {start: 0}", "best = {node: 10**9 for node in nodes}\n    best[start] = 0")
        payload = run_lab("bellmanford", "practice", lab_code(self.item, big_number))
        self.assertIn("negative edge", failed(payload))
        self.assertIn("unreachable cycle ignored", failed(payload))
        self.assertIn("expected", failed(payload)["negative edge"])


if __name__ == "__main__":
    unittest.main(verbosity=2 if "-v" in sys.argv else 1, argv=[sys.argv[0]])
