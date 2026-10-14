# JNA reflects interface methods/Structure fields used by generated UniFFI bindings.
-dontwarn java.awt.*
-keep class com.sun.jna.** { *; }
-keep class * extends com.sun.jna.** { *; }
-keep class com.relo_ui.internal.rust.** { *; }
