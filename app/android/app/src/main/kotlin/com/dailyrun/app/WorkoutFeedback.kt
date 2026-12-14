package com.dailyrun.app

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class WorkoutFeedback(private val context: Context) {
    private var speech: TextToSpeech? = null
    private var voiceReady: Boolean? = null
    private val waiting = mutableListOf<Pair<String, MethodChannel.Result>>()
    private val main = Handler(Looper.getMainLooper())

    fun speak(text: String, result: MethodChannel.Result) {
        val ready = voiceReady
        if (ready != null) {
            result.success(ready && enqueue(text))
            return
        }
        waiting.add(text to result)
        if (speech == null) {
            speech = TextToSpeech(context) { status ->
                main.post {
                    val engine = speech ?: return@post
                    voiceReady = status == TextToSpeech.SUCCESS &&
                        engine.setLanguage(Locale.SIMPLIFIED_CHINESE) >= TextToSpeech.LANG_AVAILABLE
                    if (voiceReady == true) {
                        engine.setSpeechRate(1f)
                        engine.setAudioAttributes(AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build())
                    }
                    val queued = waiting.toList()
                    waiting.clear()
                    for ((message, callback) in queued) {
                        callback.success(voiceReady == true && enqueue(message))
                    }
                }
            }
        }
    }

    private fun enqueue(text: String): Boolean =
        speech?.speak(text, TextToSpeech.QUEUE_ADD, null, System.nanoTime().toString()) == TextToSpeech.SUCCESS

    @Suppress("DEPRECATION")
    fun vibrate(): Boolean {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        if (!vibrator.hasVibrator()) return false
        val usage = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createOneShot(330, VibrationEffect.DEFAULT_AMPLITUDE), usage)
        } else {
            vibrator.vibrate(330L, usage)
        }
        return true
    }

    fun close() {
        waiting.forEach { (_, result) -> result.success(false) }
        waiting.clear()
        speech?.shutdown()
        speech = null
        voiceReady = null
    }
}
