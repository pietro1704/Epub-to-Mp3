// CI-only Gradle init script: ask Google's official Maven Central mirror first, then
// fall through to the repositories each build already declares (Google, Maven Central,
// Gradle Plugin Portal). repo.maven.apache.org answers 429 on hosted runners, and
// Gradle does not move to the next repository after a 429, so the throttled host must
// not be the first one asked. HTTPS only; checksum and verification settings untouched.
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
// io.flutter exists only in the Flutter repository. The mirror answers 404 for it, Gradle then
// asks Maven Central, and a 429 there ends the resolution before the Flutter repository is
// reached. So the group is excluded from the mirror and from every Maven Central repository in
// each handler the mirror is added to, including ones declared after it.
// androidx lives on Google Maven only. A dynamic version such as androidx.test:runner:1.2+
// asks every repository for maven-metadata.xml, so the repository order cannot protect it:
// Maven Central must never be asked for the group, which is what its 429 hit.
val mirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2/"
val mirrorName = "CiMavenCentralMirror"

fun RepositoryHandler.keepNonCentralGroupsOffMavenCentral() {
    withType<MavenArtifactRepository>().configureEach {
        val host = url.host
        if (name == mirrorName || host == "repo.maven.apache.org" || host == "repo1.maven.org") {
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
