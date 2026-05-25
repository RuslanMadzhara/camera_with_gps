package camera_gps_plugin

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import kotlin.math.abs

class CameraWithGpsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
    private var channel: MethodChannel? = null
    private lateinit var context: Context
    private var activity: Activity? = null
    private var pendingResult: MethodChannel.Result? = null

    companion object {
        private const val PICK_IMAGE_REQ = 998
        private const val MEDIA_LOCATION_REQ = 997
    }

    // ─────────────────────────────────────────────────────────────
    //  Flutter lifecycle
    // ─────────────────────────────────────────────────────────────

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "camera_with_gps")
        channel!!.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel!!.setMethodCallHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity

        binding.addActivityResultListener { requestCode, resultCode, data ->
            if (requestCode != PICK_IMAGE_REQ) return@addActivityResultListener false

            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                // Read immediately — the temporary URI grant is still valid and
                // ACCESS_MEDIA_LOCATION was already decided before the pick.
                copyToCache(uri)
            } else {
                // RESULT_CANCELED / no selection — resolve with null so the Dart
                // side does not hang awaiting invokeMethod.
                pendingResult?.success(null)
                pendingResult = null
            }
            true
        }

        binding.addRequestPermissionsResultListener { requestCode, _, _ ->
            if (requestCode != MEDIA_LOCATION_REQ) return@addRequestPermissionsResultListener false

            // Launch the picker regardless of the grant outcome: if granted we
            // later read the original (with GPS), if denied the copy is returned
            // without GPS. Asking up front keeps it to a single picker.
            launchPicker()
            true
        }
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity()
    }


    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "convertPhoto" -> {
                val args = call.arguments<Map<String, Any>>()!!
                val path = args["path"] as? String
                val latitude = args["latitude"] as? Double
                val longitude = args["longitude"] as? Double

                if (path == null) {
                    result.error("INVALID_ARGS", "Expected path", null)
                    return
                }

                val isFakeGps = containsFakeSamsungGps(path)
                val isZeroCoords = (latitude == 0.0 && longitude == 0.0)
                val isMissingCoords = (latitude == null || longitude == null)

                if (isFakeGps || isZeroCoords || isMissingCoords) {
                    removeGps(path)
                    if (!isMissingCoords && !isZeroCoords) {
                        val success = addGps(path, latitude!!, longitude!!)
                        result.success(success)
                    } else {
                        result.success(true)
                    }
                } else {
                    val success = addGps(path, latitude!!, longitude!!)
                    result.success(success)
                }
            }

            "pickImageWithGps" -> pickImageWithGps(result)

            "checkGps" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.success("ERROR")
                } else {
                    val isFakeGps = containsFakeSamsungGps(path)


                    val exif = try { ExifInterface(path) } catch (e: IOException) {
                        e.printStackTrace(); null
                    }

                    val latValue = exif?.getAttribute(ExifInterface.TAG_GPS_LATITUDE)
                    val lonValue = exif?.getAttribute(ExifInterface.TAG_GPS_LONGITUDE)

                    val latDec = dmsToDecimal(latValue)
                    val lonDec = dmsToDecimal(lonValue)

                    val isZeroCoords    = isApproximatelyZero(latDec) && isApproximatelyZero(lonDec)
                    val isMissingCoords = latDec == null || lonDec == null

                    val status = if (isFakeGps || isZeroCoords || isMissingCoords) "FAKE" else "OK"
                    result.success(status)
                }
            }

            "removeGps" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("INVALID_ARGS", "Expected path", null)
                    return
                }
                val success = removeGps(path)
                result.success(success)
            }

            else -> result.notImplemented()
        }
    }

    // ─────────────────────────────────────────────────────────────
    //  GPS helpers
    // ─────────────────────────────────────────────────────────────


    private fun dmsToDecimal(dms: String?): Double? {
        if (dms.isNullOrBlank()) return null
        val parts = dms.split(",")
        if (parts.size != 3) return null
        fun frac(r: String) = r.split("/").let { it[0].toDouble() / it[1].toDouble() }

        return try {
            val deg = frac(parts[0])
            val min = frac(parts[1])
            val sec = frac(parts[2])
            deg + min / 60 + sec / 3600
        } catch (e: Exception) {
            null
        }
    }


    private fun isApproximatelyZero(value: Double?, eps: Double = 1e-6): Boolean =
        value != null && abs(value) < eps


    private fun convertToDMS(coordinate: Double): String {
        val absCoord = abs(coordinate)
        val degrees = absCoord.toInt()
        val minutes = ((absCoord - degrees) * 60).toInt()
        val seconds = ((((absCoord - degrees) * 60) - minutes) * 60 * 1000).toInt()
        return "$degrees/1,$minutes/1,$seconds/1000"
    }

    // ─────────────────────────────────────────────────────────────
    //  EXIF operations
    // ─────────────────────────────────────────────────────────────

    private fun addGps(filePath: String, latitude: Double, longitude: Double): Boolean {
        val file = File(filePath)
        if (!file.exists()) return false

        return try {
            val exif = ExifInterface(filePath)
            val latStr = convertToDMS(latitude)
            val latRef = if (latitude >= 0) "N" else "S"
            val lonStr = convertToDMS(longitude)
            val lonRef = if (longitude >= 0) "E" else "W"

            exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE, latStr)
            exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE_REF, latRef)
            exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE, lonStr)
            exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE_REF, lonRef)

            exif.saveAttributes()
            true
        } catch (e: IOException) {
            e.printStackTrace()
            false
        }
    }

    private fun removeGps(filePath: String): Boolean {
        val file = File(filePath)
        if (!file.exists()) return false

        return try {
            val exif = ExifInterface(filePath)
            exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE, null)
            exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE_REF, null)
            exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE, null)
            exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE_REF, null)
            exif.setAttribute(ExifInterface.TAG_GPS_ALTITUDE, null)
            exif.setAttribute(ExifInterface.TAG_GPS_ALTITUDE_REF, null)
            exif.setAttribute(ExifInterface.TAG_GPS_PROCESSING_METHOD, null)
            exif.setAttribute(ExifInterface.TAG_GPS_TIMESTAMP, null)
            exif.setAttribute(ExifInterface.TAG_GPS_DATESTAMP, null)
            exif.saveAttributes()
            true
        } catch (e: IOException) {
            e.printStackTrace()
            false
        }
    }


    private fun containsFakeSamsungGps(filePath: String): Boolean {
        return try {
            val exif = ExifInterface(filePath)

            val latStr = exif.getAttribute(ExifInterface.TAG_GPS_LATITUDE)
            val lonStr = exif.getAttribute(ExifInterface.TAG_GPS_LONGITUDE)

            val latDec = dmsToDecimal(latStr)
            val lonDec = dmsToDecimal(lonStr)

            val coordsMissing = latDec == null || lonDec == null
            val coordsZero    = isApproximatelyZero(latDec) && isApproximatelyZero(lonDec)

            // NOTE: a GPS datestamp of 1970-01-01 alone does NOT indicate fake
            // data — plenty of cameras write valid coordinates without ever
            // getting a GPS *time* fix. Treating it as fake used to wipe real
            // coordinates. Samsung's placeholder is already caught by coordsZero.
            coordsMissing || coordsZero
        } catch (e: IOException) {
            false
        }
    }

    /**
     * True only when GPS coordinates are present AND both are ~0,0 — i.e. a fake
     * placeholder. Missing GPS and valid (non-zero) coordinates both return false,
     * so stripping based on this never destroys real location data.
     */
    private fun hasZeroGps(filePath: String): Boolean {
        return try {
            val exif = ExifInterface(filePath)
            val lat = dmsToDecimal(exif.getAttribute(ExifInterface.TAG_GPS_LATITUDE))
            val lon = dmsToDecimal(exif.getAttribute(ExifInterface.TAG_GPS_LONGITUDE))
            lat != null && lon != null && isApproximatelyZero(lat) && isApproximatelyZero(lon)
        } catch (e: IOException) {
            false
        }
    }

    // ─────────────────────────────────────────────────────────────
    //  Gallery picker that preserves EXIF GPS (Android 10+ redaction)
    // ─────────────────────────────────────────────────────────────

    /**
     * Launches the system image picker via ACTION_PICK on the MediaStore images
     * collection, so the result is a real MediaStore content URI. Reading such a
     * URI with ACCESS_MEDIA_LOCATION granted + [MediaStore.setRequireOriginal]
     * returns the *un-redacted* file, preserving the GPS EXIF that a plain copy
     * or ImagePicker silently strips on Android 10+ (scoped-storage redaction).
     */
    private fun pickImageWithGps(result: MethodChannel.Result) {
        val act = activity ?: run {
            result.error("NO_ACTIVITY", "Activity not available", null)
            return
        }

        pendingResult = result

        // Request ACCESS_MEDIA_LOCATION *before* opening the picker. Requesting
        // it after the pick invalidates the temporary URI grant and forced a
        // fragile fallback that opened a second picker. Asking up front keeps
        // the flow to a single picker. The permission listener then launches it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            context.checkSelfPermission(android.Manifest.permission.ACCESS_MEDIA_LOCATION)
            != PackageManager.PERMISSION_GRANTED
        ) {
            act.requestPermissions(
                arrayOf(android.Manifest.permission.ACCESS_MEDIA_LOCATION),
                MEDIA_LOCATION_REQ
            )
            return
        }

        launchPicker()
    }

    private fun launchPicker() {
        val act = activity ?: run {
            pendingResult?.error("NO_ACTIVITY", "Activity not available", null)
            pendingResult = null
            return
        }

        val intent = Intent(Intent.ACTION_PICK, MediaStore.Images.Media.EXTERNAL_CONTENT_URI).apply {
            type = "image/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        try {
            act.startActivityForResult(intent, PICK_IMAGE_REQ)
        } catch (e: Exception) {
            pendingResult?.error("NO_PICKER", "No gallery app available: ${e.message}", null)
            pendingResult = null
        }
    }

    /**
     * Copies the picked image into the cache dir. On Android 10+ with
     * ACCESS_MEDIA_LOCATION granted it reads the original (un-redacted) bytes so
     * GPS survives; otherwise it copies whatever the stream yields.
     */
    private fun copyToCache(uri: Uri) {
        try {
            val outFile = File(context.cacheDir, "pick_${System.currentTimeMillis()}.jpg")

            // First try to read the *original* (un-redacted, GPS-preserving)
            // bytes. On Android 14 reading a setRequireOriginal() URI can throw
            // SecurityException unless the app holds broad media access — in that
            // case we must NOT fail the whole pick, but fall back to the plain
            // (possibly redacted) URI so an image is always returned.
            val tryOriginal = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                context.checkSelfPermission(
                    android.Manifest.permission.ACCESS_MEDIA_LOCATION
                ) == PackageManager.PERMISSION_GRANTED

            var copied = false
            if (tryOriginal) {
                copied = try {
                    val originalUri = MediaStore.setRequireOriginal(uri)
                    context.contentResolver.openInputStream(originalUri)?.use { inp ->
                        FileOutputStream(outFile).use { output -> inp.copyTo(output) }
                    } != null
                } catch (e: Exception) {
                    false // fall through to the plain read
                }
            }

            if (!copied) {
                val input = context.contentResolver.openInputStream(uri)
                if (input == null) {
                    pendingResult?.error("COPY_ERROR", "Could not open input stream", null)
                    pendingResult = null
                    return
                }
                input.use { inp ->
                    FileOutputStream(outFile).use { output -> inp.copyTo(output) }
                }
            }

            // Never hand back placeholder 0,0 coordinates: strip them so the photo
            // has *no* GPS rather than fake zeros. Valid (non-zero) coordinates
            // and already-absent GPS are left untouched.
            if (hasZeroGps(outFile.absolutePath)) {
                removeGps(outFile.absolutePath)
            }

            pendingResult?.success(outFile.absolutePath)
        } catch (e: Exception) {
            pendingResult?.error("COPY_ERROR", "Failed to copy file: ${e.message}", null)
        } finally {
            pendingResult = null
        }
    }
}