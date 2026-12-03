package com.example.shade

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal class ChatMedia(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())
    private var recorder: MediaRecorder? = null
    private var recordingFile: ParcelFileDescriptor? = null
    private var player: MediaPlayer? = null
    private var playerId: String? = null
    private var locationCancel: CancellationSignal? = null
    private var locationReply: MethodChannel.Result? = null

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.shade.app/chat_media").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "voice.start" -> { startRecording(); result.success(null) }
                    "voice.finish" -> result.success(finishRecording())
                    "voice.cancel" -> { discardRecording(); result.success(null) }
                    "voice.play" -> {
                        val id = requireNotNull(call.argument<String>("id"))
                        val bytes = call.argument<ByteArray>("bytes")
                        if (playerId == id && prepared) {
                            val current = checkNotNull(player)
                            if (current.isPlaying) current.pause() else current.start()
                            result.success(progress(id))
                        } else {
                            play(id, requireNotNull(bytes), result)
                        }
                    }
                    "voice.status" -> result.success(progress(requireNotNull(call.argument<String>("id"))))
                    "voice.seek" -> {
                        val id = call.argument<String>("id")
                        if (playerId == id && prepared) player?.let {
                            it.seekTo((call.argument<Int>("ms") ?: 0).coerceIn(0, it.duration))
                        }
                        result.success(null)
                    }
                    "voice.release" -> {
                        if (playerId == call.argument<String>("id")) releasePlayer()
                        result.success(null)
                    }
                    "location.get" -> locate(result)
                    "location.open" -> {
                        val lat = requireNotNull(call.argument<Double>("lat"))
                        val lon = requireNotNull(call.argument<Double>("lon"))
                        require(lat in -90.0..90.0 && lon in -180.0..180.0)
                        val coordinates = "$lat,$lon"
                        try {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("geo:$coordinates?q=$coordinates")))
                        } catch (_: android.content.ActivityNotFoundException) {
                            context.startActivity(Intent(Intent.ACTION_VIEW,
                                Uri.parse("https://www.google.com/maps/search/?api=1&query=$coordinates")))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("CHAT_MEDIA", "Не удалось выполнить действие с вложением", null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun startRecording() {
        discardRecording()
        releasePlayer()
        val path = File.createTempFile("shade-voice-", ".tmp", context.cacheDir)
        try {
            val fd = ParcelFileDescriptor.open(path, ParcelFileDescriptor.MODE_READ_WRITE)
            recordingFile = fd
            // The recording lives only in the open descriptor, even if the app dies.
            check(path.delete())
            val active = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
            recorder = active
            active.setAudioSource(MediaRecorder.AudioSource.MIC)
            active.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            active.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            active.setAudioChannels(1)
            active.setAudioSamplingRate(24000)
            active.setAudioEncodingBitRate(32000)
            active.setOutputFile(fd.fileDescriptor)
            active.prepare()
            active.start()
        } catch (error: Exception) {
            discardRecording()
            throw error
        } finally {
            path.delete()
        }
    }

    private fun finishRecording(): ByteArray {
        try {
            checkNotNull(recorder).stop()
            val fd = checkNotNull(recordingFile).fileDescriptor
            android.system.Os.lseek(fd, 0, android.system.OsConstants.SEEK_SET)
            val length = checkNotNull(recordingFile).statSize
            require(length in 128L..(2L * 1024 * 1024))
            val bytes = ByteArray(length.toInt())
            java.io.DataInputStream(
                ParcelFileDescriptor.AutoCloseInputStream(ParcelFileDescriptor.dup(fd))
            ).use { it.readFully(bytes) }
            return bytes
        } finally {
            discardRecording()
        }
    }

    private fun discardRecording() {
        recorder?.release()
        recorder = null
        recordingFile?.close()
        recordingFile = null
    }

    private fun play(id: String, bytes: ByteArray, result: MethodChannel.Result) {
        require(bytes.size in 128..(2 * 1024 * 1024))
        releasePlayer()
        val active = MediaPlayer()
        player = active
        playerId = id
        try {
            active.setAudioAttributes(android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH).build())
            active.setDataSource(object : MediaDataSource() {
                override fun getSize() = bytes.size.toLong()
                override fun close() {}
                override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                    if (position < 0 || position >= bytes.size) return -1
                    val start = position.toInt()
                    val count = minOf(size, bytes.size - start)
                    bytes.copyInto(buffer, offset, start, start + count)
                    return count
                }
            })
            // Prepare off the platform thread. The UI polls only the active clip.
            active.setOnPreparedListener {
                if (player !== active) return@setOnPreparedListener
                try { it.start(); prepared = true } catch (_: IllegalStateException) { releasePlayer() }
            }
            active.setOnErrorListener { _, _, _ ->
                if (player === active) releasePlayer()
                true
            }
            active.prepareAsync()
            result.success(mapOf("loading" to true))
        } catch (error: Exception) {
            releasePlayer()
            throw error
        }
    }

    private fun progress(id: String): Map<String, Any> {
        val active = player
        if (active == null || playerId != id) return emptyMap()
        if (!prepared) return mapOf("loading" to true)
        return mapOf("playing" to active.isPlaying, "position" to active.currentPosition, "duration" to active.duration)
    }

    private var prepared = false

    private fun releasePlayer() {
        player?.release()
        player = null
        playerId = null
        prepared = false
    }

    @SuppressLint("MissingPermission")
    private fun locate(result: MethodChannel.Result) {
        check(locationReply == null)
        val manager = context.getSystemService(LocationManager::class.java)
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val providers = listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER).filter {
            (fine || it != LocationManager.GPS_PROVIDER) && manager.isProviderEnabled(it)
        }
        check(providers.isNotEmpty())
        val signal = CancellationSignal()
        locationCancel = signal
        locationReply = result
        var waiting = providers.size
        for (provider in providers) {
            try {
                LocationManagerCompat.getCurrentLocation(manager, provider, signal, ContextCompat.getMainExecutor(context)) { location ->
                    if (locationCancel !== signal) return@getCurrentLocation
                    waiting--
                    if (location != null) finishLocation(mapOf("lat" to location.latitude, "lon" to location.longitude))
                    else if (waiting == 0) finishLocation(null)
                }
            } catch (_: Exception) { waiting-- }
        }
        if (waiting == 0) finishLocation(null)
        main.postDelayed({ if (locationCancel === signal) finishLocation(null) }, 15000)
    }

    private fun finishLocation(point: Map<String, Double>?) {
        val reply = locationReply
        locationReply = null
        val signal = locationCancel
        locationCancel = null
        signal?.cancel()
        if (point == null) reply?.error("LOCATION_UNAVAILABLE", "Не удалось определить местоположение", null)
        else reply?.success(point)
    }

    fun reset() {
        discardRecording()
        releasePlayer()
        finishLocation(null)
    }
}
