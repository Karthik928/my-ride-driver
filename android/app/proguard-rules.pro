# Picked up automatically by the Flutter Gradle plugin, which forces
# isMinifyEnabled = true on every release build regardless of what
# build.gradle.kts says.

# WorkManager 2.9.1 resolves room-runtime 2.5.0, whose consumer rule is a bare
# `-keep class * extends androidx.room.RoomDatabase`. Under R8 full mode (the
# AGP 8+ default) a bare class keep no longer retains the no-arg constructor,
# so R8 strips WorkDatabase_Impl.<init>() and Room's reflective newInstance()
# fails inside WorkManagerInitializer at process start:
#   RuntimeException: Failed to create an instance of class
#   androidx.work.impl.WorkDatabase.canonicalName
# Room 2.6+ ships this same rule with the constructor included.
-keep class * extends androidx.room.RoomDatabase { void <init>(); }
