package com.airplane.scheduler

internal enum class SchedulePreset(
    val id: String, private val displayName: String, val startHour: Int, val endHour: Int,
    private val description: String,
) {
    QUICK_SLEEP("quick-sleep", "Quick Sleep Mode", 22, 7,
        "Automatically enable airplane mode at bedtime and disable at wake time"),
    WIND_DOWN("evening-wind-down", "Evening Wind Down", 19, 21, "");

    fun defaults(): Map<String, String> = mapOf(
        "id" to id, "name" to displayName, "description" to description,
        "enableTime" to """{"hour":$startHour,"minute":0}""",
        "disableTime" to """{"hour":$endHour,"minute":0}""",
        "daysOfWeek" to """[true,true,true,true,true,true,true]""",
    )

    fun find(rows: List<Map<String, Any?>>, legacyId: String?): Map<String, Any?>? =
        rows.firstOrNull { it["id"] == id } ?: if (this == QUICK_SLEEP) {
            rows.firstOrNull { legacyId != null && it["id"] == legacyId }
                ?: rows.firstOrNull {
                    it["name"] == displayName && it["description"] == description &&
                        (it["id"] as String).all(Char::isDigit)
                }
        } else null

    companion object {
        fun fromId(id: Any?): SchedulePreset =
            requireNotNull(entries.firstOrNull { it.id == id }) { "Unknown preset." }
    }
}
