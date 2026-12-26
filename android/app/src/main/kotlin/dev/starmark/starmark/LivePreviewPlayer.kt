package dev.starmark.starmark

import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.Executor

/** One preview decoder for the active editor. Sessions isolate late opens and
 * controls from a previous photo. Only app-private Motion Photo ranges qualify. */
internal class LivePreviewPlayer(
    private val textures: TextureRegistry,
    private val executor: Executor,
    private val privateFile: (String) -> File,
) {
    private val main = Handler(Looper.getMainLooper())
    private var active: Session? = null

    private class Session(val id: Long, var opening: MethodChannel.Result?) {
        var texture: TextureRegistry.SurfaceTextureEntry? = null
        var player: MediaPlayer? = null
        var prepared = false
        var playing = true
        var muted = true
    }

    private data class Clip(
        val file: File, val range: ByteRange, val width: Int, val height: Int, val hasAudio: Boolean,
    )

    fun handle(method: String, args: Map<*, *>, result: MethodChannel.Result) {
        val id = (args["session"] as? Number)?.toLong() ?: return result.success(null)
        if (method == "motion.open") {
            val path = args["path"] as? String ?: return result.success(null)
            dispose()
            val session = Session(id, result)
            active = session
            executor.execute {
                val clip = runCatching { inspect(privateFile(path)) }.getOrNull()
                main.post {
                    if (active === session) {
                        if (clip == null) dispose()
                        else runCatching { prepare(session, clip) }.onFailure { dispose() }
                    }
                }
            }
            return
        }
        val session = active?.takeIf { it.id == id } ?: return result.success(null)
        val position = runCatching {
            when (method) {
                "motion.close" -> dispose()
                "motion.control" -> {
                    session.playing = args["playing"] == true
                    session.muted = args["muted"] != false
                    update(session)
                }
            }
            if (session.prepared) session.player?.currentPosition else null
        }.onFailure { dispose() }.getOrNull()
        result.success(position)
    }

    private fun inspect(file: File): Clip {
        val range = requireNotNull(PhotoContainers.inspect(file).motion).range
        return MediaMetadataRetriever().use { retriever ->
            file.inputStream().use { retriever.setDataSource(it.fd, range.offset, range.length) }
            val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)!!.toInt()
            val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)!!.toInt()
            require(w > 0 && h > 0)
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()
            val swap = rotation == 90 || rotation == 270
            val audio = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            Clip(file, range, if (swap) h else w, if (swap) w else h, audio)
        }
    }

    private fun prepare(session: Session, clip: Clip) {
        val texture = textures.createSurfaceTexture()
        session.texture = texture
        // MediaPlayer applies rotation on the SurfaceTexture transform. Its
        // displayed aspect ratio is taken from the original track metadata.
        texture.surfaceTexture().setDefaultBufferSize(clip.width, clip.height)
        val player = MediaPlayer()
        session.player = player
        val surface = Surface(texture.surfaceTexture())
        try {
            player.setSurface(surface)
        } finally {
            surface.release()
        }
        clip.file.inputStream().use {
            player.setDataSource(it.fd, clip.range.offset, clip.range.length)
        }
        player.setOnErrorListener { _, _, _ ->
            if (active === session) dispose()
            true
        }
        player.setOnPreparedListener {
            if (active === session) {
                session.prepared = true
                runCatching {
                    it.isLooping = true
                    update(session)
                }.onFailure { dispose() }
            }
        }
        // Do not replace the cover with a blank texture during codec startup.
        player.setOnInfoListener { source, what, _ ->
            if (what == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START && active === session) {
                session.opening?.success(mapOf(
                    "texture" to texture.id(), "width" to clip.width, "height" to clip.height,
                    "audio" to clip.hasAudio, "duration" to source.duration.coerceAtLeast(1),
                    "position" to source.currentPosition,
                ))
                session.opening = null
            }
            false
        }
        player.prepareAsync()
    }

    private fun update(session: Session) {
        if (!session.prepared) return
        val player = session.player ?: return
        val volume = if (session.muted) 0f else 1f
        player.setVolume(volume, volume)
        if (session.playing) {
            if (!player.isPlaying) player.start()
        } else if (player.isPlaying) player.pause()
    }

    fun pause() {
        val session = active ?: return
        session.playing = false
        runCatching { update(session) }.onFailure { dispose() }
    }

    fun dispose() {
        val session = active ?: return
        active = null
        session.opening?.success(null)
        session.opening = null
        session.prepared = false
        session.player?.release()
        session.texture?.release()
    }
}
