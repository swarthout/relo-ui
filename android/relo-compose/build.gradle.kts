plugins {
    `maven-publish`
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}
android {
    namespace = "com.relo_ui.compose"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures { compose = true }
}
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
dependencies {
    api(project(":relo-views"))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
}

android { publishing { singleVariant("release") { withSourcesJar() } } }

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                from(components["release"])
                artifactId = "relo-compose"
            }
        }
        repositories { maven { name = "Local"; url = uri(rootProject.layout.projectDirectory.dir("../artifacts/maven")) } }
    }
}
