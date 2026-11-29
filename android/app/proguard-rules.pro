# Keep Flutter & plugin classes referenced reflectively
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep audio_service & MediaBrowserService / MediaButtonReceiver
-keep class com.ryanheise.audioservice.** { *; }
-keep class com.ryanheise.just_audio.** { *; }
-keep class androidx.media.** { *; }
-keep class androidx.media3.** { *; }

# Keep on_audio_query & audiotags JNI/plugin bindings
-keep class com.lucasjosino.on_audio_query.** { *; }
-keep class com.erikas.audiotags.** { *; }

# Preserve Android notification drawable resources referenced by name
-keepclassmembers class **.R$drawable {
    public static <fields>;
}

# Flutter embedding references Play Core deferred-components classes optionally
-dontwarn com.google.android.play.core.**
