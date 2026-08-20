import SwiftUI

/// The state of a local git repository.
///
/// Watched with FSEvents rather than polled: `git status` only runs when
/// something in the working tree actually changed, so a repository you aren't
/// touching costs nothing at all.
@Observable
@MainActor
final class GitModel: WidgetModel, Configurable {
    var branch = ""
    var changed = 0
    var untracked = 0
    var name = ""
    var status = "Choose a repository in options"

    private var path: String?
    private var watcher: FolderWatcher?
    private var started = false

    /// Entirely push-driven. The timer never wakes this widget.
    override var refresh: Refresh { .never }

    func configure(_ placement: Placement) {
        let newPath = placement.options["path"].flatMap { $0.isEmpty ? nil : $0 }
        guard newPath != path else { return }
        path = newPath
        name = newPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        branch = ""; changed = 0; untracked = 0
        status = newPath == nil ? "Choose a repository in options" : "Reading…"
        if started { watch() }
        run()
    }

    override func start() {
        started = true
        watch()
    }

    override func stop() {
        watcher?.cancel()
        watcher = nil
        started = false
    }

    private func watch() {
        watcher?.cancel()
        watcher = nil
        guard let path else { return }
        // Two seconds of coalescing: a build touching hundreds of files should
        // wake us once, not once per file.
        watcher = FolderWatcher(paths: [path], latency: 2) { [weak self] in
            MainActor.assumeIsolated { self?.run() }
        }
    }

    override func tick() async {
        guard let path else { return }
        let result = await Task.detached(priority: .utility) {
            Self.read(path)
        }.value

        guard let result else {
            status = "Not a git repository"
            branch = ""
            return
        }
        status = ""
        if branch != result.branch { branch = result.branch }
        if changed != result.changed { changed = result.changed }
        if untracked != result.untracked { untracked = result.untracked }
    }

    var clean: Bool { changed == 0 && untracked == 0 }

    nonisolated private static func read(_ path: String)
        -> (branch: String, changed: Int, untracked: Int)? {
        guard FileManager.default.fileExists(atPath: path + "/.git") else { return nil }
        guard let porcelain = run(["-C", path, "status", "--porcelain"]),
              let head = run(["-C", path, "rev-parse", "--abbrev-ref", "HEAD"])
        else { return nil }

        let lines = porcelain.split(separator: "\n")
        return (head.trimmingCharacters(in: .whitespacesAndNewlines),
                lines.filter { !$0.hasPrefix("??") }.count,
                lines.filter { $0.hasPrefix("??") }.count)
    }

    nonisolated private static func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

enum GitWidget {
    static let kind = WidgetKind.of(
        "git", "Git Repo", icon: "arrow.triangle.branch",
        detail: "Branch and uncommitted changes for a local repository. Watched, never polled.",
        cadence: "When the files change", category: "Info",
        size: CGSize(width: 220, height: 120),
        model: { GitModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 4) {
            Caption(text: model.name.isEmpty ? "Git" : model.name)

            if model.branch.isEmpty {
                Text(model.status)
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 12))
                    Text(model.branch)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .clamped()
                }

                if model.clean {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Nothing to commit")
                    }
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                } else {
                    HStack(spacing: 10) {
                        if model.changed > 0 {
                            Label("\(model.changed)", systemImage: "pencil")
                                .foregroundStyle(.orange)
                        }
                        if model.untracked > 0 {
                            Label("\(model.untracked)", systemImage: "plus.circle")
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .font(.system(size: 11)).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
