import SwiftUI

/// A GitHub profile: avatar, repositories, followers and total stars.
///
/// Uses the public API with no token, so nothing to configure but the username.
/// Two requests every 15 minutes is 8 an hour against an unauthenticated limit
/// of 60, leaving plenty of headroom.
@Observable
@MainActor
final class GitHubModel: WidgetModel, Configurable {
    var login = "popsyred"
    var name = ""
    var repos = 0
    var followers = 0
    var stars = 0
    var avatar: NSImage?
    var offline = false
    var missing = false

    override var refresh: Refresh { .seconds(900) }

    private var avatarKey = ""

    func configure(_ placement: Placement) {
        let wanted = (placement.options["login"] ?? "").trimmingCharacters(in: .whitespaces)
        let next = wanted.isEmpty ? "popsyred" : wanted
        guard next != login else { return }
        login = next
        name = ""
        repos = 0; followers = 0; stars = 0
        avatar = nil
        avatarKey = ""
        run()
    }

    override func tick() async {
        guard let url = URL(string: "https://api.github.com/users/\(login)") else { return }
        guard let profile = await Self.json(url) as? [String: Any] else {
            offline = true          // keep the last good numbers on screen
            return
        }
        offline = false

        // A wrong username comes back as a normal 404 body, not a transport error.
        if profile["message"] != nil, profile["login"] == nil {
            missing = true
            return
        }
        missing = false

        name = profile["name"] as? String ?? login
        repos = profile["public_repos"] as? Int ?? 0
        followers = profile["followers"] as? Int ?? 0

        if let avatarURL = profile["avatar_url"] as? String, avatarURL != avatarKey {
            avatarKey = avatarURL
            loadAvatar(avatarURL)
        }

        await loadStars()
    }

    private func loadStars() async {
        guard repos > 0,
              let url = URL(string:
                "https://api.github.com/users/\(login)/repos?per_page=100&type=owner")
        else { stars = 0; return }
        guard let list = await Self.json(url) as? [[String: Any]] else { return }
        stars = list.reduce(0) { $0 + ($1["stargazers_count"] as? Int ?? 0) }
    }

    private func loadAvatar(_ address: String) {
        guard let url = URL(string: address) else { return }
        Task.detached(priority: .utility) {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else { return }
            await MainActor.run { self.avatar = image }
        }
    }

    /// GitHub rejects requests without a User-Agent, so every call sets one.
    nonisolated private static func json(_ url: URL) async -> Any? {
        var request = URLRequest(url: url)
        request.setValue("Myow-widget", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

enum GitHubWidget {
    static let kind = WidgetKind.of(
        "github", "GitHub", icon: "chevron.left.forwardslash.chevron.right",
        detail: "A GitHub profile: repositories, followers and total stars. No token needed.",
        cadence: "Every 15 minutes", category: "Info",
        size: CGSize(width: 250, height: 130),
        model: { GitHubModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Group {
                    if let avatar = model.avatar {
                        Image(nsImage: avatar).resizable().scaledToFill()
                    } else {
                        Circle().fill(.quaternary).overlay {
                            Image(systemName: "person.fill").foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.missing ? "Not found" : (model.name.isEmpty ? model.login : model.name))
                        .font(.system(size: 14, weight: .semibold))
                        .clamped()
                    Text("@\(model.login)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                        .clamped()
                }
                Spacer(minLength: 0)
                if model.offline {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                }
            }

            Divider().opacity(0.4)

            HStack(spacing: 0) {
                stat("\(model.repos)", "repos")
                stat("\(model.followers)", "followers")
                stat("\(model.stars)", "stars")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
