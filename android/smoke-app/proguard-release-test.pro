# The separate instrumentation APK calls Kotlin Intrinsics methods that app-only
# shrinking can remove; retain this shared test boundary while shrinking the SDK.
-keep class kotlin.jvm.internal.Intrinsics { *; }
-keep class androidx.tracing.** { *; }
-keep class kotlin.** { *; }
-keep class kotlinx.coroutines.** { *; }
