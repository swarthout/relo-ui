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
    group = "com.relo_ui"
    version = "0.1.0-dev"
}


subprojects {
    pluginManager.withPlugin("maven-publish") {
        extensions.configure<PublishingExtension> {
            publications.withType<MavenPublication>().configureEach {
                pom.licenses {
                    license {
                        name.set("The Apache License, Version 2.0")
                        url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                        distribution.set("repo")
                    }
                }
            }
        }
        val licenseFiles = listOf(rootProject.file("../LICENSE"), rootProject.file("../NOTICE"))
        tasks.withType<Jar>().configureEach {
            from(licenseFiles) { into("META-INF/${project.name}") }
        }
        pluginManager.withPlugin("com.android.library") {
            val stageLicenses by tasks.registering(Copy::class) {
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
