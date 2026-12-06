import sqlite3

def begin_write(db, milliseconds):
    if type(milliseconds) is not int or not 0 <= milliseconds <= 60000:
        raise ValueError("Use an integer timeout from 0 through 60000.")
    db.execute(f"PRAGMA busy_timeout={milliseconds}")
    db.execute("BEGIN IMMEDIATE")
