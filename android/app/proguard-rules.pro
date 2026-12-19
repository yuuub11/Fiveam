# Flutter (one rule covers app, plugin, util, view and plugins packages)
-keep class io.flutter.** { *; }

# Flutter Local Notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <fields>;
    @androidx.annotation.Keep <methods>;
}

# Google Play Services: only the parts Google sign-in reaches by reflection
# (auth, the common API and Tasks). The rest is shrunk by R8; the libraries
# ship their own consumer rules.
-keep class com.google.android.gms.auth.** { *; }
-keep class com.google.android.gms.common.** { *; }
-keep class com.google.android.gms.tasks.** { *; }
-dontwarn com.google.android.gms.**

# Android Alarm Manager Plus (background callback entry points)
-keep class dev.fluttercommunity.plus.androidalarmmanager.** { *; }

# Audio & Recording Plugins
-keep class com.llfbandit.record.** { *; }
-keep class xyz.luan.audioplayers.** { *; }

# Supabase / Desugaring / Network
-dontwarn io.flutter.embedding.**
-dontwarn javax.annotation.**
-dontwarn org.checkerframework.**
