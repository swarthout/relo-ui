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
