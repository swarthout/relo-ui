plugins { kotlin("jvm") version "2.2.21";application }
kotlin {jvmToolchain(17);compilerOptions {jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)}}
java {sourceCompatibility=JavaVersion.VERSION_11;targetCompatibility=JavaVersion.VERSION_11}
layout.buildDirectory.set(file(System.getenv("RELO_ROOT")+"/artifacts/rust/kotlin-consumer/build"))
dependencies {implementation("com.relo_ui:relo-core:0.1.0-dev")}
application {mainClass.set("MainKt")}
