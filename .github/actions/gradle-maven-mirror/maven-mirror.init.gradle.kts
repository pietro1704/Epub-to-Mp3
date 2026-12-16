// CI-only Gradle init script: ask Google's official Maven Central mirror first, then
// fall through to the repositories each build already declares (Google, Maven Central,
// Gradle Plugin Portal). repo.maven.apache.org answers 429 on hosted runners, and
// Gradle does not move to the next repository after a 429, so the throttled host must
// not be the first one asked. HTTPS only; checksum and verification settings untouched.
// Covers settings pluginManagement, project buildscript classpaths and dependencies,
// in every build including the Flutter plugin loader's included build.
val mirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2/"

fun RepositoryHandler.mirrorFirst() {
    if (any { it is MavenArtifactRepository && it.name == "CiMavenCentralMirror" }) return
    val mirror = maven {
        name = "CiMavenCentralMirror"
        setUrl(mirrorUrl)
    }
    remove(mirror)
    addFirst(mirror)
}

gradle.settingsEvaluated {
    pluginManagement.repositories.mirrorFirst()
}

gradle.allprojects {
    buildscript.repositories.mirrorFirst()
    repositories.mirrorFirst()
}
