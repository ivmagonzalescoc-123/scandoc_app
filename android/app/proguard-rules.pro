# The text recognition plugin refers to these optional language modules, but the
# app only ships Latin text recognition.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit creates these by reflection. Its own rule keeps the classes but, with
# current Android build tools, not their constructors. Without them neither the
# Google document scanner nor text recognition can start in release builds.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}


# AdMob brings WorkManager, which starts together with the app and makes these by
# reflection too. Without them the app closes as soon as it is opened (0.8.0).
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
-keep class * extends androidx.work.InputMerger {
    <init>();
}

# The native part of ONNX Runtime looks its Java classes up by name.
-keep class ai.onnxruntime.** { *; }
