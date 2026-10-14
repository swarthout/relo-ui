plugins { `maven-publish`; alias(libs.plugins.android.library) }
val jnaAndroid by configurations.creating
val jnaNative=layout.buildDirectory.dir("jna-native")
val extractJna by tasks.registering(Sync::class) {
    from(provider {zipTree(jnaAndroid.singleFile)}) {include("jni/**");eachFile {path=path.removePrefix("jni/")};includeEmptyDirs=false}
    into(jnaNative)
}
android {
    namespace="com.relo_ui.internal.rust.binaries"
    compileSdk=36
    ndkVersion="28.2.13676358"
    defaultConfig {minSdk=24;consumerProguardFiles("consumer-rules.pro")}
    sourceSets.getByName("main").assets.srcDir("../../artifacts/rust/licenses")
    sourceSets.getByName("main").jniLibs.srcDirs("../../artifacts/rust/android/jniLibs",jnaNative)
    compileOptions {sourceCompatibility=JavaVersion.VERSION_11;targetCompatibility=JavaVersion.VERSION_11}
    publishing {singleVariant("release")}
}
dependencies {jnaAndroid("net.java.dev.jna:jna:5.18.1@aar")}
tasks.named("preBuild") {dependsOn(extractJna)}
afterEvaluate {
    publishing {
        publications {create<MavenPublication>("release") {from(components["release"]);artifactId="relo-rust-android"}}
        repositories {maven {name="Local";url=uri(rootProject.layout.projectDirectory.dir("../artifacts/maven"))}}
    }
}
