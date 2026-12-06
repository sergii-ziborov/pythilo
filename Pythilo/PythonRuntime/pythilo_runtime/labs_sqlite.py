"""SQLite Labs. Checks share the linked Learn lesson contracts."""

from contextlib import closing
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory

from .labs_engine import register, variables


def show(recorder, title, **values):
    recorder.snapshot([variables([[name, repr(value)] for name, value in values.items()], title)], title)


def database_trace(name, setup, argument, after):
    def trace(namespace, recorder):
        def run(*arguments):
            def frame(view):
                return [variables(list(view.locals.items()), "Local variables")], f"{view.function} · {view.event}"
            return recorder.watch(lambda: namespace[name](*arguments), frame)
        if name == "begin_write":
            with TemporaryDirectory() as folder:
                path = Path(folder) / "lock.sqlite"
                with closing(sqlite3.connect(path)) as first, closing(sqlite3.connect(path)) as second:
                    show(recorder, "Before the write reservation", first=first.in_transaction, second=second.in_transaction)
                    run(first, argument)
                    show(recorder, "First connection requests the lock", first=first.in_transaction, second=second.in_transaction)
                    try:
                        run(second, argument)
                    except sqlite3.OperationalError as error:
                        show(recorder, "Second connection must wait", error=str(error), second=second.in_transaction)
                    first.rollback()
                    run(second, argument)
                    show(recorder, "The lock is now available", first=first.in_transaction, second=second.in_transaction)
            return
        with closing(sqlite3.connect(":memory:")) as db:
            db.executescript(setup)
            if name == "event_plan":
                show(recorder, "Before indexing", plan=run(db, argument))
                db.executescript(after)
                show(recorder, "After indexing", plan=run(db, argument), selected=argument)
                show(recorder, "Index catalog", indexes=db.execute("PRAGMA index_list(events)").fetchall())
            elif name == "index_events":
                query = "EXPLAIN QUERY PLAN SELECT ts FROM events WHERE session='run' ORDER BY ts"
                show(recorder, "Before adding the index", plan=db.execute(query).fetchall())
                run(db)
                show(recorder, "After adding the index", plan=db.execute(query).fetchall())
                show(recorder, "The write also maintains this index", indexes=db.execute("PRAGMA index_list(events)").fetchall())
            else:
                show(recorder, "Before inserting a valid order", orders=db.execute("SELECT * FROM orders").fetchall())
                ok = run(db, 1, "available")
                show(recorder, "Valid reference", result=ok, lines=db.execute("SELECT * FROM lines").fetchall())
                ok = run(db, 2, "missing")
                show(recorder, "After the missing reference", result=ok, orders=db.execute("SELECT * FROM orders").fetchall())
    return trace


def contract_check(code):
    def run(namespace):
        values = {"sqlite3": sqlite3, **namespace}
        exec(compile(code, "<sqlite exercise>", "exec"), values)
    return run


def spec(name, setup, argument, after, checks):
    return {"file": f"{name}.py", "names": [(name, f"{name}(...)")], "trace": database_trace(name, setup, argument, after),
            "checks": [(title, contract_check(code)) for title, code in checks]}


register("sqlitequeryplan", {"practice": spec("event_plan", "CREATE TABLE events(session TEXT, ts INTEGER); INSERT INTO events VALUES('run',1),('other',2);", 'run', 'CREATE INDEX event_session ON events(session);', [('Sees a scan', "db=sqlite3.connect(':memory:'); db.execute('CREATE TABLE events(session TEXT, ts INTEGER)'); assert any('SCAN' in s for s in event_plan(db,'x'))"), ('Sees the added index', "db=sqlite3.connect(':memory:'); db.executescript('CREATE TABLE events(session TEXT, ts INTEGER); CREATE INDEX event_session ON events(session);'); assert any('event_session' in s for s in event_plan(db,'x'))"), ('Checks an additional boundary', 'db=sqlite3.connect(":memory:"); db.execute("CREATE TABLE events(session)"); assert all(isinstance(line,str) for line in event_plan(db,"bob\'s"))')])})
register("sqliteindexcost", {"practice": spec("index_events", "CREATE TABLE events(session TEXT, ts INTEGER); INSERT INTO events VALUES('run',1),('run',9);", None, None, [('Column order is useful', "db=sqlite3.connect(':memory:'); db.execute('CREATE TABLE events(session TEXT, ts INTEGER)'); index_events(db); index_events(db); assert [r[2] for r in db.execute('PRAGMA index_info(events_session_ts)')]==['session','ts']"), ('Plan uses index as covering', 'db=sqlite3.connect(\':memory:\'); db.execute(\'CREATE TABLE events(session TEXT, ts INTEGER)\'); index_events(db); assert \'COVERING INDEX\' in db.execute("EXPLAIN QUERY PLAN SELECT ts FROM events WHERE session=\'a\' ORDER BY ts").fetchone()[3]'), ('Checks an additional boundary', 'db=sqlite3.connect(":memory:"); db.executescript("CREATE TABLE events(session,ts); INSERT INTO events VALUES(\'A\',1),(\'A\',1);"); index_events(db); assert db.execute("SELECT count(*) FROM events").fetchone()==(2,)')])})
register("sqlitetransaction", {"practice": spec("begin_write", '', 0, None, [('Uses requested timeout and begins', "db=sqlite3.connect(':memory:'); begin_write(db,12); assert db.in_transaction and db.execute('PRAGMA busy_timeout').fetchone()==(12,); db.rollback()"), ('Acquires the file lock immediately', "from tempfile import TemporaryDirectory; from pathlib import Path\nwith TemporaryDirectory() as tmp:\n    a=sqlite3.connect(Path(tmp)/'db.sqlite'); b=sqlite3.connect(Path(tmp)/'db.sqlite'); begin_write(a,0)\n    try:\n        begin_write(b,0)\n    except sqlite3.OperationalError:\n        assert not b.in_transaction\n    else:\n        raise AssertionError('Expected the second writer to wait or fail')\n    finally:\n        a.close(); b.close()"), ('Checks an additional boundary', 'db=sqlite3.connect(":memory:")\ntry:\n    begin_write(db,-1)\nexcept ValueError:\n    assert not db.in_transaction\nelse:\n    raise AssertionError("Negative timeout accepted")')])})
register("sqlitefkrollback", {"practice": spec("add_order", "PRAGMA foreign_keys=ON; CREATE TABLE orders(id PRIMARY KEY); CREATE TABLE products(sku PRIMARY KEY); CREATE TABLE lines(id REFERENCES orders,sku REFERENCES products); INSERT INTO products VALUES ('available');", None, None, [('Rejects a missing product without creating its order', "db=sqlite3.connect(':memory:'); db.executescript('PRAGMA foreign_keys=ON; CREATE TABLE orders(id PRIMARY KEY); CREATE TABLE products(sku PRIMARY KEY); CREATE TABLE lines(id REFERENCES orders,sku REFERENCES products);'); assert add_order(db,1,'absent') is False and db.execute('SELECT * FROM orders').fetchall()==[]"), ('Leaves caller transaction open on success', 'db=sqlite3.connect(\':memory:\'); db.executescript("PRAGMA foreign_keys=ON; CREATE TABLE orders(id PRIMARY KEY); CREATE TABLE products(sku PRIMARY KEY); CREATE TABLE lines(id REFERENCES orders,sku REFERENCES products); INSERT INTO products VALUES (\'ok\'); BEGIN;"); assert add_order(db,2,\'ok\') is True and db.in_transaction; db.rollback(); assert db.execute(\'SELECT * FROM orders\').fetchall()==[]'), ('Checks an additional boundary', 'db=sqlite3.connect(":memory:"); db.executescript("PRAGMA foreign_keys=ON; CREATE TABLE orders(id PRIMARY KEY); CREATE TABLE products(sku PRIMARY KEY); CREATE TABLE lines(id REFERENCES orders,sku REFERENCES products); INSERT INTO products VALUES (\'p\');"); assert add_order(db,1,"p") is True and add_order(db,1,"p") is False and db.execute("SELECT count(*) FROM lines").fetchone()==(1,)')])})
