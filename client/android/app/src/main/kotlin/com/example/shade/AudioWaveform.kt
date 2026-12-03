package com.example.shade

import android.annotation.TargetApi
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.SystemClock
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

internal class VoiceDataSource(private val bytes: ByteArray) : MediaDataSource() {
    override fun getSize() = bytes.size.toLong()

    override fun close() {}

    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position < 0 || position >= bytes.size) return -1
        val start = position.toInt()
        val count = minOf(size, bytes.size - start)
        bytes.copyInto(buffer, offset, start, start + count)
        return count
    }
}

@TargetApi(23)
internal object AudioWaveform {
    private const val BINS = 36
    private const val MAX_DURATION_US = 120_000_000L
    private const val WINDOW_US = 5_000L
    private const val DECODE_TIMEOUT_MS = 5_000L
    private const val BUFFER_TIMEOUT_US = 5_000L

    fun decode(bytes: ByteArray, cancelled: () -> Boolean): Map<String, Any>? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(VoiceDataSource(bytes))
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            val format = extractor.getTrackFormat(track)
            if (format.containsKey(MediaFormat.KEY_DURATION) &&
                format.getLong(MediaFormat.KEY_DURATION) > MAX_DURATION_US) return null
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
            extractor.selectTrack(track)
            val decoder = MediaCodec.createDecoderByType(mime)
            try {
                decoder.configure(format, null, null, 0)
                decoder.start()
                return readSamples(extractor, decoder, cancelled)
            } finally {
                decoder.release()
            }
        } finally {
            extractor.release()
        }
    }

    private fun readSamples(
        extractor: MediaExtractor,
        decoder: MediaCodec,
        cancelled: () -> Boolean
    ): Map<String, Any>? {
        val windows = FloatArray((MAX_DURATION_US / WINDOW_US).toInt())
        val info = MediaCodec.BufferInfo()
        val deadline = SystemClock.elapsedRealtime() + DECODE_TIMEOUT_MS
        var sampleRate = 0
        var channels = 0
        var encoding = AudioFormat.ENCODING_PCM_16BIT
        var durationUs = 0L
        var inputEnded = false
        while (!cancelled() && SystemClock.elapsedRealtime() < deadline) {
            if (!inputEnded) {
                val index = decoder.dequeueInputBuffer(BUFFER_TIMEOUT_US)
                if (index >= 0) {
                    val input = decoder.getInputBuffer(index) ?: return null
                    input.clear()
                    val count = extractor.readSampleData(input, 0)
                    if (count < 0) {
                        decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputEnded = true
                    } else {
                        decoder.queueInputBuffer(index, 0, count, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }

            val index = decoder.dequeueOutputBuffer(info, BUFFER_TIMEOUT_US)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val output = decoder.outputFormat
                sampleRate = output.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                channels = output.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                if (output.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                    encoding = output.getInteger(MediaFormat.KEY_PCM_ENCODING)
                }
                if (sampleRate <= 0 || channels <= 0 || channels > 32 ||
                    encoding != AudioFormat.ENCODING_PCM_16BIT &&
                    encoding != AudioFormat.ENCODING_PCM_FLOAT) return null
            }
            if (index < 0) continue
            try {
                if (info.size > 0 && sampleRate > 0 && channels > 0 &&
                    info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    val pcm = decoder.getOutputBuffer(index) ?: return null
                    pcm.limit(info.offset + info.size).position(info.offset)
                    pcm.order(ByteOrder.nativeOrder())
                    val startUs = max(0, info.presentationTimeUs)
                    val frames = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) {
                        val samples = pcm.asFloatBuffer()
                        accumulate(windows, startUs, sampleRate, channels, samples.remaining()) {
                            abs(samples.get())
                        }
                    } else {
                        val samples = pcm.asShortBuffer()
                        accumulate(windows, startUs, sampleRate, channels, samples.remaining()) {
                            abs(samples.get().toFloat()) / 32768
                        }
                    }
                    durationUs = max(durationUs, startUs + frames * 1_000_000L / sampleRate)
                    if (durationUs > MAX_DURATION_US) return null
                }
            } finally {
                decoder.releaseOutputBuffer(index, false)
            }
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                if (durationUs <= 0) return null
                return envelope(windows, durationUs)
            }
        }
        return null
    }

    private inline fun accumulate(
        windows: FloatArray,
        startUs: Long,
        sampleRate: Int,
        channels: Int,
        sampleCount: Int,
        readSample: () -> Float
    ): Int {
        val frames = sampleCount / channels
        for (frame in 0 until frames) {
            val window = (startUs + frame * 1_000_000L / sampleRate) / WINDOW_US
            if (window >= windows.size) break
            var peak = windows[window.toInt()]
            repeat(channels) {
                val sample = readSample()
                if (sample.isFinite()) peak = max(peak, sample)
            }
            windows[window.toInt()] = peak
        }
        return frames
    }

    private fun envelope(windows: FloatArray, durationUs: Long): Map<String, Any> {
        val peaks = FloatArray(BINS)
        val windowCount = min(windows.size, ((durationUs + WINDOW_US - 1) / WINDOW_US).toInt())
        for (window in 0 until windowCount) {
            val bin = min(BINS - 1, (window * WINDOW_US * BINS / durationUs).toInt())
            peaks[bin] = max(peaks[bin], windows[window])
        }
        val peak = peaks.maxOrNull() ?: 0f
        return mapOf(
            "samples" to peaks.map { if (peak > 0) (it / peak).toDouble() else 0.0 },
            "duration" to (durationUs / 1_000).toInt()
        )
    }
}
