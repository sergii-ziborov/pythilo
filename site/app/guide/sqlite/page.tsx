import type { Metadata } from "next";
import Link from "next/link";
import { GuideHeader, Note, Pager, Table, Toc } from "@/components/guide/doc";

export const metadata: Metadata = { title: "SQLite", description: "Create, add, browse and edit SQLite databases in Pythilo on iPhone and iPad: pages, typed edits, SQL with Stop, snapshots, CSV, and the sqlite3 command in the terminal." };

export default function Page() {
  return <>
    <GuideHeader slug="sqlite">Create a SQLite database in a project or add one from Files, then browse, edit and query it with a tap, or use the sqlite3 shell in the terminal. Django&apos;s <code>db.sqlite3</code> works the same as any other database.</GuideHeader>
    <Toc items={[["create", "Create or add a database"], ["browser", "The database browser"], ["data", "Data: pages, filter and editing"], ["schema", "Schema"], ["sql", "SQL"], ["share", "Snapshots, export and CSV"], ["terminal", "sqlite3 in the terminal"], ["dot", "Dot commands"], ["python", "From Python"]]} />

    <h2 id="create">Create or add a database</h2>
    <p>In the file drawer, <span className="ui">New file</span> with the kind <span className="ui">Database</span> creates an initialised SQLite file, empty or with a small sample of locations, equipment and checkouts. A name without an extension gets <code>.sqlite</code>. It is a real database from the start, never a text file named <code>.db</code>.</p>
    <p><span className="ui">Add files</span>, beside New file, or <span className="ui">Add files here…</span> on a folder, copies files from Files or iCloud Drive into the open project byte for byte. When a name is taken you choose: <span className="ui">Keep both</span> (the default, which adds “data 2.csv”) or <span className="ui">Replace</span>. A database that uses a write-ahead log may keep recent changes in a separate <code>-wal</code> file in its original place; Pythilo says so after the copy, and a snapshot exported from the app that made it is the safe way to bring it over.</p>

    <h2 id="browser">The database browser</h2>
    <p>Tap a database in the file tree and it opens in the database browser instead of the editor. Pythilo recognises a SQLite file by its first bytes, so <code>db.sqlite3</code>, <code>app.db</code> or a database with any other name all open there, and a database is never read into the text editor. At the top, pick a table or view and one of three views: <span className="ui">Data</span>, <span className="ui">Schema</span> and <span className="ui">SQL</span>. The lock switches between editing and read-only; read-only opens the file so that nothing can write to it. If a file cannot be opened, the browser shows SQLite&apos;s own error and leaves the file as it is.</p>
    <p>Every query runs away from the screen, so a large table or a slow query never freezes the app. After a Python program, the terminal or Git changes files, the open database reads its tables again.</p>

    <h2 id="data">Data: pages, filter and editing</h2>
    <ul>
      <li>Rows come 100 to a page, with first, previous, next and last. Every row of a large table is reachable, and the order stays the same from page to page: tap a column name to sort by it, and ties keep the order of the row&apos;s key.</li>
      <li><span className="ui">Filter rows</span> keeps the rows where any column contains what you type; the count says how many match.</li>
      <li>Tap a row to open it. Each field says what it stores: <span className="ui">Text</span>, <span className="ui">Integer</span>, <span className="ui">Real</span>, <span className="ui">NULL</span> or <span className="ui">BLOB</span>, so NULL and empty text stay apart. Saving writes only the fields you changed, so a blob, a NULL or a large number elsewhere in the row stays exactly as it was.</li>
      <li>A row is found again by its <code>rowid</code>, or by every column of its primary key, so tables created <code>WITHOUT ROWID</code> and tables with composite keys can be edited too. If the row changed underneath, Save says so instead of touching another row.</li>
      <li><span className="ui">Add row</span> opens the same form for an insert. Fields start as <span className="ui">Default</span>, leaving the value to the column&apos;s DEFAULT or to SQLite; generated columns are computed by SQLite.</li>
      <li>A blob can be exported to a file or replaced with a file you choose.</li>
    </ul>
    <p>Views, virtual tables and tables with no key that picks out one row are read-only, and the browser says why. Edits are written to the file straight away; commit the database with Git first if you may want to undo.</p>

    <h2 id="schema">Schema</h2>
    <p>Each column with its type, its place in the primary key, <code>NOT NULL</code>, its default, whether it is generated, and the table it references. Then the foreign keys with their ON DELETE and ON UPDATE actions, the indexes, and the table&apos;s <span className="ui">CREATE statement</span>. It also says how rows are found for editing, and whether foreign keys are enforced: the browser turns them on for every connection it opens.</p>

    <h2 id="sql">SQL</h2>
    <p>Write any SQL and tap <span className="ui">Run</span>, or select part of it and tap <span className="ui">Run selection</span>. <span className="ui">Stop</span> interrupts a statement that runs too long. A query shows its first 500 rows and says when there are more; a statement that changes data always runs to the end, whatever the preview shows. The status line gives the rows changed, the number of statements, the time, and which statement failed and why.</p>
    <p>After <code>BEGIN</code>, a bar stays at the top until you <span className="ui">Commit</span> or <span className="ui">Roll back</span>: until then other connections, Python included, do not see the changes. The clock button lists recent statements; the document button saves the editor as a <code>.sql</code> file beside the database, opens one from the project, or exports the result.</p>

    <h2 id="share">Snapshots, export and CSV</h2>
    <p><span className="ui">Export snapshot…</span> in the actions menu, and <span className="ui">Share snapshot</span> in the file tree, make a consistent copy through SQLite&apos;s backup API: it includes committed changes still held in the write-ahead log, and comes out as one self-contained file. <span className="ui">Duplicate</span> copies a database the same way. Moving or renaming a database moves its journal with it.</p>
    <p><span className="ui">Export</span> writes a table or a query result as CSV or JSON. <span className="ui">Import CSV…</span> reads a file from Files or from the project, guesses the separator, shows a preview, and imports into a new table (column types come from the values; codes such as 007 stay text) or an existing one, matching columns by name. The whole import is one transaction: an error keeps none of it. <span className="ui">Check integrity</span> runs SQLite&apos;s integrity check.</p>

    <h2 id="terminal">sqlite3 in the terminal</h2>
    <p>The <code>sqlite3</code> command works like the SQLite shell on a computer, built on Python&apos;s <code>sqlite3</code> module:</p>
    <pre><code>{`sqlite3 db.sqlite3                      # interactive shell; .quit leaves
sqlite3 db.sqlite3 "select count(*) from notes_note"
sqlite3 -box db.sqlite3 "select * from notes_note limit 5"
sqlite3 db.sqlite3 < schema.sql         # run a script`}</code></pre>
    <p>Options: <code>-header</code>, <code>-noheader</code>, the output modes <code>-csv</code>, <code>-json</code>, <code>-line</code>, <code>-list</code>, <code>-column</code>, <code>-box</code>, <code>-table</code>, <code>-markdown</code> and <code>-tabs</code>, plus <code>-separator</code>, <code>-nullvalue</code>, <code>-readonly</code>, <code>-cmd</code>, <code>-bail</code> and <code>-version</code>. It works in pipes and with redirects, like any other command.</p>

    <h2 id="dot">Dot commands</h2>
    <Table head={["Command", "Does"]} rows={[
      [<><code>.tables</code>, <code>.schema</code>, <code>.indexes</code></>, "List tables, show CREATE statements, list indexes"],
      [<><code>.headers on|off</code>, <code>.mode MODE</code></>, "Column names; list, csv, json, line, column, box, table, markdown or tabs output"],
      [<><code>.separator</code>, <code>.nullvalue</code></>, "The separator for list mode, and the text shown for NULL"],
      [<><code>.read FILE</code>, <code>.import FILE TABLE</code></>, "Run SQL from a file; load a CSV file into a table, creating it if missing"],
      [<><code>.dump</code>, <code>.output FILE</code>, <code>.once FILE</code></>, "SQL that recreates the database; send results to a file"],
      [<><code>.open FILE</code>, <code>.databases</code></>, "Open another database; list attached ones"],
      [<><code>.timer</code>, <code>.changes</code>, <code>.show</code></>, "Time statements, count changed rows, show the settings"],
      [<><code>.help</code>, <code>.quit</code></>, "Help, and leave"],
    ]} />

    <h2 id="python">From Python</h2>
    <p>Python&apos;s own <code>sqlite3</code> module works in every project, and Django uses SQLite for its database out of the box. Python and the browser open the same file: <span className="ui">Use from Python</span> in the actions menu shows the path from the project folder and a short snippet that turns foreign keys on and closes the connection, and can make it a script. <code>python manage.py dbshell</code> is not available, because it starts an external program; use <code>sqlite3 db.sqlite3</code> instead. The course <Link href="/learn/sqlite/">SQLite: from file to app</Link> goes from a database file to a small inventory app.</p>
    <Note>Database files are left out of <Link href="/guide/rooms/#what">shared rooms</Link>: a room carries source and text files only.</Note>
    <Pager slug="sqlite" />
  </>;
}
