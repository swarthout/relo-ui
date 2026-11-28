plugins { `maven-publish`; alias(libs.plugins.android.library) }
val jnaAndroid by configurations.creating
val jnaNative=layout.buildDirectory.dir("jna-native")
val extractJna by tasks.registering(Sync::class) {
    from(provider {zipTree(jnaAndroid.singleFile)}) {include("jni/**");eachFile {path=path.removePrefix("jni/")};includeEmptyDirs=false}
    into(jnaNative)
}
val motionAndroid by tasks.registering(Exec::class) {
    commandLine("../scripts/motion", "android")
    workingDir(rootProject.projectDir)
}
val rustNative=layout.buildDirectory.dir("rust-native")
val collectRustNative by tasks.registering(Sync::class) {
    dependsOn(motionAndroid)
    from("../../artifacts/rust/android/jniLibs") {include("**/librelo_ffi.so")}
    from("../../artifacts/motion/android/jniLibs") {include("**/librelo_motion.so")}
    into(rustNative)
}
android {
    namespace="com.relo_ui.internal.rust.binaries"
    compileSdk=36
    ndkVersion="28.2.13676358"
    defaultConfig {minSdk=24;consumerProguardFiles("consumer-rules.pro")}
    sourceSets.getByName("main").assets.srcDir("../../artifacts/rust/licenses")
    sourceSets.getByName("main").jniLibs.srcDirs(rustNative,jnaNative)
    compileOptions {sourceCompatibility=JavaVersion.VERSION_11;targetCompatibility=JavaVersion.VERSION_11}
    publishing {singleVariant("release") { withSourcesJar() }}
}
dependencies {jnaAndroid("net.java.dev.jna:jna:5.18.1@aar")}
tasks.named("preBuild") {dependsOn(extractJna,collectRustNative)}
afterEvaluate {
    publishing {
        publications {create<MavenPublication>("release") {from(components["release"]);artifactId="relo-rust-android"}}
        repositories {maven {name="Local";url=uri(rootProject.layout.projectDirectory.dir("../artifacts/maven"))}}
    }
}
