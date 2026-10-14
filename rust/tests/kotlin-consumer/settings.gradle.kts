pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }
dependencyResolutionManagement { repositories { maven { url=uri(System.getenv("RELO_ROOT")+"/artifacts/maven") };mavenCentral() } }
rootProject.name="relo-sdk-consumer"
