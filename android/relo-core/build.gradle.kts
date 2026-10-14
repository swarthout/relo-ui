plugins {
    `maven-publish`
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
java {
    sourceCompatibility = JavaVersion.VERSION_11
    targetCompatibility = JavaVersion.VERSION_11
}
dependencies {
    api(project(":relo-rust"))
    api(libs.coroutines.core)
    api(libs.serialization.json)
    testImplementation(libs.junit)
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
}
val motionHost by tasks.registering(Exec::class) {
    commandLine("../scripts/motion", "host")
    workingDir(rootProject.projectDir)
}
tasks.test {testLogging { events("passed", "skipped", "failed") } }

java { withSourcesJar() }

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                from(components["java"])
                artifactId = "relo-core"
                pom { name.set("ReloUI relo-core"); description.set("Embeddable server-driven native UI for Android"); url.set("https://relo-ui.com") }
            }
        }
        repositories { maven { name = "Local"; url = uri(rootProject.layout.projectDirectory.dir("../artifacts/maven")) } }
    }
}

val legacyCore=providers.gradleProperty("reloLegacyCore").map(String::toBoolean).getOrElse(false)
kotlin.sourceSets.getByName("main").kotlin.exclude(*(if(legacyCore) arrayOf("**/RustSession.kt","**/RustDocument.kt") else arrayOf("**/LegacySession.kt","**/LegacyDocument.kt","**/Validation.kt")))
if(legacyCore) kotlin.sourceSets.getByName("test").kotlin.exclude("**/RustFacadeTest.kt")
