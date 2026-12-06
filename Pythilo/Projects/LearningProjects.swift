import Foundation

extension ProjectTemplate {
    static let learningProjects = [inventoryAPI, routeFinder, calibratedClassifier]

    static let inventoryAPI = ProjectTemplate(
        id: "inventory-api", title: "CSV to Inventory API",
        summary: "Import a CSV into SQLite and test queries through FastAPI", systemImage: "server.rack",
        files: [
            "README.md": """
            # CSV to Inventory API

            Follow the SQLite stock ledger lesson, then open this template. Choose Download project packages.
            Run `python seed.py` to load `stock.csv`, then `pytest` for the database and API checks.
            Run `uvicorn main:app` and open `/items/bolts` in the preview. Try a missing item.
            Add a bad CSV row and verify that the earlier stock remains intact.
            """,
            "stock.csv": "item,location,quantity\nbolts,A,4\nbolts,B,7\nwashers,A,3\n",
            "seed.py": """
            import csv
            import sqlite3
            from contextlib import closing

            def load(db, source):
                rows = [(r["item"], r["location"], int(r["quantity"])) for r in csv.DictReader(source)]
                with db:
                    db.execute("CREATE TABLE IF NOT EXISTS stock(item TEXT, location TEXT, quantity INTEGER CHECK(quantity>=0), PRIMARY KEY(item,location))")
                    db.executemany("INSERT INTO stock VALUES(?,?,?) ON CONFLICT(item,location) DO UPDATE SET quantity=excluded.quantity", rows)
                return len(rows)

            if __name__ == "__main__":
                with closing(sqlite3.connect("stock.sqlite3")) as db, open("stock.csv", newline="") as source:
                    print(f"Loaded {load(db, source)} rows")
            """,
            "main.py": """
            import sqlite3
            from contextlib import closing
            from fastapi import FastAPI, HTTPException

            def create_app(database="stock.sqlite3"):
                app = FastAPI()

                @app.get("/items/{item}")
                def inventory(item: str):
                    with closing(sqlite3.connect(database)) as db:
                        rows = db.execute("SELECT location, quantity FROM stock WHERE item=? ORDER BY location", (item,)).fetchall()
                    if not rows:
                        raise HTTPException(status_code=404, detail="Item not found")
                    return {"item": item, "quantity": sum(qty for _, qty in rows), "locations": [label for label, _ in rows]}

                return app

            app = create_app()
            """,
            "test_inventory.py": #"""
            import io
            import sqlite3
            from contextlib import closing

            import pytest
            from fastapi.testclient import TestClient
            from main import create_app
            from seed import load

            def test_api_reads_seeded_stock(tmp_path):
                file = tmp_path / "stock.db"
                with closing(sqlite3.connect(file)) as db, open("stock.csv", newline="") as source:
                    assert load(db, source) == 3
                with TestClient(create_app(file)) as api:
                    assert api.get("/items/bolts").json() == {"item": "bolts", "quantity": 11, "locations": ["A", "B"]}
                    assert api.get("/items/missing").status_code == 404

            def test_constraint_rolls_back():
                with closing(sqlite3.connect(":memory:")) as db:
                    load(db, io.StringIO("item,location,quantity\nbolts,A,4\n"))
                    with pytest.raises(sqlite3.IntegrityError):
                        load(db, io.StringIO("item,location,quantity\nbolts,A,9\nwashers,B,-1\n"))
                    assert db.execute("SELECT * FROM stock").fetchall() == [("bolts", "A", 4)]
            """#,
        ]
    )

    static let routeFinder = ProjectTemplate(
        id: "route-finder", title: "Debug a Route Finder",
        summary: "Take BFS from Graph Explorer into a tested Python project", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
        files: [
            "README.md": """
            # Debug a Route Finder

            Start in Learn → Algorithms and data structures → Breadth-first search: shortest path.
            Open Graph Explorer from the lesson and replay your own code. In this project, open
            `route.py`, set a breakpoint where the queue pops and debug the demo. Watch the queue
            and the previous-node map. Run `pytest` after editing, and add an unreachable stop to
            `network.json`.
            """,
            "network.json": #"{"depot":["park","shop"],"park":["station"],"shop":["park","station"],"station":[],"island":[]}"#,
            "route.py": """
            from collections import deque
            import json
            from pathlib import Path

            def shortest_path(graph, start, target):
                queue = deque([start])
                previous = {start: None}
                while queue:
                    node = queue.popleft()
                    if node == target:
                        path = []
                        while node is not None:
                            path.append(node)
                            node = previous[node]
                        return path[::-1]
                    for neighbor in graph[node]:
                        if neighbor not in previous:
                            previous[neighbor] = node
                            queue.append(neighbor)
                return []

            if __name__ == "__main__":
                network = json.loads(Path("network.json").read_text())
                print(shortest_path(network, "depot", "station"))
            """,
            "test_route.py": """
            import json
            from pathlib import Path
            from route import shortest_path

            def test_demo():
                graph = json.loads(Path("network.json").read_text())
                path = shortest_path(graph, "depot", "station")
                assert len(path) == 3 and path[0] == "depot" and path[-1] == "station"
                assert all(b in graph[a] for a, b in zip(path, path[1:]))
                assert shortest_path(graph, "depot", "island") == []

            def test_cycle_and_same_stop():
                graph = {"a": ["b"], "b": ["a"]}
                assert shortest_path(graph, "a", "a") == ["a"]
                assert shortest_path(graph, "b", "a") == ["b", "a"]
            """,
        ]
    )

    static let calibratedClassifier = ProjectTemplate(
        id: "validated-classifier", title: "Validate and Export a Classifier",
        summary: "Train locally, verify held-out logits and compare Core ML inference", systemImage: "chart.xyaxis.line",
        files: [
            "README.md": """
            # Validate and Export a Classifier

            Follow Applied NumPy and the PyTorch training course. Download project packages explicitly.
            Run `python train.py` to train a linear classifier on reproducible synthetic data and write
            its weights, normalization statistics and held-out reference logits to `classifier.npz`.
            Run `pytest` to verify the split and independently score the artifact.

            To export to Core ML, copy the artifact and `convert.py` to a Mac with coremltools,
            run `python convert.py`, and add `classifier.mlmodel` to the iOS project. Then run
            `python infer.py` in Pythilo. It compares the converted logits with the held-out
            PyTorch outputs. Training and inference run locally.
            """,
            "train.py": """
            import numpy as np
            import torch

            def dataset(seed=31):
                rng = np.random.default_rng(seed)
                x = rng.normal(size=(144, 3)).astype(np.float32)
                y = (x[:, 0] + 0.5*x[:, 1] - x[:, 2] > 0).astype(np.float32)
                order = rng.permutation(len(x))
                return x, y, order[:96], order[96:120], order[120:]

            def train(path="classifier.npz"):
                torch.manual_seed(31)
                x, y, train_ids, val_ids, holdout_ids = dataset()
                centre = x[train_ids].mean(0)
                scale = x[train_ids].std(0)
                norm = torch.from_numpy((x - centre) / scale)
                labels = torch.from_numpy(y[:, None])
                model = torch.nn.Linear(3, 1)
                loss = torch.nn.BCEWithLogitsLoss()
                optimizer = torch.optim.SGD(model.parameters(), lr=.35)
                best, state = float("inf"), None
                for _ in range(35):
                    optimizer.zero_grad()
                    loss(model(norm[train_ids]), labels[train_ids]).backward()
                    optimizer.step()
                    with torch.no_grad():
                        val = loss(model(norm[val_ids]), labels[val_ids]).item()
                        if val < best:
                            best, state = val, {k: v.detach().clone() for k, v in model.state_dict().items()}
                model.load_state_dict(state)
                model.eval()
                with torch.no_grad():
                    reference = model(norm[holdout_ids]).numpy()
                np.savez(path, weights=state["weight"].numpy(), bias=state["bias"].numpy(),
                         centre=centre, scale=scale, raw=x[holdout_ids], reference=reference)
                return float(((reference[:, 0] > 0) == y[holdout_ids]).mean())

            if __name__ == "__main__":
                print(f"Held-out accuracy: {train():.1%}")
            """,
            "convert.py": """
            import numpy as np
            from coremltools.models import MLModel, datatypes
            from coremltools.models.neural_network import NeuralNetworkBuilder

            with np.load("classifier.npz", allow_pickle=False) as artifact:
                builder = NeuralNetworkBuilder([("features", datatypes.Array(3))], [("logit", datatypes.Array(1))])
                builder.add_inner_product("linear", artifact["weights"], artifact["bias"], 3, 1, True, "features", "logit")
                MLModel(builder.spec).save("classifier.mlmodel")
            """,
            "infer.py": """
            import numpy as np
            from pythilo import coreml

            with np.load("classifier.npz", allow_pickle=False) as artifact, coreml.load("classifier.mlmodel", compute="cpu") as model:
                cases = (artifact["raw"] - artifact["centre"]) / artifact["scale"]
                predicted = np.stack([model.predict({"features": row})["logit"].reshape(-1) for row in cases])
                np.testing.assert_allclose(predicted, artifact["reference"], rtol=1e-4, atol=1e-5)
                print("Core ML agrees on", len(cases), "held-out examples.")
            """,
            "test_classifier.py": """
            import numpy as np
            from train import dataset, train

            def test_split():
                _, _, train_ids, val_ids, holdout_ids = dataset()
                assert len(set([*train_ids, *val_ids, *holdout_ids])) == 144
                assert [len(train_ids), len(val_ids), len(holdout_ids)] == [96, 24, 24]

            def test_artifact(tmp_path):
                path = tmp_path / "model.npz"
                assert train(path) > .85
                with np.load(path, allow_pickle=False) as saved:
                    x, _, train_ids, _, _ = dataset()
                    np.testing.assert_allclose(saved["centre"], x[train_ids].mean(0))
                    expected = ((saved["raw"]-saved["centre"])/saved["scale"]) @ saved["weights"].T + saved["bias"]
                    np.testing.assert_allclose(expected, saved["reference"], atol=1e-6)
            """,
        ]
    )
}
