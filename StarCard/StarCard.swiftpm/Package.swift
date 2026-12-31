// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "StarCard",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "StarCard",
            targets: ["AppModule"],
            bundleIdentifier: "app.starcard.localpicker",
            teamIdentifier: "",
            displayVersion: "3.4.0",
            bundleVersion: "18",
            appIcon: .placeholder(icon: .leaf),
            accentColor: .presetColor(.blue),
            supportedDeviceFamilies: [.pad, .phone],
            supportedInterfaceOrientations: [
                .portrait, .landscapeRight, .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            additionalInfoPlistContentFilePath: "Privacy.plist"
        )
    ],
    targets: [
        .executableTarget(name: "AppModule", path: ".", exclude: ["Privacy.plist"])
    ]
)
