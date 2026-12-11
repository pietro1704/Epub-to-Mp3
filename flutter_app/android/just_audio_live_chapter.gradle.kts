import com.android.build.api.variant.LibraryAndroidComponentsExtension
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.TaskAction
import org.gradle.api.tasks.compile.JavaCompile

// just_audio 0.10.6 does not expose Media3's HTTP read timeout to Dart. Patch
// only the Android compilation inputs and leave the shared Pub cache intact.
abstract class PatchLiveChapterReadTimeout : DefaultTask() {
    @get:InputFile
    abstract val upstreamPlayer: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDirectory: DirectoryProperty

    @TaskAction
    fun patch() {
        var source = upstreamPlayer.get().asFile.readText()
        fun replaceOnce(original: String, replacement: String) {
            val index = source.indexOf(original)
            check(index >= 0 && source.indexOf(original, index + 1) == -1) {
                "The just_audio Android source changed; recheck live chapter timeout support."
            }
            source = source.replaceRange(index, index + original.length, replacement)
        }
        replaceOnce(
            """new ProgressiveMediaSource.Factory(buildDataSourceFactory(mapGet(map, "headers")),""",
            """new ProgressiveMediaSource.Factory(buildDataSourceFactory(mapGet(map, "headers"), Uri.parse((String)map.get("uri"))),""",
        )
        replaceOnce(
            "private DataSource.Factory buildDataSourceFactory(Map<?, ?> headers) {",
            """
            |private DataSource.Factory buildDataSourceFactory(Map<?, ?> headers) {
            |        return buildDataSourceFactory(headers, null);
            |    }
            |
            |    private DataSource.Factory buildDataSourceFactory(Map<?, ?> headers, Uri source) {
            """.trimMargin(),
        )
        replaceOnce(
            "ExoPlayer.Builder builder = new ExoPlayer.Builder(context, renderersFactory);",
            """
            |ExoPlayer.Builder builder = new ExoPlayer.Builder(context, renderersFactory);
            |            // Keep the CPU awake during playback and live buffering when the screen is locked.
            |            builder.setWakeMode(C.WAKE_MODE_LOCAL);
            """.trimMargin(),
        )
        replaceOnce(
            ".setAllowCrossProtocolRedirects(true);",
            """
            |.setAllowCrossProtocolRedirects(true);
            |        if (source != null && "http".equals(source.getScheme())
            |                && "127.0.0.1".equals(source.getHost())
            |                && source.getPath() != null && source.getPath().startsWith("/epubtomp3-live/")) {
            |            // A slow chunk can take minutes between writes. A failed synthesis
            |            // closes the response, so errors do not wait for this timeout.
            |            httpDataSourceFactory.setReadTimeoutMs(600_000);
            |        }
            """.trimMargin(),
        )
        outputDirectory.file("com/ryanheise/just_audio/AudioPlayer.java").get().asFile.apply {
            parentFile.mkdirs()
            writeText(source)
        }
    }
}

project(":just_audio") {
    val original = file("src/main/java/com/ryanheise/just_audio/AudioPlayer.java")
    val patchPlayer = tasks.register<PatchLiveChapterReadTimeout>("patchLiveChapterReadTimeout") {
        upstreamPlayer.set(original)
        outputDirectory.set(layout.buildDirectory.dir("generated/live-chapter"))
    }
    pluginManager.withPlugin("com.android.library") {
        extensions.getByType<LibraryAndroidComponentsExtension>().onVariants { variant ->
            variant.sources.java?.addGeneratedSourceDirectory(
                patchPlayer, PatchLiveChapterReadTimeout::outputDirectory,
            )
        }
    }
    tasks.withType<JavaCompile>().configureEach { exclude { it.file == original } }
}
