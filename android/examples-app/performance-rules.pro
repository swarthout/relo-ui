# The external instrumentation APK calls these APIs. Retain their names and
# signatures while still allowing R8 to optimize the implementation.
-keep,allowoptimization class com.relo_ui.** { public protected *; }
