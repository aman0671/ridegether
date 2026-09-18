# Navigation SDK 7.9.0 reflectively creates package-private implementations from this
# factory. R8 otherwise moves the factory to the root package, causing an
# IllegalAccessException during map initialization on Android 15.
-keep class com.google.android.libraries.navigation.internal.alt.ax { *; }
