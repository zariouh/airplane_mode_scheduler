package com.airplane.scheduler

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal class DatabaseHelper(context: Context, databaseName: String = NAME) :
    SQLiteOpenHelper(context, databaseName, null, VERSION) {

    init {
        // Classify before SQLite can create an empty file on the first scheduler
        // call, including a boot delivery before the Flutter screen exists.
        if (databaseName == NAME) runCatching { LaunchSetupStore(context).stage() }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """CREATE TABLE schedules (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
                enableTime TEXT NOT NULL, disableTime TEXT NOT NULL, daysOfWeek TEXT NOT NULL,
                isEnabled INTEGER NOT NULL DEFAULT 1, createdAt TEXT NOT NULL, lastExecuted TEXT,
                revision TEXT NOT NULL DEFAULT 'legacy'
            )"""
        )
        createHistory(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE schedules ADD COLUMN revision TEXT NOT NULL DEFAULT 'legacy'")
            createHistory(db)
        }
    }

    private fun createHistory(db: SQLiteDatabase) {
        db.execSQL(
            """CREATE TABLE execution_history (
                id INTEGER PRIMARY KEY, scheduleId TEXT, scheduleName TEXT, enable INTEGER NOT NULL,
                scheduledAt INTEGER, executedAt INTEGER NOT NULL, observed INTEGER,
                outcome TEXT NOT NULL, reason TEXT, source TEXT NOT NULL
            )"""
        )
    }

    fun schedules(): List<Map<String, Any?>> =
        readableDatabase.query("schedules", null, null, null, null, null, "createdAt DESC").use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.asMap()) }
        }

    fun save(values: Map<*, *>, now: Instant): String {
        val id = (values["id"] as? String)?.takeIf { it.isNotBlank() } ?: UUID.randomUUID().toString()
        val name = (values["name"] as? String)?.trim().orEmpty()
        val rule = parseRule(values + mapOf("id" to id, "name" to name, "revision" to "validation"))
        requireNotNull(rule) { "Use a name, valid distinct times and at least one weekday." }
        val record = ContentValues().apply {
            put("name", name)
            put("description", (values["description"] as? String)?.trim()?.ifEmpty { null })
            put("enableTime", values["enableTime"] as String)
            put("disableTime", values["disableTime"] as String)
            put("daysOfWeek", values["daysOfWeek"] as String)
            put("revision", UUID.randomUUID().toString())
        }
        val db = writableDatabase
        if (db.update("schedules", record, "id=?", arrayOf(id)) == 0) {
            require(id == QUICK_SLEEP || values["editing"] != true) { "The schedule no longer exists." }
            record.put("id", id)
            record.put("isEnabled", 1)
            record.put("createdAt", now.toString())
            db.insertOrThrow("schedules", null, record)
        }
        return id
    }

    fun enablePreset(preset: SchedulePreset, legacyId: String?, now: Instant): String {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val existing = preset.find(schedules(), legacyId)
            val id = existing?.get("id") as? String ?: save(preset.defaults(), now)
            if (existing?.get("isEnabled") == 0L) setEnabled(id, true)
            db.setTransactionSuccessful()
            return id
        } finally {
            db.endTransaction()
        }
    }

    fun setEnabled(id: String, enabled: Boolean) {
        val values = ContentValues().apply {
            put("isEnabled", if (enabled) 1 else 0)
            put("revision", UUID.randomUUID().toString())
        }
        check(writableDatabase.update("schedules", values, "id=?", arrayOf(id)) == 1) {
            "The schedule no longer exists."
        }
    }

    fun delete(id: String) {
        writableDatabase.delete("schedules", "id=?", arrayOf(id))
    }

    fun addHistory(
        event: AlarmEvent?, enable: Boolean, operation: Operation, now: Instant, source: String,
    ) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val entry = ContentValues().apply {
                put("scheduleId", event?.id)
                put("scheduleName", event?.name)
                put("enable", if (enable) 1 else 0)
                put("scheduledAt", event?.at?.toEpochMilli())
                put("executedAt", now.toEpochMilli())
                put("observed", operation.observed?.let { if (it) 1 else 0 })
                put("outcome", operation.outcome.name.lowercase())
                put("reason", operation.reason)
                put("source", source)
            }
            db.insertOrThrow("execution_history", null, entry)
            if (event != null && operation.outcome == Outcome.SUCCESS) {
                val last = ContentValues().apply { put("lastExecuted", now.toString()) }
                db.update("schedules", last, "id=?", arrayOf(event.id))
            }
            db.execSQL("DELETE FROM execution_history WHERE id NOT IN (SELECT id FROM execution_history ORDER BY id DESC LIMIT 200)")
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun history(): List<Map<String, Any?>> =
        readableDatabase.rawQuery("SELECT * FROM execution_history ORDER BY id DESC", null).use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.asMap()) }
        }

    fun clearHistory() {
        writableDatabase.delete("execution_history", null, null)
    }

    companion object {
        const val NAME = "airplane_scheduler.db"
        const val QUICK_SLEEP = "quick-sleep"
        private const val VERSION = 2

        fun parseRule(row: Map<*, *>): ScheduleRule? = runCatching {
            fun time(key: String): LocalTime {
                val value = JSONObject(row[key] as String)
                return LocalTime.of(value.get("hour") as Int, value.get("minute") as Int)
            }
            val days = JSONArray(row["daysOfWeek"] as String)
            require(days.length() == 7)
            val selected = DayOfWeek.values().filter { days.get(it.value - 1) as Boolean }.toSet()
            ScheduleRule(row["id"] as String, row["name"] as String, time("enableTime"),
                time("disableTime"), selected, row["revision"] as String)
        }.getOrNull()
    }
}

private fun Cursor.asMap(): Map<String, Any?> = columnNames.mapIndexed { index, name ->
    name to when (getType(index)) {
        Cursor.FIELD_TYPE_INTEGER -> getLong(index)
        Cursor.FIELD_TYPE_NULL -> null
        else -> getString(index)
    }
}.toMap()
