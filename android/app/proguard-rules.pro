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
