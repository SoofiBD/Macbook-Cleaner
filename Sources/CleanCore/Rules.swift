import Foundation

/// A place worth looking at. Adding support for a new tool means adding one entry here.
struct Rule: Sendable {
    let group: String
    let why: String
    let cost: Cost
    /// Relative to the home folder. `*` matches one visible path component.
    let paths: [String]
    /// The app that must not be running. Defaults to the name the first `*` matched.
    var owner: String?
}

enum Rules {
    // Order matters: the first rule to claim a path wins, so the general ones come last.
    static let all: [Rule] = nothing + time + yours + general

    private static let nothing = [
        Rule(group: "Xcode build data", why: "Xcode rebuilds this the next time you open the project.", cost: .nothing,
             paths: ["Library/Developer/Xcode/DerivedData/*", "Library/Developer/Xcode/UserData/Previews"],
             owner: "com.apple.dt.Xcode"),
        Rule(group: "Simulator caches", why: "The simulator recreates these when it starts.", cost: .nothing,
             paths: ["Library/Developer/CoreSimulator/Caches", "Library/Logs/CoreSimulator"],
             owner: "com.apple.iphonesimulator"),
        Rule(group: "Browser caches", why: "Copies of pages you visited. Logins, history and bookmarks are stored elsewhere.", cost: .nothing,
             paths: ["Library/Caches/Google/Chrome"], owner: "com.google.Chrome"),
        Rule(group: "Browser caches", why: "Copies of pages you visited. Logins, history and bookmarks are stored elsewhere.", cost: .nothing,
             paths: ["Library/Caches/Firefox"], owner: "org.mozilla.firefox"),
        Rule(group: "Browser caches", why: "Copies of pages you visited. Logins, history and bookmarks are stored elsewhere.", cost: .nothing,
             paths: ["Library/Caches/BraveSoftware"], owner: "com.brave.Browser"),
        Rule(group: "Browser caches", why: "Copies of pages you visited. Logins, history and bookmarks are stored elsewhere.", cost: .nothing,
             paths: ["Library/Caches/Microsoft Edge"], owner: "com.microsoft.edgemac"),
        Rule(group: "Browser caches", why: "Copies of pages you visited. Logins, history and bookmarks are stored elsewhere.", cost: .nothing,
             paths: ["Library/Caches/Arc"], owner: "company.thebrowser.Browser"),
    ]

    private static let time = [
        Rule(group: "JavaScript packages", why: "npm, pnpm, Yarn, Bun and Deno download these again when a project needs them.", cost: .time,
             paths: [".npm/_cacache", ".npm/_npx", "Library/pnpm/store", "Library/Caches/pnpm", "Library/Caches/Yarn",
                     ".bun/install/cache", "Library/Caches/deno"]),
        Rule(group: "Python packages", why: "pip, uv and Poetry download these again when a project needs them.", cost: .time,
             paths: ["Library/Caches/pip", ".cache/uv", "Library/Caches/pypoetry"]),
        Rule(group: "Java and Kotlin packages", why: "Gradle and Ivy download these again on the next build.", cost: .time,
             paths: [".gradle/caches", ".gradle/wrapper/dists", ".ivy2/cache"]),
        Rule(group: "Rust packages", why: "Cargo downloads these again on the next build.", cost: .time,
             paths: [".cargo/registry"]),
        Rule(group: "Go packages", why: "Go downloads and compiles these again on the next build.", cost: .time,
             paths: ["go/pkg/mod", "Library/Caches/go-build"]),
        Rule(group: "Apple platform packages", why: "Swift Package Manager, CocoaPods and Carthage download these again on the next build.", cost: .time,
             paths: ["Library/Caches/org.swift.swiftpm", "Library/Caches/CocoaPods", "Library/Caches/org.carthage.CarthageKit"]),
        Rule(group: "Other packages", why: "Homebrew, Composer, Flutter, Bazel and Prisma download these again when needed.", cost: .time,
             paths: ["Library/Caches/Homebrew", ".composer/cache", ".pub-cache", ".cache/bazel", ".cache/prisma"]),
        Rule(group: "Test browsers", why: "Playwright and Puppeteer download their browsers again before the next test run.", cost: .time,
             paths: ["Library/Caches/ms-playwright", ".cache/puppeteer"]),
        Rule(group: "JetBrains indexes", why: "The IDE indexes your projects again, which can take a few minutes.", cost: .time,
             // Local History lives beside these, so the product folder itself is off limits.
             paths: ["Library/Caches/JetBrains/*/index", "Library/Caches/JetBrains/*/caches"]),
        Rule(group: "Device debugging files", why: "Xcode copies these from your iPhone or iPad again when you connect it.", cost: .time,
             paths: ["Library/Developer/Xcode/iOS DeviceSupport/*", "Library/Developer/Xcode/watchOS DeviceSupport/*",
                     "Library/Developer/Xcode/tvOS DeviceSupport/*"], owner: "com.apple.dt.Xcode"),
        // The parent folder also holds the login token, so only these two are listed.
        Rule(group: "Hugging Face downloads", why: "Models and datasets download again, which can take hours. Your login stays.", cost: .time,
             paths: [".cache/huggingface/hub", ".cache/huggingface/datasets"]),
    ]

    private static let yours = [
        Rule(group: "iPhone and iPad backups", why: "The only copy of that device's data if you do not also use iCloud Backup.", cost: .yours,
             paths: ["Library/MobileSync/Backup/*"]),
        Rule(group: "App archives", why: "Needed to read crash reports from versions you already shipped.", cost: .yours,
             paths: ["Library/Developer/Xcode/Archives/*"], owner: "com.apple.dt.Xcode"),
        Rule(group: "Maven repository", why: "Mostly downloads, but it also holds anything you installed locally with mvn install.", cost: .yours,
             paths: [".m2/repository"]),
        Rule(group: "Ollama models", why: "Public models can be pulled again. Models you created yourself cannot.", cost: .yours,
             paths: [".ollama/models"], owner: "com.electron.ollama"),
    ]

    private static let general = [
        Rule(group: "App caches", why: "Temporary copies that apps keep to start faster. They make new ones.", cost: .nothing,
             paths: ["Library/Caches/*"]),
        Rule(group: "Web app caches", why: "Temporary web files kept by apps such as Slack, Discord and VS Code.", cost: .nothing,
             paths: ["Cache", "Code Cache", "GPUCache", "CachedData"].map { "Library/Application Support/*/\($0)" }),
        Rule(group: "Logs", why: "Records of what apps did in the past. Only useful while you are chasing a problem.", cost: .nothing,
             paths: ["Library/Logs/*"]),
    ]

    /// Folders the general rules must leave alone even though they sit in a cache folder.
    static func isOffLimits(_ name: String) -> Bool {
        name == "JetBrains" || name.lowercased().hasPrefix("com.apple.")
    }

    /// Build folders, recognised by the project file sitting next to them.
    static let artifacts: [String: [String]] = [
        "node_modules": ["package.json"],
        ".next": ["package.json"],
        "target": ["Cargo.toml", "pom.xml"],
        ".build": ["Package.swift"],
        "build": ["build.gradle", "build.gradle.kts", "CMakeLists.txt", "pubspec.yaml"],
        "vendor": ["go.mod", "composer.json"],
        "Pods": ["Podfile"],
        // Only with a lock file: a hand-written requirements.txt often misses packages that were installed later.
        ".venv": ["uv.lock", "poetry.lock"],
        ".dart_tool": ["pubspec.yaml"],
        ".terraform": ["main.tf"],
    ]

    /// These names are also used for real source code, so they need a Git repository that does not track them.
    static let ambiguousArtifacts: Set = ["build", "vendor"]

    static let installerExtensions: Set = ["dmg", "pkg", "iso", "xip"]
}
