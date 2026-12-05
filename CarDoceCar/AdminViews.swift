import SwiftUI
import CoreImage.CIFilterBuiltins
import FirebaseAuth
import FirebaseFirestore

// MARK: - Peças comuns

/// Aviso verde (sucesso) ou vermelho (erro) dentro das telas.
struct FeedbackBox: View {
    let text: String
    let ok: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13.5))
        .foregroundColor(ok ? Brand.green : Brand.danger)
        .padding(12)
        .background(ok ? Brand.greenSoft : Brand.dangerSoft)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct InputField<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundColor(Brand.ink)
            content()
                .font(.system(size: 15))
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(Brand.tint)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.lineStrong, lineWidth: 1))
        }
    }
}

struct PrimaryButton: View {
    let label: String
    var busy = false
    var color: Color = Brand.blue
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) }
                Text(label).font(.system(size: 15, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy ? 0.8 : 1)
    }
}

private func sectionTitle(_ text: String) -> some View {
    Text(text.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.8).foregroundColor(Brand.muted).padding(.leading, 4)
}

// MARK: - Vendedores

/// Vendedores da unidade: só nomes (sem login), usados no agendamento.
struct SellersView: View {
    @ObservedObject var store: AgendaStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var feedback: (String, Bool)?
    @State private var toRemove: Seller?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("Novo vendedor")
                    VStack(alignment: .leading, spacing: 12) {
                        InputField(label: "Nome") {
                            TextField("Nome do vendedor", text: $name).textInputAutocapitalization(.words).onSubmit(add)
                        }
                        PrimaryButton(label: busy ? "Adicionando..." : "Adicionar vendedor", busy: busy, action: add)
                        if let feedback { FeedbackBox(text: feedback.0, ok: feedback.1) }
                    }
                    .padding(16).card()

                    sectionTitle("Vendedores cadastrados (\(store.sellers.count))")
                    VStack(spacing: 0) {
                        if store.sellers.isEmpty {
                            Text("Nenhum vendedor cadastrado ainda.").font(.system(size: 14)).foregroundColor(Brand.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                        }
                        ForEach(Array(store.sellers.enumerated()), id: \.element.id) { index, s in
                            if index > 0 { Divider().overlay(Brand.line) }
                            HStack(spacing: 12) {
                                Text(String(s.name.prefix(1)).uppercased())
                                    .font(.system(size: 14, weight: .bold)).foregroundColor(Brand.blue)
                                    .frame(width: 34, height: 34).background(Brand.blueSoft).clipShape(Circle())
                                Text(s.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Brand.ink)
                                Spacer()
                                Button(role: .destructive) { toRemove = s } label: {
                                    Image(systemName: "trash").font(.system(size: 14)).foregroundColor(Brand.danger)
                                        .frame(width: 36, height: 36).background(Brand.dangerSoft).clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, 14).card()
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Vendedores")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .alert("Remover vendedor?", isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } })) {
                Button("Cancelar", role: .cancel) { toRemove = nil }
                Button("Remover", role: .destructive) {
                    if let s = toRemove { remove(s) }
                    toRemove = nil
                }
            } message: {
                Text("Remover \"\(toRemove?.name ?? "")\" da lista? Os agendamentos antigos continuam com o nome dele.")
            }
        }
    }

    private func add() {
        feedback = nil
        let clean = name.trimmed
        guard !clean.isEmpty else { feedback = ("Digite o nome do vendedor.", false); return }
        guard !store.sellers.contains(where: { $0.name.trimmed.lowercased() == clean.lowercased() }) else {
            feedback = ("Já existe um vendedor com esse nome.", false); return
        }
        busy = true
        Task {
            do {
                try await AdminRepository.addSeller(unitId: store.unitId, name: clean)
                feedback = ("Vendedor \(clean) adicionado.", true)
                name = ""
            } catch {
                feedback = (AdminRepository.errorMessage(error), false)
            }
            busy = false
        }
    }

    private func remove(_ s: Seller) {
        Task {
            do {
                try await AdminRepository.removeSeller(s.id)
                feedback = ("Vendedor \(s.name) removido.", true)
            } catch {
                feedback = (AdminRepository.errorMessage(error), false)
            }
        }
    }
}

// MARK: - Usuários

/// Logins da unidade: convidar, mudar cargo, redefinir senha, desativar/reativar.
struct UsersView: View {
    let profile: Profile
    @Environment(\.dismiss) private var dismiss
    @State private var users: [Profile]?
    @State private var failed = false
    @State private var listener: ListenerRegistration?
    @State private var name = ""
    @State private var email = ""
    @State private var newRole: Role = .vendedor
    @State private var busy = false
    @State private var feedback: (String, Bool)?
    @State private var toDeactivate: Profile?

    private let roles: [Role] = [.admin, .vendedor, .operacional]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("Novo login")
                    VStack(alignment: .leading, spacing: 12) {
                        InputField(label: "Nome") { TextField("Nome da pessoa", text: $name).textInputAutocapitalization(.words) }
                        InputField(label: "E-mail (será o login)") {
                            TextField("pessoa@email.com", text: $email)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Cargo").font(.system(size: 13, weight: .medium)).foregroundColor(Brand.ink)
                            Picker("Cargo", selection: $newRole) {
                                ForEach(roles, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            Text(roleHelp(newRole)).font(.system(size: 12)).foregroundColor(Brand.muted)
                        }
                        Text("A pessoa recebe um e-mail com o link para criar a própria senha. Você não precisa saber a senha dela.")
                            .font(.system(size: 12)).foregroundColor(Brand.muted)
                        PrimaryButton(label: busy ? "Criando..." : "Criar login e enviar convite", busy: busy, action: create)
                        if let feedback { FeedbackBox(text: feedback.0, ok: feedback.1) }
                    }
                    .padding(16).card()

                    sectionTitle("Logins cadastrados")
                    if failed {
                        FeedbackBox(text: "Não foi possível carregar os usuários.", ok: false)
                    } else if let users {
                        ForEach(users, id: \.uid) { userRow($0) }
                    } else {
                        ProgressView().tint(Brand.blue).frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Usuários")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .onAppear(perform: listen)
            .onDisappear { listener?.remove(); listener = nil }
            .alert("Desativar login?", isPresented: Binding(get: { toDeactivate != nil }, set: { if !$0 { toDeactivate = nil } })) {
                Button("Cancelar", role: .cancel) { toDeactivate = nil }
                Button("Desativar", role: .destructive) {
                    if let u = toDeactivate {
                        run("Login de \(u.name) desativado.") { try await AdminRepository.updateUnitUser(u.uid, fields: ["active": false]) }
                    }
                    toDeactivate = nil
                }
            } message: {
                Text("Desativar o login de \"\(toDeactivate?.name ?? "")\"? A pessoa sai na hora e não consegue mais entrar.")
            }
        }
    }

    private func roleHelp(_ role: Role) -> String {
        switch role {
        case .admin: return "Acesso total: valores, relatórios, usuários e exclusões."
        case .vendedor: return "Lança e edita agendamentos. Não mexe em valor nem exclui."
        case .operacional: return "Só visualiza a agenda."
        }
    }

    private func listen() {
        guard listener == nil, let unitId = profile.unitId else { return }
        listener = Firestore.firestore().collection("users").whereField("unitId", isEqualTo: unitId).addSnapshotListener { snapshot, error in
            if let snapshot {
                users = snapshot.documents.map { Profile(uid: $0.documentID, data: $0.data()) }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            } else if error != nil {
                failed = true
            }
        }
    }

    private func run(_ success: String, _ work: @escaping () async throws -> Void) {
        feedback = nil
        Task {
            do { try await work(); feedback = (success, true) } catch { feedback = (AdminRepository.errorMessage(error), false) }
        }
    }

    private func create() {
        feedback = nil
        let cleanName = name.trimmed
        let cleanEmail = email.trimmed.lowercased()
        guard !cleanName.isEmpty, !cleanEmail.isEmpty else { feedback = ("Preencha nome e e-mail.", false); return }
        guard let unitId = profile.unitId else { return }
        busy = true
        Task {
            do {
                let sent = try await AdminRepository.createUnitUser(unitId: unitId, name: cleanName, email: cleanEmail, role: newRole)
                feedback = (sent
                    ? "Login de \(cleanName) criado. Enviamos para \(cleanEmail) o link para a pessoa criar a própria senha (peça para olhar também o spam)."
                    : "Login de \(cleanName) criado, mas o e-mail do convite falhou. Use \"Redefinir senha\" na lista para reenviar.", true)
                name = ""; email = ""; newRole = .vendedor
            } catch {
                feedback = (AdminRepository.errorMessage(error), false)
            }
            busy = false
        }
    }

    private func userRow(_ user: Profile) -> some View {
        let isSelf = user.uid == profile.uid
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(String(user.name.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(user.active ? Brand.blue : Brand.muted).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(user.name.isEmpty ? "Sem nome" : user.name).font(.system(size: 15, weight: .semibold))
                            .foregroundColor(user.active ? Brand.ink : Brand.muted)
                        if isSelf { Pill(text: "Você", color: Brand.blue, background: Brand.blueSoft) }
                        if !user.active { Pill(text: "Desativado", color: Brand.danger, background: Brand.dangerSoft) }
                    }
                    Text(user.email).font(.system(size: 12.5)).foregroundColor(Brand.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if isSelf {
                Text(user.role?.label ?? "").font(.system(size: 12.5, weight: .semibold)).foregroundColor(Brand.blue)
            } else {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(roles, id: \.self) { r in
                            Button {
                                if r != user.role {
                                    run("Cargo de \(user.name) alterado para \(r.label).") {
                                        try await AdminRepository.updateUnitUser(user.uid, fields: ["role": r.rawValue])
                                    }
                                }
                            } label: {
                                if r == user.role { Label(r.label, systemImage: "checkmark") } else { Text(r.label) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(user.role?.label ?? "Sem cargo").font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(Brand.blue)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Brand.blueSoft).clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    Spacer()
                    Menu {
                        Button { run("Enviamos um e-mail de redefinição de senha para \(user.email).") { try await AdminRepository.sendResetEmail(user.email) } } label: {
                            Label("Redefinir senha", systemImage: "key.fill")
                        }
                        if user.active {
                            Button(role: .destructive) { toDeactivate = user } label: { Label("Desativar login", systemImage: "person.crop.circle.badge.xmark") }
                        } else {
                            Button {
                                run("Login de \(user.name) reativado.") { try await AdminRepository.updateUnitUser(user.uid, fields: ["active": true]) }
                            } label: { Label("Reativar login", systemImage: "person.crop.circle.badge.checkmark") }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundColor(Brand.muted)
                            .frame(width: 36, height: 34)
                    }
                }
            }
        }
        .padding(14)
        .background(user.active ? Brand.surface : Color(hex: 0xF1F2F6))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.line))
    }
}

// MARK: - Segurança

/// Verificação em duas etapas com app autenticador (Google Authenticator, Microsoft Authenticator, Authy).
struct SecurityView: View {
    let profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Step { case idle, password, reauthCode(MultiFactorResolver), enroll(AdminRepository.Enrollment) }
    @State private var step: Step = .idle
    /// O que fazer depois de confirmar a senha.
    @State private var goal: Goal = .enable
    private enum Goal { case enable, disable }
    @State private var factor = AdminRepository.totpFactor()
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var feedback: (String, Bool)?
    @State private var needsVerification = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusCard
                    switch step {
                    case .idle: EmptyView()
                    case .password: passwordStep
                    case .reauthCode(let resolver): reauthCodeStep(resolver)
                    case .enroll(let e): enrollStep(e)
                    }
                    if let feedback { FeedbackBox(text: feedback.0, ok: feedback.1) }
                    if needsVerification {
                        PrimaryButton(label: "Enviar e-mail de confirmação", busy: busy) {
                            work {
                                try await AdminRepository.sendVerificationEmail()
                                feedback = ("Enviamos o e-mail de confirmação. Clique no link, saia e entre de novo, e então ative.", true)
                                needsVerification = false
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Segurança da conta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
        }
    }

    private var statusCard: some View {
        let on = factor != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: on ? "lock.shield.fill" : "lock.open.fill")
                    .font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 46, height: 46).background(on ? Brand.green : Brand.amber).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verificação em duas etapas").font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink)
                    Text(on ? "Ativada · o login pede o código do app" : "Desativada").font(.system(size: 13, weight: .medium))
                        .foregroundColor(on ? Brand.green : Brand.amber)
                }
            }
            Text("Além da senha, o login pede um código de 6 dígitos do celular (Google Authenticator, Microsoft Authenticator ou Authy). Assim, mesmo que alguém descubra a senha, não entra.")
                .font(.system(size: 13)).foregroundColor(Brand.text)
            Text("\(profile.name) · \(AdminRepository.currentEmail)").font(.system(size: 12)).foregroundColor(Brand.muted)
            if case .idle = step {
                if on {
                    PrimaryButton(label: "Desativar verificação", color: Brand.danger) { begin(.disable) }
                } else {
                    PrimaryButton(label: "Ativar verificação em duas etapas") { begin(.enable) }
                }
            }
        }
        .padding(16).card()
    }

    private var passwordStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Por segurança, confirme sua senha.").font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink)
            InputField(label: "Sua senha") { SecureField("Senha", text: $password).textContentType(.password).onSubmit(confirmPassword) }
            PrimaryButton(label: "Continuar", busy: busy, action: confirmPassword)
            cancelButton
        }
        .padding(16).card()
    }

    private func reauthCodeStep(_ resolver: MultiFactorResolver) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Digite o código atual do seu app autenticador.").font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink)
            InputField(label: "Código") { TextField("000000", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode) }
            PrimaryButton(label: "Confirmar", busy: busy) {
                work {
                    try await AdminRepository.finishReauth(resolver, code: code)
                    code = ""
                    try await afterReauth()
                }
            }
            cancelButton
        }
        .padding(16).card()
    }

    private func enrollStep(_ e: AdminRepository.Enrollment) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("1. Adicione a conta no app autenticador").font(.system(size: 14, weight: .bold)).foregroundColor(Brand.ink)
            PrimaryButton(label: "Abrir no app autenticador deste iPhone") {
                if let url = URL(string: e.qrURL) { openURL(url) { ok in
                    if !ok { feedback = ("Nenhum app autenticador encontrado. Instale o Google Authenticator ou use o QR code / a chave abaixo.", false) }
                } }
            }
            HStack(alignment: .top, spacing: 14) {
                if let qr = qrImage(e.qrURL) {
                    Image(uiImage: qr).interpolation(.none).resizable().frame(width: 130, height: 130)
                        .padding(6).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.line))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ou escaneie o QR code com outro celular, ou escolha \"inserir chave\" e digite:")
                        .font(.system(size: 12.5)).foregroundColor(Brand.text)
                    Text(e.key).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundColor(Brand.ink)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = e.key
                        feedback = ("Chave copiada.", true)
                    } label: { Label("Copiar chave", systemImage: "doc.on.doc").font(.system(size: 13, weight: .semibold)) }
                }
            }
            Divider().overlay(Brand.line)
            Text("2. Digite o código de 6 dígitos que apareceu no app").font(.system(size: 14, weight: .bold)).foregroundColor(Brand.ink)
            InputField(label: "Código") { TextField("000000", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode) }
            PrimaryButton(label: "Ativar", busy: busy, color: Brand.green) {
                guard code.trimmed.count == 6 else { feedback = ("Digite os 6 números do código.", false); return }
                work {
                    try await AdminRepository.finishTotpEnrollment(e, code: code)
                    factor = AdminRepository.totpFactor()
                    reset()
                    feedback = ("Pronto! A partir de agora o login vai pedir o código do app autenticador.", true)
                }
            }
            cancelButton
        }
        .padding(16).card()
    }

    private var cancelButton: some View {
        Button("Cancelar", action: reset).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity).padding(.top, 2)
    }

    private func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func begin(_ g: Goal) {
        goal = g
        feedback = nil
        password = ""
        code = ""
        step = .password
    }

    private func reset() {
        step = .idle
        password = ""
        code = ""
    }

    private func confirmPassword() {
        guard !password.isEmpty else { feedback = ("Digite sua senha.", false); return }
        work {
            switch try await AdminRepository.reauthenticate(password: password) {
            case .ok: try await afterReauth()
            case .needsCode(let resolver): step = .reauthCode(resolver)
            }
            password = ""
        }
    }

    private func afterReauth() async throws {
        switch goal {
        case .enable:
            step = .enroll(try await AdminRepository.startTotpEnrollment())
        case .disable:
            if let factor { try await AdminRepository.disableTotp(factor) }
            factor = AdminRepository.totpFactor()
            reset()
            feedback = ("Verificação em duas etapas desativada.", true)
        }
    }

    private func work(_ action: @escaping () async throws -> Void) {
        feedback = nil
        busy = true
        Task {
            do {
                try await action()
            } catch {
                if AdminRepository.isUnverifiedEmail(error) { needsVerification = true; reset() }
                feedback = (AdminRepository.mfaErrorMessage(error), false)
            }
            busy = false
        }
    }
}
