# adb starts it by this name. The rest is dropped when unused, and names stay readable in an error.
-keep class io.github.mks01.mobilerig.Main { public static void main(java.lang.String[]); }
-dontobfuscate
# Marks the Kotlin compiler leaves, which nothing reads when it runs.
-dontwarn org.jetbrains.annotations.**
