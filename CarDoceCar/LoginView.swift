import SwiftUI
import FirebaseAuth

struct LoginView: View {
    @EnvironmentObject private var session: Session
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var error = ""
    @State private var busy = false
    @State private var resolver: MultiFactorResolver?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("Logo").resizable().scaledToFit().frame(width: 110, height: 110).padding(.top, 50)
                VStack(spacing: 4) {
                    Text("Agendamentos").font(.title2.bold()).foregroundColor(Brand.ink)
                    Text("Car Doce Car Auto Service").font(.subheadline).foregroundColor(Brand.muted)
                }

                VStack(alignment: .leading, spacing: 14) {
                    if resolver == nil {
                        field("E-mail") {
                            TextField("seu@email.com", text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        field("Senha") {
                            SecureField("Sua senha", text: $password)
                                .textContentType(.password)
                                .onSubmit(submit)
                        }
                    } else {
                        Text("Digite o código de 6 dígitos do seu app autenticador.")
                            .font(.subheadline).foregroundColor(Brand.text)
                        field("Código") {
                            TextField("000000", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                        }
                    }

                    if !error.isEmpty {
                        Text(error).font(.footnote).foregroundColor(Brand.danger)
                    }

                    Button(action: submit) {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text(resolver == nil ? "Entrar" : "Confirmar").font(.system(size: 16, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundColor(.white)
                        .background(Brand.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(busy)

                    if resolver != nil {
                        Button("Voltar") { resolver = nil; code = ""; error = "" }
                            .frame(maxWidth: .infinity)
                            .foregroundColor(Brand.blue)
                    }
                }
                .padding(20)
                .card()
            }
            .padding(.horizontal, 20)
        }
        .background(Brand.page.ignoresSafeArea())
        .onAppear {
            if session.accessDisabledNotice {
                error = "Seu login foi desativado. Fale com o Administrativo da sua unidade."
                session.accessDisabledNotice = false
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundColor(Brand.ink)
            content()
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(Brand.tint)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.line, lineWidth: 1))
        }
    }

    private func submit() {
        guard !busy else { return }
        error = ""
        if let resolver {
            guard code.trimmed.count == 6 else { error = "Digite os 6 números do código."; return }
            busy = true
            Task {
                let result = await session.resolve(resolver, code: code)
                busy = false
                if case .error(let message) = result { error = message }
            }
            return
        }
        guard !email.trimmed.isEmpty, !password.isEmpty else { error = "Preencha o e-mail e a senha."; return }
        busy = true
        Task {
            let result = await session.signIn(email: email, password: password)
            busy = false
            switch result {
            case .success: break
            case .needsCode(let r): resolver = r
            case .error(let message): error = message
            }
        }
    }
}
