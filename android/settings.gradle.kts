pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "ReloUI-Android"
include(":relo-core", ":relo-views", ":relo-compose", ":relo-ui", ":smoke-app")

include(":examples-app")
