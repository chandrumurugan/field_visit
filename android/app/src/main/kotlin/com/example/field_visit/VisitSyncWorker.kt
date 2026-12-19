package com.example.field_visit

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class VisitSyncWorker(context: Context, parameters: WorkerParameters) :
    Worker(context, parameters) {

    override fun doWork(): Result {
        val file = applicationContext.getDatabasePath("field_visits.db")
        if (!file.exists()) return Result.success()

        return try {
            SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
                if (db.version < 2) return Result.retry()
                db.beginTransactionNonExclusive()
                try {
                    val remaining = if (demoOffline(db)) hasPendingVisits(db) else syncDueVisits(db)
                    db.setTransactionSuccessful()
                    if (remaining) Result.retry() else Result.success()
                } finally {
                    db.endTransaction()
                }
            }
        } catch (_: SQLiteException) {
            Result.retry()
        }
    }

    private fun demoOffline(db: SQLiteDatabase): Boolean =
        db.rawQuery("SELECT demo_offline FROM sync_settings WHERE id = 1", null).use {
            it.moveToFirst() && it.getInt(0) == 1
        }

    private fun hasPendingVisits(db: SQLiteDatabase): Boolean =
        db.rawQuery("SELECT 1 FROM visits WHERE synced = 0 LIMIT 1", null).use {
            it.moveToFirst()
        }

    private fun syncDueVisits(db: SQLiteDatabase): Boolean {
        val now = System.currentTimeMillis()
        val visits = db.rawQuery(
            """SELECT id, shop, outcome, note, created_at FROM visits
               WHERE synced = 0 AND (retry_at IS NULL OR retry_at <= ?)
               ORDER BY created_at LIMIT 100""",
            arrayOf(now.toString()),
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val id = cursor.getString(0)
                    val payload = JSONObject()
                        .put("id", id)
                        .put("shop", cursor.getString(1))
                        .put("outcome", cursor.getString(2))
                        .put("note", cursor.getString(3))
                        .put("created_at", cursor.getLong(4))
                    add(id to payload.toString())
                }
            }
        }

        for ((id, payload) in visits) {
            // The mock endpoint is local. Receipt and acknowledgement commit together.
            val receipt = ContentValues().apply {
                put("id", id)
                put("payload", payload)
            }
            db.insertWithOnConflict("stub_receipts", null, receipt, SQLiteDatabase.CONFLICT_IGNORE)
            val status = ContentValues().apply {
                put("synced", 1)
                putNull("retry_at")
                put("last_attempt_at", now)
            }
            db.update("visits", status, "id = ? AND synced = 0", arrayOf(id))
        }
        return hasPendingVisits(db)
    }

    companion object {
        fun schedule(context: Context) {
            val manager = WorkManager.getInstance(context)
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val quickCheck = OneTimeWorkRequest.Builder(VisitSyncWorker::class.java)
                .setConstraints(constraints)
                .setInitialDelay(15, TimeUnit.SECONDS)
                .build()
            manager.enqueueUniqueWork("visit-sync", ExistingWorkPolicy.APPEND_OR_REPLACE, quickCheck)

            // Recover a queued visit if the process dies just before scheduling its job.
            val recovery = PeriodicWorkRequest.Builder(
                VisitSyncWorker::class.java, 15, TimeUnit.MINUTES,
            ).setConstraints(constraints)
                .setInitialDelay(15, TimeUnit.MINUTES)
                .build()
            manager.enqueueUniquePeriodicWork("visit-sync-recovery", ExistingPeriodicWorkPolicy.KEEP, recovery)
        }
    }
}
