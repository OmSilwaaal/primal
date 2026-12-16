import SwiftUI

/// Round profile picture with an initials fallback.
struct AvatarView: View {
    let url: String?
    let name: String
    var size: CGFloat = 44

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        let text = String(letters).uppercased()
        return text.isEmpty ? String(name.drop(while: { !$0.isLetter }).prefix(1)).uppercased() : text
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: "#2B2D2F"))   // solid, so overlapping faces stay apart
            // Only from our own storage (see SocialRules.isOwnAvatar); anything else shows the initials.
            if let url, let parsed = URL(string: url), SocialRules.isOwnAvatar(parsed) {
                AsyncImage(url: parsed) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
    }

    private var placeholder: some View {
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.38, weight: .semibold)) // fixed: it fills a fixed-size avatar
            .foregroundColor(Mono.text.opacity(0.8))
    }
}
