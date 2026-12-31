import SwiftUI
import LocalAuthentication

/// Locks the diary behind Face ID / Touch ID (or the device passcode / Mac password), when turned on.
///
/// - Locked at launch.
/// - iPhone and iPad: locked as soon as the app goes to the background, and covered meanwhile in the app switcher.
/// - Mac: locked when the app comes back after being away (another app in front, the Mac asleep) for
///   `macTimeout` or more.
///
/// Siri can still add to today's page while locked; reading the plan aloud needs an unlocked iPhone
/// (see `DiaryIntents`).
@Observable
final class AppLock {
    static let shared = AppLock()

    private static let enabledKey = "requiresUnlock"
    #if os(macOS)
    private static let macTimeout: TimeInterval = 5 * 60
    #endif

    /// Whether the lock is turned on.
    private(set) var isEnabled: Bool
    /// Whether the diary is hidden until unlocked.
    private(set) var isLocked: Bool
    /// True while Face ID / Touch ID / the passcode is being asked for.
    private(set) var isAuthenticating = false
    /// Why the last unlock didn't work, if it failed for another reason than being cancelled.
    private(set) var failureMessage: String?

    @ObservationIgnored private var leftAt: Date?
    /// Whether the lock screen should ask for Face ID by itself when it's shown in front: once each time the
    /// diary is locked. Not again after Cancel (the Face ID prompt makes the app briefly inactive, so asking on
    /// every return to the front would bring the prompt straight back).
    @ObservationIgnored private var asksAutomatically = false

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        isEnabled = enabled
        isLocked = enabled
        asksAutomatically = enabled
    }

    /// "Face ID", "Touch ID" or "Optic ID", or the passcode/password when there's no biometrics.
    var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default:
            #if os(macOS)
            return String(localized: "Password")
            #else
            return String(localized: "Passcode")
            #endif
        }
    }

    var systemImage: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        default: return "lock"
        }
    }

    /// Whether this device can lock the app at all (it has a passcode/password or biometrics set up).
    var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Turns the lock on or off. Both need Face ID / Touch ID first, so the lock is known to work, and someone
    /// holding the unlocked device can't simply turn it off.
    func setEnabled(_ enabled: Bool) async {
        guard enabled != isEnabled else { return }
        let reason = enabled
            ? String(localized: "Turn on the lock for your diary.")
            : String(localized: "Turn off the lock for your diary.")
        guard await authenticate(reason: reason) else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        // With the lock on, Spotlight only gets the pages' titles, not their text.
        DiaryStore.shared.updateSpotlight()
    }

    /// Locks straight away (when the lock is on).
    func lock() {
        guard isEnabled else { return }
        isLocked = true
        asksAutomatically = true
    }

    /// Asks for Face ID / Touch ID / the passcode and unlocks if it's given.
    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        if await authenticate(reason: String(localized: "Unlock your diary.")) {
            isLocked = false
        }
    }

    /// Asks for Face ID when the lock screen comes to the front, if it hasn't since the diary was locked.
    func unlockAutomaticallyIfNeeded() async {
        guard asksAutomatically else { return }
        asksAutomatically = false
        await unlock()
    }

    /// Follows the app going to the background and coming back.
    func sceneChanged(to phase: ScenePhase) {
        guard isEnabled else { return }
        switch phase {
        case .background:
            #if os(iOS)
            isLocked = true
            asksAutomatically = true
            #endif
            leftAt = leftAt ?? .now
        case .inactive:
            leftAt = leftAt ?? .now
        case .active:
            #if os(macOS)
            if let leftAt, Date.now.timeIntervalSince(leftAt) >= Self.macTimeout {
                isLocked = true
                asksAutomatically = true
            }
            #endif
            leftAt = nil
        @unknown default:
            break
        }
    }

    private func authenticate(reason: String) async -> Bool {
        isAuthenticating = true
        defer { isAuthenticating = false }
        failureMessage = nil
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return false
        } catch {
            failureMessage = error.localizedDescription
            return false
        }
    }
}

/// Covers the diary while it's locked, and asks for Face ID / Touch ID when shown.
struct LockScreen: View {
    let lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "book.closed")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tint)
            Text("Dagenes")
                .font(.largeTitle.bold())
            Text("The diary is locked.")
                .foregroundStyle(.secondary)
            Button {
                Task { await lock.unlock() }
            } label: {
                Label("Unlock with \(lock.methodName)", systemImage: lock.systemImage)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(lock.isAuthenticating)
            if let message = lock.failureMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        // VoiceOver stays on the lock screen and doesn't read the diary behind it.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        // Ask straight away when the app comes to the front locked.
        .task(id: scenePhase) {
            if scenePhase == .active {
                await lock.unlockAutomaticallyIfNeeded()
            }
        }
    }
}

/// While locked: the lock screen over the window. On iPhone and iPad the window is also covered while the app
/// isn't in front (with the lock on), so the app switcher's picture doesn't show the diary.
struct AppLockModifier: ViewModifier {
    @Bindable var lock = AppLock.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            // Behind the lock screen, the diary mustn't be reachable with VoiceOver either.
            .accessibilityHidden(lock.isLocked)
            .overlay {
                if lock.isLocked {
                    LockScreen(lock: lock)
                } else if lock.isEnabled, scenePhase != .active {
                    #if os(iOS)
                    Rectangle()
                        .fill(.background)
                        .overlay {
                            Image(systemName: "book.closed")
                                .font(.system(size: 56, weight: .light))
                                .foregroundStyle(.tint)
                        }
                        .ignoresSafeArea()
                    #endif
                }
            }
            #if os(macOS)
            // The toolbar's search field and buttons would still work over the lock screen.
            .toolbar(lock.isLocked ? .hidden : .automatic, for: .windowToolbar)
            #endif
            .onChange(of: scenePhase) {
                lock.sceneChanged(to: scenePhase)
            }
    }
}

/// "Lock Now", for when the lock is on.
struct AppLockNowButton: View {
    let lock = AppLock.shared

    var body: some View {
        Button("Lock Now", systemImage: "lock") { lock.lock() }
            .disabled(!lock.isEnabled)
    }
}

/// The menu item that turns the lock on and off: "Lock with Face ID".
struct AppLockToggle: View {
    @Bindable var lock = AppLock.shared

    var body: some View {
        Toggle(isOn: Binding(
            get: { lock.isEnabled },
            set: { enabled in Task { await lock.setEnabled(enabled) } }
        )) {
            Label("Lock with \(lock.methodName)", systemImage: lock.systemImage)
        }
        .disabled(!lock.isAvailable)
    }
}
