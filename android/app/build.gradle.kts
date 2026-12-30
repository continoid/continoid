import java.util.Properties
import com.android.build.api.variant.HostTestBuilder

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Continoid edition: the signing env file uses ANDROID_* names; GitHub Actions uses CONTINOID_ANDROID_*.
val releaseStoreFile = System.getenv("CONTINOID_ANDROID_KEYSTORE")?.takeIf { it.isNotBlank() }
val releaseStorePassword = (System.getenv("CONTINOID_ANDROID_STORE_PASSWORD") ?: System.getenv("ANDROID_STORE_PASSWORD"))?.takeIf { it.isNotBlank() }
val releaseKeyAlias = (System.getenv("CONTINOID_ANDROID_KEY_ALIAS") ?: System.getenv("ANDROID_KEY_ALIAS"))?.takeIf { it.isNotBlank() }
val releaseKeyPassword = (System.getenv("CONTINOID_ANDROID_KEY_PASSWORD") ?: System.getenv("ANDROID_KEY_PASSWORD"))?.takeIf { it.isNotBlank() }

// One release key on every public channel (GitHub releases and in-app update feeds).
// "qa": optional local test builds (minified like release), signed with the TEST key (CONTINOID_TEST_*). Never published.
fun signingEnv(prefix: String): List<String>? =
    listOf("KEYSTORE", "STORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD").map { System.getenv("${prefix}_$it") ?: return null }
val testSigning = signingEnv("CONTINOID_TEST")

// Edition settings (app id, update feed) live in continoid-edition.properties at the repository root.
val edition = Properties().apply {
    rootProject.projectDir.parentFile.resolve("continoid-edition.properties").inputStream().use { load(it) }
}
fun editionValue(key: String): String = requireNotNull(edition.getProperty(key)) { "continoid-edition.properties is missing $key" }
// Release builds get CONTINOID_VERSION_NAME/CONTINOID_BUILD_NUMBER from scripts/continoid; local builds use a dev version.
val editionVersionName = System.getenv("CONTINOID_VERSION_NAME") ?: "${editionValue("EDITION_NEXT_VERSION")}-dev"
val editionVersionCode = System.getenv("CONTINOID_BUILD_NUMBER")?.toInt() ?: 1
// Stable releases are "x.y.z" (1.0.0); betas, nightlies and local builds are lab builds. Only lab builds
// show the hidden Code reader test. SMS access itself is in every build since Text messages (off by
// default, asked for only when it is turned on).
val isStableBuild = Regex("""^\d+\.\d+\.\d+$""").matches(editionVersionName)

android {
    namespace = "dev.continoid.android"
    compileSdk = 36
    sourceSets["main"].resources.srcDir(layout.buildDirectory.dir("generated/projectLicense").get().asFile)

    defaultConfig {
        applicationId = editionValue("EDITION_APP_ID")
        minSdk = 26
        targetSdk = 36
        versionCode = editionVersionCode
        versionName = editionVersionName
        // Performance test: the official BLAKE3 C code through JNI (NEON on arm64).
        // Include armeabi-v7a for 32-bit userspace devices (including arm32_binder64 phones).
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
        val updateFeed = editionValue("UPDATE_FEED_BASE_URL").takeIf { editionValue("APP_UPDATES_ENABLED") == "true" }.orEmpty()
        buildConfigField("String", "UPDATE_FEED_BASE_URL", "\"${updateFeed}\"")
        buildConfigField("String", "UPDATE_ASSET_URL_PREFIX", "\"${editionValue("UPDATE_ASSET_URL_PREFIX")}\"")
        // Codes from messages: the relay the Code reader test may use (the Mac reads codes in the app).
        buildConfigField("boolean", "CODE_TEST_AVAILABLE", (!isStableBuild).toString())
        // Connect anywhere: the control service. Empty means routes over learned addresses only.
        buildConfigField("String", "CONNECT_CONTROL_URL", "\"${edition.getProperty("CONNECT_CONTROL_URL").orEmpty()}\"")
        // Text messages (READ_SMS/SEND_SMS).
        buildConfigField("boolean", "SMS_AVAILABLE", "true")
        // Calls window: contact search (READ_CONTACTS) and recent calls (READ_CALL_LOG).
        buildConfigField("boolean", "CONTACTS_AVAILABLE", "true")
        buildConfigField("boolean", "CALL_LOG_AVAILABLE", "true")
        buildConfigField("boolean", "PHONE_CONTROL_AVAILABLE", "true")
    }

    signingConfigs {
        if (releaseStoreFile != null && releaseStorePassword != null && releaseKeyAlias != null && releaseKeyPassword != null) {
            create("release") {
                storeFile = file(releaseStoreFile)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
        testSigning?.let { (store, storePw, alias, keyPw) ->
            create("test") { storeFile = file(store); storePassword = storePw; keyAlias = alias; keyPassword = keyPw }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
        create("qa") {
            initWith(getByName("release"))
            matchingFallbacks += listOf("release")
            signingConfig = signingConfigs.findByName("test")
        }
        // Stress tests (scripts/continoid/stress-android.sh, docs/testing-stress.md): minified like release, its own app ID so it
        // installs beside any other Continoid, the local debug key, no update feed, no relays, and the control receiver in
        // src/stress/ that a test runner drives with `adb shell am broadcast` (the sender needs DUMP). Never published.
        create("stress") {
            initWith(getByName("release"))
            matchingFallbacks += listOf("release")
            applicationIdSuffix = ".stress"
            versionNameSuffix = "-stress"
            signingConfig = signingConfigs.getByName("debug")
            buildConfigField("String", "UPDATE_FEED_BASE_URL", "\"\"")
            buildConfigField("String", "UPDATE_ASSET_URL_PREFIX", "\"\"")
            buildConfigField("String", "CONNECT_CONTROL_URL", "\"\"")
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }
    ndkVersion = "27.1.12297006"

    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // Robolectric screenshot tests read the app's fonts, strings and drawables.
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            // Plain JUnit tests exercise pure controllers that log through ContinoidLogging, which calls
            // android.util.Log; without this the stub jar throws "not mocked".
            isReturnDefaultValues = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":core:discovery"))
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.compose.material3:material3:1.3.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    // Phone camera to Mac: the full-screen camera (preview and one photo).
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-lifecycle:1.7.0")
    implementation("androidx.camera:camera-view:1.7.0")
    // Pair a device away from this network: reads the QR code continoid pair shows (ZXing core, Apache 2.0).
    implementation("com.google.zxing:core:3.6.0")
    // Home-screen widget (Mac actions): Glance, Compose-style RemoteViews.
    implementation("androidx.glance:glance-appwidget:1.1.1")
    // Glance brings WorkManager 2.7.1 with Room 2.2.5, whose keep rules predate R8 full mode: the
    // minified release then cannot create WorkDatabase and crashes at startup. Pin a current WorkManager.
    implementation("androidx.work:work-runtime-ktx:2.12.0")
    testImplementation("junit:junit:4.13.2")
    // Controlled scheduling for notification-routing races; match core:discovery's coroutine runtime.
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
    // Real org.json for JVM unit tests of the update feed parser (android.jar only has stubs).
    testImplementation("org.json:json:20261213")
    // Test only: JVM screenshots of the Stream screens (nothing here ships in the APK).
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("io.github.takahirom.roborazzi:roborazzi:1.84.0")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-compose:1.84.0")
    // Test only: Google's Accessibility Test Framework, run on the rendered screens (ui/AccessibilityChecksTest).
    testImplementation("com.google.android.apps.common.testing.accessibility.framework:accessibility-test-framework:4.1.1")
    testImplementation("androidx.test:core-ktx:1.7.0")
    testImplementation("androidx.test.ext:junit-ktx:1.3.0")
}

tasks.withType<org.gradle.api.tasks.testing.Test>().configureEach {
    systemProperty("continoid.repoRoot", rootProject.projectDir.parentFile.absolutePath)
    // Protocol fuzz tests: -Pfuzz=<cases per property> (or CONTINOID_FUZZ_ITERATIONS) for long runs, -Pfuzz.seed to replay.
    (project.findProperty("fuzz") as String?)?.let { systemProperty("continoid.fuzzIterations", it) }
    (project.findProperty("fuzz.seed") as String?)?.let { systemProperty("continoid.fuzzSeed", it) }
    // Transfer ceiling bench (FastTransferCeilingBench): -Pbench=1, optionally -Pbench.mb=<file size in MB>.
    (project.findProperty("bench") as String?)?.let { systemProperty("continoid.bench", it) }
    (project.findProperty("bench.mb") as String?)?.let { systemProperty("continoid.benchMb", it) }
    System.getenv("CONTINOID_FUZZ_ITERATIONS")?.let { environment("CONTINOID_FUZZ_ITERATIONS", it) }
    systemProperty("robolectric.pixelCopyRenderMode", "hardware")
    // ./gradlew :app:testDebugUnitTest -Pscreenshots=<dir> writes the screen PNGs to <dir>.
    (project.findProperty("screenshots") as String?)?.let {
        systemProperty("roborazzi.test.record", "true")
        systemProperty("continoid.screenshots", it)
    }
}

// Connect anywhere: the Rust core (rust/core) as libcontinoid_connect.so for arm64-v8a,
// armeabi-v7a and x86_64, built with cargo-ndk (`cargo install cargo-ndk`; targets
// aarch64-linux-android, armv7-linux-androideabi and x86_64-linux-android). Without it, pass
// -Pcontinoid.connectCore=skip: the app still builds and Settings says Connect away from home is
// not available in this build.
val connectCoreSkip = (findProperty("continoid.connectCore") as String?) == "skip"
val connectRustDir: File = rootProject.projectDir.parentFile.resolve("rust")
val connectJniDir = layout.buildDirectory.dir("connectJniLibs")
val connectSdkDir = androidComponents.sdkComponents.sdkDirectory
val connectNdkVersion = android.ndkVersion
val buildConnectCore = tasks.register<Exec>("buildConnectCore") {
    description = "Builds libcontinoid_connect.so with cargo-ndk"
    onlyIf { !connectCoreSkip }
    val toolHome = File(System.getProperty("user.home"))
    val cargoHome = System.getenv("CARGO_HOME")?.takeIf { it.isNotBlank() }?.let(::File) ?: toolHome.resolve(".cargo")
    val rustupHome = System.getenv("RUSTUP_HOME")?.takeIf { it.isNotBlank() }?.let(::File) ?: toolHome.resolve(".rustup")
    val cargoBin = cargoHome.resolve("bin")
    val cargo = System.getenv("CARGO") ?: cargoBin.resolve("cargo").takeIf { it.exists() }?.path ?: "cargo"
    // A runner can isolate HOME while Java still identifies the preinstalled tool directory.
    // Keep Cargo and Rustup together, honoring explicit tool homes in both execution paths.
    val rustEnvironment = mapOf(
        "CARGO_HOME" to cargoHome.path,
        "RUSTUP_HOME" to rustupHome.path,
        "PATH" to (cargoBin.path + File.pathSeparator + (System.getenv("PATH") ?: "")),
    )
    environment(rustEnvironment)
    workingDir = connectRustDir
    doFirst {
        environment("ANDROID_NDK_HOME", connectSdkDir.get().asFile.resolve("ndk/$connectNdkVersion").path)
        // A host without the toolchain (a fresh CI runner) gets it here instead of failing the build:
        // rustup, the Android targets and cargo-ndk, from scripts/continoid/rust-toolchain.sh.
        if (!cargoBin.resolve("cargo-ndk").exists()) {
            val setup = ProcessBuilder("sh", connectRustDir.resolveSibling("scripts/continoid/rust-toolchain.sh").path, "android").inheritIO()
            setup.environment().putAll(rustEnvironment)
            setup.environment()["ANDROID_HOME"] = connectSdkDir.get().asFile.path
            check(setup.start().waitFor() == 0) { "scripts/continoid/rust-toolchain.sh android failed" }
        }
    }
    commandLine(cargo, "ndk", "-t", "arm64-v8a", "-t", "armeabi-v7a", "-t", "x86_64", "-o", connectJniDir.get().asFile.path, "build", "--release", "--locked", "-p", "continoid-connect", "--lib")
    inputs.files(fileTree(connectRustDir) { include("Cargo.toml", "Cargo.lock", "core/**", "proto/**"); exclude("**/target/**") })
    outputs.dir(connectJniDir)
}
// Host tests are opt-in for these release-derived build types in AGP 9.
androidComponents.beforeVariants { variant ->
    if (variant.buildType == "qa") {
        variant.hostTests.getValue(HostTestBuilder.UNIT_TEST_TYPE).enable = true
    }
}
if (!connectCoreSkip) {
    androidComponents.onVariants { variant ->
        variant.sources.jniLibs?.addStaticSourceDirectory(connectJniDir.get().asFile.path)
    }
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("JniLibFolders") }.configureEach { dependsOn(buildConnectCore) }

val copyProjectLicense = tasks.register<Copy>("copyProjectLicense") {
    val repoRoot = rootProject.projectDir.parentFile
    into(layout.buildDirectory.dir("generated/projectLicense/META-INF"))
    from(repoRoot.resolve("LICENSE")) { rename { "Continoid-LICENSE.txt" } }
    from(repoRoot.resolve("NOTICE")) { rename { "Continoid-NOTICE.txt" } }
    from(repoRoot.resolve("licences/BRIDGEY-MIT-LICENSE.txt"))
}
tasks.named("preBuild") { dependsOn(copyProjectLicense) }
