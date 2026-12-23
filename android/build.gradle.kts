plugins {
    id("com.android.application") version "9.4.0" apply false
    id("com.android.library") version "9.5.3" apply false
    // CodeQL supports Kotlin versions below 2.4.30; keep the Compose compiler on the latest
    // supported Kotlin release until CodeQL ships Kotlin 2.5 support.
    id("org.jetbrains.kotlin.plugin.compose") version "2.4.21" apply false
}
