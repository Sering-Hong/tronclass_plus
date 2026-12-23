# App entry point
-keep class com.verygoodapp.tronclass.MainActivity { *; }
-dontwarn com.google.android.play.core.**

# MapLibre GL native JNI callbacks
-keep class org.maplibre.** { *; }
-dontwarn org.maplibre.**

# wxscan_live native / FFI / JNI bindings
-keep class **wxscan** { *; }
-keep class com.wilinz.** { *; }
-dontwarn com.wilinz.**
