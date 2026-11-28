plugins {
    alias(libs.plugins.android.library) apply false
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.jvm) apply false
    alias(libs.plugins.kotlin.android) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.kotlin.serialization) apply false
}

// Core motion uses Rust on host tests as well as on devices. No JVM fallback.
subprojects {
    tasks.withType<Test>().configureEach {
        dependsOn(":relo-core:motionHost")
        systemProperty("relo.motion.library", rootProject.file("../artifacts/motion/host/release/" + System.mapLibraryName("relo_motion")).absolutePath)
    }
}
allprojects {
    group = "com.relo-ui"
    version = providers.gradleProperty("reloReleaseVersion").orElse("0.1.0-dev").get()
}


val repositoryRoot = rootProject.layout.projectDirectory.dir("..")
val licenseFiles = listOf("LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md")
    .map { repositoryRoot.file(it) }

subprojects {
    pluginManager.withPlugin("maven-publish") {
        val referenceJar = tasks.register<Jar>("referenceJar") {
            archiveClassifier.set("javadoc")
            from(repositoryRoot.file("website/docs/reference/host/android.mdx"))
            from(repositoryRoot.file("docs/development/android.md")) {
                rename { "android-development.md" }
            }
        }
        extensions.configure<PublishingExtension> {
            publications.withType<MavenPublication>().configureEach {
                artifact(referenceJar)
                pom {
                    name.set("Relo UI " + project.name)
                    description.set("Server-driven native UI for Android")
                    url.set("https://relo-ui.com")
                    licenses {
                        license {
                            name.set("Apache License, Version 2.0")
                            url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                            distribution.set("repo")
                        }
                    }
                    developers {
                        developer {
                            id.set("swarthout")
                            name.set("Scott Swarthout")
                        }
                    }
                    scm {
                        url.set("https://github.com/swarthout/relo-ui")
                        connection.set("scm:git:https://github.com/swarthout/relo-ui.git")
                        developerConnection.set("scm:git:ssh://git@github.com/swarthout/relo-ui.git")
                    }
                }
            }
        }
        tasks.withType<Jar>().configureEach {
            from(licenseFiles) { into("META-INF/${project.name}") }
        }
        pluginManager.withPlugin("com.android.library") {
            val stageLicenses by tasks.registering(Sync::class) {
                from(licenseFiles)
                into(layout.buildDirectory.dir("relo-licenses/licenses/${project.name}"))
            }
            extensions.configure<com.android.build.api.dsl.LibraryExtension> {
                sourceSets.getByName("main").assets.srcDir(layout.buildDirectory.dir("relo-licenses"))
            }
            tasks.named("preBuild") { dependsOn(stageLicenses) }
        }
    }
}
