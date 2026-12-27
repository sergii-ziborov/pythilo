import Foundation

struct ProjectTemplate: Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let systemImage: String
    let files: [String: String]

    var requiredPacks: [String] {
        if id.hasPrefix("finetune-") { return ["runtime-torch", "assets-finetune-data", "assets-bert-weights"] }
        return switch id {
        case "torch", "validated-classifier": ["runtime-torch"]
        case "notebook", "coreml": ["runtime-numpy"]
        case "django", "flask", "fastapi", "react", "asgi", "inventory-api": ["runtime-web"]
        default: []
        }
    }

    fileprivate static let ignore = ".pythilo/\n__pycache__/\n*.sqlite3\n"

    static let all: [ProjectTemplate] = [blank, csvCleaner, automation, djangoNotes, flaskAPI, fastAPI, reactFastAPI, asgiAPI, notebook, pyTorch, coreML] + learningProjects + finetuning

    static let blank = ProjectTemplate(
        id: "blank",
        title: "Empty",
        summary: "One file, ready to run",
        systemImage: "doc",
        files: [
            "main.py": "print(\"Hello from Python on this device\")\n",
            ".gitignore": ignore,
        ]
    )

    // Keep the original template ID for existing links and launch arguments.
    static let automation = AutomationExample.cleanText.template

    static let csvCleaner = ProjectTemplate(
        id: "csv",
        title: "CSV cleaner",
        summary: "Files, a module and tests",
        systemImage: "tablecells",
        files: [
            "main.py": """
            import csv
            from pathlib import Path

            from cleaner import clean_row


            def read_rows(source):
                return [clean_row(row) for row in csv.DictReader(source)]


            def save(rows, target):
                with target.open("w", newline="") as out:
                    writer = csv.DictWriter(out, ["name", "city"])
                    writer.writeheader()
                    writer.writerows(rows)


            if __name__ == "__main__":
                with Path("people.csv").open() as source:
                    rows = read_rows(source)
                print(f"Read {len(rows)} rows from people.csv")
                for row in rows:
                    print(row)
                name = input("Clean file name? ")
                save(rows, Path(name))
                print("Saved", name)

            """,
            "cleaner.py": """
            def clean_row(row):
                name = row["name"].strip()
                city = row["city"].strip() or "unknown"
                return {"name": name, "city": city}

            """,
            "test_cleaner.py": """
            from cleaner import clean_row


            def test_trims_names():
                assert clean_row({"name": " Ada ", "city": "London"})["name"] == "Ada"


            def test_empty_city():
                assert clean_row({"name": "Grace", "city": ""})["city"] == "unknown"

            """,
            "people.csv": "name,city\nAda Lovelace,London\n Alan Turing ,Wilmslow\nGrace Hopper,\nGuido van Rossum,Belmont\n",
            "README.md": "# CSV cleaner\n\nRun `main.py`, or `pytest` in the Terminal.\n",
            ".gitignore": ignore,
        ]
    )

    static let djangoNotes = ProjectTemplate(
        id: "django",
        title: "Django notes",
        summary: "Models, templates, SQLite",
        systemImage: "globe",
        files: [
            "manage.py": """
            import os
            import sys

            from django.core.management import execute_from_command_line

            os.environ.setdefault("DJANGO_SETTINGS_MODULE", "site_config.settings")
            execute_from_command_line(sys.argv)

            """,
            "site_config/__init__.py": "",
            "site_config/settings.py": """
            from pathlib import Path

            BASE_DIR = Path(__file__).resolve().parent.parent
            SECRET_KEY = "only-for-local-development"
            DEBUG = True
            ALLOWED_HOSTS = ["127.0.0.1", "localhost"]
            ROOT_URLCONF = "site_config.urls"
            INSTALLED_APPS = [
                "django.contrib.contenttypes",
                "django.contrib.staticfiles",
                "notes",
            ]
            MIDDLEWARE = ["django.middleware.csrf.CsrfViewMiddleware"]
            TEMPLATES = [
                {
                    "BACKEND": "django.template.backends.django.DjangoTemplates",
                    "APP_DIRS": True,
                    "OPTIONS": {"context_processors": ["django.template.context_processors.request"]},
                }
            ]
            DATABASES = {"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": BASE_DIR / "db.sqlite3"}}
            STATIC_URL = "static/"
            USE_TZ = True

            """,
            "site_config/urls.py": """
            from django.urls import path

            from notes import views

            urlpatterns = [
                path("", views.note_list, name="notes"),
                path("new", views.note_new, name="note_new"),
            ]

            """,
            "notes/__init__.py": "",
            "notes/models.py": """
            from django.db import models


            class Note(models.Model):
                text = models.CharField(max_length=500)
                created = models.DateTimeField(auto_now_add=True)

            """,
            "notes/views.py": """
            from django.shortcuts import redirect, render

            from .models import Note


            def note_list(request):
                notes = Note.objects.order_by("-created")
                return render(request, "notes/list.html", {"notes": notes})


            def note_new(request):
                if request.method == "POST":
                    text = request.POST["text"].strip()
                    if text:
                        Note.objects.create(text=text)
                return redirect("notes")

            """,
            "notes/tests.py": """
            from django.test import TestCase
            from django.urls import reverse

            from .models import Note


            class NoteTests(TestCase):
                def test_list_shows_saved_notes(self):
                    Note.objects.create(text="Buy milk")
                    response = self.client.get(reverse("notes"))
                    self.assertContains(response, "Buy milk")

                def test_new_note_is_saved_and_redirects(self):
                    response = self.client.post(reverse("note_new"), {"text": "  Call Ada  "})
                    self.assertRedirects(response, reverse("notes"))
                    self.assertEqual(Note.objects.get().text, "Call Ada")

                def test_blank_note_is_ignored(self):
                    self.client.post(reverse("note_new"), {"text": "   "})
                    self.assertEqual(Note.objects.count(), 0)

            """,
            "notes/migrations/__init__.py": "",
            "notes/migrations/0001_initial.py": """
            from django.db import migrations, models


            class Migration(migrations.Migration):
                initial = True
                dependencies = []
                operations = [
                    migrations.CreateModel(
                        name="Note",
                        fields=[
                            ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                            ("text", models.CharField(max_length=500)),
                            ("created", models.DateTimeField(auto_now_add=True)),
                        ],
                    ),
                ]

            """,
            "notes/templates/notes/list.html": """
            <!doctype html>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>My notes</title>
            <style>body{font:17px -apple-system,sans-serif;margin:24px}input{font:inherit;padding:10px;width:60%}button{font:inherit;padding:10px 14px}li{padding:10px 0;border-bottom:1px solid #ddd;list-style:none}ul{padding:0}</style>
            <h1>My notes</h1>
            <form method="post" action="{% url 'note_new' %}">{% csrf_token %}
              <input name="text" placeholder="Write a note"> <button>Add</button>
            </form>
            <ul>{% for note in notes %}<li>{{ note.text }}</li>{% empty %}<li>No notes yet.</li>{% endfor %}</ul>

            """,
            "README.md": "# Notes\n\nIn the Terminal:\n\n    python manage.py migrate\n    python manage.py runserver\n",
            ".gitignore": ignore,
        ]
    )

    static let flaskAPI = ProjectTemplate(
        id: "flask",
        title: "Flask app",
        summary: "A small JSON API",
        systemImage: "network",
        files: [
            "hello.py": """
            from flask import Flask, jsonify

            app = Flask(__name__)
            tasks = ["Read the docs", "Write a test"]


            @app.get("/")
            def home():
                return jsonify(tasks=tasks)

            """,
            "README.md": "# Flask\n\nIn the Terminal: `flask --app hello run`\n",
            ".gitignore": ignore,
        ]
    )

    static let asgiAPI = ProjectTemplate(
        id: "asgi",
        title: "ASGI API",
        summary: "Starlette on Uvicorn",
        systemImage: "bolt",
        files: [
            "main.py": """
            from starlette.applications import Starlette
            from starlette.responses import JSONResponse
            from starlette.routing import Route

            tasks = [{"id": 1, "title": "Read the docs"}]


            async def home(request):
                return JSONResponse({"name": "Tasks", "try": ["/tasks"]})


            async def list_tasks(request):
                return JSONResponse(tasks)


            app = Starlette(routes=[Route("/", home), Route("/tasks", list_tasks)])

            """,
            "README.md": "# ASGI\n\nIn the Terminal: `uvicorn main:app`\n",
            ".gitignore": ignore,
        ]
    )

    static let fastAPI = ProjectTemplate(
        id: "fastapi",
        title: "FastAPI",
        summary: "Validated models, async, a WebSocket",
        systemImage: "bolt.horizontal",
        files: [
            "main.py": """
            from fastapi import FastAPI, HTTPException, WebSocket
            from pydantic import BaseModel, Field

            app = FastAPI(title="Tasks")


            class TaskIn(BaseModel):
                title: str = Field(min_length=1, max_length=80)
                done: bool = False


            class Task(TaskIn):
                id: int


            tasks: dict[int, Task] = {}


            @app.get("/")
            async def home() -> dict:
                return {"name": "Tasks", "try": ["/tasks", "/tasks/1", "/openapi.json"]}


            @app.get("/tasks")
            async def list_tasks() -> list[Task]:
                return list(tasks.values())


            @app.post("/tasks", status_code=201)
            async def add_task(task: TaskIn) -> Task:
                created = Task(id=len(tasks) + 1, **task.model_dump())
                tasks[created.id] = created
                return created


            @app.get("/tasks/{task_id}")
            async def get_task(task_id: int) -> Task:
                if task_id not in tasks:
                    raise HTTPException(status_code=404, detail="No such task")
                return tasks[task_id]


            @app.websocket("/shout")
            async def shout(socket: WebSocket):
                await socket.accept()
                async for text in socket.iter_text():
                    await socket.send_text(text.upper())

            """,
            "test_main.py": """
            from fastapi.testclient import TestClient

            from main import app

            client = TestClient(app)


            def test_add_and_read_a_task():
                created = client.post("/tasks", json={"title": "Write tests"})
                assert created.status_code == 201
                assert client.get(f"/tasks/{created.json()['id']}").json()["title"] == "Write tests"


            def test_an_empty_title_is_rejected():
                assert client.post("/tasks", json={"title": ""}).status_code == 422


            def test_the_socket_shouts_back():
                with client.websocket_connect("/shout") as socket:
                    socket.send_text("hi")
                    assert socket.receive_text() == "HI"

            """,
            "README.md": "# Task API\n\nIn the Terminal: `uvicorn main:app`, then open the preview. `pytest` runs the tests.\n\n`/openapi.json` works offline. `/docs` loads Swagger UI from a CDN, so it needs the network.\n",
            ".gitignore": ignore,
        ]
    )

    static let reactFastAPI = ProjectTemplate(
        id: "react",
        title: "React and FastAPI",
        summary: "npm, esbuild and an API, one site",
        systemImage: "atom",
        files: [
            "main.py": """
            from fastapi import FastAPI
            from fastapi.staticfiles import StaticFiles
            from pydantic import BaseModel, Field

            app = FastAPI(title="Tasks")
            tasks = [{"id": 1, "title": "Try the React page", "done": False}]


            class TaskIn(BaseModel):
                title: str = Field(min_length=1, max_length=80)


            @app.get("/api/tasks")
            async def list_tasks() -> list[dict]:
                return tasks


            @app.post("/api/tasks", status_code=201)
            async def add_task(task: TaskIn) -> dict:
                created = {"id": len(tasks) + 1, "title": task.title, "done": False}
                tasks.append(created)
                return created


            # The React app, built by npm run build into static/assets.
            app.mount("/", StaticFiles(directory="static", html=True), name="site")

            """,
            "package.json": """
            {
              "name": "tasks",
              "private": true,
              "scripts": {
                "build": "esbuild src/main.jsx --bundle --minify --outdir=static/assets",
                "dev": "esbuild src/main.jsx --bundle --outdir=static/assets --watch"
              },
              "dependencies": {
                "react": "^19.3.1",
                "react-dom": "^19.3.1"
              },
              "devDependencies": {
                "esbuild": "^0.28.2"
              }
            }

            """,
            "src/main.jsx": """
            import { createRoot } from "react-dom/client";
            import { useEffect, useState } from "react";
            import "./style.css";

            function App() {
              const [tasks, setTasks] = useState([]);
              const [title, setTitle] = useState("");
              const [error, setError] = useState("");

              useEffect(() => {
                fetch("/api/tasks")
                  .then((response) => response.json())
                  .then(setTasks, () => setError("The API did not answer."));
              }, []);

              async function add(event) {
                event.preventDefault();
                const response = await fetch("/api/tasks", {
                  method: "POST",
                  headers: { "Content-Type": "application/json" },
                  body: JSON.stringify({ title }),
                });
                if (!response.ok) {
                  setError("A task needs a title.");
                  return;
                }
                setTasks([...tasks, await response.json()]);
                setTitle("");
                setError("");
              }

              return (
                <main>
                  <h1>Tasks</h1>
                  <p className="note">React, built by esbuild in Pythilo, served by FastAPI on this device.</p>
                  <form onSubmit={add}>
                    <input value={title} onChange={(event) => setTitle(event.target.value)} placeholder="Write a task" aria-label="Task title" />
                    <button>Add</button>
                  </form>
                  {error && <p className="error">{error}</p>}
                  <ul>
                    {tasks.map((task) => (
                      <li key={task.id}>{task.title}</li>
                    ))}
                  </ul>
                </main>
              );
            }

            createRoot(document.getElementById("root")).render(<App />);

            """,
            "src/style.css": """
            body { margin: 0; font-family: -apple-system, system-ui, sans-serif; background: #f5f7fa; color: #141a22; }
            main { max-width: 34rem; margin: 0 auto; padding: 2rem 1.25rem; }
            h1 { margin: 0 0 0.25rem; }
            .note { color: #55606e; margin: 0 0 1.25rem; }
            form { display: flex; gap: 0.5rem; }
            input { flex: 1; font: inherit; padding: 0.7rem 0.8rem; border: 1px solid #d5dce5; border-radius: 0.6rem; }
            button { font: inherit; font-weight: 600; padding: 0 1.1rem; border: 0; border-radius: 0.6rem; background: #0b62c4; color: white; }
            .error { color: #a3201a; }
            li { padding: 0.75rem 0; border-bottom: 1px solid #e8edf3; }

            """,
            "static/index.html": """
            <!doctype html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>Tasks</title>
              <link rel="stylesheet" href="/assets/main.css">
            </head>
            <body>
              <div id="root">
                <p style="font-family: system-ui; padding: 1.5rem">Not built yet. In the Terminal: <code>npm install</code>, then <code>npm run build</code>, then reload this page.</p>
              </div>
              <script src="/assets/main.js"></script>
            </body>
            </html>

            """,
            "README.md": "# Tasks: React and FastAPI\n\nIn the Terminal, one at a time:\n\n    npm install\n    npm run build\n    uvicorn main:app\n\nnpm install fetches React from the npm registry. npm run build bundles src/ with esbuild, which runs inside Pythilo. npm run dev rebuilds on every save. FastAPI serves the API at /api/tasks and the built site at /.\n",
            ".gitignore": ignore + "node_modules/\nstatic/assets/\n",
        ]
    )

    static let coreML = ProjectTemplate(
        id: "coreml",
        title: "Neural Engine",
        summary: "Core ML models from Python",
        systemImage: "cpu",
        files: [
            "main.py": """
            \"\"\"The same Core ML model on the CPU, the GPU and the Neural Engine, timed,
            with every answer checked against the CPU's.\"\"\"

            import numpy

            from pythilo import coreml

            info = coreml.devices()
            print("Core ML sees:", ", ".join(info["devices"]))
            if not info["neuralEngine"]:
                where = " (this is the simulator)" if info["simulator"] else ""
                print(f"No Neural Engine here{where}, so ane runs on the CPU.")

            coreml.report(coreml.benchmark(runs=10))

            with coreml.sample(compute="ane") as model:
                image = numpy.random.default_rng(1).standard_normal((3, 224, 224)).astype("float32")
                probabilities = model.predict({"image": image})["probabilities"]
                print(f"class {int(probabilities.argmax())}, p={probabilities.max():.3f}, in {model.last_milliseconds:.2f} ms")

            """,
            "README.md": "# Neural Engine\n\nThe Neural Engine is only reached through Core ML. PyTorch trains here on the CPU (see the PyTorch template); for the Neural Engine, convert the model with coremltools on a computer, copy the .mlpackage or .mlmodel into this project, then\n\n    from pythilo import coreml\n    model = coreml.load(\"classifier.mlpackage\", compute=\"ane\")\n    out = model.predict({\"image\": array})\n\nmain.py times Pythilo's sample model on each compute unit. Its weights are random; the point is speed and agreement, not the answer.\n",
            ".gitignore": ignore,
        ]
    )

    static let pyTorch = ProjectTemplate(
        id: "torch",
        title: "PyTorch",
        summary: "Train a network on the device",
        systemImage: "brain",
        files: [
            "main.py": """
            \"\"\"A small network learns to tell two spirals apart, trained here with
            PyTorch: tensors, autograd, nn and an optimizer. Nothing is downloaded.\"\"\"

            import math
            import time

            import torch
            from torch import nn

            torch.manual_seed(0)


            def spirals(count=600, noise=0.05):
                \"\"\"Two interleaved spirals, one per class.\"\"\"
                turn = torch.linspace(0.3, 3 * math.pi, count // 2)
                arm = torch.stack([turn * torch.cos(turn), turn * torch.sin(turn)], dim=1) / (3 * math.pi)
                points = torch.cat([arm, -arm]) + noise * torch.randn(count, 2)
                labels = torch.cat([torch.zeros(count // 2), torch.ones(count // 2)]).long()
                order = torch.randperm(count)
                return points[order], labels[order]


            points, labels = spirals()
            train_x, train_y = points[:480], labels[:480]
            test_x, test_y = points[480:], labels[480:]

            model = nn.Sequential(
                nn.Linear(2, 64), nn.Tanh(),
                nn.Linear(64, 64), nn.Tanh(),
                nn.Linear(64, 2),
            )
            optimizer = torch.optim.Adam(model.parameters(), lr=0.01)
            loss_fn = nn.CrossEntropyLoss()

            weights = sum(p.numel() for p in model.parameters())
            print(f"PyTorch {torch.__version__}, {weights} weights, {torch.get_num_threads()} threads")

            start = time.perf_counter()
            for epoch in range(1, 401):
                optimizer.zero_grad()
                loss = loss_fn(model(train_x), train_y)
                loss.backward()
                optimizer.step()
                if epoch % 50 == 0:
                    with torch.no_grad():
                        accuracy = (model(test_x).argmax(dim=1) == test_y).float().mean().item()
                    print(f"epoch {epoch:3}  loss {loss.item():.3f}  test accuracy {accuracy:.0%}")
            print(f"Trained in {time.perf_counter() - start:.2f} s")

            torch.save(model.state_dict(), "spirals.pt")
            print("Saved the weights to spirals.pt")

            """,
            "README.md": "# PyTorch\n\nThe full PyTorch library, built for iOS: tensors, autograd, `torch.nn`, `torch.optim`, `torch.linalg`, saving and loading. Training runs on the CPU, with matrix maths in Apple's Accelerate.\n\nWhat is not here: CUDA and MPS (no GPU training), `torch.compile` (there is no compiler on the device), and DataLoader workers (one process only; leave `num_workers=0`).\n\nmain.py trains a small network on two spirals it makes itself, then saves the weights with `torch.save`.\n",
            ".gitignore": ignore + "*.pt\n",
        ]
    )

    static let notebook = ProjectTemplate(
        id: "notebook",
        title: "Notebook",
        summary: "Cells and NumPy",
        systemImage: "text.book.closed",
        files: [
            "study.ipynb": #"""
            {
             "cells": [
              {"cell_type": "markdown", "metadata": {}, "source": ["# Rainfall by month\n", "\n", "Twelve months of readings, in millimetres."]},
              {"cell_type": "code", "execution_count": null, "metadata": {}, "outputs": [], "source": ["import numpy as np\n", "rain = np.array([62, 48, 41, 44, 51, 55, 48, 59, 54, 72, 79, 74])\n", "rain.mean()"]},
              {"cell_type": "code", "execution_count": null, "metadata": {}, "outputs": [], "source": ["for month, value in enumerate(rain, 1):\n", "    print(f\"{month:>2} {'#' * (int(value) // 4)}\")"]}
             ],
             "metadata": {"kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"}},
             "nbformat": 4,
             "nbformat_minor": 5
            }

            """#,
            ".gitignore": ignore,
        ]
    )
}

/// Built-in examples have no download IDs. The preview, editor and README all
/// use the same source and steps, even when opened from different tabs.
struct AutomationExample: Identifiable, Hashable, Sendable {
    enum Preview: Sendable {
        case text, file

        var sample: String {
            switch self {
            case .text: "Hello    from   Pythilo"
            case .file: "Apples, Rice, Tea"
            }
        }
    }

    let id: String
    let title: String
    let icon: String
    let summary: String
    let steps: [String]
    let source: String
    var preview: Preview? = nil

    var template: ProjectTemplate {
        let guide = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return ProjectTemplate(
            id: id, title: id == "automation" ? "iOS automation" : title,
            summary: summary, systemImage: icon,
            files: ["main.py": source + "\n", ".gitignore": ProjectTemplate.ignore,
                    "README.md": "# \(title)\n\n\(summary)\n\n\(guide)\n"]
        )
    }

    static let cleanText = AutomationExample(
        id: "automation", title: "Clean text", icon: "text.alignleft",
        summary: "Remove extra spaces and line breaks. In Pythilo, choose whether to copy or share the result.",
        steps: [
            "Create the project and tap Run to try the text dialog. You can also copy a run link from iOS automation in the project menu.",
            "In Apple Shortcuts, add Run Pythilo Script. Choose the project and main.py, then set Arguments to Shortcut Input.",
            "Add Show Result to display the cleaned text. Enable Show in Share Sheet in the shortcut’s details to accept text from other apps.",
        ],
        source: """
        import sys
        import shortcuts
        import dialogs

        # In Shortcuts, Arguments arrive in sys.argv.
        text = " ".join(sys.argv[1:])
        if not text and not shortcuts.is_running_shortcut():
            text = dialogs.text_dialog("Text to clean", "Hello    from   Pythilo")

        if text:
            cleaned = " ".join(text.split())
            print(cleaned)
            if not shortcuts.is_running_shortcut():
                action = dialogs.alert("Clean text", cleaned, "Copy", "Share")
                if action == 1:
                    import clipboard
                    clipboard.set(cleaned)
                else:
                    dialogs.share_text(cleaned)
        """, preview: .text
    )

    static let all: [AutomationExample] = [
        cleanText,
        AutomationExample(
            id: "ios-checklist", title: "Make a checklist", icon: "checklist",
            summary: "Turn a comma-separated list into a Markdown file that you can save in Files.",
            steps: [
                "Create the project and tap Run to enter a list and choose where to export it.",
                "In Shortcuts, add Run Pythilo Script for Files. Choose this project and main.py, then pass your list in Arguments.",
                "Add Save File to choose where the shortcut puts checklist.md.",
            ],
            source: #"""
            import sys
            import tempfile
            from pathlib import Path
            import dialogs
            import shortcuts

            text = ", ".join(sys.argv[1:])
            if not shortcuts.is_running_shortcut():
                text = dialogs.input_alert("Items", "Separate items with commas.", text or "Apples, Rice, Tea")
            rows = [f"- [ ] {item.strip()}" for item in text.split(",") if item.strip()]
            if rows:
                data = ("\n".join(rows) + "\n").encode()
                if shortcuts.is_running_shortcut():
                    shortcuts.set_output_data(data, "checklist.md")
                else:
                    with tempfile.TemporaryDirectory(dir=".") as folder:
                        path = Path(folder) / "checklist.md"
                        path.write_bytes(data)
                        if dialogs.export_document(path):
                            print("Saved checklist.md")
            """#, preview: .file
        ),
        AutomationExample(
            id: "ios-choices", title: "Share a list", icon: "square.and.arrow.up",
            summary: "Select items in a native dialog and share only the ones you chose.",
            steps: [
                "Create the project, then tap Run in Pythilo. Select a few items and confirm.",
                "Choose a destination in the share sheet or cancel to keep the list to yourself.",
                "Edit the items in main.py to make your own packing list.",
            ],
            source: #"""
            import dialogs

            items = ["Water", "Keys", "Charger", "Notebook"]
            chosen = dialogs.list_dialog("Pack for the day", items, multiple=True)
            if chosen:
                text = "\n".join(f"• {item}" for item in chosen)
                print(text)
                dialogs.share_text(text)
            """#
        ),
        AutomationExample(
            id: "ios-speech", title: "Read aloud", icon: "speaker.wave.2",
            summary: "Type a short note and hear it in the device’s default voice.",
            steps: [
                "Create the project and tap Run. Edit the message, then tap Speak to start the voice.",
                "Tap Stop to interrupt. Change rate in main.py to compare a slower or faster voice.",
            ],
            source: """
            import time
            import dialogs
            import speech

            note = dialogs.input_alert("Read aloud", "What should I say?", "Ready for the day!", "Speak")
            if note.strip():
                speech.say(note, rate=0.5)
                while speech.is_speaking():
                    time.sleep(0.1)
            """
        ),
        AutomationExample(
            id: "ios-photo", title: "Inspect a photo", icon: "photo",
            summary: "Check an image’s format and file size without giving a script access to your library.",
            steps: [
                "Create the project and tap Run. Pick a photo, or cancel to return without sharing one.",
                "The script gets only the image you picked. It shows the file type and size without saving a copy to the project.",
            ],
            source: """
            import dialogs
            import photos

            image = photos.pick_asset()
            if image is not None:
                data = image.get_image_data()
                size = data.getbuffer().nbytes
                dialogs.alert("Photo details", f"{data.uti} · {size:,} bytes")
            """
        ),
        AutomationExample(
            id: "ios-break", title: "Break timer", icon: "bell",
            summary: "Schedule a local notification and reopen your script by tapping it.",
            steps: [
                "Create the project, tap Run and choose a delay. iOS may ask you to allow notifications.",
                "Tap the notification to open main.py. Run again to replace the timer or cancel it.",
            ],
            source: """
            import dialogs
            import notification
            import shortcuts

            delays = {"In 1 minute": 60, "In 5 minutes": 300}
            choice = dialogs.list_dialog("Break timer", [*delays, "Cancel timer"])
            if choice == "Cancel timer":
                notification.cancel("break")
                print("Timer cancelled")
            elif choice:
                notification.schedule(
                    "Time to take a break!", delay=delays[choice],
                    action_url=shortcuts.pythilo_url(action="open"),
                    identifier="break",
                )
                print("Break scheduled", choice.lower())
            """
        ),
    ]

    static func matching(_ query: String) -> AutomationExample? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty || "iOS automation Apple Shortcuts".localizedCaseInsensitiveContains(term) { return cleanText }
        return all.first { example in
            let modules = example.source.split(separator: "\n")
                .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
                .map { $0.split(separator: " ").last.map(String.init) ?? "" }
            return [example.title, example.summary, example.steps.joined(separator: " ")]
                .contains { $0.localizedCaseInsensitiveContains(term) } ||
                modules.contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
}
