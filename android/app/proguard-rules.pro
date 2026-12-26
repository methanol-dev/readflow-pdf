# ReadFlow Android R8 / ProGuard keep rules
# Note: Flutter's Gradle plugin automatically supplies flutter_proguard_rules.pro
# for Flutter engine/embedding classes. Keep only app-specific JNI and plugin rules here.

# Keep native JNI entry points
-keepclasseswithmembernames class * {
    native <methods>;
}

# Keep plugin classes invoked via MethodChannel / reflection / JNI
-keep class com.eyedeadevelopment.fluttertts.** { *; }
-keep class io.scer.pdf_renderer.** { *; }
-keep class com.tekartik.sqflite.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }
