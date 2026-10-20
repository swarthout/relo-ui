# Instrumentation shares the host's dependency classes. R8 cannot see all calls
# from that separate APK, including AndroidX and Kotlin runtime entry points.
# Keep the shared symbols while optimizing method bodies. This host measures
# release execution, not production APK size or dead-code removal.
-keep,allowoptimization class ** { *; }
