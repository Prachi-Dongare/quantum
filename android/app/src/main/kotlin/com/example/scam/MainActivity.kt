package com.example.scam   // ← Change this to match your actual package name

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val OVERLAY_CHANNEL = "com.scamshield/overlay"
    private val OVERLAY_PERMISSION_CODE = 1001
    private var overlayView: View? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            OVERLAY_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {

                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                        !Settings.canDrawOverlays(this)
                    ) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                        startActivityForResult(intent, OVERLAY_PERMISSION_CODE)
                    }
                    result.success(null)
                }

                "showOverlay" -> {
                    val risk       = call.argument<String>("risk") ?: "HIGH"
                    val app        = call.argument<String>("app") ?: ""
                    val category   = call.argument<String>("category") ?: ""
                    val reason     = call.argument<String>("reason") ?: ""
                    val confidence = call.argument<Double>("confidence") ?: 0.0

                    Handler(Looper.getMainLooper()).post {
                        showOverlayAlert(risk, app, category, reason, confidence)
                    }
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun showOverlayAlert(
        risk: String,
        app: String,
        category: String,
        reason: String,
        confidence: Double
    ) {
        // Check permission
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            !Settings.canDrawOverlays(this)
        ) return

        // Remove any existing overlay
        dismissOverlay()

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager

        val bgColor = if (risk == "HIGH") Color.parseColor("#B71C1C")
                      else Color.parseColor("#E65100")
        val emoji   = if (risk == "HIGH") "🔴" else "🟡"

        // ── Build overlay view programmatically ──────────────────────────
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(bgColor)
            setPadding(48, 40, 48, 40)
        }

        // Title
        root.addView(TextView(this).apply {
            text = "$emoji $risk RISK — $app"
            setTextColor(Color.WHITE)
            textSize = 17f
            setTypeface(null, android.graphics.Typeface.BOLD)
        })

        // Category
        if (category.isNotEmpty()) {
            root.addView(TextView(this).apply {
                text = category
                setTextColor(Color.parseColor("#FFCCBC"))
                textSize = 13f
                setPadding(0, 6, 0, 0)
            })
        }

        // Confidence
        root.addView(TextView(this).apply {
            text = "Confidence: ${"%.1f".format(confidence)}%"
            setTextColor(Color.parseColor("#FFCCBC"))
            textSize = 13f
        })

        // Reason
        root.addView(TextView(this).apply {
            text = reason
            setTextColor(Color.WHITE)
            textSize = 14f
            setPadding(0, 12, 0, 12)
        })

        // Warning line
        root.addView(TextView(this).apply {
            text = "⚠️ DO NOT share OTP, password, or bank details!"
            setTextColor(Color.YELLOW)
            textSize = 13f
            setTypeface(null, android.graphics.Typeface.BOLD)
        })

        // Dismiss button
        root.addView(Button(this).apply {
            text = "DISMISS"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#33FFFFFF"))
            setPadding(0, 20, 0, 0)
            setOnClickListener { dismissOverlay() }
        })

        overlayView = root

        val layoutType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            layoutType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = 80  // top margin in pixels
        }

        wm.addView(root, params)

        // Auto-dismiss after 12 seconds for MEDIUM, stays for HIGH
        if (risk == "MEDIUM") {
            Handler(Looper.getMainLooper()).postDelayed({
                dismissOverlay()
            }, 12_000)
        }
    }

    private fun dismissOverlay() {
        overlayView?.let {
            try {
                val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
                wm.removeView(it)
            } catch (_: Exception) {}
            overlayView = null
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        dismissOverlay()
    }
}