package kg.safetrek.safe_trek_kg

import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.telephony.SmsManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Offline SOS: sends the SOS text through the SIM card (SmsManager) when the backend is unreachable,
 * and reports the battery level for the SMS. Dart side: lib/services/sms_service.dart.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kg.safetrek/sms")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sendSms" -> {
                        val phone = call.argument<String>("phone")
                        val body = call.argument<String>("body")
                        if (phone.isNullOrBlank() || body.isNullOrEmpty()) {
                            result.error("ARGS", "phone and body are required", null)
                        } else {
                            sendSms(phone, body, result)
                        }
                    }
                    "batteryLevel" -> {
                        val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                        val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                        result.success(if (level in 0..100) level else null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun sendSms(phone: String, body: String, result: MethodChannel.Result) {
        try {
            val sms: SmsManager? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                getSystemService(SmsManager::class.java)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getDefault()
            }
            if (sms == null) {
                result.error("NO_SMS", "SMS is not supported on this device", null)
                return
            }
            val parts = sms.divideMessage(body)
            if (parts.size > 1) {
                sms.sendMultipartTextMessage(phone, null, parts, null, null)
            } else {
                sms.sendTextMessage(phone, null, body, null, null)
            }
            result.success(true)
        } catch (e: SecurityException) {
            result.error("PERMISSION", e.message, null)
        } catch (e: Exception) {
            result.error("SEND_FAILED", e.message, null)
        }
    }
}
