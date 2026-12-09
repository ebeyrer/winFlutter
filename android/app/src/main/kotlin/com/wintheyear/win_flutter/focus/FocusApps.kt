package com.wintheyear.win_flutter.focus

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.os.Build
import android.telecom.TelecomManager
import android.view.inputmethod.InputMethodManager
import java.io.ByteArrayOutputStream

/**
 * App lists for Focus on Android.
 *
 * A Focus session blocks all apps, except:
 * - the apps that are always open (see [alwaysAllowedPackages]), and
 * - the allowed apps of the policy, which the user picks from
 *   [launchableApps].
 */
object FocusApps {
  /**
   * The Settings app also gives a "fallback home" activity on some phones.
   * Do not let that make Settings always open, because the user can turn off
   * the Accessibility Service in Settings.
   */
  private val neverAutoAllowed = setOf("com.android.settings")

  private val systemPackages = setOf(
    "android",
    "com.android.systemui",
    "com.android.permissioncontroller",
    "com.google.android.permissioncontroller",
    "com.android.emergency",
    "com.google.android.apps.safetyhub",
  )

  /**
   * Returns the packages that a session never blocks: this app, system UI,
   * the home screen, the default phone app and the enabled keyboards.
   * Without these, the user cannot use the phone at all during a session.
   */
  fun alwaysAllowedPackages(context: Context): Set<String> {
    val out = mutableSetOf(context.packageName)
    out.addAll(systemPackages)

    val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
    for (ri in queryActivities(context.packageManager, home)) {
      val pkg = ri.activityInfo?.packageName ?: continue
      if (pkg !in neverAutoAllowed) out.add(pkg)
    }

    try {
      val telecom = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
      telecom?.defaultDialerPackage?.let { out.add(it) }
    } catch (_: Throwable) {
      // Some devices have no telephony. Ignore.
    }

    try {
      val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
      imm?.enabledInputMethodList?.forEach { out.add(it.packageName) }
    } catch (_: Throwable) {
      // Ignore. The keyboard is then blocked like other apps.
    }

    return out
  }

  /**
   * Returns the apps that show in the launcher, sorted by name.
   * Each item: id (package name), displayName, alwaysAllowed, iconPng.
   */
  fun launchableApps(context: Context): List<Map<String, Any>> {
    val pm = context.packageManager
    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
    val always = alwaysAllowedPackages(context)
    val seen = HashSet<String>()
    val out = ArrayList<Map<String, Any>>()

    for (ri in queryActivities(pm, launcher)) {
      val pkg = ri.activityInfo?.packageName ?: continue
      if (pkg == context.packageName || !seen.add(pkg)) continue
      val label = ri.loadLabel(pm)?.toString()?.takeIf { it.isNotBlank() } ?: pkg
      val item = hashMapOf<String, Any>(
        "id" to pkg,
        "displayName" to label,
        "alwaysAllowed" to always.contains(pkg),
      )
      iconPng(ri.loadIcon(pm))?.let { item["iconPng"] = it }
      out.add(item)
    }

    out.sortBy { (it["displayName"] as String).lowercase() }
    return out
  }

  private fun queryActivities(pm: PackageManager, intent: Intent): List<ResolveInfo> {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
    } else {
      @Suppress("DEPRECATION")
      pm.queryIntentActivities(intent, 0)
    }
  }

  private fun iconPng(drawable: Drawable?, sizePx: Int = 96): ByteArray? {
    if (drawable == null) return null
    return try {
      val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
      val canvas = Canvas(bitmap)
      drawable.setBounds(0, 0, sizePx, sizePx)
      drawable.draw(canvas)
      val stream = ByteArrayOutputStream()
      bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
      bitmap.recycle()
      stream.toByteArray()
    } catch (_: Throwable) {
      null
    }
  }
}
