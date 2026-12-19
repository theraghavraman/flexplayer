package com.flexplayer.flexplayer

import android.Manifest
import android.app.Activity
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import android.app.PictureInPictureParams
import android.app.RecoverableSecurityException
import android.app.RemoteAction
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.util.Rational
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Size
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pickerResult: MethodChannel.Result? = null
    private var permissionResult: MethodChannel.Result? = null
    private var audioPermissionResult: MethodChannel.Result? = null

    // Deleting library files: the call waiting for the system's confirmation,
    // the files still to delete and those already gone.
    private var deleteResult: MethodChannel.Result? = null
    private var deleteQueue = ArrayDeque<Uri>()
    private val deleted = ArrayList<String>()
    private val pendingOpen = mutableListOf<Map<String, String>>()
    private var dartReady = false

    // Picture-in-picture: aspect ratio of the video, whether it is playing and
    // whether leaving the app should shrink it into a PiP window.
    private var pipAuto = false
    private var pipPlaying = false
    private var pipWidth = 16
    private var pipHeight = 9

    // MediaStore queries, thumbnails and file hashing run off the main thread;
    // results are always delivered back on it.
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scanExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val thumbExecutor: ExecutorService = Executors.newFixedThreadPool(3)
    private val hashExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    /** An update was sent to [PlaybackService] since the last stop. */
    private var serviceRequested = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result -> onMethodCall(call, result) }
        }
        // Notification, lock screen, headset and PiP buttons arrive here.
        PlaybackService.commands = { command -> mainHandler.post { channel?.invokeMethod("mediaCommand", command) } }
        handleViewIntent(intent)
    }

    override fun onDestroy() {
        PlaybackService.commands = null
        if (PlaybackService.running) {
            runCatching { startService(Intent(this, PlaybackService::class.java).setAction(PlaybackService.ACTION_STOP)) }
        }
        scanExecutor.shutdown()
        thumbExecutor.shutdown()
        hashExecutor.shutdown()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleViewIntent(intent)
    }

    private fun handleViewIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        val item = toPlayable(uri) ?: return
        val ch = channel
        if (dartReady && ch != null) ch.invokeMethod("openMedia", listOf(item)) else pendingOpen.add(item)
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInitialMedia" -> {
                dartReady = true
                result.success(ArrayList(pendingOpen))
                pendingOpen.clear()
            }
            "pickMedia" -> openPicker(REQUEST_MEDIA, true, result)
            "pickSubtitle" -> openPicker(REQUEST_SUBTITLE, false, result)
            "saveImage" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val name = call.argument<String>("name") ?: "FlexPlayer.png"
                if (bytes == null || bytes.isEmpty()) {
                    result.error("no_data", "No image data", null)
                } else {
                    try {
                        result.success(saveImage(bytes, name))
                    } catch (e: Exception) {
                        result.error("save_failed", e.message, null)
                    }
                }
            }
            "mediaPermission" -> result.success(mediaPermissionStatus())
            "requestMediaPermission" -> requestMediaPermission(result)
            "openAppSettings" -> {
                try {
                    val intent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null),
                    )
                    startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("no_settings", e.message, null)
                }
            }
            "scanVideos" -> background(scanExecutor, result) { scanMedia(audio = false) }
            "deleteMedia" -> deleteMedia(call.argument<List<String>>("uris") ?: emptyList(), result)
            "audioPermission" -> result.success(audioPermitted())
            "requestAudioPermission" -> {
                if (audioPermitted() || Build.VERSION.SDK_INT < Build.VERSION_CODES.M || audioPermissionResult != null) {
                    result.success(audioPermitted())
                } else {
                    audioPermissionResult = result
                    val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) READ_MEDIA_AUDIO
                    else Manifest.permission.READ_EXTERNAL_STORAGE
                    try {
                        requestPermissions(arrayOf(permission), REQUEST_AUDIO)
                    } catch (e: Exception) {
                        audioPermissionResult = null
                        result.success(false)
                    }
                }
            }
            "scanAudio" -> background(scanExecutor, result) {
                if (audioPermitted()) scanMedia(audio = true) else emptyList()
            }
            "videoThumbnail" -> {
                val id = call.argument<Number>("id")?.toLong()
                val uri = call.argument<String>("uri")
                val width = call.argument<Number>("width")?.toInt() ?: 320
                val modified = call.argument<Number>("modified")?.toLong() ?: 0L
                if (id == null || uri == null) {
                    result.success(null)
                } else {
                    background(thumbExecutor, result) { videoThumbnail(id, uri, width, modified) }
                }
            }
            "movieHash" -> {
                val url = call.argument<String>("url")
                if (url == null) result.success(null) else background(hashExecutor, result) { movieHash(url) }
            }
            "secureRead" -> result.success(runCatching { secureRead(call.argument<String>("key") ?: "") }.getOrNull())
            "secureWrite" -> result.success(
                runCatching { secureWrite(call.argument<String>("key") ?: "", call.argument<String>("value") ?: "") }.isSuccess,
            )
            "secureDelete" -> result.success(
                runCatching { getSharedPreferences("secure", MODE_PRIVATE).edit().remove(call.argument<String>("key") ?: "").apply() }.isSuccess,
            )
            "mediaSession" -> result.success(updateMediaSession(call))
            "setPip" -> {
                pipAuto = call.argument<Boolean>("auto") ?: false
                pipPlaying = call.argument<Boolean>("playing") ?: false
                pipWidth = call.argument<Number>("width")?.toInt()?.takeIf { it > 0 } ?: 16
                pipHeight = call.argument<Number>("height")?.toInt()?.takeIf { it > 0 } ?: 9
                if (pipSupported()) runCatching { setPictureInPictureParams(pipParams()) }
                result.success(pipSupported())
            }
            "enterPip" -> result.success(
                pipSupported() && runCatching { enterPictureInPictureMode(pipParams()) }.getOrDefault(false),
            )
            "appDirs" -> result.success(
                mapOf("files" to filesDir.absolutePath, "cache" to cacheDir.absolutePath),
            )
            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------- secure storage

    /** AES-256-GCM key kept inside the Android Keystore; it never leaves it. */
    private fun secureKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry("flexplayer.secrets", null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder("flexplayer.secrets", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    /** Encrypts [value] and keeps "iv:ciphertext" in private app storage. */
    private fun secureWrite(key: String, value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secureKey())
        val sealed = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val stored = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(sealed, Base64.NO_WRAP)
        check(getSharedPreferences("secure", MODE_PRIVATE).edit().putString(key, stored).commit()) { "Could not save" }
    }

    private fun secureRead(key: String): String? {
        val stored = getSharedPreferences("secure", MODE_PRIVATE).getString(key, null) ?: return null
        val (iv, sealed) = stored.split(":").let { Base64.decode(it[0], Base64.NO_WRAP) to Base64.decode(it[1], Base64.NO_WRAP) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secureKey(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(sealed), Charsets.UTF_8)
    }

    // ------------------------------------------------------- media session

    /** Starts, updates or stops [PlaybackService] from the Dart player state. */
    private fun updateMediaSession(call: MethodCall): Boolean {
        val active = call.argument<Boolean>("active") ?: false
        if (!active) {
            // The service may have been asked to start but not be running yet
            // (open then Back at once): stop it anyway, or its queued update
            // would leave a "Playing" notification with nothing behind it.
            if (PlaybackService.running || serviceRequested) {
                serviceRequested = false
                runCatching { startService(Intent(this, PlaybackService::class.java).setAction(PlaybackService.ACTION_STOP)) }
            }
            return true
        }
        serviceRequested = true
        val intent = Intent(this, PlaybackService::class.java)
            .setAction(PlaybackService.ACTION_UPDATE)
            .putExtra("title", call.argument<String>("title") ?: "FlexPlayer")
            .putExtra("playing", call.argument<Boolean>("playing") ?: false)
            .putExtra("position", call.argument<Number>("position")?.toLong() ?: 0L)
            .putExtra("duration", call.argument<Number>("duration")?.toLong() ?: 0L)
            .putExtra("rate", call.argument<Number>("rate")?.toFloat() ?: 1f)
            .putExtra("hasNext", call.argument<Boolean>("hasNext") ?: false)
            .putExtra("hasPrevious", call.argument<Boolean>("hasPrevious") ?: false)
        // Starting a foreground service is only allowed while the app is in
        // front (Android 12+); later updates go to the running service.
        return runCatching {
            if (!PlaybackService.running && Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
        }.isSuccess
    }

    // ---------------------------------------------------- picture-in-picture

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= 26 && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipParams(): PictureInPictureParams {
        // Android accepts ratios between 1:2.39 and 2.39:1.
        val ratio = (pipWidth.toDouble() / pipHeight).coerceIn(1 / 2.39 + 0.001, 2.39 - 0.001)
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational((ratio * 10000).toInt(), 10000))
            .setActions(
                listOf(
                    pipAction(android.R.drawable.ic_media_previous, "Back 10 seconds", "back10"),
                    if (pipPlaying) {
                        pipAction(android.R.drawable.ic_media_pause, "Pause", "pause")
                    } else {
                        pipAction(android.R.drawable.ic_media_play, "Play", "play")
                    },
                    pipAction(android.R.drawable.ic_media_next, "Forward 10 seconds", "forward10"),
                ),
            )
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setAutoEnterEnabled(pipAuto && pipPlaying)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun pipAction(icon: Int, label: String, command: String): RemoteAction =
        RemoteAction(Icon.createWithResource(this, icon), label, label, PlaybackService.commandIntent(this, command))

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 8-11 have no auto-enter: shrink to PiP here when Home is pressed.
        if (Build.VERSION.SDK_INT in 26..30 && pipAuto && pipPlaying && pipSupported()) {
            runCatching { enterPictureInPictureMode(pipParams()) }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pipChanged", isInPictureInPictureMode)
    }

    /** Runs [work] on [executor] and answers on the main thread. */
    private fun <T> background(executor: ExecutorService, result: MethodChannel.Result, work: () -> T) {
        try {
            executor.execute {
                val outcome = runCatching { work() }
                mainHandler.post {
                    val error = outcome.exceptionOrNull()
                    if (error == null) {
                        result.success(outcome.getOrNull())
                    } else {
                        result.error("failed", error.message ?: error.javaClass.simpleName, null)
                    }
                }
            }
        } catch (e: Exception) {
            result.error("unavailable", e.message, null)
        }
    }

    // ------------------------------------------------------------ permissions

    private fun mainMediaPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) READ_MEDIA_VIDEO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    /** "granted", "partial" (Android 14+ "selected videos only") or "denied". */
    private fun mediaPermissionStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return "granted"
        if (checkSelfPermission(mainMediaPermission()) == PackageManager.PERMISSION_GRANTED) return "granted"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            checkSelfPermission(READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED
        ) {
            return "partial"
        }
        return "denied"
    }

    private fun requestMediaPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || mediaPermissionStatus() == "granted") {
            result.success(mediaPermissionStatus())
            return
        }
        if (permissionResult != null) {
            result.error("busy", "A permission request is already open", null)
            return
        }
        val permissions = when {
            // Music is a separate permission from Android 13; asked together.
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
                arrayOf(READ_MEDIA_VIDEO, READ_MEDIA_VISUAL_USER_SELECTED, READ_MEDIA_AUDIO)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(READ_MEDIA_VIDEO, READ_MEDIA_AUDIO)
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        permissionResult = result
        try {
            requestPermissions(permissions, REQUEST_PERMISSION)
        } catch (e: Exception) {
            permissionResult = null
            result.error("request_failed", e.message, null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_AUDIO) {
            audioPermissionResult?.success(audioPermitted())
            audioPermissionResult = null
            return
        }
        if (requestCode == REQUEST_WRITE) {
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) deleteQueued()
            else finishDelete(null)
            return
        }
        if (requestCode != REQUEST_PERMISSION) return
        val result = permissionResult ?: return
        permissionResult = null
        result.success(mediaPermissionStatus())
    }

    // ---------------------------------------------------------------- library

    /**
     * Every video MediaStore knows about, on internal storage and SD cards,
     * newest first. Each entry carries its folder (bucket) so Dart can group
     * them. "path" is set when the file can be read directly; playing a path
     * avoids opening a file descriptor per playlist entry.
     */
    private fun audioPermitted(): Boolean = when {
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M -> true
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
            checkSelfPermission(READ_MEDIA_AUDIO) == PackageManager.PERMISSION_GRANTED
        else -> checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
    }

    /** Videos, or with [audio] the music and other audio files, from MediaStore. */
    private fun scanMedia(audio: Boolean): List<Map<String, Any?>> {
        val collection = when {
            audio && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            audio -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            else -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }
        val columns = mutableListOf(
            "_id", "_display_name", "duration", "_size", "date_modified", "date_added",
            "bucket_id", "bucket_display_name", "_data",
        )
        if (!audio) columns.addAll(listOf("width", "height"))
        if (audio && Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Audio rows have no bucket columns before Android 10; the folder comes from the path.
            columns.removeAll(listOf("bucket_id", "bucket_display_name"))
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) columns.add("relative_path")

        val out = ArrayList<Map<String, Any?>>()
        // Direct file access is checked once per folder: it depends on the
        // Android version and the permission, not on the individual file.
        val readableFolders = HashMap<String, Boolean>()
        contentResolver.query(collection, columns.toTypedArray(), null, null, "date_modified DESC")?.use { c ->
            val idCol = c.getColumnIndexOrThrow("_id")
            val nameCol = c.getColumnIndex("_display_name")
            val durationCol = c.getColumnIndex("duration")
            val sizeCol = c.getColumnIndex("_size")
            val modifiedCol = c.getColumnIndex("date_modified")
            val addedCol = c.getColumnIndex("date_added")
            val widthCol = c.getColumnIndex("width")
            val heightCol = c.getColumnIndex("height")
            val bucketIdCol = c.getColumnIndex("bucket_id")
            val bucketNameCol = c.getColumnIndex("bucket_display_name")
            val dataCol = c.getColumnIndex("_data")
            val relativeCol = c.getColumnIndex("relative_path")

            fun text(col: Int): String? = if (col >= 0 && !c.isNull(col)) c.getString(col) else null
            fun number(col: Int): Long = if (col >= 0 && !c.isNull(col)) c.getLong(col) else 0L

            while (c.moveToNext()) {
                val id = c.getLong(idCol)
                val data = text(dataCol)
                val name = text(nameCol) ?: data?.substringAfterLast('/') ?: "video-$id"
                val folder = when {
                    data != null && data.contains('/') -> data.substringBeforeLast('/')
                    else -> text(relativeCol)?.trimEnd('/') ?: ""
                }
                var path: String? = null
                if (data != null && data.startsWith("/")) {
                    val readable = readableFolders.getOrPut(folder) {
                        try {
                            File(data).canRead()
                        } catch (e: Exception) {
                            false
                        }
                    }
                    if (readable) path = data
                }
                out.add(
                    hashMapOf(
                        "id" to id,
                        "uri" to ContentUris.withAppendedId(collection, id).toString(),
                        "path" to path,
                        "name" to name,
                        "folder" to folder,
                        "bucketId" to (text(bucketIdCol) ?: folder),
                        "bucket" to text(bucketNameCol),
                        "duration" to number(durationCol),
                        "size" to number(sizeCol),
                        "modified" to number(modifiedCol),
                        "added" to number(addedCol),
                        "width" to number(widthCol),
                        "height" to number(heightCol),
                        "audio" to audio,
                    ),
                )
            }
        }
        return out
    }

    /** A JPEG thumbnail, cached on disk per video and modification time. */
    private fun videoThumbnail(id: Long, uriString: String, width: Int, modified: Long): ByteArray? {
        val dir = File(cacheDir, "thumbs").apply { mkdirs() }
        // Audio and video rows can share an id, so the kind is part of the name.
        val kind = if (uriString.contains("/audio/")) "a" else "v"
        val cached = File(dir, "${kind}${id}_${modified}_$width.jpg")
        if (cached.isFile && cached.length() > 0) return cached.readBytes()
        val bitmap: Bitmap? = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentResolver.loadThumbnail(Uri.parse(uriString), Size(width, width * 9 / 16), null)
            } else if (kind == "a") {
                null
            } else {
                // Deprecated in API 29, which is why it only runs below that.
                MediaStore.Video.Thumbnails.getThumbnail(
                    contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null,
                )
            }
        } catch (e: Exception) {
            null
        }
        if (bitmap == null) return null
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, stream)
        bitmap.recycle()
        val bytes = stream.toByteArray()
        if (bytes.isEmpty()) return null
        // Written under a temporary name and renamed, so a full disk or a
        // killed process never leaves a truncated JPEG that is served forever.
        val part = File(dir, cached.name + "." + Thread.currentThread().id + ".part")
        try {
            part.writeBytes(bytes)
            if (!part.renameTo(cached)) part.delete()
        } catch (e: Exception) {
            part.delete()
        }
        return bytes
    }

    /**
     * OpenSubtitles "moviehash": the file size plus the 64-bit little-endian
     * words of the first and last 64 KiB, wrapping on overflow.
     */
    private fun movieHash(url: String): Map<String, Any>? {
        val pfd: ParcelFileDescriptor? = when {
            url.startsWith("content://") -> contentResolver.openFileDescriptor(Uri.parse(url), "r")
            url.startsWith("file://") -> Uri.parse(url).path?.let {
                ParcelFileDescriptor.open(File(it), ParcelFileDescriptor.MODE_READ_ONLY)
            }
            url.startsWith("/") -> ParcelFileDescriptor.open(File(url), ParcelFileDescriptor.MODE_READ_ONLY)
            else -> null
        }
        if (pfd == null) return null
        return pfd.use { descriptor ->
            FileInputStream(descriptor.fileDescriptor).use { input -> hashChannel(input.channel) }
        }
    }

    private fun hashChannel(channel: FileChannel): Map<String, Any>? {
        val size = channel.size()
        if (size < HASH_CHUNK) return null
        var hash = size
        val buffer = ByteBuffer.allocate(HASH_CHUNK).order(ByteOrder.LITTLE_ENDIAN)
        for (start in longArrayOf(0L, size - HASH_CHUNK)) {
            buffer.clear()
            var read = 0
            while (read < HASH_CHUNK) {
                val n = channel.read(buffer, start + read)
                if (n < 0) return null
                read += n
            }
            buffer.flip()
            val words = buffer.asLongBuffer()
            while (words.hasRemaining()) hash += words.get()
        }
        return mapOf("hash" to java.lang.Long.toHexString(hash).padStart(16, '0'), "size" to size)
    }

    // ------------------------------------------------------------- deleting

    /**
     * Deletes library files by their MediaStore content URIs and answers with
     * the URIs that are gone. Android 11+ shows its own confirmation for the
     * whole batch; Android 10 asks once for each file another app made;
     * Android 9 and older need the storage write permission.
     */
    private fun deleteMedia(raw: List<String>, result: MethodChannel.Result) {
        if (deleteResult != null) {
            result.error("busy", "A delete is already waiting for confirmation", null)
            return
        }
        val uris = raw.mapNotNull { runCatching { Uri.parse(it) }.getOrNull() }.filter { it.scheme == "content" }
        if (uris.isEmpty()) {
            result.success(emptyList<String>())
            return
        }
        deleteResult = result
        deleteQueue = ArrayDeque(uris)
        deleted.clear()
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> try {
                val request = MediaStore.createDeleteRequest(contentResolver, uris)
                startIntentSenderForResult(request.intentSender, REQUEST_DELETE, null, 0, 0, 0)
            } catch (e: Exception) {
                finishDelete(e)
            }
            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED -> try {
                requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_WRITE)
            } catch (e: Exception) {
                finishDelete(e)
            }
            else -> deleteQueued()
        }
    }

    /** Deletes what is left in the queue, stopping to ask on Android 10 when a file belongs to another app. */
    private fun deleteQueued() {
        while (deleteQueue.isNotEmpty()) {
            val uri = deleteQueue.first()
            try {
                if (contentResolver.delete(uri, null, null) > 0 || !exists(uri)) deleted.add(uri.toString())
                deleteQueue.removeFirst()
            } catch (e: SecurityException) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && e is RecoverableSecurityException) {
                    val asked = runCatching {
                        startIntentSenderForResult(e.userAction.actionIntent.intentSender, REQUEST_DELETE, null, 0, 0, 0)
                    }.isSuccess
                    if (asked) return
                }
                deleteQueue.removeFirst()
            } catch (e: Exception) {
                deleteQueue.removeFirst()
            }
        }
        finishDelete(null)
    }

    private fun exists(uri: Uri): Boolean =
        runCatching { contentResolver.query(uri, arrayOf("_id"), null, null, null)?.use { it.count > 0 } ?: false }
            .getOrDefault(true)

    private fun finishDelete(error: Exception?) {
        val result = deleteResult ?: return
        deleteResult = null
        deleteQueue.clear()
        if (error != null && deleted.isEmpty()) result.error("delete_failed", error.message, null)
        else result.success(ArrayList(deleted))
    }

    // ------------------------------------------------------------ file picker

    private fun openPicker(requestCode: Int, multiple: Boolean, result: MethodChannel.Result) {
        if (pickerResult != null) {
            result.error("busy", "A picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        }
        pickerResult = result
        try {
            startActivityForResult(intent, requestCode)
        } catch (e: Exception) {
            pickerResult = null
            result.error("no_picker", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_DELETE) {
            when {
                deleteResult == null -> Unit
                // Android 11+: the system deleted the whole batch when the person agreed.
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> {
                    if (resultCode == Activity.RESULT_OK) deleted.addAll(deleteQueue.map { it.toString() })
                    finishDelete(null)
                }
                // Android 10: allowed for this file, so try it again; declined skips it.
                resultCode == Activity.RESULT_OK -> deleteQueued()
                else -> {
                    deleteQueue.removeFirstOrNull()
                    deleteQueued()
                }
            }
            return
        }
        if (requestCode != REQUEST_MEDIA && requestCode != REQUEST_SUBTITLE) return
        val result = pickerResult ?: return
        pickerResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null)
            return
        }
        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
        } else {
            data.data?.let { uris.add(it) }
        }
        if (requestCode == REQUEST_MEDIA) {
            result.success(uris.mapNotNull { toPlayable(it) })
        } else {
            val uri = uris.firstOrNull()
            if (uri == null) result.success(null)
            else {
                // Off the UI thread: a file from a cloud provider may have to
                // download first, which would freeze the app here.
                try {
                    hashExecutor.execute {
                        val item = copySubtitle(uri)
                        mainHandler.post {
                            if (item == null) result.error("subtitle_read_failed", "Could not read subtitle", null)
                            else result.success(item)
                        }
                    }
                } catch (e: Exception) {
                    result.error("subtitle_read_failed", "Could not read subtitle", null)
                }
            }
        }
    }

    /** media_kit resolves Android content URIs and manages their file descriptors. */
    private fun toPlayable(uri: Uri): Map<String, String>? = when (uri.scheme) {
        "content" -> mapOf("url" to uri.toString(), "name" to displayName(uri))
        "file" -> uri.path?.let { mapOf("url" to it, "name" to File(it).name) }
        "http", "https", "rtsp", "rtmp", "rtmps", "ftp", "srt" ->
            // Never the whole address as a title: it can carry a password.
            mapOf("url" to uri.toString(), "name" to (uri.lastPathSegment?.takeIf { it.isNotEmpty() } ?: uri.host ?: "Stream"))
        else -> null
    }

    private fun displayName(uri: Uri): String {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (i >= 0) {
                        val name = c.getString(i)
                        if (!name.isNullOrEmpty()) return name
                    }
                }
            }
        } catch (e: Exception) {
            // fall through
        }
        return uri.lastPathSegment ?: "media"
    }

    /**
     * Subtitles are small, so copy them; mpv then detects the text encoding
     * itself. Anything over 20 MB is not a subtitle (a video picked by
     * mistake) and is refused; a failed copy leaves no partial file.
     */
    private fun copySubtitle(uri: Uri): Map<String, String>? {
        var out: File? = null
        return try {
            val name = displayName(uri)
            val dir = File(cacheDir, "subtitles").apply { mkdirs() }
            val safeName = name.replace(Regex("[^A-Za-z0-9._-]"), "_")
            val target = File(dir, java.util.UUID.randomUUID().toString() + "-" + safeName)
            out = target
            val input = contentResolver.openInputStream(uri) ?: throw java.io.IOException("Could not read subtitle")
            val limit = 20L * 1024 * 1024
            input.use { stream ->
                target.outputStream().use { sink ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val n = stream.read(buffer)
                        if (n < 0) break
                        total += n
                        if (total > limit) throw java.io.IOException("Subtitle file too large")
                        sink.write(buffer, 0, n)
                    }
                }
            }
            mapOf("url" to target.absolutePath, "name" to name)
        } catch (e: Exception) {
            out?.delete()
            null
        }
    }

    private fun saveImage(bytes: ByteArray, name: String): String {
        require(Regex("[A-Za-z0-9_-]+\\.png").matches(name)) { "Invalid screenshot filename" }
        require(isPng(bytes)) { "Screenshot data is not a PNG image" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/FlexPlayer")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create the image")
            try {
                val stream = contentResolver.openOutputStream(uri)
                    ?: throw java.io.IOException("Could not open screenshot output")
                stream.use { it.write(bytes) }
                val published = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                check(contentResolver.update(uri, published, null, null) > 0) { "Could not publish screenshot" }
            } catch (e: Exception) {
                runCatching { contentResolver.delete(uri, null, null) }
                throw e
            }
            return "Pictures/FlexPlayer/$name"
        }
        val dir = getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: filesDir
        dir.mkdirs()
        // Never overwrite an earlier capture taken in the same second.
        val stem = name.removeSuffix(".png")
        var file = File(dir, name)
        var n = 2
        while (file.exists()) {
            check(n < 10000) { "No free screenshot name" }
            file = File(dir, "${stem}_$n.png")
            n++
        }
        // Write to a temporary file, then rename, so a failed write leaves nothing behind.
        val partial = File(dir, ".${file.name}.part")
        try {
            partial.writeBytes(bytes)
            if (!partial.renameTo(file)) throw java.io.IOException("Could not save screenshot")
        } catch (e: Exception) {
            partial.delete()
            throw e
        }
        return file.absolutePath
    }

    /// PNG signature followed by an IHDR chunk with a non-zero size.
    private fun isPng(bytes: ByteArray): Boolean {
        val signature = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        if (bytes.size < 33) return false
        for (i in signature.indices) if (bytes[i] != signature[i]) return false
        if (String(bytes, 12, 4, Charsets.US_ASCII) != "IHDR") return false
        fun int32(at: Int) = ((bytes[at].toInt() and 0xFF) shl 24) or ((bytes[at + 1].toInt() and 0xFF) shl 16) or
            ((bytes[at + 2].toInt() and 0xFF) shl 8) or (bytes[at + 3].toInt() and 0xFF)
        return int32(16) > 0 && int32(20) > 0
    }

    companion object {
        private const val CHANNEL = "flexplayer/native"
        private const val REQUEST_MEDIA = 4101
        private const val REQUEST_SUBTITLE = 4102
        private const val REQUEST_PERMISSION = 4103
        private const val HASH_CHUNK = 65536
        private const val READ_MEDIA_VIDEO = "android.permission.READ_MEDIA_VIDEO"
        private const val READ_MEDIA_AUDIO = "android.permission.READ_MEDIA_AUDIO"
        private const val REQUEST_AUDIO = 4107
        private const val REQUEST_DELETE = 4108
        private const val REQUEST_WRITE = 4109
        private const val READ_MEDIA_VISUAL_USER_SELECTED = "android.permission.READ_MEDIA_VISUAL_USER_SELECTED"
    }
}
