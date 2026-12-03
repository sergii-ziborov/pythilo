"""Writes Pythilo/Resources/Courses/40-sqlite.json: SQLite from one database file to a
small app, in Python's sqlite3.

Run: python3 build/courses/make_sqlite.py
"""
import json
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "Pythilo" / "Resources" / "Courses" / "40-sqlite.json"

LESSONS = []


def code(text):
    return textwrap.dedent(text).strip("\n") + "\n"


def lesson(id, title, body, task, starter, solution, checks, hints, explanation):
    LESSONS.append({
        "id": id,
        "title": title,
        "body": textwrap.dedent(body).strip("\n") + "\n",
        "task": " ".join(task.split()),
        "starter": code(starter),
        "solution": code(solution),
        "checks": [{"name": name, "code": code(source)} for name, source in checks],
        "hints": [" ".join(hint.split()) for hint in hints],
        "explanation": "\n\n".join(" ".join(part.split()) for part in textwrap.dedent(explanation).strip().split("\n\n")),
    })


# ---------------------------------------------------------------- 1. the file

lesson(
    "sqlite-project-file", "The database is a project file",
    r'''
    # The database is a project file

    A SQLite database is one ordinary file. Its tables, rows, indexes and schema all live inside it, so it travels with a project like any other file. A CSV file is plain text: rows of values with no types and no rules. A `.sql` file is text too, a script of statements that still has to run against a database. A `.sqlite` file is the database itself.

    ```python
    import sqlite3
    import tempfile
    from pathlib import Path

    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "shop.sqlite"
        db = sqlite3.connect(path)
        print(path.stat().st_size)  # 0
        db.execute("CREATE TABLE t (x)")
        db.close()
        print(path.read_bytes()[:16])
    ```

    `connect` creates a missing file, but the file stays empty until the first write. From then on it starts with the 16 bytes `SQLite format 3` and a zero byte. That header, not the name, is what makes a file a database.

    ## In the app

    In the file drawer, New file with the kind Database creates a ready SQLite database, and Add files copies one in from Files. Tap a database to open it with three tabs: Data, Schema and SQL.
    ''',
    r'''
    Write `create_database(path)` that creates a database file at `path` with a table
    `notes(id INTEGER PRIMARY KEY, text TEXT NOT NULL)` holding one row, `'first note'`,
    then commits and closes. Write `is_database(path)` that returns `True` only when `path`
    is a file whose first 16 bytes are `b"SQLite format 3\x00"`, whatever its name.
    ''',
    r'''
    import sqlite3
    from pathlib import Path


    def create_database(path):
        db = sqlite3.connect(path)
        db.execute("CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL)")
        db.execute("INSERT INTO notes (text) VALUES (?)", ("first note",))
        db.close()


    def is_database(path):
        return Path(path).suffix in (".sqlite", ".sqlite3", ".db")
    ''',
    r'''
    import sqlite3
    from pathlib import Path

    HEADER = b"SQLite format 3\x00"


    def create_database(path):
        db = sqlite3.connect(path)
        try:
            db.execute("CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL)")
            db.execute("INSERT INTO notes (text) VALUES (?)", ("first note",))
            db.commit()
        finally:
            db.close()


    def is_database(path):
        path = Path(path)
        if not path.is_file():
            return False
        with path.open("rb") as handle:
            return handle.read(16) == HEADER
    ''',
    [
        ("the new file starts with the SQLite header", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "notes.sqlite"
            create_database(path)
            head = path.read_bytes()[:16]
        assert head == b"SQLite format 3\x00", head
        '''),
        ("the note is still there after reopening", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "notes.sqlite"
            create_database(path)
            db = sqlite3.connect(path)
            rows = db.execute("SELECT id, text FROM notes").fetchall()
            db.close()
        assert rows == [(1, "first note")], rows
        '''),
        ("the header decides, not the name", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            create_database(folder / "data.bin")
            (folder / "export.db").write_text("name,qty\ndrill,2\n", encoding="utf-8")
            renamed = is_database(folder / "data.bin")
            csv_as_db = is_database(folder / "export.db")
        assert renamed is True, "a database named data.bin is still a database"
        assert csv_as_db is False, "a CSV file named export.db is not a database"
        '''),
        ("scripts, empty files and missing files are not databases", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "schema.sql").write_text("CREATE TABLE notes (text TEXT);\n", encoding="utf-8")
            sqlite3.connect(folder / "empty.sqlite").close()
            got = [is_database(folder / name) for name in ("schema.sql", "empty.sqlite", "missing.sqlite")]
        assert got == [False, False, False], got
        '''),
    ],
    [
        "Reopen the file after `create_database` and look inside: the table is there but the row is not. Something has to make the insert permanent before `close()`.",
        "`db.commit()` saves the open transaction, and `close()` alone throws it away. For the header, open the file in binary mode and read 16 bytes instead of looking at the name.",
        "Call `db.commit()` before `db.close()`, with the close in `finally`. In `is_database`, return `False` unless `Path(path).is_file()`, then compare `handle.read(16)` with `b\"SQLite format 3\\x00\"`.",
    ],
    r'''
    Python opened a transaction before the `INSERT`, and `close()` does not commit, so the row
    was thrown away while the table, created outside that transaction, stayed. Commit before
    closing, and close in `finally` so an error cannot leave the file open.

    A file name is only a label. The app recognises a database by its first 16 bytes, as
    `is_database` does, so `db.sqlite3`, `app.db` and `data.bin` all open as databases, while
    a CSV file renamed to `.db` does not.
    ''',
)

# ---------------------------------------------------------------- 2. connecting

lesson(
    "sqlite-connect", "Connecting from Python",
    r'''
    # Connecting from Python

    `sqlite3.connect(path)` opens a database, and creates an empty one when the file is missing. A typo in the path therefore gives you a new, empty database and a confusing `no such table` error later. A relative path is resolved against the current working directory, which is not always the folder of your script, so build paths from a folder you know.

    To open only a file that already exists, pass a URI with `mode=rw`:

    ```python
    import sqlite3
    import tempfile
    from pathlib import Path

    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "app.sqlite"
        db = sqlite3.connect(path)
        db.execute("CREATE TABLE notes (text)")
        db.close()

        uri = path.as_uri() + "?mode=rw"
        db = sqlite3.connect(uri, uri=True)
        q = "SELECT COUNT(*) FROM notes"
        print(db.execute(q).fetchone())  # (0,)
        db.close()
    ```

    - With `mode=rw`, a missing file raises `sqlite3.OperationalError` instead of being created.
    - `fetchone()` returns one row as a tuple, or `None`. `fetchall()` returns a list of tuples.
    - A connection keeps the file open until `close()`. Call it in a `finally` block, so an error cannot skip it.
    ''',
    r'''
    Write `open_existing(path)` that returns a read-write connection to an existing database and
    raises `FileNotFoundError` when there is no file at `path`, without creating one. Write
    `count_notes(path)` that opens the file with `open_existing`, returns the number of rows in
    `notes` as an `int`, and always closes the connection, also when the query fails.
    ''',
    r'''
    import sqlite3


    def open_existing(path):
        return sqlite3.connect(path)


    def count_notes(path):
        db = open_existing(path)
        return db.execute("SELECT COUNT(*) FROM notes").fetchone()
    ''',
    r'''
    import sqlite3
    from pathlib import Path


    def open_existing(path):
        uri = Path(path).resolve().as_uri() + "?mode=rw"
        try:
            return sqlite3.connect(uri, uri=True)
        except sqlite3.OperationalError:
            raise FileNotFoundError(f"no database at {path}") from None


    def count_notes(path):
        db = open_existing(path)
        try:
            (count,) = db.execute("SELECT COUNT(*) FROM notes").fetchone()
            return count
        finally:
            db.close()
    ''',
    [
        ("counts the rows as an int", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "notes.sqlite"
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE notes (text TEXT)")
            db.executemany("INSERT INTO notes VALUES (?)", [("a",), ("b",), ("c",)])
            db.commit()
            db.close()
            got = count_notes(path)
        assert got == 3, got
        '''),
        ("a missing file raises FileNotFoundError and is not created", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "typo.sqlite"
            try:
                open_existing(path).close()
                raised = False
            except FileNotFoundError:
                raised = True
            created = path.exists()
        assert raised, "open_existing should raise FileNotFoundError for a missing file"
        assert not created, "open_existing created a new, empty database file"
        '''),
        ("the connection can write to the file", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "notes.sqlite"
            setup = sqlite3.connect(path)
            setup.execute("CREATE TABLE notes (text TEXT)")
            setup.close()
            db = open_existing(path)
            db.execute("INSERT INTO notes VALUES (?)", ("saved",))
            db.commit()
            db.close()
            check = sqlite3.connect(path)
            rows = check.execute("SELECT text FROM notes").fetchall()
            check.close()
        assert rows == [("saved",)], rows
        '''),
        ("count_notes closes the connection, also when the query fails", r'''
        import gc, sqlite3, tempfile, warnings
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            good = Path(tmp) / "notes.sqlite"
            setup = sqlite3.connect(good)
            setup.execute("CREATE TABLE notes (text TEXT)")
            setup.close()
            empty = Path(tmp) / "empty.sqlite"
            sqlite3.connect(empty).close()
            gc.collect()
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                count_notes(good)
                try:
                    count_notes(empty)
                except sqlite3.OperationalError:
                    pass
                gc.collect()
        leaks = [w for w in caught if issubclass(w.category, ResourceWarning)]
        assert not leaks, "a connection was left open: close it in a finally block"
        '''),
    ],
    [
        "`sqlite3.connect` never complains about a missing file: it creates one. And `fetchone()` returns a row, which is a tuple even when it has one column.",
        "Open with a URI that ends in `?mode=rw` and pass `uri=True`. SQLite then raises `OperationalError` for a missing file, which you can turn into `FileNotFoundError`. Close in a `finally` block.",
        "`uri = Path(path).resolve().as_uri() + \"?mode=rw\"`, then `sqlite3.connect(uri, uri=True)` inside `try` with `except sqlite3.OperationalError`. In `count_notes`, unpack `(count,) = ...fetchone()` inside `try` and call `db.close()` in `finally`.",
    ],
    r'''
    The plain `connect` call turned a missing file into a new, empty database, so the mistake
    would surface later as `no such table`, far from its cause. `mode=rw` keeps read-write
    access but refuses to create anything, and `as_uri()` escapes spaces and other special
    characters in the path.

    `fetchone()` returns a whole row, so a count arrives as `(3,)` until you unpack it. Closing
    in `finally` releases the file whether the query succeeds or raises. Since Python 3.13 a
    connection that is garbage-collected while still open triggers a `ResourceWarning`, which
    is what the last check looks for.
    ''',
)

# ---------------------------------------------------------------- 3. constraints

lesson(
    "sqlite-constraints", "Tables, types and constraints",
    r'''
    # Tables, types and constraints

    A column type in SQLite is a preference, not a rule: an `INTEGER` column stores `'5'` as the number 5 but keeps `'abc'` as text. The rules that protect your data are constraints, and SQLite checks them on every insert and update.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("""CREATE TABLE tools (
      name TEXT NOT NULL,
      note TEXT DEFAULT '',
      qty INTEGER CHECK (qty >= 0))""")
    db.execute("INSERT INTO tools (name)"
               " VALUES ('saw')")
    q = "SELECT * FROM tools"
    print(db.execute(q).fetchall())
    try:
        db.execute("INSERT INTO tools"
                   " VALUES ('saw', '', -1)")
    except sqlite3.IntegrityError as e:
        print(e)
    db.close()
    ```

    - `NULL` means no value. The empty string `''` is a value, so a `NOT NULL` column accepts it. Add a `CHECK` when blank text is wrong.
    - `DEFAULT` applies only when the insert leaves the column out. Writing `NULL` explicitly stores `NULL`.
    - `UNIQUE` rejects a second equal value but allows any number of `NULL`s, because one `NULL` never equals another.
    - A `CHECK` whose result is `NULL` passes, so `qty >= 0` accepts a missing quantity unless the column is also `NOT NULL`.
    - A violation raises `sqlite3.IntegrityError` and nothing is written.
    ''',
    r'''
    Write `create_schema(db)` that creates `equipment` with `id INTEGER PRIMARY KEY`;
    `name TEXT`, required and not blank after trimming spaces; `serial TEXT`, unique but
    optional; `quantity INTEGER`, required, never negative and 1 when left out; and
    `note TEXT`, required and `''` when left out.
    ''',
    r'''
    def create_schema(db):
        db.execute(
            """
            CREATE TABLE equipment (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                serial TEXT,
                quantity INTEGER DEFAULT 1 CHECK (quantity >= 0),
                note TEXT
            )
            """
        )
    ''',
    r'''
    def create_schema(db):
        db.execute(
            """
            CREATE TABLE equipment (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL CHECK (length(trim(name)) > 0),
                serial TEXT UNIQUE,
                quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 0),
                note TEXT NOT NULL DEFAULT ''
            )
            """
        )
    ''',
    [
        ("left-out columns take their defaults", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_schema(db)
        db.execute("INSERT INTO equipment (name) VALUES (?)", ("drill",))
        row = db.execute("SELECT id, name, serial, quantity, note FROM equipment").fetchone()
        db.close()
        assert row == (1, "drill", None, 1, ""), row
        '''),
        ("a missing or blank name is rejected", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_schema(db)
        def rejected(name):
            try:
                db.execute("INSERT INTO equipment (name) VALUES (?)", (name,))
            except sqlite3.IntegrityError:
                return True
            return False
        got = [rejected(name) for name in (None, "", "   ", "saw")]
        db.close()
        assert got == [True, True, True, False], got
        '''),
        ("serials are unique, and many items may have none", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_schema(db)
        add = "INSERT INTO equipment (name, serial) VALUES (?, ?)"
        db.execute(add, ("cable", None))
        db.execute(add, ("cable", None))
        db.execute(add, ("scope", "SN-1"))
        try:
            db.execute(add, ("probe", "SN-1"))
            duplicate = "stored"
        except sqlite3.IntegrityError:
            duplicate = "rejected"
        count = db.execute("SELECT COUNT(*) FROM equipment").fetchone()[0]
        db.close()
        assert duplicate == "rejected", duplicate
        assert count == 3, count
        '''),
        ("quantity must be present and not negative", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_schema(db)
        def rejected(quantity):
            try:
                db.execute("INSERT INTO equipment (name, quantity) VALUES (?, ?)", ("tape", quantity))
            except sqlite3.IntegrityError:
                return True
            return False
        got = [rejected(quantity) for quantity in (-1, None, 0, 5)]
        db.close()
        assert got == [True, True, False, False], got
        '''),
        ("an explicit NULL note is an error, not the default", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_schema(db)
        try:
            db.execute("INSERT INTO equipment (name, note) VALUES (?, ?)", ("saw", None))
            result = "stored NULL"
        except sqlite3.IntegrityError:
            result = "rejected"
        db.close()
        assert result == "rejected", result
        '''),
    ],
    [
        "Go through the columns one by one: which may hold `NULL`, which may hold `''`, and what does each get when an insert leaves it out?",
        "`NOT NULL` rejects `NULL` but not `''`, and `CHECK (length(trim(name)) > 0)` rejects blank text. A `CHECK` lets `NULL` through, so `quantity` needs `NOT NULL` as well.",
        "`name TEXT NOT NULL CHECK (length(trim(name)) > 0)`, `serial TEXT UNIQUE`, `quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 0)` and `note TEXT NOT NULL DEFAULT ''`.",
    ],
    r'''
    The first schema accepted a blank name, a `NULL` quantity and a `NULL` note. `NOT NULL`
    alone cannot tell `''` from a real name, and a `CHECK` treats `NULL` as passing, so each
    rule needs the constraint that matches it.

    `DEFAULT` fills a column only when the insert leaves it out. That is why `note` still
    needs `NOT NULL`: code that passes `None` gets an error instead of a silent `NULL`.
    `UNIQUE` on `serial` allows many items without a serial because `NULL` is never equal
    to `NULL`.
    ''',
)

# ---------------------------------------------------------------- 4. placeholders

lesson(
    "sqlite-placeholders", "INSERT and placeholders",
    r'''
    # INSERT and placeholders

    Values reach SQL through placeholders, never through string formatting. With an f-string, the apostrophe in `O'Brien` ends the SQL string early, and a value written for the purpose can run SQL of its own. With a placeholder, SQLite receives the statement and the values separately, so any text stays text.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE items"
               " (id INTEGER PRIMARY KEY,"
               " name TEXT, room TEXT)")
    cur = db.execute(
        "INSERT INTO items (name, room)"
        " VALUES (:name, :room)",
        {"name": "O'Brien's drill",
         "room": "lab"})
    print(cur.lastrowid)  # 1
    rows = [("saw", "shed"), ("tape", "lab")]
    db.executemany("INSERT INTO items (name,"
                   " room) VALUES (?, ?)", rows)
    db.commit()
    q = "SELECT name FROM items ORDER BY id"
    print(db.execute(q).fetchall())
    db.close()
    ```

    - `?` takes values from a tuple, in order. `:name` takes them from a dict, by key. Since Python 3.14, named placeholders with a tuple raise `ProgrammingError`.
    - `cursor.lastrowid` is the id of the row the insert created.
    - `executemany` runs one statement once for each item of a list.
    - Placeholders stand for values only. Table and column names cannot be parameters.

    The lessons SQLite for everyday data, in Tools you work with, and Keep SQL values out of SQL syntax, in Data in practice, show the same rule from other sides.
    ''',
    r'''
    The table is `items(id INTEGER PRIMARY KEY, name, room, quantity)`. Write
    `add_item(db, name, room, quantity=1)` that inserts one row with named placeholders,
    commits and returns the new row's id. Write `add_items(db, rows)` that inserts a list
    of `(name, room, quantity)` tuples with one `executemany` call and commits.
    ''',
    r'''
    def add_item(db, name, room, quantity=1):
        db.execute(
            f"INSERT INTO items (name, room, quantity) VALUES ('{name}', '{room}', {quantity})"
        )
        db.commit()
        return db.execute("SELECT MAX(id) FROM items").fetchone()[0]


    def add_items(db, rows):
        for name, room, quantity in rows:
            add_item(db, name, room, quantity)
    ''',
    r'''
    def add_item(db, name, room, quantity=1):
        cur = db.execute(
            "INSERT INTO items (name, room, quantity) VALUES (:name, :room, :quantity)",
            {"name": name, "room": room, "quantity": quantity},
        )
        db.commit()
        return cur.lastrowid


    def add_items(db, rows):
        db.executemany(
            "INSERT INTO items (name, room, quantity) VALUES (?, ?, ?)",
            rows,
        )
        db.commit()
    ''',
    [
        ("add_item stores the row and returns its id", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, room TEXT NOT NULL, quantity INTEGER NOT NULL)")
        ids = [add_item(db, "drill", "lab"), add_item(db, "saw", "shed", 2)]
        rows = db.execute("SELECT id, name, room, quantity FROM items ORDER BY id").fetchall()
        db.close()
        assert ids == [1, 2], ids
        assert rows == [(1, "drill", "lab", 1), (2, "saw", "shed", 2)], rows
        '''),
        ("quotes and SQL inside values are stored as text", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, room TEXT NOT NULL, quantity INTEGER NOT NULL)")
        name = "O'Brien's drill"
        room = "lab'); DROP TABLE items; --"
        new_id = add_item(db, name, room, 3)
        row = db.execute("SELECT name, room, quantity FROM items WHERE id = ?", (new_id,)).fetchone()
        db.close()
        assert row == (name, room, 3), row
        '''),
        ("add_items inserts every tuple and commits", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "items.sqlite"
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, room TEXT NOT NULL, quantity INTEGER NOT NULL)")
            add_items(db, [("tape", "lab", 4), ("glue", "Ann's desk", 1)])
            other = sqlite3.connect(path)
            rows = other.execute("SELECT name, room, quantity FROM items ORDER BY id").fetchall()
            other.close()
            db.close()
        assert rows == [("tape", "lab", 4), ("glue", "Ann's desk", 1)], rows
        '''),
        ("an empty list inserts nothing", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, room TEXT NOT NULL, quantity INTEGER NOT NULL)")
        add_items(db, [])
        count = db.execute("SELECT COUNT(*) FROM items").fetchone()[0]
        db.close()
        assert count == 0, count
        '''),
    ],
    [
        "Try a name with an apostrophe, such as `O'Brien's drill`. Print the SQL the f-string builds and look where the string literal ends.",
        "Write `:name`, `:room` and `:quantity` in the SQL and pass a dict with those keys. `executemany` takes the SQL once, with `?` marks, and the whole list of tuples.",
        "`cur = db.execute(\"INSERT INTO items (name, room, quantity) VALUES (:name, :room, :quantity)\", {\"name\": name, \"room\": room, \"quantity\": quantity})`, then `db.commit()` and `return cur.lastrowid`.",
    ],
    r'''
    Formatting values into SQL makes the data part of the statement: an apostrophe breaks it,
    and a crafted value changes what it does. Placeholders keep the statement fixed and send
    the values beside it, so `O'Brien's drill` and `lab'); DROP TABLE items; --` are stored
    exactly as written.

    `cursor.lastrowid` names the row this insert created. `SELECT MAX(id)` is a second query
    that answers a different question, and it returns another program's row as soon as a
    second connection writes to the same file in between.
    ''',
)

# ---------------------------------------------------------------- 5. select

lesson(
    "sqlite-select-order", "SELECT, WHERE, ORDER BY, LIMIT",
    r'''
    # SELECT, WHERE, ORDER BY, LIMIT

    `WHERE` picks rows, `ORDER BY` sorts them, and `LIMIT` with `OFFSET` cuts one page out of the result. Without `ORDER BY`, SQLite returns rows in whatever order is cheapest. That often looks like insertion order, until an index or a different query plan changes it.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE items"
               " (id INTEGER PRIMARY KEY,"
               " name TEXT, price REAL)")
    db.executemany(
        "INSERT INTO items (name, price)"
        " VALUES (?, ?)",
        [("tape", 2.0), ("cable", 2.0),
         ("saw", 9.5), ("glue", 1.0)])
    q = ("SELECT name FROM items"
         " ORDER BY price, name, id"
         " LIMIT ? OFFSET ?")
    for page in range(2):
        rows = db.execute(q, (2, page * 2))
        print([r[0] for r in rows])
    db.close()
    ```

    ## Pages need a total order

    A page is a slice of a sorted list, so the sort must give every row one fixed place. Sorting by `price` alone leaves `tape` and `cable` tied, and SQL promises nothing about the order of ties: a row can land on two pages, or on none. Add keys until the order is total, ending with a unique column such as `id`. For long lists, keyset pagination, taught in Python: transactions and resilient services, continues from the last key seen instead of counting rows with `OFFSET`.
    ''',
    r'''
    The table is `items(id INTEGER PRIMARY KEY, name, room, price)`. Write
    `cheapest(db, room, page, size)` returning the `(name, price)` pairs of the items in
    `room` for page number `page`, counted from 0, with `size` rows per page, sorted by
    price, then name, then id. Pass every value, the page bounds too, as a placeholder.
    ''',
    r'''
    def cheapest(db, room, page, size):
        rows = db.execute(
            "SELECT name, price FROM items WHERE room = ? ORDER BY price LIMIT ? OFFSET ?",
            (room, size, page),
        )
        return rows.fetchall()
    ''',
    r'''
    def cheapest(db, room, page, size):
        rows = db.execute(
            """
            SELECT name, price FROM items
            WHERE room = ?
            ORDER BY price, name, id
            LIMIT ? OFFSET ?
            """,
            (room, size, page * size),
        )
        return rows.fetchall()
    ''',
    [
        ("the first page is cheapest first, ties by name", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, price REAL)")
        db.executemany("INSERT INTO items (name, room, price) VALUES (?, ?, ?)", [("tape", "lab", 2.0), ("cable", "lab", 2.0), ("saw", "shed", 9.5), ("glue", "lab", 1.0), ("drill", "lab", 40.0), ("brush", "lab", 2.0)])
        got = cheapest(db, "lab", 0, 3)
        db.close()
        assert got == [("glue", 1.0), ("brush", 2.0), ("cable", 2.0)], got
        '''),
        ("the second page continues where the first stopped", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, price REAL)")
        db.executemany("INSERT INTO items (name, room, price) VALUES (?, ?, ?)", [("tape", "lab", 2.0), ("cable", "lab", 2.0), ("saw", "shed", 9.5), ("glue", "lab", 1.0), ("drill", "lab", 40.0), ("brush", "lab", 2.0)])
        got = cheapest(db, "lab", 1, 3)
        db.close()
        assert got == [("tape", 2.0), ("drill", 40.0)], got
        '''),
        ("pages cover every row exactly once", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, price REAL)")
        db.executemany("INSERT INTO items (name, room, price) VALUES (?, ?, ?)", [("tape", "lab", 2.0), ("cable", "lab", 2.0), ("saw", "shed", 9.5), ("glue", "lab", 1.0), ("drill", "lab", 40.0), ("brush", "lab", 2.0)])
        pages = [cheapest(db, "lab", page, 2) for page in range(4)]
        db.close()
        assert pages == [[("glue", 1.0), ("brush", 2.0)], [("cable", 2.0), ("tape", 2.0)], [("drill", 40.0)], []], pages
        '''),
        ("only the requested room, quotes included", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, price REAL)")
        db.executemany("INSERT INTO items (name, room, price) VALUES (?, ?, ?)", [("saw", "shed", 9.5), ("lamp", "Ann's desk", 3.0), ("glue", "lab", 1.0)])
        got = [cheapest(db, room, 0, 10) for room in ("shed", "Ann's desk", "nowhere")]
        db.close()
        assert got == [[("saw", 9.5)], [("lamp", 3.0)], []], got
        '''),
    ],
    [
        "Three lab items cost 2.0. Which order does the task ask for among them, and does your `ORDER BY` say so?",
        "Each extra `ORDER BY` key breaks the ties left by the one before it. And `OFFSET` counts rows, not pages: page 2 with 3 rows per page starts after 6 rows.",
        "`ORDER BY price, name, id LIMIT ? OFFSET ?` with the values `(room, size, page * size)`.",
    ],
    r'''
    Sorting by price alone left the three items at 2.0 in no promised order. Here they came
    back in insertion order, which the checks reject, and under another query plan they could
    swap places between two requests, so one page repeats a row and another misses it. Ending
    the sort with `id`, which is unique, makes the order total.

    `OFFSET` skips rows, so page `n` of size `k` starts at `n * k`. Passing the room and both
    bounds as placeholders keeps the SQL text the same for every page, and Python reuses the
    prepared statement.
    ''',
)

# ---------------------------------------------------------------- 6. update and delete

lesson(
    "sqlite-update-delete", "UPDATE and DELETE",
    r'''
    # UPDATE and DELETE

    `UPDATE` and `DELETE` change every row their `WHERE` matches. Leave `WHERE` out and they change the whole table. Match on a column that is not unique and they may change rows you did not mean.

    `cursor.rowcount` says how many rows the statement changed. Check it before you commit, and roll back when it is not the number you expected.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE items"
               " (id INTEGER PRIMARY KEY,"
               " name TEXT, qty INTEGER)")
    db.executemany("INSERT INTO items"
                   " (name, qty) VALUES (?, ?)",
                   [("cable", 3), ("cable", 5)])
    db.commit()
    cur = db.execute(
        "UPDATE items SET qty = 0"
        " WHERE name = ?", ("cable",))
    print(cur.rowcount)  # 2, not 1
    db.rollback()
    cur = db.execute("DELETE FROM items"
                     " WHERE id = ?", (9,))
    print(cur.rowcount)  # 0: no such row
    db.close()
    ```

    - By default Python opens a transaction before `UPDATE` and `DELETE`, so `rollback()` undoes them until you call `commit()`.
    - `rowcount` is `-1` after a `SELECT`. Read it only after statements that change rows.
    - Identify a row by its primary key when you can. When you match another column, treat more than one match as an error.
    ''',
    r'''
    The table is `items(id INTEGER PRIMARY KEY, name, quantity)`. Write
    `set_quantity(db, name, quantity)` that sets the quantity of the one item called `name`
    and commits; raise `LookupError` when no item has that name and `ValueError` when several
    do, leaving the table unchanged either way. Write `remove_item(db, item_id)` that deletes
    the item, commits and returns `True`, or `False` when there was no such item.
    ''',
    r'''
    def set_quantity(db, name, quantity):
        db.execute("UPDATE items SET quantity = ? WHERE name = ?", (quantity, name))
        db.commit()


    def remove_item(db, item_id):
        db.execute("DELETE FROM items WHERE id = ?", (item_id,))
        db.commit()
        return True
    ''',
    r'''
    def set_quantity(db, name, quantity):
        cur = db.execute("UPDATE items SET quantity = ? WHERE name = ?", (quantity, name))
        changed = cur.rowcount
        if changed != 1:
            db.rollback()
            if changed == 0:
                raise LookupError(f"no item named {name!r}")
            raise ValueError(f"{changed} items are named {name!r}")
        db.commit()


    def remove_item(db, item_id):
        cur = db.execute("DELETE FROM items WHERE id = ?", (item_id,))
        db.commit()
        return cur.rowcount == 1
    ''',
    [
        ("changes exactly the named item and commits", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "items.sqlite"
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL)")
            db.executemany("INSERT INTO items (name, quantity) VALUES (?, ?)", [("drill", 1), ("cable", 3), ("cable", 5), ("saw", 2)])
            db.commit()
            set_quantity(db, "drill", 4)
            other = sqlite3.connect(path)
            rows = other.execute("SELECT name, quantity FROM items ORDER BY id").fetchall()
            other.close()
            db.close()
        assert rows == [("drill", 4), ("cable", 3), ("cable", 5), ("saw", 2)], rows
        '''),
        ("a missing name raises LookupError", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL)")
        db.executemany("INSERT INTO items (name, quantity) VALUES (?, ?)", [("drill", 1), ("cable", 3), ("cable", 5), ("saw", 2)])
        db.commit()
        try:
            set_quantity(db, "hammer", 1)
            error = None
        except LookupError:
            error = "LookupError"
        db.close()
        assert error == "LookupError", error
        '''),
        ("an ambiguous name raises ValueError and changes nothing", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL)")
        db.executemany("INSERT INTO items (name, quantity) VALUES (?, ?)", [("drill", 1), ("cable", 3), ("cable", 5), ("saw", 2)])
        db.commit()
        try:
            set_quantity(db, "cable", 0)
            error = None
        except ValueError:
            error = "ValueError"
        rows = db.execute("SELECT quantity FROM items WHERE name = ? ORDER BY id", ("cable",)).fetchall()
        db.close()
        assert error == "ValueError", error
        assert rows == [(3,), (5,)], rows
        '''),
        ("remove_item reports whether it deleted a row, and commits", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "items.sqlite"
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL)")
            db.executemany("INSERT INTO items (name, quantity) VALUES (?, ?)", [("drill", 1), ("cable", 3), ("saw", 2)])
            db.commit()
            results = (remove_item(db, 2), remove_item(db, 2))
            other = sqlite3.connect(path)
            left = other.execute("SELECT id FROM items ORDER BY id").fetchall()
            other.close()
            db.close()
        assert results == (True, False), results
        assert left == [(1,), (3,)], left
        '''),
    ],
    [
        "`db.execute` returns a cursor. Its `rowcount` says how many rows the `UPDATE` or `DELETE` changed: compare it with 1.",
        "When `rowcount` is not 1, call `db.rollback()` before raising, so the unwanted update disappears instead of waiting for the next commit.",
        "`changed = cur.rowcount`; if `changed != 1`, call `db.rollback()` and raise `LookupError` for 0 or `ValueError` otherwise; else `db.commit()`. `remove_item` returns `cur.rowcount == 1`.",
    ],
    r'''
    Two items are called `cable`, so `WHERE name = ?` matched both and the first version set
    both quantities. The statement itself succeeded; only `rowcount` shows that it did more
    than intended. Checking it before `commit()` and rolling back turns a silent mistake into
    a clear error that leaves the data as it was.

    The same count tells `remove_item` whether there was anything to delete, without a
    separate `SELECT` that could disagree with the `DELETE` by the time it runs.
    ''',
)

# ---------------------------------------------------------------- 7. group by

lesson(
    "sqlite-group-by", "GROUP BY and aggregates",
    r'''
    # GROUP BY and aggregates

    `COUNT`, `SUM`, `AVG`, `MIN` and `MAX` reduce many rows to one value. With `GROUP BY room` you get one result row per room, and each aggregate runs over the rows of its own group.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE items (room TEXT,"
               " qty INTEGER, retired INTEGER)")
    db.executemany(
        "INSERT INTO items VALUES (?, ?, ?)",
        [("lab", 2, 0), ("lab", 5, 0),
         ("lab", 1, 1), ("shed", 4, 0)])
    q = """SELECT room, COUNT(*), SUM(qty)
    FROM items WHERE retired = 0
    GROUP BY room HAVING SUM(qty) > 3
    ORDER BY room"""
    print(db.execute(q).fetchall())
    db.close()
    ```

    ## WHERE or HAVING

    `WHERE` filters rows before they are grouped, so a retired item never reaches the count. `HAVING` filters groups after the aggregates are computed, so it can test `COUNT(*)` or `SUM(qty)`. A condition on a plain column belongs in `WHERE`. In `HAVING`, SQLite takes that column from one arbitrary row of the group.

    - `COUNT(*)` counts rows. `COUNT(serial)` skips rows whose `serial` is `NULL`.
    - `SUM` over no rows is `NULL`. `TOTAL` gives `0.0`, and `COALESCE(SUM(qty), 0)` gives `0`.
    ''',
    r'''
    The table is `items(id, name, room, quantity, retired)`, with `retired` 0 or 1. Write
    `room_report(db, min_items)` returning `(room, items, total)` for each room, counting and
    summing only items that are not retired, and keeping only rooms with at least `min_items`
    such items. Sort by total, largest first, then by room name.
    ''',
    r'''
    def room_report(db, min_items):
        rows = db.execute(
            """
            SELECT room, COUNT(*), SUM(quantity) FROM items
            GROUP BY room
            HAVING COUNT(*) >= ? AND retired = 0
            ORDER BY SUM(quantity) DESC
            """,
            (min_items,),
        )
        return rows.fetchall()
    ''',
    r'''
    def room_report(db, min_items):
        rows = db.execute(
            """
            SELECT room, COUNT(*) AS items, SUM(quantity) AS total
            FROM items
            WHERE retired = 0
            GROUP BY room
            HAVING COUNT(*) >= ?
            ORDER BY total DESC, room
            """,
            (min_items,),
        )
        return rows.fetchall()
    ''',
    [
        ("counts and sums the active items of each room", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, quantity INTEGER, retired INTEGER NOT NULL DEFAULT 0)")
        db.executemany("INSERT INTO items (name, room, quantity, retired) VALUES (?, ?, ?, ?)", [("drill", "lab", 2, 0), ("scope", "lab", 1, 0), ("old scope", "lab", 9, 1), ("saw", "shed", 4, 0), ("rake", "shed", 1, 0), ("lamp", "office", 5, 0), ("fax", "attic", 1, 1)])
        got = room_report(db, 1)
        db.close()
        assert got == [("office", 1, 5), ("shed", 2, 5), ("lab", 2, 3)], got
        '''),
        ("retired items never count", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, quantity INTEGER, retired INTEGER NOT NULL DEFAULT 0)")
        db.executemany("INSERT INTO items (name, room, quantity, retired) VALUES (?, ?, ?, ?)", [("old scope", "lab", 9, 1), ("drill", "lab", 2, 0), ("scope", "lab", 1, 0), ("fax", "attic", 1, 1)])
        got = room_report(db, 1)
        db.close()
        assert got == [("lab", 2, 3)], got
        '''),
        ("HAVING keeps rooms with enough active items", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, quantity INTEGER, retired INTEGER NOT NULL DEFAULT 0)")
        db.executemany("INSERT INTO items (name, room, quantity, retired) VALUES (?, ?, ?, ?)", [("drill", "lab", 2, 0), ("scope", "lab", 1, 0), ("old scope", "lab", 9, 1), ("saw", "shed", 4, 0), ("rake", "shed", 1, 0), ("lamp", "office", 5, 0)])
        got = [room_report(db, 2), room_report(db, 3)]
        db.close()
        assert got == [[("shed", 2, 5), ("lab", 2, 3)], []], got
        '''),
        ("equal totals are ordered by room name", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, quantity INTEGER, retired INTEGER NOT NULL DEFAULT 0)")
        db.executemany("INSERT INTO items (name, room, quantity, retired) VALUES (?, ?, ?, ?)", [("tape", "store", 3, 0), ("glue", "attic", 3, 0), ("pins", "bench", 1, 0), ("clip", "bench", 2, 0)])
        got = room_report(db, 1)
        db.close()
        assert got == [("attic", 1, 3), ("bench", 2, 3), ("store", 1, 3)], got
        '''),
        ("no items give no rows", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, room TEXT, quantity INTEGER, retired INTEGER NOT NULL DEFAULT 0)")
        got = room_report(db, 0)
        db.close()
        assert got == [], got
        '''),
    ],
    [
        "Where does `retired = 0` belong: before the rows are grouped, or after? The lab's retired scope must not be counted at all.",
        "`WHERE` filters rows and `HAVING` filters groups. Move `retired = 0` into `WHERE`, keep `COUNT(*) >= ?` in `HAVING`, and add a second sort key for equal totals.",
        "`SELECT room, COUNT(*), SUM(quantity) AS total FROM items WHERE retired = 0 GROUP BY room HAVING COUNT(*) >= ? ORDER BY total DESC, room`.",
    ],
    r'''
    In the first version the retired scope was grouped with the lab and counted, and
    `retired = 0` in `HAVING` tested one arbitrary row of each group, so a whole room could
    vanish or keep items it should not. Filtering rows is the job of `WHERE`, which runs
    before grouping.

    `HAVING` is for conditions on the aggregates themselves, such as how many items a room
    has. The second sort key, `room`, fixes the order of rooms with equal totals.
    ''',
)

# ---------------------------------------------------------------- 8. join

lesson(
    "sqlite-join", "Related tables and JOIN",
    r'''
    # Related tables and JOIN

    Store each fact once. Rooms go in a `rooms` table, items in `items`, and each item keeps the id of its room in `room_id`. A join puts the two back together for one query.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.executescript("""
    CREATE TABLE rooms (id INTEGER
      PRIMARY KEY, name TEXT);
    CREATE TABLE items (id INTEGER
      PRIMARY KEY, name TEXT, room_id INT);
    INSERT INTO rooms VALUES (1, 'lab'),
      (2, 'shed');
    INSERT INTO items VALUES (1, 'drill', 1);
    """)
    q = """SELECT r.name, COUNT(i.id)
    FROM rooms AS r
    LEFT JOIN items AS i ON i.room_id = r.id
    GROUP BY r.id ORDER BY r.name"""
    print(db.execute(q).fetchall())
    db.close()
    ```

    - `JOIN`, short for `INNER JOIN`, keeps only pairs that match. A room without items, or an item whose `room_id` is `NULL`, disappears.
    - `LEFT JOIN` keeps every row of the left table and fills the right side with `NULL` when nothing matches.
    - `COUNT(i.id)` counts matched items, so an empty room gets 0. `COUNT(*)` would count its one `NULL` row as 1.
    - A condition on the right table in `WHERE` throws those `NULL` rows away again. To filter the items but keep every room, put the condition in `ON`.
    ''',
    r'''
    The tables are `rooms(id, name)` and `items(id, name, quantity, room_id)`. Write
    `item_rooms(db)` returning `(item, room)` name pairs for items that have a room, sorted by
    item name, then item id. Write `stock_by_room(db)` returning `(room, count)` for every
    room, where `count` is its number of items with `quantity > 0`, 0 for none, sorted by
    room name.
    ''',
    r'''
    def item_rooms(db):
        rows = db.execute(
            """
            SELECT items.name, rooms.name FROM items
            JOIN rooms ON rooms.id = items.room_id
            ORDER BY items.name, items.id
            """
        )
        return rows.fetchall()


    def stock_by_room(db):
        rows = db.execute(
            """
            SELECT rooms.name, COUNT(*) FROM rooms
            LEFT JOIN items ON items.room_id = rooms.id
            WHERE items.quantity > 0
            GROUP BY rooms.id
            ORDER BY rooms.name
            """
        )
        return rows.fetchall()
    ''',
    r'''
    def item_rooms(db):
        rows = db.execute(
            """
            SELECT i.name, r.name
            FROM items AS i
            JOIN rooms AS r ON r.id = i.room_id
            ORDER BY i.name, i.id
            """
        )
        return rows.fetchall()


    def stock_by_room(db):
        rows = db.execute(
            """
            SELECT r.name, COUNT(i.id)
            FROM rooms AS r
            LEFT JOIN items AS i ON i.room_id = r.id AND i.quantity > 0
            GROUP BY r.id
            ORDER BY r.name, r.id
            """
        )
        return rows.fetchall()
    ''',
    [
        ("item_rooms pairs items with rooms and leaves out unplaced items", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id));")
        db.executemany("INSERT INTO rooms VALUES (?, ?)", [(1, "shed"), (2, "lab"), (3, "attic"), (4, "office")])
        db.executemany("INSERT INTO items (name, quantity, room_id) VALUES (?, ?, ?)", [("drill", 2, 2), ("scope", 0, 2), ("saw", 1, 1), ("cable", 3, None), ("fan", 0, 4), ("battery", 5, 2)])
        got = item_rooms(db)
        db.close()
        assert got == [("battery", "lab"), ("drill", "lab"), ("fan", "office"), ("saw", "shed"), ("scope", "lab")], got
        '''),
        ("items with the same name keep id order", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id));")
        db.executemany("INSERT INTO rooms VALUES (?, ?)", [(1, "shed"), (2, "lab")])
        db.executemany("INSERT INTO items (id, name, quantity, room_id) VALUES (?, ?, ?, ?)", [(7, "cable", 1, 2), (3, "cable", 1, 1), (5, "awl", 1, 2)])
        got = item_rooms(db)
        db.close()
        assert got == [("awl", "lab"), ("cable", "shed"), ("cable", "lab")], got
        '''),
        ("stock_by_room lists every room, empty ones with 0", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id));")
        db.executemany("INSERT INTO rooms VALUES (?, ?)", [(1, "shed"), (2, "lab"), (3, "attic"), (4, "office")])
        db.executemany("INSERT INTO items (name, quantity, room_id) VALUES (?, ?, ?)", [("drill", 2, 2), ("scope", 0, 2), ("saw", 1, 1), ("cable", 3, None), ("fan", 0, 4), ("battery", 5, 2)])
        got = stock_by_room(db)
        db.close()
        assert got == [("attic", 0), ("lab", 2), ("office", 0), ("shed", 1)], got
        '''),
        ("a room whose items are all out of stock still appears", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id));")
        db.executemany("INSERT INTO rooms VALUES (?, ?)", [(1, "office")])
        db.executemany("INSERT INTO items (name, quantity, room_id) VALUES (?, ?, ?)", [("fan", 0, 1), ("lamp", 0, 1)])
        got = stock_by_room(db)
        db.close()
        assert got == [("office", 0)], got
        '''),
        ("no rooms give no rows", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        db.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, quantity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id));")
        got = (item_rooms(db), stock_by_room(db))
        db.close()
        assert got == ([], []), got
        '''),
    ],
    [
        "Which rooms are missing from `stock_by_room`? Look at what `WHERE items.quantity > 0` does to a room whose joined item columns are all `NULL`.",
        "Move `quantity > 0` from `WHERE` into the `ON` clause of the `LEFT JOIN`, and count `items.id` instead of `*`.",
        "`SELECT r.name, COUNT(i.id) FROM rooms AS r LEFT JOIN items AS i ON i.room_id = r.id AND i.quantity > 0 GROUP BY r.id ORDER BY r.name, r.id`.",
    ],
    r'''
    A `LEFT JOIN` gives the attic one row with `NULL` item columns, and `NULL > 0` is not
    true, so `WHERE` dropped the attic after the join had kept it. In `ON`, the same
    condition only decides which items match, and every room still appears.

    With no matching items, a room's row has `i.id` set to `NULL`. `COUNT(i.id)` skips it and
    gives 0, while `COUNT(*)` counts that row and gives 1.
    ''',
)

# ---------------------------------------------------------------- 9. row identity

lesson(
    "sqlite-row-identity", "Row identity: keys and rowid",
    r'''
    # Row identity: keys and rowid

    Every ordinary SQLite table has a hidden 64-bit integer key, `rowid`, that orders its storage. A column declared exactly `INTEGER PRIMARY KEY` becomes another name for it: leave it out of an insert and SQLite assigns the next number. `INT PRIMARY KEY` or `TEXT PRIMARY KEY` is a separate unique key, and the hidden `rowid` stays.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE a (id INTEGER"
               " PRIMARY KEY, name TEXT)")
    db.execute("CREATE TABLE b (id INT"
               " PRIMARY KEY, name TEXT)")
    for t in ("a", "b"):
        db.execute(f"INSERT INTO {t} (name)"
                   " VALUES ('x')")
        q = f"SELECT rowid, id FROM {t}"
        print(t, db.execute(q).fetchone())
    db.close()
    ```

    ## Composite keys and WITHOUT ROWID

    `PRIMARY KEY (room, shelf)` makes the pair the identity: shelf 1 may exist in every room, but only once in each. A table declared `WITHOUT ROWID` stores its rows by the primary key and has no `rowid` at all, so `SELECT rowid` fails. Its key columns are always `NOT NULL`. An ordinary table, for historical reasons, accepts `NULL` in any primary key that is not `INTEGER PRIMARY KEY`.
    ''',
    r'''
    Write `create_tables(db)` creating `items(id, name)` whose `id` is the rowid alias, and
    `slots(room TEXT, shelf INTEGER, item_id INTEGER)` identified by `(room, shelf)` and
    stored `WITHOUT ROWID`. Write `add_item(db, name)` returning the new item's id, and
    `place(db, room, shelf, item_id)` inserting one slot.
    ''',
    r'''
    def create_tables(db):
        db.execute("CREATE TABLE items (id INT PRIMARY KEY, name TEXT NOT NULL)")
        db.execute(
            "CREATE TABLE slots (room TEXT, shelf INTEGER, item_id INTEGER, PRIMARY KEY (room, shelf))"
        )


    def add_item(db, name):
        cur = db.execute("INSERT INTO items (name) VALUES (?)", (name,))
        return cur.lastrowid


    def place(db, room, shelf, item_id):
        db.execute(
            "INSERT INTO slots (room, shelf, item_id) VALUES (?, ?, ?)",
            (room, shelf, item_id),
        )
    ''',
    r'''
    def create_tables(db):
        db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")
        db.execute(
            """
            CREATE TABLE slots (
                room TEXT,
                shelf INTEGER,
                item_id INTEGER,
                PRIMARY KEY (room, shelf)
            ) WITHOUT ROWID
            """
        )


    def add_item(db, name):
        cur = db.execute("INSERT INTO items (name) VALUES (?)", (name,))
        return cur.lastrowid


    def place(db, room, shelf, item_id):
        db.execute(
            "INSERT INTO slots (room, shelf, item_id) VALUES (?, ?, ?)",
            (room, shelf, item_id),
        )
    ''',
    [
        ("items.id is the rowid", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_tables(db)
        ids = [add_item(db, "drill"), add_item(db, "saw")]
        rows = db.execute("SELECT rowid, id, name FROM items ORDER BY rowid").fetchall()
        db.close()
        assert ids == [1, 2], ids
        assert rows == [(1, 1, "drill"), (2, 2, "saw")], rows
        '''),
        ("an explicit id is kept, and the next id follows it", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_tables(db)
        db.execute("INSERT INTO items (id, name) VALUES (?, ?)", (10, "scope"))
        got = add_item(db, "probe")
        db.close()
        assert got == 11, got
        '''),
        ("a slot is identified by room and shelf together", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_tables(db)
        place(db, "lab", 1, 1)
        place(db, "shed", 1, 2)
        place(db, "lab", 2, 3)
        try:
            place(db, "lab", 1, 4)
            duplicate = "stored"
        except sqlite3.IntegrityError:
            duplicate = "rejected"
        count = db.execute("SELECT COUNT(*) FROM slots").fetchone()[0]
        db.close()
        assert duplicate == "rejected", duplicate
        assert count == 3, count
        '''),
        ("slots has no rowid", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_tables(db)
        try:
            db.execute("SELECT rowid FROM slots")
            has_rowid = True
        except sqlite3.OperationalError:
            has_rowid = False
        db.close()
        assert has_rowid is False, "slots still has a rowid: declare it WITHOUT ROWID"
        '''),
        ("slot key parts cannot be NULL", r'''
        import sqlite3
        db = sqlite3.connect(":memory:")
        create_tables(db)
        got = []
        for room, shelf in ((None, 1), ("lab", None)):
            try:
                place(db, room, shelf, 1)
                got.append("stored")
            except sqlite3.IntegrityError:
                got.append("rejected")
        db.close()
        assert got == ["rejected", "rejected"], got
        '''),
    ],
    [
        "Select `rowid, id` from your `items` table. If `id` is `None`, it is not the rowid alias. Which exact spelling of the type makes it one?",
        "Only `INTEGER PRIMARY KEY`, spelled that way, aliases the rowid. For `slots`, write `WITHOUT ROWID` after the closing parenthesis of the column list.",
        "`CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL)` and `CREATE TABLE slots (room TEXT, shelf INTEGER, item_id INTEGER, PRIMARY KEY (room, shelf)) WITHOUT ROWID`.",
    ],
    r'''
    With `INT PRIMARY KEY`, `id` was an ordinary column that nobody filled, so it stayed
    `NULL` while `lastrowid` reported the hidden rowid. The two numbers only looked related.
    Spelled `INTEGER PRIMARY KEY`, the column is the rowid, so an explicit id is kept and the
    next insert continues after it.

    `WITHOUT ROWID` makes the composite key the real storage key. That removes `rowid`, and
    it enforces `NOT NULL` on `room` and `shelf`, which an ordinary table does not do for a
    composite primary key.
    ''',
)

# ---------------------------------------------------------------- 10. foreign keys

lesson(
    "sqlite-foreign-keys", "Foreign keys",
    r'''
    # Foreign keys

    `room_id INTEGER REFERENCES rooms(id)` declares that every item belongs to an existing room. SQLite enforces it only on connections that ran `PRAGMA foreign_keys = ON`. The setting is off by default, it is not saved in the file, and every new connection starts with it off again.

    ```python
    import sqlite3

    db = sqlite3.connect(":memory:")
    db.executescript("""
    CREATE TABLE rooms (id INTEGER
      PRIMARY KEY);
    CREATE TABLE items (id INTEGER
      PRIMARY KEY, room_id INTEGER
      REFERENCES rooms(id));
    """)
    q = "PRAGMA foreign_keys"
    print(db.execute(q).fetchone())  # (0,)
    db.execute("INSERT INTO items VALUES"
               " (1, 99)")  # accepted
    db.commit()
    db.execute("PRAGMA foreign_keys = ON")
    try:
        db.execute("INSERT INTO items VALUES"
                   " (2, 98)")
    except sqlite3.IntegrityError as e:
        print(e)
    db.close()
    ```

    ## Turn it on, then check

    Set the pragma in the one function that opens connections, and read it back. Inside an open transaction the pragma does nothing, and a SQLite build without foreign keys returns no row. Rows written while it was off are not checked later; `PRAGMA foreign_key_check` lists them.

    - `ON DELETE CASCADE` deletes the children together with their parent.
    - `ON DELETE RESTRICT` refuses to delete a parent that still has children.
    ''',
    r'''
    Write `connect(path)` returning a connection with foreign keys enforced, raising
    `RuntimeError` when `PRAGMA foreign_keys` does not read back `(1,)`. Write
    `create_schema(db)` with `rooms(id, name)`, `items(id, room_id, name)` whose `room_id`
    must name a room and blocks deleting it, and `notes(id, item_id, text)` whose rows are
    deleted with their item.
    ''',
    r'''
    import sqlite3


    def connect(path):
        return sqlite3.connect(path)


    def create_schema(db):
        db.executescript(
            """
            PRAGMA foreign_keys = ON;
            CREATE TABLE rooms (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL UNIQUE
            );
            CREATE TABLE items (
                id INTEGER PRIMARY KEY,
                room_id INTEGER NOT NULL REFERENCES rooms(id) ON DELETE RESTRICT,
                name TEXT NOT NULL
            );
            CREATE TABLE notes (
                id INTEGER PRIMARY KEY,
                item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                text TEXT NOT NULL
            );
            """
        )
    ''',
    r'''
    import sqlite3


    def connect(path):
        db = sqlite3.connect(path)
        db.execute("PRAGMA foreign_keys = ON")
        if db.execute("PRAGMA foreign_keys").fetchone() != (1,):
            db.close()
            raise RuntimeError("this connection does not enforce foreign keys")
        return db


    def create_schema(db):
        db.executescript(
            """
            CREATE TABLE rooms (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL UNIQUE
            );
            CREATE TABLE items (
                id INTEGER PRIMARY KEY,
                room_id INTEGER NOT NULL REFERENCES rooms(id) ON DELETE RESTRICT,
                name TEXT NOT NULL
            );
            CREATE TABLE notes (
                id INTEGER PRIMARY KEY,
                item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                text TEXT NOT NULL
            );
            """
        )
    ''',
    [
        ("every new connection enforces foreign keys", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            setup = connect(path)
            create_schema(setup)
            setup.close()
            first, second = connect(path), connect(path)
            got = [db.execute("PRAGMA foreign_keys").fetchone() for db in (first, second)]
            first.close()
            second.close()
        assert got == [(1,), (1,)], got
        '''),
        ("an item must name an existing room", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            setup = connect(path)
            create_schema(setup)
            setup.close()
            db = connect(path)
            try:
                db.execute("INSERT INTO items (room_id, name) VALUES (?, ?)", (99, "ghost"))
                result = "stored"
            except sqlite3.IntegrityError:
                result = "rejected"
            db.close()
        assert result == "rejected", "an item in room 99, which does not exist, was " + result
        '''),
        ("a room that still has items cannot be deleted", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            setup = connect(path)
            create_schema(setup)
            setup.close()
            db = connect(path)
            db.execute("INSERT INTO rooms (id, name) VALUES (?, ?)", (1, "lab"))
            db.execute("INSERT INTO items (room_id, name) VALUES (?, ?)", (1, "drill"))
            db.commit()
            try:
                db.execute("DELETE FROM rooms WHERE id = ?", (1,))
                result = "deleted"
            except sqlite3.IntegrityError:
                result = "refused"
            db.rollback()
            rooms = db.execute("SELECT name FROM rooms").fetchall()
            db.close()
        assert result == "refused", result
        assert rooms == [("lab",)], rooms
        '''),
        ("deleting an item deletes its notes", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            setup = connect(path)
            create_schema(setup)
            setup.close()
            db = connect(path)
            db.execute("INSERT INTO rooms (id, name) VALUES (?, ?)", (1, "lab"))
            db.executemany("INSERT INTO items (id, room_id, name) VALUES (?, ?, ?)", [(1, 1, "drill"), (2, 1, "saw")])
            db.executemany("INSERT INTO notes (item_id, text) VALUES (?, ?)", [(1, "charge"), (1, "oil"), (2, "sharpen")])
            db.execute("DELETE FROM items WHERE id = ?", (1,))
            db.commit()
            notes = db.execute("SELECT text FROM notes ORDER BY id").fetchall()
            db.close()
        assert notes == [("sharpen",)], notes
        '''),
        ("an empty room can be deleted", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            setup = connect(path)
            create_schema(setup)
            setup.close()
            db = connect(path)
            db.executemany("INSERT INTO rooms (id, name) VALUES (?, ?)", [(1, "lab"), (2, "shed")])
            db.execute("INSERT INTO items (room_id, name) VALUES (?, ?)", (1, "drill"))
            db.execute("DELETE FROM rooms WHERE id = ?", (2,))
            db.commit()
            rooms = db.execute("SELECT name FROM rooms ORDER BY id").fetchall()
            db.close()
        assert rooms == [("lab",)], rooms
        '''),
    ],
    [
        "Open two connections with your `connect` and run `PRAGMA foreign_keys` on each. The setting belongs to a connection, not to the file.",
        "Move the pragma out of the schema script into `connect`, run it right after `sqlite3.connect`, then read it back with `fetchone()`.",
        "In `connect`: `db.execute(\"PRAGMA foreign_keys = ON\")`, then `if db.execute(\"PRAGMA foreign_keys\").fetchone() != (1,):` close the connection and raise `RuntimeError`; otherwise return `db`.",
    ],
    r'''
    The first version turned foreign keys on once, inside the schema script, on a connection
    that was closed straight afterwards. Every connection opened later started with them off,
    so orphan items and deleted rooms went through without an error. The rules are stored in
    the file; the switch is not.

    Putting the pragma in the only function that opens connections makes it impossible to
    forget, and reading it back catches the two silent failures: a pragma sent inside a
    transaction, and a SQLite build without foreign keys.
    ''',
)

# ---------------------------------------------------------------- 11. transactions

lesson(
    "sqlite-transactions", "Transactions and errors",
    r'''
    # Transactions and errors

    A transaction makes several statements one change: `commit()` keeps all of them and `rollback()` discards all of them. `with db:` commits when the block ends and rolls back when it raises, but it does not close the connection. `contextlib.closing` or `close()` does that.

    ```python
    import sqlite3
    from contextlib import closing

    db = sqlite3.connect(":memory:",
                         autocommit=True)
    with closing(db):
        db.execute("PRAGMA foreign_keys = ON")
        db.autocommit = False
        db.execute("CREATE TABLE t (x INTEGER"
                   " CHECK (x > 0))")
        db.commit()
        add = "INSERT INTO t VALUES (?)"
        try:
            with db:
                db.execute(add, (1,))
                db.execute(add, (-1,))
        except sqlite3.IntegrityError as e:
            print("rolled back:", e)
        q = "SELECT COUNT(*) FROM t"
        print(db.execute(q).fetchone())
    ```

    ## autocommit in Python 3.14

    With `autocommit=False`, a transaction is always open: Python begins one when connecting and again after every `commit()` or `rollback()`. A `PRAGMA foreign_keys` sent then does nothing, so connect with `autocommit=True`, set the pragma and switch to `False`. With `autocommit=True` itself, `with db:` does nothing at all. The savepoint and migration lessons in Python: transactions and resilient services build on this.
    ''',
    r'''
    Write `open_db(path)` returning a connection with `autocommit=False` and foreign keys
    enforced. Write `move_stock(path, item, from_room, to_room, qty)` that in one transaction
    subtracts `qty` from the `stock` row of `from_room`, raising `LookupError` when there is
    none, adds it to the row of `to_room`, inserting the row when missing, and logs the move
    in `moves`. On any error nothing changes and the error propagates. Always close the
    connection.
    ''',
    r'''
    import sqlite3


    def open_db(path):
        db = sqlite3.connect(path, autocommit=False)
        db.execute("PRAGMA foreign_keys = ON")
        return db


    def move_stock(path, item, from_room, to_room, qty):
        db = open_db(path)
        with db:
            db.execute(
                "UPDATE stock SET qty = qty - ? WHERE room_id = ? AND item = ?",
                (qty, from_room, item),
            )
            added = db.execute(
                "UPDATE stock SET qty = qty + ? WHERE room_id = ? AND item = ?",
                (qty, to_room, item),
            )
            if added.rowcount == 0:
                db.execute(
                    "INSERT INTO stock (room_id, item, qty) VALUES (?, ?, ?)",
                    (to_room, item, qty),
                )
            db.execute(
                "INSERT INTO moves (item, from_room, to_room, qty) VALUES (?, ?, ?, ?)",
                (item, from_room, to_room, qty),
            )
    ''',
    r'''
    import sqlite3
    from contextlib import closing


    def open_db(path):
        db = sqlite3.connect(path, autocommit=True)
        db.execute("PRAGMA foreign_keys = ON")
        if db.execute("PRAGMA foreign_keys").fetchone() != (1,):
            db.close()
            raise RuntimeError("this connection does not enforce foreign keys")
        db.autocommit = False
        return db


    def move_stock(path, item, from_room, to_room, qty):
        with closing(open_db(path)) as db:
            with db:
                taken = db.execute(
                    "UPDATE stock SET qty = qty - ? WHERE room_id = ? AND item = ?",
                    (qty, from_room, item),
                )
                if taken.rowcount != 1:
                    raise LookupError(f"room {from_room} has no {item!r}")
                added = db.execute(
                    "UPDATE stock SET qty = qty + ? WHERE room_id = ? AND item = ?",
                    (qty, to_room, item),
                )
                if added.rowcount == 0:
                    db.execute(
                        "INSERT INTO stock (room_id, item, qty) VALUES (?, ?, ?)",
                        (to_room, item, qty),
                    )
                db.execute(
                    "INSERT INTO moves (item, from_room, to_room, qty) VALUES (?, ?, ?, ?)",
                    (item, from_room, to_room, qty),
                )
    ''',
    [
        ("open_db enforces foreign keys with autocommit off", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock.sqlite"
            sqlite3.connect(path).close()
            db = open_db(path)
            got = (db.autocommit, db.execute("PRAGMA foreign_keys").fetchone())
            db.close()
        assert got == (False, (1,)), got
        '''),
        ("a move updates both rooms, creates a missing row and is logged", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock.sqlite"
            setup = sqlite3.connect(path)
            setup.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE); CREATE TABLE stock (room_id INTEGER NOT NULL REFERENCES rooms(id), item TEXT NOT NULL, qty INTEGER NOT NULL CHECK (qty >= 0), PRIMARY KEY (room_id, item)); CREATE TABLE moves (id INTEGER PRIMARY KEY, item TEXT NOT NULL, from_room INTEGER NOT NULL, to_room INTEGER NOT NULL, qty INTEGER NOT NULL);")
            setup.executemany("INSERT INTO rooms (id, name) VALUES (?, ?)", [(1, "lab"), (2, "shed"), (3, "office")])
            setup.executemany("INSERT INTO stock VALUES (?, ?, ?)", [(1, "cable", 5), (2, "cable", 1)])
            setup.commit()
            setup.close()
            move_stock(path, "cable", 1, 2, 3)
            move_stock(path, "cable", 2, 3, 2)
            check = sqlite3.connect(path)
            stock = check.execute("SELECT room_id, item, qty FROM stock ORDER BY room_id").fetchall()
            moves = check.execute("SELECT item, from_room, to_room, qty FROM moves ORDER BY id").fetchall()
            check.close()
        assert stock == [(1, "cable", 2), (2, "cable", 2), (3, "cable", 2)], stock
        assert moves == [("cable", 1, 2, 3), ("cable", 2, 3, 2)], moves
        '''),
        ("not enough stock raises and changes nothing", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock.sqlite"
            setup = sqlite3.connect(path)
            setup.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE); CREATE TABLE stock (room_id INTEGER NOT NULL REFERENCES rooms(id), item TEXT NOT NULL, qty INTEGER NOT NULL CHECK (qty >= 0), PRIMARY KEY (room_id, item)); CREATE TABLE moves (id INTEGER PRIMARY KEY, item TEXT NOT NULL, from_room INTEGER NOT NULL, to_room INTEGER NOT NULL, qty INTEGER NOT NULL);")
            setup.executemany("INSERT INTO rooms (id, name) VALUES (?, ?)", [(1, "lab"), (2, "shed")])
            setup.executemany("INSERT INTO stock VALUES (?, ?, ?)", [(1, "cable", 5), (2, "cable", 1)])
            setup.commit()
            setup.close()
            try:
                move_stock(path, "cable", 1, 2, 9)
                error = None
            except sqlite3.IntegrityError:
                error = "IntegrityError"
            check = sqlite3.connect(path)
            stock = check.execute("SELECT room_id, item, qty FROM stock ORDER BY room_id").fetchall()
            moves = check.execute("SELECT COUNT(*) FROM moves").fetchone()[0]
            check.close()
        assert error == "IntegrityError", error
        assert stock == [(1, "cable", 5), (2, "cable", 1)], stock
        assert moves == 0, moves
        '''),
        ("an unknown room or item changes nothing", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock.sqlite"
            setup = sqlite3.connect(path)
            setup.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE); CREATE TABLE stock (room_id INTEGER NOT NULL REFERENCES rooms(id), item TEXT NOT NULL, qty INTEGER NOT NULL CHECK (qty >= 0), PRIMARY KEY (room_id, item)); CREATE TABLE moves (id INTEGER PRIMARY KEY, item TEXT NOT NULL, from_room INTEGER NOT NULL, to_room INTEGER NOT NULL, qty INTEGER NOT NULL);")
            setup.executemany("INSERT INTO rooms (id, name) VALUES (?, ?)", [(1, "lab"), (2, "shed")])
            setup.executemany("INSERT INTO stock VALUES (?, ?, ?)", [(1, "cable", 5), (2, "cable", 1)])
            setup.commit()
            setup.close()
            errors = []
            for args in (("cable", 1, 99, 2), ("lamp", 1, 2, 1)):
                try:
                    move_stock(path, *args)
                    errors.append(None)
                except (sqlite3.IntegrityError, LookupError) as error:
                    errors.append(type(error).__name__)
            check = sqlite3.connect(path)
            stock = check.execute("SELECT room_id, item, qty FROM stock ORDER BY room_id, item").fetchall()
            moves = check.execute("SELECT COUNT(*) FROM moves").fetchone()[0]
            check.close()
        assert errors == ["IntegrityError", "LookupError"], errors
        assert stock == [(1, "cable", 5), (2, "cable", 1)], stock
        assert moves == 0, moves
        '''),
        ("the connection is closed, also after an error", r'''
        import gc, sqlite3, tempfile, warnings
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "stock.sqlite"
            setup = sqlite3.connect(path)
            setup.executescript("CREATE TABLE rooms (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE); CREATE TABLE stock (room_id INTEGER NOT NULL REFERENCES rooms(id), item TEXT NOT NULL, qty INTEGER NOT NULL CHECK (qty >= 0), PRIMARY KEY (room_id, item)); CREATE TABLE moves (id INTEGER PRIMARY KEY, item TEXT NOT NULL, from_room INTEGER NOT NULL, to_room INTEGER NOT NULL, qty INTEGER NOT NULL);")
            setup.executemany("INSERT INTO rooms (id, name) VALUES (?, ?)", [(1, "lab"), (2, "shed")])
            setup.executemany("INSERT INTO stock VALUES (?, ?, ?)", [(1, "cable", 5), (2, "cable", 1)])
            setup.commit()
            setup.close()
            gc.collect()
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                move_stock(path, "cable", 1, 2, 1)
                try:
                    move_stock(path, "cable", 1, 2, 50)
                except sqlite3.IntegrityError:
                    pass
                gc.collect()
        leaks = [w for w in caught if issubclass(w.category, ResourceWarning)]
        assert not leaks, "a connection was left open: with db: does not close it"
        '''),
    ],
    [
        "Print `PRAGMA foreign_keys` on a connection from your `open_db`. With `autocommit=False`, a transaction is already open when the pragma runs.",
        "Connect with `autocommit=True`, set the pragma, then set `db.autocommit = False`. Put the work in `with closing(open_db(path)) as db:` and `with db:`, and check the first update's `rowcount`.",
        "Inside `with db:`, raise `LookupError` when the first `UPDATE` changes no row. The `CHECK` and the foreign key raise `IntegrityError` by themselves, and leaving `with db:` with an exception rolls everything back.",
    ],
    r'''
    With `autocommit=False`, Python had already begun a transaction when the pragma ran, so
    foreign keys stayed off and a move to room 99 created stock in a room that does not
    exist. A source room without the item changed no row at all, which only `rowcount`
    reveals, and the destination gained stock from nowhere.

    `with db:` made the three statements one unit, so a failure in the second or third undid
    the first. It never closed the connection, though; `closing` does, on success and on
    error alike.
    ''',
)

# ---------------------------------------------------------------- 12. project

lesson(
    "sqlite-inventory-project", "Project: equipment inventory",
    r'''
    # Project: equipment inventory

    The last lesson puts the course together in one class, `Inventory`, over one database file. Every change runs in its own transaction, the report is one SQL query, and the data must still be there after the file is closed and opened again.

    ```python
    import sqlite3
    import tempfile
    from pathlib import Path

    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "inv.sqlite"
        a = sqlite3.connect(path,
                            autocommit=False)
        a.execute("CREATE TABLE t (x)")
        a.commit()
        a.execute("SELECT x FROM t").fetchall()
        b = sqlite3.connect(path, timeout=0)
        add = "INSERT INTO t VALUES (1)"
        try:
            b.execute(add)
            b.commit()
        except sqlite3.OperationalError as e:
            print("b:", e)
            b.rollback()
        a.commit()  # ends the read
        b.execute(add)
        b.commit()
        print("b: saved")
        a.close()
        b.close()
    ```

    ## The design

    - The constructor enforces foreign keys, then creates the tables with `CREATE TABLE IF NOT EXISTS`, so reopening a file keeps its data.
    - Each method runs inside `with self.db:`, so a failed change leaves nothing behind and a finished one is saved at once.
    - `report()` ends its transaction too. In SQLite's default journal mode, an open transaction, even one that only read, stops other connections from committing, the app's database browser included, as the example shows.
    - `close()` closes the connection, and `__enter__` with `__exit__` let `with Inventory(path)` call it.
    ''',
    r'''
    Write `Inventory(path)`, which opens or creates `rooms(id, name UNIQUE)` and
    `equipment(id, room_id, name, serial UNIQUE, quantity >= 0)` with foreign keys enforced.
    `add_room(name)` and `add(name, room_id, quantity=1, serial=None)` return new ids;
    `set_quantity(item_id, quantity)` and `remove(item_id)` raise `LookupError` for an unknown
    id; `report()` returns `(room, items, total quantity)` for every room, sorted by name;
    `close()` and `with` close the file.
    ''',
    r'''
    import sqlite3


    class Inventory:
        def __init__(self, path):
            self.db = sqlite3.connect(path, autocommit=False)
            self.db.execute("PRAGMA foreign_keys = ON")
            self.db.executescript(
                """
                CREATE TABLE rooms (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE
                );
                CREATE TABLE equipment (
                    id INTEGER PRIMARY KEY,
                    room_id INTEGER NOT NULL REFERENCES rooms(id),
                    name TEXT NOT NULL,
                    serial TEXT UNIQUE,
                    quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 0)
                );
                """
            )
            self.db.commit()

        def __enter__(self):
            return self

        def __exit__(self, *exc_info):
            self.close()

        def close(self):
            self.db.close()

        def add_room(self, name):
            cur = self.db.execute("INSERT INTO rooms (name) VALUES (?)", (name,))
            return cur.lastrowid

        def add(self, name, room_id, quantity=1, serial=None):
            cur = self.db.execute(
                "INSERT INTO equipment (room_id, name, quantity, serial) VALUES (?, ?, ?, ?)",
                (room_id, name, quantity, serial),
            )
            return cur.lastrowid

        def set_quantity(self, item_id, quantity):
            self.db.execute("UPDATE equipment SET quantity = ? WHERE id = ?", (quantity, item_id))

        def remove(self, item_id):
            self.db.execute("DELETE FROM equipment WHERE id = ?", (item_id,))

        def report(self):
            rows = self.db.execute(
                """
                SELECT rooms.name, COUNT(*), SUM(equipment.quantity)
                FROM rooms JOIN equipment ON equipment.room_id = rooms.id
                GROUP BY rooms.id
                ORDER BY rooms.name
                """
            )
            return rows.fetchall()
    ''',
    r'''
    import sqlite3

    SCHEMA = """
    CREATE TABLE IF NOT EXISTS rooms (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE CHECK (length(trim(name)) > 0)
    );
    CREATE TABLE IF NOT EXISTS equipment (
        id INTEGER PRIMARY KEY,
        room_id INTEGER NOT NULL REFERENCES rooms(id) ON DELETE RESTRICT,
        name TEXT NOT NULL CHECK (length(trim(name)) > 0),
        serial TEXT UNIQUE,
        quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 0)
    );
    """


    class Inventory:
        def __init__(self, path):
            self.db = sqlite3.connect(path, autocommit=True)
            try:
                self.db.execute("PRAGMA foreign_keys = ON")
                if self.db.execute("PRAGMA foreign_keys").fetchone() != (1,):
                    raise RuntimeError("this connection does not enforce foreign keys")
                self.db.executescript(SCHEMA)
                self.db.autocommit = False
            except BaseException:
                self.db.close()
                raise

        def __enter__(self):
            return self

        def __exit__(self, *exc_info):
            self.close()

        def close(self):
            self.db.close()

        def add_room(self, name):
            with self.db:
                cur = self.db.execute("INSERT INTO rooms (name) VALUES (?)", (name,))
            return cur.lastrowid

        def add(self, name, room_id, quantity=1, serial=None):
            with self.db:
                cur = self.db.execute(
                    "INSERT INTO equipment (room_id, name, quantity, serial) VALUES (?, ?, ?, ?)",
                    (room_id, name, quantity, serial),
                )
            return cur.lastrowid

        def set_quantity(self, item_id, quantity):
            with self.db:
                cur = self.db.execute(
                    "UPDATE equipment SET quantity = ? WHERE id = ?", (quantity, item_id)
                )
                if cur.rowcount != 1:
                    raise LookupError(f"no equipment with id {item_id}")

        def remove(self, item_id):
            with self.db:
                cur = self.db.execute("DELETE FROM equipment WHERE id = ?", (item_id,))
                if cur.rowcount != 1:
                    raise LookupError(f"no equipment with id {item_id}")

        def report(self):
            with self.db:
                rows = self.db.execute(
                    """
                    SELECT r.name, COUNT(e.id), COALESCE(SUM(e.quantity), 0)
                    FROM rooms AS r
                    LEFT JOIN equipment AS e ON e.room_id = r.id
                    GROUP BY r.id
                    ORDER BY r.name, r.id
                    """
                ).fetchall()
            return rows
    ''',
    [
        ("the data survives closing and reopening", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            with Inventory(path) as inv:
                lab = inv.add_room("lab")
                inv.add("drill", lab, 2, "SN-1")
            with Inventory(path) as inv:
                rows = inv.report()
        assert rows == [("lab", 1, 2)], rows
        '''),
        ("the report lists every room and sums quantities", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            with Inventory(path) as inv:
                lab, shed, attic = inv.add_room("lab"), inv.add_room("shed"), inv.add_room("attic")
                inv.add("drill", lab, 2)
                inv.add("cable", lab, 5)
                inv.add("saw", shed)
                rows = inv.report()
        assert rows == [("attic", 0, 0), ("lab", 2, 7), ("shed", 1, 1)], rows
        '''),
        ("updates and removals touch one item, unknown ids raise LookupError", r'''
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            with Inventory(path) as inv:
                lab = inv.add_room("lab")
                drill = inv.add("drill", lab, 2)
                cable = inv.add("cable", lab, 5)
                inv.set_quantity(drill, 0)
                inv.remove(cable)
                errors = []
                for action in (lambda: inv.set_quantity(999, 1), lambda: inv.remove(cable)):
                    try:
                        action()
                        errors.append(None)
                    except LookupError:
                        errors.append("LookupError")
            with Inventory(path) as inv:
                rows = inv.report()
        assert errors == ["LookupError", "LookupError"], errors
        assert rows == [("lab", 1, 0)], rows
        '''),
        ("bad data is refused and leaves nothing behind", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            with Inventory(path) as inv:
                lab = inv.add_room("lab")
                inv.add("scope", lab, 1, "SN-7")
                refused = []
                for args in (("ghost", 99, 1, None), ("probe", lab, -1, None), ("copy", lab, 1, "SN-7")):
                    try:
                        inv.add(*args)
                        refused.append(False)
                    except sqlite3.IntegrityError:
                        refused.append(True)
            with Inventory(path) as inv:
                rows = inv.report()
        assert refused == [True, True, True], refused
        assert rows == [("lab", 1, 1)], rows
        '''),
        ("a report does not keep the file locked", r'''
        import sqlite3, tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inventory.sqlite"
            with Inventory(path) as inv:
                inv.add_room("lab")
                inv.report()
                other = sqlite3.connect(path, timeout=0)
                try:
                    other.execute("INSERT INTO rooms (name) VALUES (?)", ("shed",))
                    other.commit()
                    result = "written"
                except sqlite3.OperationalError as error:
                    result = str(error)
                finally:
                    other.close()
                rows = inv.report()
        assert result == "written", result
        assert rows == [("lab", 0, 0), ("shed", 0, 0)], rows
        '''),
    ],
    [
        "Open the same file twice, as the first check does. The constructor has to work on a file that already has its tables, and every change has to be committed, because `close()` rolls back whatever is still open.",
        "Connect with `autocommit=True`, set and read back the pragma, run the schema with `CREATE TABLE IF NOT EXISTS`, then switch to `autocommit = False`. Wrap every method body in `with self.db:` and check `rowcount` in `set_quantity` and `remove`.",
        "The report is `SELECT r.name, COUNT(e.id), COALESCE(SUM(e.quantity), 0) FROM rooms AS r LEFT JOIN equipment AS e ON e.room_id = r.id GROUP BY r.id ORDER BY r.name`, run inside `with self.db:` so the read transaction ends.",
    ],
    r'''
    The first version failed on a file that already had its tables, and it never committed
    a change: with `autocommit=False` each one waited in a transaction that `close()` rolled
    back, and while that transaction was open no other connection could write. It also set
    the foreign key pragma inside a transaction, where it does nothing, and its inner join
    left empty rooms out of the report.

    One transaction per method keeps each change atomic and saved, and leaves the file free
    for other connections between calls. `CREATE TABLE IF NOT EXISTS` makes opening safe to
    repeat, which lets the same class create a new inventory and reopen an old one.
    ''',
)


def main():
    course = {
        "id": "sqlite",
        "title": "SQLite: from file to app",
        "summary": "One database file from Python: constraints, safe queries, joins, keys, foreign keys and transactions, then an inventory app.",
        "kind": "path",
        "level": "Intermediate",
        "prerequisites": ["foundations"],
        "lessons": LESSONS,
    }
    OUT.write_text(json.dumps(course, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{len(LESSONS)} lessons -> {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
