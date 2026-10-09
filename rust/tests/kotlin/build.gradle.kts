plugins {
    kotlin("jvm") version "2.2.21"
    application
}
val repoRoot = file("../../..")
layout.buildDirectory.set(repoRoot.resolve("artifacts/rust/kotlin/build"))
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
java {
    sourceCompatibility = JavaVersion.VERSION_11
    targetCompatibility = JavaVersion.VERSION_11
}
sourceSets.main {
    kotlin.srcDir(repoRoot.resolve("artifacts/rust/bindings/kotlin"))
}
dependencies {
    implementation("net.java.dev.jna:jna:5.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.10.2")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
}
application { mainClass.set("MainKt") }
tasks.named<JavaExec>("run") {
    args(repoRoot.resolve("fixtures/rust-core/validation.json").absolutePath)
    systemProperty("jna.library.path", repoRoot.resolve("rust/target/debug").absolutePath)
}
