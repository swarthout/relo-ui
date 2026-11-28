plugins { `maven-publish`; alias(libs.plugins.kotlin.jvm) }
kotlin { jvmToolchain(17); compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11) } }
java { sourceCompatibility=JavaVersion.VERSION_11; targetCompatibility=JavaVersion.VERSION_11; withSourcesJar() }
sourceSets.main { kotlin.srcDir("../../artifacts/rust/bindings/kotlin"); resources.srcDir("../../artifacts/rust/jvm") }
tasks.jar {
    from("../../artifacts/rust/licenses") { into("META-INF/relo-rust/licenses") }
}
dependencies { api("net.java.dev.jna:jna:5.18.1"); implementation(libs.coroutines.core) }
afterEvaluate {
    publishing {
        publications {create<MavenPublication>("release") {from(components["java"]);artifactId="relo-rust"}}
        repositories {maven {name="Local";url=uri(rootProject.layout.projectDirectory.dir("../artifacts/maven"))}}
    }
}

tasks.jar {
    from(rootProject.layout.projectDirectory.dir("../artifacts/rust/licenses")) {
        into("META-INF/relo/licenses")
    }
}

tasks.named<Jar>("sourcesJar") {
    exclude("**/*.dylib", "**/*.so")
}
