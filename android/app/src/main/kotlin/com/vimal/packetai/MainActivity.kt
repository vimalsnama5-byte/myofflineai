package com.vimal.packetai

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var recognizer: SpeechRecognizer? = null
    private var pending: MethodChannel.Result? = null
    private var started = false

    private fun startSpeech(sr: SpeechRecognizer, intent: Intent, locale: String) {
        fun begin(tag: String) {
            if (recognizer !== sr || started) return
            started = true
            try {
                sr.startListening(intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, tag))
            } catch (e: Exception) {
                finishSpeech(null, e.message ?: "Speech recognition unavailable")
            }
        }
        if (Build.VERSION.SDK_INT < 33) {
            begin(locale)
            return
        }
        // Device availability does not mean the requested regional pack is
        // installed (e.g. en-IN requested but only en-US available).
        Handler(Looper.getMainLooper()).postDelayed({ begin(locale) }, 800)
        sr.checkRecognitionSupport(intent, mainExecutor, object : RecognitionSupportCallback {
            override fun onSupportResult(support: RecognitionSupport) {
                val installed = support.installedOnDeviceLanguages
                val tag = installed.firstOrNull { it.equals(locale, true) }
                    ?: installed.firstOrNull {
                        it.substringBefore('-').equals(locale.substringBefore('-'), true)
                    }
                begin(tag ?: locale)
            }
            override fun onError(error: Int) = begin(locale)
        })
    }

    private fun finishSpeech(text: String?, error: String? = null, code: Int? = null) {
        val result = pending
        pending = null
        val old = recognizer
        recognizer = null
        started = false
        old?.destroy()
        if (error == null) result?.success(text.orEmpty())
        else result?.error("recognition", error, code)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "packet/on_device_stt")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "available" -> result.success(Build.VERSION.SDK_INT >= 31 &&
                        SpeechRecognizer.isOnDeviceRecognitionAvailable(this))
                    "stop" -> {
                        if (started) recognizer?.stopListening() else finishSpeech(null)
                        result.success(null)
                    }
                    "cancel" -> { finishSpeech(null); result.success(null) }
                    "listen" -> {
                        if (Build.VERSION.SDK_INT < 31 || pending != null) {
                            result.error("unavailable", "On-device speech unavailable", null)
                        } else {
                            pending = result
                            try {
                                val sr = SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
                                recognizer = sr
                                sr.setRecognitionListener(object : RecognitionListener {
                                    private var partial = ""
                                    override fun onResults(data: Bundle?) {
                                        if (recognizer === sr) finishSpeech(data?.getStringArrayList(
                                            SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull { it.isNotBlank() } ?: partial)
                                    }
                                    override fun onError(code: Int) {
                                        if (recognizer !== sr) return
                                        if (code == SpeechRecognizer.ERROR_NO_MATCH ||
                                            code == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) finishSpeech(partial)
                                        else finishSpeech(null, "Android speech recognition error $code", code)
                                    }
                                    override fun onReadyForSpeech(params: Bundle?) {}
                                    override fun onBeginningOfSpeech() {}
                                    override fun onEndOfSpeech() {}
                                    override fun onRmsChanged(level: Float) {}
                                    override fun onBufferReceived(buffer: ByteArray?) {}
                                    override fun onPartialResults(results: Bundle?) {
                                        results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                                            ?.firstOrNull { it.isNotBlank() }?.let { partial = it }
                                    }
                                    override fun onEvent(eventType: Int, params: Bundle?) {}
                                })
                                val locale = call.arguments as String
                                startSpeech(sr, Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                                    .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1800L)
                                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale), locale)
                            } catch (e: Exception) {
                                finishSpeech(null, e.message ?: "Speech recognition unavailable")
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        finishSpeech(null)
        super.onDestroy()
    }
}
