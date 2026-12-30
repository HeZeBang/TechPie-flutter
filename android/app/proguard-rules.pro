# Flutter's Android embedding and plugins provide their own consumer rules.
# Keep this file intentionally narrow: broad `-keep` rules would silently turn
# off the R8 shrinking and obfuscation enabled for release builds.

# XMS 1.4 creates a reflection proxy for its obfuscated b interface and Binder
# callbacks. Preserve this small vendor library's original names and members;
# app code and other dependencies still use the normal R8 configuration.
-keep class com.xiaomi.xms.wearable.** { *; }
