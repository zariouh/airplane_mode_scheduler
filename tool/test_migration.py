"""Execute the production migration SQL against a fixture of the Sqflite v1 schema."""
from pathlib import Path
import re
import sqlite3
import unittest


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'android/app/src/main/kotlin/com/airplane/scheduler/DatabaseHelper.kt').read_text()
ADD_REVISION = re.search(r'db\.execSQL\("(ALTER TABLE schedules [^"]+)"\)', SOURCE)[1]
ADD_WIFI = re.findall(r'db\.execSQL\("(ALTER TABLE schedules ADD COLUMN wifi[^"]+)"\)', SOURCE)
CREATE_HISTORY = re.search(r'"""(CREATE TABLE execution_history .*?)"""', SOURCE, re.S)[1]
CREATE_SCHEDULES = re.search(r'"""(CREATE TABLE schedules .*?)"""', SOURCE, re.S)[1]

V1_SCHEMA = '''
CREATE TABLE schedules (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    description TEXT,
    enableTime TEXT NOT NULL,
    disableTime TEXT NOT NULL,
    daysOfWeek TEXT NOT NULL,
    isEnabled INTEGER NOT NULL DEFAULT 1,
    createdAt TEXT NOT NULL,
    lastExecuted TEXT
)
'''
V1_ROW = (
    'legacy-id', 'Night', None, '{"hour":22,"minute":0}', '{"hour":7,"minute":0}',
    '[true,false,false,false,false,false,false]', 0, '2026-04-03T16:00:00.000',
    '2026-04-06T22:00:00.000'
)


class MigrationTest(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')

    def tearDown(self):
        self.db.close()

    def test_v1_additive_migration_keeps_every_original_column(self):
        self.db.execute(V1_SCHEMA)
        self.db.execute('INSERT INTO schedules VALUES (?,?,?,?,?,?,?,?,?)', V1_ROW)
        with self.db:
            self.db.execute(ADD_REVISION)
            self.db.execute(CREATE_HISTORY)

        self.assertEqual(self.db.execute('SELECT * FROM schedules').fetchone(), V1_ROW + ('legacy',))
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM execution_history').fetchone(), (0,))

    def test_v2_preserves_revision_and_defaults(self):
        self.db.execute(V1_SCHEMA)
        self.db.execute(ADD_REVISION)
        self.db.execute("INSERT INTO schedules VALUES (?,?,?,?,?,?,?,?,?,?)", V1_ROW + ('delayed',))
        for sql in ADD_WIFI: self.db.execute(sql)
        self.assertEqual(self.db.execute("SELECT * FROM schedules").fetchone(), V1_ROW + ('delayed','system','system'))

    def test_migrated_schema_matches_fresh_schema(self):
        self.db.execute(V1_SCHEMA)
        self.db.execute(ADD_REVISION)
        for sql in ADD_WIFI: self.db.execute(sql)
        migrated = self.db.execute('PRAGMA table_info(schedules)').fetchall()

        self.db.execute('DROP TABLE schedules')
        self.db.execute(CREATE_SCHEDULES)
        fresh = self.db.execute('PRAGMA table_info(schedules)').fetchall()
        self.assertEqual(migrated, fresh)


if __name__ == '__main__':
    unittest.main()
