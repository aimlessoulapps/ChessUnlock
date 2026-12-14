package com.aimlessoul.chessunlock

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.text.format.DateUtils
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * Keeps a notification up while the user has turned blocking off
 * (1 day, 3 days, or until they turn it back on).
 *
 * It is ongoing, and Android 14+ lets people swipe ongoing notifications
 * away, so its delete intent posts it again while blocking is still off.
 * A timed turn-off also sets a timeout, so the notification goes away when
 * blocking comes back on even if ChessUnlock isn't open.
 */
internal object BlockingOffNotification {
    private const val CHANNEL = "chessunlock_blocking_off"
    private const val ID = 14003
    const val ACTION_DISMISSED = "com.aimlessoul.chessunlock.action.BLOCKING_OFF_DISMISSED"

    /** Shows or clears the notification to match the saved lock state. */
    fun sync(context: Context) {
        try {
            val untilMs = PrefBridge.blockingTurnedOffUntilMs(context)
            if (untilMs == null) cancel(context) else show(context, untilMs)
        } catch (error: RuntimeException) {
            Log.w("ChessUnlockWatcher", "Unable to update blocking-off notification", error)
        }
    }

    /** [untilMs] is 0 when blocking is off until the user turns it back on. */
    private fun show(context: Context, untilMs: Long) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL, "Blocking is off", NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Stays up while you have turned app blocking off."
            })
        }
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return

        val open = PendingIntent.getActivity(
            context, ID,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val dismissed = PendingIntent.getBroadcast(
            context, ID,
            Intent(context, BlockingOffDismissedReceiver::class.java).setAction(ACTION_DISMISSED),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val text = if (untilMs == 0L) {
            "Your apps aren't blocked until you turn Lock back on in ChessUnlock."
        } else {
            val whenText = DateUtils.formatDateTime(
                context, untilMs,
                DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_SHOW_TIME or
                    DateUtils.FORMAT_ABBREV_WEEKDAY
            )
            "Blocking comes back on $whenText. Tap to turn it on now."
        }
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_lock_idle_lock)
            .setContentTitle("App blocking is off")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setDeleteIntent(dismissed)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
        if (untilMs > 0L) {
            val remaining = untilMs - System.currentTimeMillis()
            if (remaining <= 0L) {
                cancel(context)
                return
            }
            builder.setTimeoutAfter(remaining)
        }
        manager.notify(ID, builder.build())
    }

    fun cancel(context: Context) {
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(ID)
    }
}

/** Posts the notification again when it is swiped away while blocking is off. */
class BlockingOffDismissedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != BlockingOffNotification.ACTION_DISMISSED) return
        BlockingOffNotification.sync(context)
    }
}
