import Foundation

/// What this build calls itself.
///
/// The number comes from `project.yml`'s `MARKETING_VERSION`, not from a
/// second copy here, so Settings can never disagree with the bundle. It
/// started at 1 with build #89 and adds 0.5 with every shipped build.
enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
    }
}
