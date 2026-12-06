import sqlite3

def add_order(db, order, sku):
    db.execute("SAVEPOINT add_order")
    try:
        db.execute("INSERT INTO orders VALUES (?)", (order,))
        db.execute("INSERT INTO lines VALUES (?,?)", (order, sku))
    except sqlite3.IntegrityError:
        db.execute("ROLLBACK TO add_order")
        return False
    finally:
        db.execute("RELEASE add_order")
    return True
