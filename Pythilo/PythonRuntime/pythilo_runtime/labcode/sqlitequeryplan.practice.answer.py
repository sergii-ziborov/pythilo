import sqlite3

def event_plan(db, session):
    return [row[3] for row in db.execute("EXPLAIN QUERY PLAN SELECT * FROM events WHERE session = ?", (session,))]
