import sqlite3

def index_events(db):
    db.execute("CREATE INDEX IF NOT EXISTS events_session_ts ON events(session, ts)")
