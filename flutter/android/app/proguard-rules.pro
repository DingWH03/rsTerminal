# btleplug Android backend loads these classes from Rust via JNI by name,
# so they have no Java references for R8 to discover.
-keep class com.nonpolynomial.btleplug.android.impl.** { *; }
-keep class io.github.gedgygedgy.rust.** { *; }

# Keep JNI entry points in the Flutter activity.
-keep class com.dingvero.rsterminal.MainActivity { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}
