import Foundation
import FirebaseAuth
import FirebaseFirestore

/// Login e perfil (users/{uid}) em tempo real: mudança de cargo ou desativação vale na hora.
@MainActor
final class Session: ObservableObject {
    enum State: Equatable {
        case checking
        case signedOut
        case loadingProfile
        case error
        case noProfile(uid: String)
        case ready(Profile)
    }

    @Published var state: State = .checking
    /// Saiu sozinho porque o login foi desativado: a tela de login explica.
    @Published var accessDisabledNotice = false

    private var authHandle: AuthStateDidChangeListenerHandle?
    private var profileListener: ListenerRegistration?

    init() {
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in self?.userChanged(user) }
        }
    }

    private func userChanged(_ user: User?) {
        profileListener?.remove()
        profileListener = nil
        guard let user else {
            state = .signedOut
            return
        }
        state = .loadingProfile
        let uid = user.uid
        profileListener = Firestore.firestore().collection("users").document(uid).addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self else { return }
                if error != nil {
                    self.state = .error
                    return
                }
                guard let snapshot, snapshot.exists, let data = snapshot.data() else {
                    self.state = .noProfile(uid: uid)
                    return
                }
                let profile = Profile(uid: uid, data: data)
                if !profile.isValid {
                    self.state = .noProfile(uid: uid)
                } else if !profile.active {
                    // Desativado pelo Administrativo: sai sozinho (igual ao site e ao Android).
                    self.accessDisabledNotice = true
                    self.signOut()
                } else {
                    self.state = .ready(profile)
                }
            }
        }
    }

    func signOut() {
        Notifier.shared.stop()
        try? Auth.auth().signOut()
    }

    enum LoginResult {
        case success
        case needsCode(MultiFactorResolver)
        case error(String)
    }

    func signIn(email: String, password: String) async -> LoginResult {
        do {
            _ = try await Auth.auth().signIn(withEmail: email.trimmed, password: password)
            return .success
        } catch let error as NSError {
            if error.code == AuthErrorCode.secondFactorRequired.rawValue,
               let resolver = error.userInfo[AuthErrorUserInfoMultiFactorResolverKey] as? MultiFactorResolver {
                return .needsCode(resolver)
            }
            if error.code == AuthErrorCode.tooManyRequests.rawValue {
                return .error("Muitas tentativas. Aguarde alguns minutos e tente de novo.")
            }
            if error.code == AuthErrorCode.networkError.rawValue {
                return .error("Não foi possível entrar. Confira a internet.")
            }
            return .error("E-mail ou senha incorretos.")
        }
    }

    /// Conta com verificação em duas etapas: código do app autenticador.
    func resolve(_ resolver: MultiFactorResolver, code: String) async -> LoginResult {
        guard let hint = resolver.hints.first(where: { $0.factorID == "totp" }) else {
            return .error("Esta conta não tem app autenticador cadastrado.")
        }
        do {
            let assertion = TOTPMultiFactorGenerator.assertionForSignIn(withEnrollmentID: hint.uid, oneTimePassword: code.trimmed)
            _ = try await resolver.resolveSignIn(with: assertion)
            return .success
        } catch {
            return .error("Código incorreto. Confira o código atual no app autenticador.")
        }
    }
}

/// Agendamentos, vendedores e pedidos da unidade, escutados em tempo real.
@MainActor
final class AgendaStore: ObservableObject {
    /// Quantos dias para trás a agenda carrega (os em aberto vêm sempre, de qualquer data).
    static let recentDays = 60

    @Published var appointments: [Appointment] = []
    @Published var loaded = false
    @Published var failed = false
    @Published var sellers: [Seller] = []
    @Published var bookingRequests: [Appointment] = []
    @Published var trash: [Appointment] = []
    @Published var winbackCalls: [String: (Date, String)] = [:]

    private var recent: [String: Appointment] = [:]
    private var pending: [String: Appointment] = [:]
    private var listeners: [ListenerRegistration] = []
    let unitId: String
    let uid: String
    private var trashLoaded = false
    private var bookingsLoaded = false

    init(unitId: String, uid: String) {
        self.unitId = unitId
        self.uid = uid
        Notifier.shared.start(uid: uid, unitId: unitId)
        start()
    }

    /// Passa a agenda para as notificações (só depois de tudo carregado, para não avisar à toa).
    private func feedNotifier() {
        guard loaded, trashLoaded, bookingsLoaded else { return }
        Notifier.shared.process(appointments + bookingRequests + trash, uid: uid)
        Notifier.shared.scheduleLocal(appointments)
    }

    deinit { listeners.forEach { $0.remove() } }

    private func start() {
        let db = Firestore.firestore()
        let sameUnit = db.collection("appointments").whereField("unitId", isEqualTo: unitId)
        let from = isoDay(Calendar.current.date(byAdding: .day, value: -Self.recentDays, to: Date()) ?? Date())

        func list(_ snapshot: QuerySnapshot?) -> [String: Appointment] {
            Dictionary(uniqueKeysWithValues: (snapshot?.documents ?? []).map { ($0.documentID, Appointment(id: $0.documentID, data: $0.data())) })
        }

        listeners.append(sameUnit.whereField("date", isGreaterThanOrEqualTo: from).addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self else { return }
                if error != nil && snapshot == nil { self.failed = true; return }
                self.recent = list(snapshot)
                self.merge()
            }
        })
        listeners.append(sameUnit.whereField("isCompleted", isEqualTo: false).addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self else { return }
                if error != nil && snapshot == nil { self.failed = true; return }
                self.pending = list(snapshot)
                self.merge()
            }
        })
        listeners.append(sameUnit.whereField("postSaleReply", isEqualTo: "book").addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor in
                guard let self else { return }
                self.bookingRequests = list(snapshot).values.map { $0 }
                if snapshot != nil { self.bookingsLoaded = true }
                self.feedNotifier()
            }
        })
        listeners.append(sameUnit.whereField("isDeleted", isEqualTo: true).addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor in
                guard let self else { return }
                self.trash = list(snapshot).values.sorted { ($0.deletedAt ?? .distantFuture) > ($1.deletedAt ?? .distantFuture) }
                if snapshot != nil { self.trashLoaded = true }
                self.feedNotifier()
            }
        })
        listeners.append(db.collection("sellers").whereField("unitId", isEqualTo: unitId).addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor in
                self?.sellers = (snapshot?.documents ?? [])
                    .map { Seller(id: $0.documentID, name: $0.data()["name"] as? String ?? "") }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        })
        listeners.append(db.collection("winbackCalls").whereField("unitId", isEqualTo: unitId).addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor in
                var map: [String: (Date, String)] = [:]
                for doc in snapshot?.documents ?? [] {
                    let data = doc.data()
                    guard let key = data["key"] as? String else { continue }
                    map[key] = ((data["calledAt"] as? Timestamp)?.dateValue() ?? Date(), data["calledByName"] as? String ?? "")
                }
                self?.winbackCalls = map
            }
        })
    }

    private func merge() {
        appointments = pending.merging(recent) { _, new in new }.values
            .filter { !$0.isDeleted }
            .sorted { ($0.date, $0.time) < ($1.date, $1.time) }
        loaded = true
        failed = false
        feedNotifier()
    }
}
