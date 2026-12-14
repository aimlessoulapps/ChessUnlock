package com.aimlessoul.chessunlock

import android.app.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ResultReceiver
import android.util.Log
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import java.lang.ref.WeakReference

class ForegroundAppWatcherService : Service() {

    companion object {
        private const val CHANNEL_ID = "chesslock_watcher"
        private const val NOTIF_ID = 14001

        private const val EXTRA_START_RESULT = "watcherStartResult"
        private var activeService = WeakReference<ForegroundAppWatcherService>(null)
        val isRunning: Boolean get() = activeService.get()?.running == true
        private const val FOREGROUND_POLL_ACTIVE_MS = 800L
        private const val OVERLAY_CONFIRM_DELAY_MS = 100L
        private const val SELF_OPEN_SUPPRESS_MS = 1800L
        private const val SEND_HOME_MIN_GAP_MS = 1500L

        // A successful request is not proof of successful foreground promotion.
        fun start(ctx: Context, result: ResultReceiver? = null): Boolean {
            val i = Intent(ctx, ForegroundAppWatcherService::class.java)
                .putExtra(EXTRA_START_RESULT, result)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ctx.startForegroundService(i)
                } else {
                    ctx.startService(i)
                }
                true
            } catch (error: RuntimeException) {
                if (!isStartFailure(error)) throw error
                Log.w("ChessUnlockWatcher", "Watcher launch refused", error)
                WatcherRecovery.show(ctx)
                false
            }
        }

        fun requestHideOverlay() {
            // All callers and lifecycle callbacks run on the main thread.
            activeService.get()?.suppressOverlay()
        }

        fun stop(ctx: Context) {
            // Invalidate status immediately; stopService/onDestroy are asynchronous.
            activeService.get()?.stopMonitoring()
            val i = Intent(ctx, ForegroundAppWatcherService::class.java)
            ctx.stopService(i)
            WatcherRecovery.clear(ctx)
        }

        private fun isStartFailure(error: RuntimeException): Boolean =
            // Includes ForegroundServiceStartNotAllowedException on API 31+,
            // without referencing that class on older devices.
            error is IllegalStateException || error is SecurityException ||
                error is IllegalArgumentException
    }

    private val handler = Handler(Looper.getMainLooper())
    private var running = false

    private var overlayShown = false
    private var overlayRoot: FrameLayout? = null
    private var overlaySubtitle: TextView? = null
    private var overlayEmergencyButton: Button? = null
    private var overlayBlockedPkg: String? = null
    private lateinit var wm: WindowManager

    private val foregroundState = ForegroundAppState()
    private var pendingBlockedPkg: String? = null
    private var pendingBlockedSinceMs: Long = 0L
    private var suppressOverlayUntilMs: Long = 0L

    // Fix 11: the blocked app is sent to the home screen so its audio/video
    // pauses; the overlay then stays up on the home screen until the user acts.
    private var overlayHeldOnHome = false
    private var lastSendHomeMs = 0L
    private var homePackage: String? = null
    // Typed Any? so API 24-25 never loads AudioFocusRequest.
    private var audioFocusRequest: Any? = null
    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { }

    // Fix 17: no Usage Stats polling while the screen is off. The service
    // keeps running; polling restarts as soon as the screen comes back.
    private var screenOff = false
    private var screenReceiverRegistered = false
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    screenOff = true
                    clearPendingBlockedPackage()
                    handler.removeCallbacks(tick)
                }
                // SCREEN_ON covers phones with no lock screen; USER_PRESENT
                // fires right after unlocking, so a blocked app opened then
                // is checked at once.
                Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT -> {
                    screenOff = false
                    if (running) {
                        handler.removeCallbacks(tick)
                        handler.post(tick)
                    }
                }
            }
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!running || screenOff) return

            try {
                val locked = PrefBridge.getLockedPackages(this@ForegroundAppWatcherService)
                if (locked.isEmpty()) {
                    hideOverlay()
                    scheduleNext(3000)
                    return
                }

                val enforceNow = shouldEnforceNow()

                val current = getForegroundPackage()
                val now = System.currentTimeMillis()

                if (current == packageName) {
                    clearPendingBlockedPackage()
                    hideOverlay()
                    scheduleNext(650)
                    return
                }

                val shouldBlock = enforceNow &&
                        current != null &&
                        locked.contains(current) &&
                        !PrefBridge.isEmergencyUnlocked(this@ForegroundAppWatcherService, current)

                if (overlayShown && overlayHeldOnHome && enforceNow &&
                    (current == null || current == homePackageName())
                ) {
                    clearPendingBlockedPackage()
                    scheduleNext(450)
                    return
                }

                if (!shouldBlock || now < suppressOverlayUntilMs) {
                    clearPendingBlockedPackage()
                    hideOverlay()
                    scheduleNext(if (now < suppressOverlayUntilMs) 300 else nextIntervalWhileUnlocked())
                    return
                }

                val blockedPkg = current!!
                if (overlayShown) {
                    showOverlay(blockedPkg)
                    // The user came back to the blocked app under the overlay.
                    sendBlockedAppHome(blockedPkg)
                    scheduleNext(450)
                    return
                }

                if (pendingBlockedPkg != blockedPkg) {
                    pendingBlockedPkg = blockedPkg
                    pendingBlockedSinceMs = now
                    hideOverlay()
                    scheduleNext(OVERLAY_CONFIRM_DELAY_MS)
                    return
                }

                val elapsed = now - pendingBlockedSinceMs
                if (elapsed < OVERLAY_CONFIRM_DELAY_MS) {
                    scheduleNext((OVERLAY_CONFIRM_DELAY_MS - elapsed).coerceAtLeast(100L))
                    return
                }

                val confirmed = getForegroundPackage()
                if (confirmed == blockedPkg &&
                    confirmed != packageName &&
                    locked.contains(confirmed) &&
                    !PrefBridge.isEmergencyUnlocked(this@ForegroundAppWatcherService, confirmed)
                ) {
                    showOverlay(confirmed)
                    scheduleNext(450)
                } else {
                    clearPendingBlockedPackage()
                    hideOverlay()
                    scheduleNext(350)
                }
            } catch (_: Throwable) {
                scheduleNext(FOREGROUND_POLL_ACTIVE_MS)
            }
        }
    }

    private val emergencyButtonTick = object : Runnable {
        override fun run() {
            if (!running || !overlayShown) return
            updateEmergencyButtonState()
        }
    }

    override fun onCreate() {
        super.onCreate()
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        try {
            createNotificationChannel()
            startForeground(NOTIF_ID, buildNotification())
        } catch (error: RuntimeException) {
            if (!isStartFailure(error)) throw error
            Log.w("ChessUnlockWatcher", "Watcher foreground promotion refused", error)
            // Never poll, draw overlays, or request a sticky restart after refusal.
            stopSelf()
            WatcherRecovery.show(this)
            return
        }
        running = true
        activeService = WeakReference(this)
        WatcherRecovery.clear(this)
        registerScreenReceiver()
        handler.post(tick)
    }

    private fun registerScreenReceiver() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            screenOff = !pm.isInteractive
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            ContextCompat.registerReceiver(
                this, screenReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED
            )
            screenReceiverRegistered = true
        } catch (error: Throwable) {
            // Without the receiver, keep polling as before.
            screenOff = false
            Log.w("ChessUnlockWatcher", "Screen state receiver unavailable", error)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        @Suppress("DEPRECATION")
        val result = intent?.getParcelableExtra<ResultReceiver>(EXTRA_START_RESULT)
        result?.send(if (running) 1 else 0, null)
        if (!running) {
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    private fun suppressOverlay() {
        if (!running) return
        clearPendingBlockedPackage()
        suppressOverlayUntilMs = System.currentTimeMillis() + SELF_OPEN_SUPPRESS_MS
        foregroundState.resumed(packageName)
        hideOverlay()
    }

    override fun onDestroy() {
        stopMonitoring()
        super.onDestroy()
    }

    private fun stopMonitoring() {
        running = false
        if (screenReceiverRegistered) {
            screenReceiverRegistered = false
            try {
                unregisterReceiver(screenReceiver)
            } catch (_: Throwable) {
            }
        }
        if (activeService.get() === this) activeService.clear()
        hideOverlay()
        handler.removeCallbacksAndMessages(null)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun scheduleNext(ms: Long) {
        handler.removeCallbacks(tick)
        handler.postDelayed(tick, ms)
    }

    private fun clearPendingBlockedPackage() {
        pendingBlockedPkg = null
        pendingBlockedSinceMs = 0L
    }

    private fun nextIntervalWhileUnlocked(): Long {
        val indef = PrefBridge.getIndefUnlock(this)
        if (indef) return 3500

        val until = PrefBridge.getUnlockUntilMs(this)
        if (until <= 0L) return FOREGROUND_POLL_ACTIVE_MS

        val now = System.currentTimeMillis()
        val remaining = until - now
        return when {
            remaining <= 0 -> 450
            remaining <= 30_000 -> 700
            else -> 2000
        }
    }

    private fun shouldEnforceNow(): Boolean {
        val indef = PrefBridge.getIndefUnlock(this)
        if (indef) return false

        val until = PrefBridge.getUnlockUntilMs(this)
        if (until <= 0L) return true

        return System.currentTimeMillis() >= until
    }

    private fun getForegroundPackage(): String? {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (keyguard.isKeyguardLocked) return null
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val end = System.currentTimeMillis()
        val begin = foregroundState.queryStartMs(end)
        try {
            val events = usm.queryEvents(begin, end)
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                when (event.eventType) {
                    UsageEvents.Event.MOVE_TO_FOREGROUND -> foregroundState.resumed(event.packageName)
                    UsageEvents.Event.MOVE_TO_BACKGROUND -> foregroundState.paused(event.packageName)
                    UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                    UsageEvents.Event.KEYGUARD_SHOWN -> foregroundState.screenHidden()
                }
            }
            foregroundState.queryCompleted(end)
        } catch (_: Throwable) {
            // Keep the last successful state; retry the same window next poll.
        }
        return foregroundState.packageName
    }

    private fun showOverlay(blockedPkg: String) {
        if (blockedPkg == packageName) {
            clearPendingBlockedPackage()
            hideOverlay()
            return
        }

        if (overlayShown) {
            updateOverlayText(blockedPkg)
            return
        }

        val root = FrameLayout(this)
        root.setBackgroundColor(0xE6000000.toInt())

        val card = FrameLayout(this)
        card.setPadding(dp(24), dp(24), dp(24), dp(24))

        val bg = GradientDrawable()
        bg.cornerRadius = dp(28).toFloat()
        bg.setColor(0xFF151A17.toInt())
        bg.setStroke(dp(1), 0x24FFFFFF)
        card.background = bg

        val cardContent = LinearLayout(this)
        cardContent.orientation = LinearLayout.VERTICAL
        cardContent.gravity = Gravity.CENTER_HORIZONTAL
        cardContent.setPadding(0, dp(44), 0, dp(2))

        val iconFrame = FrameLayout(this)
        val iconBg = GradientDrawable()
        iconBg.cornerRadius = dp(22).toFloat()
        iconBg.setColor(0x1F43D66E)
        iconBg.setStroke(dp(1), 0x3343D66E)
        iconFrame.background = iconBg

        val icon = ImageView(this)
        icon.setImageDrawable(applicationInfo.loadIcon(packageManager))
        icon.scaleType = ImageView.ScaleType.FIT_CENTER
        val iconLp = FrameLayout.LayoutParams(dp(42), dp(42))
        iconLp.gravity = Gravity.CENTER
        iconFrame.addView(icon, iconLp)

        val title = TextView(this)
        title.text = "This app is Restricted"
        title.textSize = 22f
        title.typeface = Typeface.DEFAULT_BOLD
        title.gravity = Gravity.CENTER
        title.setTextColor(0xFFF4F7F5.toInt())
        title.setPadding(0, dp(22), 0, dp(10))

        val subtitle = TextView(this)
        subtitle.text = overlaySubtitleText()
        subtitle.textSize = 15f
        subtitle.gravity = Gravity.CENTER
        subtitle.setLineSpacing(0f, 1.12f)
        subtitle.setTextColor(0xFFB9C4BD.toInt())
        subtitle.setPadding(0, 0, 0, dp(24))

        val btn = Button(this)
        btn.text = "Open ChessUnlock"
        btn.isAllCaps = false
        btn.textSize = 16f
        btn.typeface = Typeface.DEFAULT_BOLD
        btn.setTextColor(0xFF06110A.toInt())
        val btnBg = GradientDrawable()
        btnBg.cornerRadius = dp(18).toFloat()
        btnBg.setColor(0xFF43D66E.toInt())
        btn.background = btnBg
        btn.setOnClickListener {
            AnalyticsLogger.overlayOpenChessUnlockClicked(this)
            clearPendingBlockedPackage()
            suppressOverlayUntilMs = System.currentTimeMillis() + SELF_OPEN_SUPPRESS_MS
            foregroundState.resumed(packageName)
            hideOverlay()
            PrefBridge.requestOpenPuzzle(this)
            val i = Intent(this, MainActivity::class.java)
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            startActivity(i)
            handler.postDelayed(tick, 300)
        }

        val emergencyBtn = Button(this)
        emergencyBtn.isAllCaps = false
        emergencyBtn.textSize = 12f
        emergencyBtn.typeface = Typeface.DEFAULT_BOLD
        emergencyBtn.setTextColor(0xFF43D66E.toInt())
        emergencyBtn.minHeight = 0
        emergencyBtn.minWidth = 0
        emergencyBtn.setIncludeFontPadding(false)
        emergencyBtn.setPadding(dp(10), dp(4), dp(10), dp(4))
        val emergencyBtnBg = GradientDrawable()
        emergencyBtnBg.cornerRadius = dp(16).toFloat()
        emergencyBtnBg.setColor(0x00151A17)
        emergencyBtnBg.setStroke(dp(1), 0x6643D66E)
        emergencyBtn.background = emergencyBtnBg

        val iconFrameLp = LinearLayout.LayoutParams(dp(76), dp(76))
        cardContent.addView(iconFrame, iconFrameLp)
        cardContent.addView(title)
        cardContent.addView(subtitle)
        val btnLp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(54)
        )
        cardContent.addView(btn, btnLp)

        val contentLp = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        )
        card.addView(cardContent, contentLp)

        val emergencyBtnLp = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            dp(42)
        )
        emergencyBtnLp.gravity = Gravity.TOP or Gravity.END
        card.addView(emergencyBtn, emergencyBtnLp)

        val lpCard = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        )
        lpCard.gravity = Gravity.CENTER
        lpCard.marginStart = dp(24)
        lpCard.marginEnd = dp(24)

        root.addView(card, lpCard)

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE

        val flags = WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_FULLSCREEN or
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            type,
            flags,
            PixelFormat.TRANSLUCENT
        )
        params.gravity = Gravity.TOP or Gravity.START

        wm.addView(root, params)
        overlayRoot = root
        overlaySubtitle = subtitle
        overlayEmergencyButton = emergencyBtn
        overlayBlockedPkg = blockedPkg
        overlayEmergencyButton?.setOnClickListener {
            handleEmergencyUnlockTap(blockedPkg)
        }
        overlayShown = true
        updateEmergencyButtonState()
        pauseBlockedAppMedia()
        sendBlockedAppHome(blockedPkg)
        CrashlyticsLogger.overlayShown()
        AnalyticsLogger.overlayShown(this)
    }

    private fun updateOverlayText(blockedPkg: String) {
        if (overlayBlockedPkg == blockedPkg) return
        overlaySubtitle?.text = overlaySubtitleText()
        overlayEmergencyButton?.setOnClickListener {
            handleEmergencyUnlockTap(blockedPkg)
        }
        overlayBlockedPkg = blockedPkg
        updateEmergencyButtonState()
    }

    private fun overlaySubtitleText(): String {
        return "Solve a chess puzzle in ChessUnlock to use this app."
    }

    private fun emergencyUnlockButtonText(): String {
        val activeMs = PrefBridge.getEmergencyUnlockActiveRemainingMs(this)
        if (activeMs > 0L) {
            return "Emergency\n${formatCountdown(activeMs)}"
        }
        val minutes = PrefBridge.getEmergencyUnlockMinutes(this)
        return "Emergency\n$minutes min - ${PrefBridge.getEmergencyUnlockRemaining(this)} left"
    }

    private fun updateEmergencyButtonState() {
        val activeMs = PrefBridge.getEmergencyUnlockActiveRemainingMs(this)
        val remaining = PrefBridge.getEmergencyUnlockRemaining(this)
        val enabled = activeMs <= 0L && remaining > 0
        overlayEmergencyButton?.text = emergencyUnlockButtonText()
        overlayEmergencyButton?.isEnabled = enabled
        overlayEmergencyButton?.alpha = if (enabled || activeMs > 0L) 1.0f else 0.55f

        handler.removeCallbacks(emergencyButtonTick)
        if (overlayShown) {
            handler.postDelayed(emergencyButtonTick, 1000L)
        }
    }

    private fun formatCountdown(ms: Long): String {
        val totalSeconds = ((ms + 999L) / 1000L).coerceAtLeast(1L)
        val minutes = totalSeconds / 60L
        val seconds = totalSeconds % 60L
        return "$minutes:${seconds.toString().padStart(2, '0')}"
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density + 0.5f).toInt()
    }

    private fun hideOverlay() {
        if (!overlayShown) {
            handler.removeCallbacks(emergencyButtonTick)
            return
        }
        try {
            overlayRoot?.let { wm.removeView(it) }
        } catch (_: Throwable) {
        } finally {
            handler.removeCallbacks(emergencyButtonTick)
            overlayRoot = null
            overlaySubtitle = null
            overlayEmergencyButton = null
            overlayBlockedPkg = null
            overlayShown = false
            overlayHeldOnHome = false
            releaseAudioFocus()
        }
    }

    private fun homePackageName(): String? {
        homePackage?.let { return it }
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val resolved = try {
            packageManager.resolveActivity(home, android.content.pm.PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.packageName
        } catch (_: Throwable) {
            null
        }
        // "android" is the chooser shown when no default launcher is set.
        if (resolved != null && resolved != "android") homePackage = resolved
        return homePackage
    }

    private fun sendBlockedAppHome(blockedPkg: String) {
        // Only ever for a blocked app, never ChessUnlock or the launcher itself.
        if (blockedPkg == packageName || blockedPkg == homePackageName()) return
        val now = System.currentTimeMillis()
        // Rate limit so a slow foreground report can't cause a loop.
        if (now - lastSendHomeMs < SEND_HOME_MIN_GAP_MS) return
        lastSendHomeMs = now
        try {
            val home = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_HOME)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(home)
            overlayHeldOnHome = true
        } catch (error: Throwable) {
            Log.w("ChessUnlockWatcher", "Couldn't send blocked app home", error)
        }
    }

    // Picture-in-picture video keeps playing on the home screen, so also ask
    // for short-term audio focus; well-behaved players pause until it's released.
    private fun pauseBlockedAppMedia() {
        if (audioFocusRequest != null) return
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    .setOnAudioFocusChangeListener(audioFocusListener, handler)
                    .build()
                am.requestAudioFocus(request)
                audioFocusRequest = request
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseAudioFocus() {
        val request = audioFocusRequest ?: return
        audioFocusRequest = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.abandonAudioFocusRequest(request as AudioFocusRequest)
            }
        } catch (_: Throwable) {
        }
    }

    private fun handleEmergencyUnlockTap(blockedPkg: String) {
        when (PrefBridge.tryUseEmergencyUnlock(this, blockedPkg)) {
            PrefBridge.EmergencyUnlockResult.UNLOCKED -> {
                val minutes = PrefBridge.getEmergencyUnlockMinutes(this)
                val label = if (minutes == 1) "1 minute" else "$minutes minutes"
                Toast.makeText(this, "Emergency unlock started for $label.", Toast.LENGTH_SHORT).show()
                clearPendingBlockedPackage()
                if (overlayHeldOnHome) {
                    // The app was sent home when blocked; bring it back.
                    try {
                        packageManager.getLaunchIntentForPackage(blockedPkg)?.let {
                            it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(it)
                        }
                    } catch (_: Throwable) {
                    }
                }
                hideOverlay()
                handler.postDelayed(tick, 300)
            }
            PrefBridge.EmergencyUnlockResult.ACTIVE -> {
                updateEmergencyButtonState()
                Toast.makeText(this, "Emergency unlock is already active.", Toast.LENGTH_SHORT).show()
            }
            PrefBridge.EmergencyUnlockResult.LIMIT_REACHED -> {
                updateEmergencyButtonState()
                Toast.makeText(this, "Emergency unlock limit reached for today.", Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(
            CHANNEL_ID,
            "ChessUnlock Watcher",
            NotificationManager.IMPORTANCE_LOW
        )
        ch.setSound(null, null)
        ch.enableVibration(false)
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            (PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("ChessUnlock running")
            .setContentText("Watching locked apps")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .setContentIntent(pi)
            .build()
    }
}
