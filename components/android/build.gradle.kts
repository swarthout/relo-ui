plugins {
    `maven-publish`
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.serialization)
}
android {
    namespace = "com.relo_ui.components"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
dependencies {
    api(project(":relo-ui"))
    testImplementation(libs.junit)
}

android { publishing { singleVariant("release") { withSourcesJar() } } }

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                from(components["release"])
                artifactId = "relo-ui-components"
                pom { name.set("ReloUI Components"); description.set("Embeddable server-driven native UI for Android"); url.set("https://relo-ui.com") }
            }
        }
        repositories { maven { name = "Local"; url = uri(rootProject.layout.projectDirectory.dir("../artifacts/maven")) } }
    }
}
