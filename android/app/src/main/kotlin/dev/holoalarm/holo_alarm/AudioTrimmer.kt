package dev.holoalarm.holo_alarm

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.min

/**
 * Decodes any audio file Android can play (mp3, m4a/aac, ogg, opus, flac, wav...) and
 * writes the first [maxMs] of actual sound as a 16-bit PCM WAV:
 *  - leading silence is skipped (songs often start quiet),
 *  - the end gets a short fade-out so it doesn't click.
 * Returns the length of the written audio in milliseconds.
 */
object AudioTrimmer {
    private const val SILENCE_THRESHOLD = 600 // ~ -35 dBFS on 16-bit samples
    private const val FADE_MS = 60
    private const val TIMEOUT_US = 10_000L

    fun trimToWav(inputPath: String, outputPath: String, maxMs: Int): Int {
        val extractor = MediaExtractor()
        extractor.setDataSource(inputPath)
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: throw IllegalArgumentException("No audio track in this file")
        extractor.selectTrack(track)
        val inFormat = extractor.getTrackFormat(track)

        val codec = MediaCodec.createDecoderByType(inFormat.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(inFormat, null, null, 0)
        codec.start()

        var sampleRate = inFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = inFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        var isFloat = false

        // Interleaved 16-bit samples, after leading silence.
        var out = ShortArray(0)
        var outLen = 0
        var started = false
        var maxSamples = Long.MAX_VALUE

        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var outputDone = false

        try {
            while (!outputDone) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val buf = codec.getInputBuffer(inIdx)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = codec.outputFormat
                        sampleRate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        isFloat = f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    }
                    outIdx >= 0 -> {
                        if (maxSamples == Long.MAX_VALUE) {
                            maxSamples = sampleRate.toLong() * channels * maxMs / 1000
                            out = ShortArray(maxSamples.toInt())
                        }
                        val buf = codec.getOutputBuffer(outIdx)!!
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        val samples = toShorts(buf.slice().order(ByteOrder.nativeOrder()), isFloat)

                        var i = 0
                        if (!started) {
                            while (i < samples.size && abs(samples[i].toInt()) < SILENCE_THRESHOLD) i++
                            i -= i % channels // keep channels aligned
                            if (i < samples.size) started = true
                        }
                        if (started) {
                            val n = min(samples.size - i, out.size - outLen)
                            System.arraycopy(samples, i, out, outLen, n)
                            outLen += n
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if (outLen >= out.size && out.isNotEmpty()) outputDone = true
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        if (outLen == 0) throw IllegalArgumentException("The file is silent or could not be decoded")

        // Fade out the last FADE_MS.
        val fade = min(outLen, sampleRate * channels * FADE_MS / 1000)
        for (k in 0 until fade) {
            val idx = outLen - fade + k
            out[idx] = (out[idx] * (1.0 - k.toDouble() / fade)).toInt().toShort()
        }

        writeWav(File(outputPath), out, outLen, sampleRate, channels)
        return (outLen.toLong() * 1000 / (sampleRate.toLong() * channels)).toInt()
    }

    private fun toShorts(buf: ByteBuffer, isFloat: Boolean): ShortArray =
        if (isFloat) {
            val fb = buf.asFloatBuffer()
            ShortArray(fb.remaining()) { (fb.get().coerceIn(-1f, 1f) * 32767).toInt().toShort() }
        } else {
            val sb = buf.asShortBuffer()
            ShortArray(sb.remaining()).also { sb.get(it) }
        }

    private fun writeWav(file: File, data: ShortArray, len: Int, rate: Int, channels: Int) {
        val dataBytes = len * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + dataBytes); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(channels.toShort())
            putInt(rate); putInt(rate * channels * 2); putShort((channels * 2).toShort()); putShort(16)
            put("data".toByteArray()); putInt(dataBytes)
        }
        val body = ByteBuffer.allocate(dataBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (k in 0 until len) body.putShort(data[k])
        file.parentFile?.mkdirs()
        RandomAccessFile(file, "rw").use {
            it.setLength(0)
            it.write(header.array())
            it.write(body.array())
        }
    }
}
