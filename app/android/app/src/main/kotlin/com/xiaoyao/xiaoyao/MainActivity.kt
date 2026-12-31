package com.xiaoyao.xiaoyao

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.os.Bundle
import android.speech.tts.TextToSpeech

class MainActivity : FlutterActivity() {
    private val privacy by lazy { getSharedPreferences("privacy", MODE_PRIVATE) }
    private fun secure(enabled: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_SECURE
        if (enabled) window.addFlags(flag) else window.clearFlags(flag)
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        secure(privacy.getBoolean("locked", false))
        super.onCreate(savedInstanceState)
    }
    private val documents by lazy { Documents(this) }
    private val media by lazy { Media(this) }
    private var speech:TextToSpeech?=null
    private var starting=false
    private fun speak(text:String, result:MethodChannel.Result){
        if(starting){ result.success(false); return }
        starting=true
        speech?.shutdown()
        speech=TextToSpeech(this) { status -> runOnUiThread {
            starting=false
            val tts=speech
            val ok=runCatching {
                if(status!=TextToSpeech.SUCCESS || tts==null || !hasWindowFocus()) return@runCatching false
                val voice=tts.voices.orEmpty().filter { it.locale.language=="zh" && !it.isNetworkConnectionRequired && !it.features.orEmpty().contains("notInstalled") }
                    .maxByOrNull { if(it.locale.country=="CN") 1 else 0 } ?: return@runCatching false
                tts.setVoice(voice)==TextToSpeech.SUCCESS &&
                    tts.speak(text.take(500),TextToSpeech.QUEUE_FLUSH,null,"today")==TextToSpeech.SUCCESS
            }.getOrDefault(false)
            result.success(ok)
        } }
    }
    override fun onPause() {
        speech?.stop()
        super.onPause()
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!media.onResult(requestCode,resultCode,data) && !documents.onResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
    override fun onDestroy() {
        media.dispose()
        speech?.shutdown()
        speech=null
        documents.dispose()
        super.onDestroy()
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"xiaoyao/media")
            .setMethodCallHandler(media::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"xiaoyao/documents")
            .setMethodCallHandler(documents::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xiaoyao/settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> speak(call.arguments as String,result)
                    "widget" -> {
                        privacy.edit().putString("day",call.argument<String>("day"))
                            .putString("summary",call.argument<String>("summary")).apply()
                        TodayWidget.refresh(this)
                        result.success(true)
                    }
                    "locked" -> result.success(privacy.getBoolean("locked", false))
                    "setLock" -> {
                        val enabled = call.arguments as Boolean
                        if (privacy.edit().putBoolean("locked", enabled).commit()) {
                            secure(enabled)
                            TodayWidget.refresh(this)
                            result.success(true)
                        } else result.error("save_failed", null, null)
                    }
                    "battery" -> {
                        val power = getSystemService(PowerManager::class.java)
                        result.success(power.isIgnoringBatteryOptimizations(packageName))
                    }
                    "details", "notifications" -> {
                        val intent = if (call.method == "notifications" && Build.VERSION.SDK_INT >= 26) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
