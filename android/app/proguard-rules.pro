# Flutter engine & plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class com.verygoodapp.tronclass.MainActivity { *; }

# MapLibre GL native JNI callbacks
-keep class org.maplibre.** { *; }
-dontwarn org.maplibre.**

# wxscan_live native / FFI / JNI bindings
-keep class **wxscan** { *; }
-keep class com.wilinz.** { *; }
-dontwarn com.wilinz.**
