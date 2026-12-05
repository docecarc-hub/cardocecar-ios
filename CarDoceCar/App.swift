import SwiftUI
import FirebaseCore
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FirebaseApp.configure()
        Notifier.shared.setUp()
        // Precisa ser registrado antes do fim da abertura do app.
        Notifier.registerBackgroundTask()
        return true
    }
}

@main
struct CarDoceCarApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.light)
                .tint(Brand.blue)
        }
        .onChange(of: phase) { phase in
            if phase == .background { Notifier.scheduleBackgroundRefresh() }
            if phase == .active { Task { await Notifier.shared.refreshPermission() } }
        }
    }
}

/// Mesmo fluxo do site e do Android: login → perfil → agenda.
struct RootView: View {
    @StateObject private var session = Session()

    var body: some View {
        Group {
            switch session.state {
            case .checking, .loadingProfile:
                SplashView()
            case .signedOut:
                LoginView()
            case .error:
                AccessView(title: "Não foi possível carregar", message: "Confira a internet e abra o app de novo.")
            case .noProfile:
                AccessView(title: "Acesso não liberado", message: "Seu login ainda não foi liberado. Peça ao Administrativo da sua unidade.")
            case .ready(let profile):
                AgendaView(profile: profile)
                    .id(profile.uid + (profile.unitId ?? ""))
            }
        }
        .environmentObject(session)
    }
}

enum Brand {
    static let blue = Color(hex: 0x001969)
    static let blueSoft = Color(hex: 0xEEF1FB)
    static let blueBorder = Color(hex: 0xCFD6EE)
    static let ink = Color(hex: 0x171F46)
    static let text = Color(hex: 0x2B3350)
    static let muted = Color(hex: 0x6B7280)
    static let line = Color(hex: 0xE3E6EF)
    static let lineStrong = Color(hex: 0xCFD4E2)
    static let surface = Color.white
    static let page = Color(hex: 0xF3F5FA)
    static let tint = Color(hex: 0xF6F8FD)
    static let danger = Color(hex: 0xC62828)
    static let dangerSoft = Color(hex: 0xFDECEB)
    static let amber = Color(hex: 0xB45309)
    static let amberSoft = Color(hex: 0xFEF3E2)
    static let green = Color(hex: 0x0F7A4A)
    static let greenSoft = Color(hex: 0xE6F6EE)
    static let whats = Color(hex: 0x128C4A)
    static let whatsSoft = Color(hex: 0xE8F8EE)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Cartão branco com borda e sombra leve (igual ao site).
struct CardStyle: ViewModifier {
    var border: Color = Brand.line
    func body(content: Content) -> some View {
        content
            .background(Brand.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(border, lineWidth: 1))
            .shadow(color: Color(hex: 0x171F46).opacity(0.06), radius: 6, y: 2)
    }
}

extension View {
    func card(border: Color = Brand.line) -> some View { modifier(CardStyle(border: border)) }
}

struct Pill: View {
    let text: String
    let color: Color
    let background: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(background)
            .clipShape(Capsule())
    }
}

/// Botão pequeno do cartão (.action-button).
struct ActionButton: View {
    let label: String
    var systemImage: String?
    var color: Color = Brand.text
    var background: Color = .clear
    var border: Color = .clear
    var bold = false
    var fullWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)) }
                Text(label).font(.system(size: 13, weight: bold ? .semibold : .medium))
            }
            .foregroundColor(color)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image("Logo").resizable().scaledToFit().frame(width: 120, height: 120)
            ProgressView().tint(Brand.blue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.page)
    }
}

struct AccessView: View {
    @EnvironmentObject private var session: Session
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image("Logo").resizable().scaledToFit().frame(width: 96, height: 96)
            Text(title).font(.title3.bold()).foregroundColor(Brand.ink)
            Text(message).font(.subheadline).foregroundColor(Brand.muted).multilineTextAlignment(.center)
            Button("Sair") { session.signOut() }
                .buttonStyle(.borderedProminent)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.page)
    }
}
