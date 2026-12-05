import Foundation
import Security
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore

/// Telas do Administrativo e segurança da conta (mesmas regras do site e do Android).
enum AdminRepository {
    static var db: Firestore { Firestore.firestore() }

    private static func authCode(_ error: Error) -> AuthErrorCode? {
        let ns = error as NSError
        guard ns.domain == AuthErrorDomain else { return nil }
        return AuthErrorCode(rawValue: ns.code)
    }

    /// Mensagem amigável para os erros mais comuns.
    static func errorMessage(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == FirestoreErrorDomain && ns.code == 7 { return "Você não tem permissão para esta ação." }
        switch authCode(error) {
        case .emailAlreadyInUse:
            return "Este e-mail já tem um login cadastrado. Se a pessoa já fez parte da equipe, reative o login dela na lista."
        case .weakPassword: return "A senha precisa ter pelo menos 6 caracteres."
        case .invalidEmail: return "E-mail inválido."
        case .networkError: return "Sem conexão. Tente de novo."
        default: return "Não foi possível concluir a ação. Tente novamente."
        }
    }

    // MARK: Usuários (logins da unidade)

    /// Senha aleatória e descartável: ninguém (nem o Administrativo) fica sabendo dela.
    private static func randomPassword() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String($0, radix: 36) }.joined() + "Aa1!"
    }

    /// Segundo app do Firebase, só para criar logins sem deslogar quem está usando.
    private static func secondaryAuth() -> Auth {
        if let app = FirebaseApp.app(name: "secondary") { return Auth.auth(app: app) }
        if let options = FirebaseApp.app()?.options {
            FirebaseApp.configure(name: "secondary", options: options)
        }
        return FirebaseApp.app(name: "secondary").map { Auth.auth(app: $0) } ?? Auth.auth()
    }

    /// Cria um login por CONVITE: a pessoa recebe por e-mail o link para criar a própria senha.
    /// Devolve false se a conta foi criada mas o e-mail falhou.
    static func createUnitUser(unitId: String, name: String, email: String, role: Role) async throws -> Bool {
        let secondary = secondaryAuth()
        defer { try? secondary.signOut() }
        let created = try await secondary.createUser(withEmail: email, password: randomPassword())
        do {
            try await db.collection("users").document(created.user.uid).setData([
                "name": name, "email": email, "role": role.rawValue, "unitId": unitId, "active": true,
                "createdAt": FieldValue.serverTimestamp(), "updatedAt": FieldValue.serverTimestamp(),
            ])
        } catch {
            // Se o perfil não foi salvo, não deixa uma conta "órfã" no Authentication.
            try? await created.user.delete()
            throw error
        }
        do {
            try await Auth.auth().sendPasswordReset(withEmail: email)
            return true
        } catch {
            return false
        }
    }

    static func updateUnitUser(_ uid: String, fields: [String: Any]) async throws {
        var data = fields
        data["updatedAt"] = FieldValue.serverTimestamp()
        try await db.collection("users").document(uid).updateData(data)
    }

    static func sendResetEmail(_ email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    // MARK: Vendedores

    static func addSeller(unitId: String, name: String) async throws {
        _ = try await db.collection("sellers").addDocument(data: [
            "name": name.trimmed, "unitId": unitId, "createdAt": FieldValue.serverTimestamp(),
        ])
    }

    static func removeSeller(_ id: String) async throws {
        try await db.collection("sellers").document(id).delete()
    }

    // MARK: Verificação em duas etapas (app autenticador)

    static let appName = "Car Doce Car"

    static var currentEmail: String { Auth.auth().currentUser?.email ?? "" }

    static func totpFactor() -> MultiFactorInfo? {
        Auth.auth().currentUser?.multiFactor.enrolledFactors.first { $0.factorID == "totp" }
    }

    enum Reauth { case ok, needsCode(MultiFactorResolver) }

    /// Confirma a senha (o Firebase exige login recente para mexer na segurança).
    static func reauthenticate(password: String) async throws -> Reauth {
        guard let user = Auth.auth().currentUser else { throw NSError(domain: "app", code: 0) }
        let credential = EmailAuthProvider.credential(withEmail: user.email ?? "", password: password)
        do {
            _ = try await user.reauthenticate(with: credential)
            return .ok
        } catch let error as NSError {
            if error.code == AuthErrorCode.secondFactorRequired.rawValue,
               let resolver = error.userInfo[AuthErrorUserInfoMultiFactorResolverKey] as? MultiFactorResolver {
                return .needsCode(resolver)
            }
            throw error
        }
    }

    static func finishReauth(_ resolver: MultiFactorResolver, code: String) async throws {
        guard let hint = resolver.hints.first(where: { $0.factorID == "totp" }) else { throw NSError(domain: "app", code: 0) }
        let assertion = TOTPMultiFactorGenerator.assertionForSignIn(withEnrollmentID: hint.uid, oneTimePassword: code.trimmed)
        _ = try await resolver.resolveSignIn(with: assertion)
    }

    struct Enrollment {
        let secret: TOTPSecret
        let key: String
        let qrURL: String
    }

    /// Passo 1: gera o segredo para o app autenticador.
    static func startTotpEnrollment() async throws -> Enrollment {
        guard let user = Auth.auth().currentUser else { throw NSError(domain: "app", code: 0) }
        let session = try await user.multiFactor.session()
        let secret = try await TOTPMultiFactorGenerator.generateSecret(with: session)
        return Enrollment(secret: secret, key: secret.sharedSecretKey(),
                          qrURL: secret.generateQRCodeURL(withAccountName: user.email ?? "", issuer: appName))
    }

    /// Passo 2: confirma com o código que o app autenticador mostra.
    static func finishTotpEnrollment(_ enrollment: Enrollment, code: String) async throws {
        guard let user = Auth.auth().currentUser else { throw NSError(domain: "app", code: 0) }
        let assertion = TOTPMultiFactorGenerator.assertionForEnrollment(with: enrollment.secret, oneTimePassword: code.trimmed)
        try await user.multiFactor.enroll(with: assertion, displayName: "App autenticador")
    }

    static func disableTotp(_ factor: MultiFactorInfo) async throws {
        try await Auth.auth().currentUser?.multiFactor.unenroll(with: factor)
    }

    static func sendVerificationEmail() async throws {
        try await Auth.auth().currentUser?.sendEmailVerification()
    }

    static func isUnverifiedEmail(_ error: Error) -> Bool { authCode(error) == .unverifiedEmail }

    static func mfaErrorMessage(_ error: Error) -> String {
        switch authCode(error) {
        case .invalidVerificationCode, .invalidCredential: return "Código ou senha incorretos. Confira e tente de novo."
        case .wrongPassword: return "Senha incorreta."
        case .requiresRecentLogin: return "Por segurança, confirme sua senha."
        case .unverifiedEmail: return "Antes de ativar, confirme seu e-mail."
        case .operationNotAllowed, .adminRestrictedOperation:
            return "A verificação em duas etapas ainda não foi ativada no projeto Firebase."
        case .tooManyRequests: return "Muitas tentativas. Aguarde alguns minutos."
        case .networkError: return "Sem conexão. Tente de novo."
        default: return "Não foi possível concluir. Tente novamente."
        }
    }
}
