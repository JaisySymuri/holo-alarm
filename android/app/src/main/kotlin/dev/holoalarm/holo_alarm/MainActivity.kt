package dev.holoalarm.holo_alarm

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The alarm plugin launches this activity with ACTION_RING + the alarm id when the
 * user taps the ringing alarm notification. We remember that id until Dart asks for
 * it (Dart pulls it on startup and on every resume), so a tap can open YouTube.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.holoalarm/alarm_launch"
        private const val AUDIO_CHANNEL = "dev.holoalarm/audio"
        private const val ACTION_RING = "com.gdelataillade.alarm.action.RING"
        private const val EXTRA_ALARM_ID = "alarmId"
    }

    private var pendingAlarmId: Int? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleAlarmIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleAlarmIntent(intent)
    }

    private fun handleAlarmIntent(intent: Intent?) {
        if (intent?.action != ACTION_RING) return
        val id = intent.getIntExtra(EXTRA_ALARM_ID, -1)
        if (id != -1) pendingAlarmId = id
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeAlarmLaunch" -> {
                        result.success(pendingAlarmId)
                        pendingAlarmId = null
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "trimToWav") return@setMethodCallHandler result.notImplemented()
                val input = call.argument<String>("input")!!
                val output = call.argument<String>("output")!!
                val maxMs = call.argument<Int>("maxMs")!!
                // Decoding can take a moment: keep it off the UI thread.
                Thread {
                    try {
                        val ms = AudioTrimmer.trimToWav(input, output, maxMs)
                        runOnUiThread { result.success(ms) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("TRIM_FAILED", e.message ?: e.toString(), null) }
                    }
                }.start()
            }
    }
}
