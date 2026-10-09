plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}
android {
    val releaseTest=providers.gradleProperty("reloSmokeReleaseTest").map(String::toBoolean).getOrElse(false)
    if(releaseTest) testBuildType="release"
    namespace = "com.relo_ui.smoke"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        applicationId = "com.relo_ui.smoke"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "0.0.0-local"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        testProguardFiles("proguard-test.pro")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures { compose = true }
    buildTypes {
        release {
            if(releaseTest) signingConfig=signingConfigs.getByName("debug")
            if(releaseTest) proguardFiles("proguard-release-test.pro")
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
}
kotlin {
    jvmToolchain(17)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) }
}
dependencies {
    implementation(project(":relo-ui"))
    implementation(project(":relo-compose"))
    implementation(libs.activity.compose)
    implementation(libs.fragment)
    implementation(libs.compose.material3)
    androidTestImplementation(libs.compose.test)
    androidTestImplementation(libs.test.runner)
    debugImplementation(libs.compose.test.manifest)
}
