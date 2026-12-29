// swift-tools-version: 5.10
import PackageDescription
import Foundation

// SwiftPM resolves the pinned XCFramework even without a link dependency. Use only its C
// declarations during compilation. Linking the framework would require macOS 13.3 at launch.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let llamaHeaders = root.appendingPathComponent(".build/artifacts/\(root.lastPathComponent.lowercased())/llama/llama.xcframework/macos-arm64_x86_64/llama.framework/Headers")
let modelSettings: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I" + llamaHeaders.path])]

let package = Package(
    name: "ContinoidMac",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ContinoidMac", targets: ["ContinoidMac"]),
               .executable(name: "CallMediaTapProbe", targets: ["CallMediaTapProbe"])],
    dependencies: [
        // Continoid edition: EdDSA-signed self-updates. build-app.sh embeds Sparkle.framework.
        .package(url: "https://github.com/sparkle-project/Sparkle", .upToNextMinor(from: "2.11.0")),
    ],
    targets: [
        .target(name: "CAoaHost", publicHeadersPath: "include",
                cSettings: [.unsafeFlags(["-fobjc-arc"])],
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("IOUSBHost"), .linkedFramework("Foundation")]),
        // Core Audio's discard callback uses a C++ atomic and retains no sample pointers.
        .target(name: "CCallMediaTap", publicHeadersPath: "include",
                cxxSettings: [.unsafeFlags(["-fobjc-arc"])],
                linkerSettings: [.linkedFramework("CoreAudio"), .linkedFramework("Foundation")]),
        .target(name: "CMacVirtualDisplay", publicHeadersPath: "include",
                cSettings: [.unsafeFlags(["-fobjc-arc"])],
                linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("Foundation")]),
        // Separate, isolated native acceptance tool; build-app.sh never embeds it in Continoid.
        .executableTarget(name: "CallMediaTapProbe", dependencies: ["CCallMediaTap"],
                          path: "Tests/NativeFixtures/CallMediaTapProbe"),
        // Official BLAKE3 C code, release 1.8.7, unmodified (CC0-1.0 or Apache-2.0). NEON on arm64.
        // SwiftPM compiles every C source for the active architecture, so blake3_neon.c is included
        // through blake3_neon_guard.c and only built on arm64 (never on x86_64/Rosetta).
        .target(
            name: "CBlake3",
            exclude: ["LICENSE_CC0", "LICENSE_A2", "BLAKE3_SOURCE.txt", "blake3_neon.c"],
            publicHeadersPath: "include",
            cSettings: [
                .define("BLAKE3_NO_SSE2"), .define("BLAKE3_NO_SSE41"),
                .define("BLAKE3_NO_AVX2"), .define("BLAKE3_NO_AVX512"),
            ]
        ),
        // libwebp 1.4.0 (BSD-3-Clause), unmodified: WebP encoding for Settings > Files > Before sending.
        // HAVE_CONFIG_H enables src/webp/config.h (NEON on arm64, portable C elsewhere) because
        // the vendored subset omits libwebp's x86 SIMD files.
        .target(
            name: "CWebP",
            exclude: ["COPYING", "PATENTS", "LIBWEBP_SOURCE.txt"],
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("."), .define("HAVE_CONFIG_H"), .define("WEBP_USE_THREAD"), .unsafeFlags(["-w", "-O2"])]
        ),
        // llama.cpp release b11899 (MIT): the Apple framework, with Metal, that runs the on-device
        // code model (Codes from messages > On this Mac). build-app.sh embeds and signs it.
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b11899/llama-b11899-xcframework.zip",
            checksum: "500a6b8953d10542514daccccd8261e4522e3275692984aa53a380475ee0e625"
        ),
        .systemLibrary(name: "CLlamaRuntime"),
        .executableTarget(
            name: "ContinoidMac",
            dependencies: [.product(name: "Sparkle", package: "Sparkle"), "CBlake3", "CWebP", "CCallMediaTap", "CMacVirtualDisplay", "CAoaHost", "CLlamaRuntime"],
            swiftSettings: modelSettings
        ),
        .testTarget(name: "ContinoidMacTests", dependencies: ["ContinoidMac", "CallMediaTapProbe"], swiftSettings: modelSettings),
    ],
    swiftLanguageVersions: [.v5]
)
