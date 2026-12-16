// CI-only Gradle init script: ask Google's official Maven Central mirror first, then the
// repositories each build already declares (Google, Gradle Plugin Portal), with every
// Maven Central repository redirected to the mirror. repo.maven.apache.org answers 429 on
// hosted runners, and Gradle does not move to the next repository after a 429, so no
// declared repository may point at the throttled host. HTTPS only; checksum and verification settings untouched.
//
// Coverage, in every build including the Flutter plugin loader's included build:
// - beforeSettings runs before the settings script, so the mirror is already in place
//   for its pluginManagement and plugins {} resolution and for the settings classpath.
//   The list is still empty here, and an empty list means "implicit Plugin
//   Portal", so the order is set explicitly: mirror, google(), gradlePluginPortal().
//   Google comes before the portal, which redirects Android plugin requests to Maven Central.
// - dependencyResolutionManagement (FAIL_ON_PROJECT_REPOS in flutter_tools/gradle)
//   gets the mirror in settings; project repositories are only touched when the build
//   lets projects declare their own (PREFER_PROJECT).
// - project buildscript classpaths.
//
// An artifact the mirror lacks, or a dynamic version such as androidx.test:runner:1.2+ (which
// asks every repository for maven-metadata.xml), used to reach Maven Central, where a 429 ended
// the resolution before the right repository was asked. So every Maven Central repository is
// redirected to the mirror in each handler, including ones declared after it. io.flutter and
// androidx exist only in the Flutter and Google repositories, so the mirror is not asked either.
val mirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2/"
val mirrorName = "CiMavenCentralMirror"

fun RepositoryHandler.keepNonCentralGroupsOffMavenCentral() {
    withType<MavenArtifactRepository>().configureEach {
        val central = url.host in setOf("repo.maven.apache.org", "repo1.maven.org")
        if (central) setUrl(mirrorUrl)
        if (central || name == mirrorName) {
            content {
                excludeGroup("io.flutter")
                excludeGroupByRegex("androidx(\\..*)?")
            }
        }
    }
}

fun RepositoryHandler.mirrorFirst() {
    if (any { it.name == mirrorName }) return
    keepNonCentralGroupsOffMavenCentral()
    val mirror = maven {
        name = mirrorName
        setUrl(mirrorUrl)
    }
    remove(mirror)
    addFirst(mirror)
}

var projectsDeclareRepositories = true

gradle.beforeSettings {
    buildscript.repositories.mirrorFirst()
    pluginManagement.repositories.apply {
        if (isEmpty()) {
            google()
            gradlePluginPortal()
        }
        mirrorFirst()
    }
}

gradle.settingsEvaluated {
    dependencyResolutionManagement.repositories.mirrorFirst()
    projectsDeclareRepositories =
        dependencyResolutionManagement.repositoriesMode.get() == RepositoriesMode.PREFER_PROJECT
}

gradle.allprojects {
    buildscript.repositories.mirrorFirst()
    if (projectsDeclareRepositories) repositories.mirrorFirst()
}
