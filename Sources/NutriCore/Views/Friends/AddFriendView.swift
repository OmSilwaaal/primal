import SwiftUI

struct AddFriendView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var social = SocialService.shared
    @State private var query = ""
    @State private var problem: String?
    @State private var results: [BasicProfile] = []
    @State private var isSearching = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackdrop()
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Find people").font(.mono(12, .semibold)).tracking(0.9).textCase(.uppercase)
                            .foregroundColor(Mono.label)
                        Text("Add friends").font(.display(30)).foregroundColor(Mono.text)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .padding(.horizontal, Bento.margin)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundColor(Mono.label)
                        TextField("", text: $query, prompt: Text("Name or @username").foregroundColor(Mono.label))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                            .font(.ui(size: 17))
                            .foregroundColor(Mono.text)
                        if isSearching { ProgressView().controlSize(.small) }
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 52)
                    .vitalisGlass(Capsule())
                    .padding(.horizontal, Bento.margin)

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { profile in
                                NavigationLink(value: profile) { SearchRow(profile: profile) }
                                    .buttonStyle(SmoothButtonStyle())
                            }
                            if results.isEmpty && query.trimmingCharacters(in: .whitespaces).count >= 3 && !isSearching {
                                if let problem {
                                    EmptyState(icon: "exclamationmark.circle", title: "Search didn't work", message: problem, compact: true)
                                } else {
                                    EmptyState(icon: "person.fill.questionmark", title: "No one found",
                                               message: "Check the spelling or ask your friend for their username.", compact: true)
                                }
                            } else if (1...2).contains(query.trimmingCharacters(in: .whitespaces).count) {
                                Text("Type at least 3 characters").font(.ui(size: 14)).foregroundColor(Mono.label)
                                    .padding(.top, 24)
                            }
                        }
                        .padding(.horizontal, Bento.margin)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .navigationDestination(for: BasicProfile.self) { FriendProfileView(profile: $0) }
            .onAppear { focused = true }
        }
        .preferredColorScheme(.dark)
        // Re-runs (and cancels the previous run) on every keystroke; the sleep is the debounce.
        .task(id: query) {
            isSearching = false
            guard query.trimmingCharacters(in: .whitespaces).count >= 3 else { results = []; problem = nil; return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            isSearching = true
            let found = await social.search(query)
            guard !Task.isCancelled else { return }
            switch found {
            case .success(let people): results = people; problem = nil
            case .failure(let failure): results = []; problem = failure.message
            }
            isSearching = false
        }
    }
}

private struct SearchRow: View {
    let profile: BasicProfile
    @StateObject private var social = SocialService.shared

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(url: profile.avatarUrl, name: profile.name, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(profile.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    if profile.isPrivate {
                        Image(systemName: "lock.fill").font(.ui(size: 11)).foregroundColor(Mono.label)
                    }
                }
                Text("@\(profile.username)").font(.ui(size: 13)).foregroundColor(Mono.label)
            }
            Spacer()
            FriendActionButton(profile: profile)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}

/// Add / Requested / Accept / Friends, depending on the current relationship.
struct FriendActionButton: View {
    let profile: BasicProfile
    @StateObject private var social = SocialService.shared

    var body: some View {
        switch social.relation(to: profile.userId) {
        case .none:
            pill("Add", filled: true) { Task { await social.sendRequest(to: profile.userId) } }
        case .requestSent:
            pill("Requested", filled: false, action: nil)
        case .requestReceived(let friendship):
            pill("Accept", filled: true) { Task { await social.accept(friendship) } }
        case .friend:
            pill("Friends", filled: false, action: nil)
        }
    }

    private func pill(_ title: String, filled: Bool, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Text(title)
                .font(.ui(size: 13, weight: .semibold))
                .foregroundColor(filled ? Mono.onWhite : Mono.label)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(filled ? Mono.text : Color.white.opacity(0.1), in: Capsule())
        }
        .smoothButton()
        .disabled(action == nil)
    }
}
