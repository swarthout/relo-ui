# The external instrumentation APK calls these APIs. Retain their names and
# signatures while still allowing R8 to optimize the implementation.
-keep,allowoptimization class com.relo_ui.** { public protected *; }
# AndroidX instrumentation shares the host's Kotlin runtime. Its entry points
# must survive even when only the external test APK calls them.
-keep,allowoptimization class kotlin.** { public protected *; }
