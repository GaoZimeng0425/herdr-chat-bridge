package dev.local.herdrchat.widget

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.util.Log
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import dev.local.herdrchat.bridgePairing
import dev.local.herdrchat.bridgePrefs
import dev.local.herdrchat.bridgeTokenKey
import dev.local.herdrchat.bridgeUrlKey
import dev.local.herdrchat.net.fetchAgents
import kotlinx.coroutines.flow.first
import java.util.concurrent.TimeUnit

/**
 * widget 刷新（通路 2）：expedited 一次性任务，短连接拉 agents → 写快照 → updateAll。
 * 网络跑在 Worker 而非 Glance action 的 broadcast 窗口（防 ANR）。
 */
class RefreshWorker(appContext: Context, params: WorkerParameters) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        val prefs = applicationContext.bridgePrefs.data.first()
        val url = prefs[bridgeUrlKey].orEmpty()
        val token = prefs[bridgeTokenKey].orEmpty()
        if (url.isBlank() || token.isBlank()) return Result.success() // 未配对：不动快照（保持空态）

        val fetched = prefs.bridgePairing()?.let { fetchAgents(it) }
            ?: kotlin.Result.failure(IllegalStateException("存着的地址认不出来"))
        fetched.fold(
            onSuccess = { agents ->
                applicationContext.writeWidgetState(
                    WidgetState(online = true, snapshotAt = System.currentTimeMillis(), rows = widgetRows(agents)),
                )
            },
            onFailure = {
                // 拉取失败（离网 / 隧道没起来等）：清空行、报「连不上」，不留旧数据（2026-12-03 用户拍板）。
                // 失败原因必须留痕——桌面上只看得到「连不上」，不留日志就无从判断是哪一段断了
                Log.w("RefreshWorker", "拉取 agents 失败", it)
                applicationContext.markWidgetOffline()
            },
        )
        WidgetRenderer.push(applicationContext)
        return Result.success()
    }

    /** API<31 expedited 落地为前台服务时需要。 */
    override suspend fun getForegroundInfo(): ForegroundInfo {
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "小部件刷新", NotificationManager.IMPORTANCE_MIN),
        )
        val notification = Notification.Builder(applicationContext, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentText("正在刷新 Herdr 状态")
            .build()
        return ForegroundInfo(NOTIFICATION_ID, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }

    companion object {
        private const val CHANNEL_ID = "widget-refresh"
        private const val NOTIFICATION_ID = 2001
        internal const val PERIODIC = "widget-refresh-periodic"

        fun enqueue(context: Context) {
            val request = OneTimeWorkRequestBuilder<RefreshWorker>()
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniqueWork("widget-refresh", ExistingWorkPolicy.REPLACE, request)
        }

        /** 周期兜底：app 被杀后最多滞后 15min（系统硬限）。由 onUpdate 挂、onDisabled 取消——
         *  没加 widget 时不白跑网络。真·离线实时只有 FCM 一条路（spec 已排除）。 */
        fun enqueuePeriodic(context: Context) {
            val request = PeriodicWorkRequestBuilder<RefreshWorker>(15, TimeUnit.MINUTES).build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun cancelPeriodic(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(PERIODIC)
        }
    }
}
