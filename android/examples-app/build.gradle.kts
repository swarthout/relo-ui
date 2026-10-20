plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.serialization)
}
// Measure the optimized host without changing normal release signing or test builds.
val performanceRelease = providers.gradleProperty("reloPerformanceRelease").orNull == "true"
android {
    namespace = "com.relo_ui.examples"
    compileSdk = 36
    testBuildType = if (performanceRelease) "release" else "debug"
    if (performanceRelease) {
        sourceSets.getByName("release") {
            java.srcDir("src/debug/kotlin")
            manifest.srcFile("src/debug/AndroidManifest.xml")
        }
    }
    defaultConfig {
        applicationId = "com.relo_ui.examples"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0-dev"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        if (performanceRelease) testProguardFiles("performance-test-rules.pro")
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_11; targetCompatibility = JavaVersion.VERSION_11 }
    buildTypes { release {
        isMinifyEnabled = true
        proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        if (performanceRelease) {
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles("performance-rules.pro")
        }
    } }
}
kotlin { jvmToolchain(17); compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) } }
dependencies {
    implementation(project(":relo-ui"))
    implementation(project(":relo-ui-components"))
    implementation(libs.fragment)
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.4")
    implementation(libs.coroutines.android)
    androidTestImplementation(libs.recyclerview)
    androidTestImplementation(libs.test.runner)
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:rules:1.6.1")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.6.1")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.3.0")
}
