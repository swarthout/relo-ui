plugins {
    `maven-publish`
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
}
android {
    namespace = "com.relo_ui.views"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    sourceSets["main"].jniLibs.srcDir(rootProject.file("../artifacts/motion/android/jniLibs"))
    defaultConfig { consumerProguardFiles("consumer-rules.pro") }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}
val motionAndroid by tasks.registering(Exec::class) {
    commandLine("../scripts/motion", "android")
    workingDir(rootProject.projectDir)
}
tasks.named("preBuild") { dependsOn(motionAndroid) }
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
dependencies {
    api(project(":relo-core"))
    api(project(":relo-rust-android"))
    implementation(libs.core)
    implementation(libs.appcompat)
    implementation(libs.recyclerview)
    api(libs.lifecycle.runtime)
    implementation(libs.savedstate)
    implementation(libs.coroutines.android)
}

android { publishing { singleVariant("release") { withSourcesJar() } } }

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                from(components["release"])
                artifactId = "relo-views"
                pom { name.set("ReloUI relo-views"); description.set("Embeddable server-driven native UI for Android"); url.set("https://relo-ui.com") }
            }
        }
        repositories { maven { name = "Local"; url = uri(rootProject.layout.projectDirectory.dir("../artifacts/maven")) } }
    }
}
