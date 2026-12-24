package com.example.steering_wheel_sim

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val eventChannel = "sensorData"
    private val vibrateChannel = "vibrateChannel"

    private fun getVibrator(): Vibrator {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
    }

    private fun getDisplayRotation(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display?.rotation ?: 0
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.rotation
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, vibrateChannel).setMethodCallHandler { call, result ->
            val vibrator = getVibrator()
            when (call.method) {
                "vibrate" -> {
                    val durationMs = (call.argument<Int>("duration") ?: 150).toLong().coerceIn(20L, 1000L)
                    val amplitude = (call.argument<Int>("amplitude") ?: 180).coerceIn(1, 255)
                    if (vibrator.hasVibrator()) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            vibrator.vibrate(VibrationEffect.createOneShot(durationMs, amplitude))
                        } else {
                            @Suppress("DEPRECATION")
                            vibrator.vibrate(durationMs)
                        }
                    }
                    result.success(null)
                }
                "stop" -> {
                    vibrator.cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannel).setStreamHandler(
            object :
                EventChannel.StreamHandler {
                private var sensorManager: SensorManager? = null
                private var sensorEventListener: SensorEventListener? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
                    val accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
                    val gyroscope = sensorManager?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
                    val sensorData = mutableMapOf<String, Any>()
                    sensorEventListener = object : SensorEventListener {
                        override fun onSensorChanged(p0: SensorEvent?) {
                            p0?.let {
                                when (it.sensor.type) {
                                    Sensor.TYPE_ACCELEROMETER -> {
                                        val accel = mapOf(
                                            "x" to it.values[0],
                                            "y" to it.values[1],
                                            "z" to it.values[2]
                                        )
                                        sensorData["accelerometer"] = accel
                                    }

                                    Sensor.TYPE_GYROSCOPE -> {
                                        val gyro = mapOf(
                                            "x" to it.values[0],
                                            "y" to it.values[1],
                                            "z" to it.values[2]
                                        )
                                        sensorData["gyroscope"] = gyro
                                        sensorData["rotation"] = getDisplayRotation()
                                        events?.success(sensorData)
                                    }
                                    else -> events?.error("SENSOR_ERR01", "Sensor not found", null)
                                }
                            }
                        }

                        override fun onAccuracyChanged(p0: Sensor?, p1: Int) {}
                    }
                    sensorManager?.registerListener(
                        sensorEventListener,
                        accelerometer,
                        SensorManager.SENSOR_DELAY_GAME
                    )
                    sensorManager?.registerListener(
                        sensorEventListener,
                        gyroscope,
                        SensorManager.SENSOR_DELAY_GAME
                    )
                }

                override fun onCancel(arguments: Any?) {
                    sensorManager?.unregisterListener(sensorEventListener)
                }
            })
    }
}
