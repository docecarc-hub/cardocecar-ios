import SwiftUI

/// Ajustes das notificações deste iPhone.
struct NotificationsView: View {
    @ObservedObject private var notifier = Notifier.shared
    @Environment(\.dismiss) private var dismiss
    @State private var testSent = false

    private let leads = [15, 30, 60, 120]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard

                    section("O que avisar") {
                        toggleRow(icon: "bell.badge.fill", color: Brand.blue, title: "Mudanças na agenda",
                                  detail: "Novo agendamento, remarcado, excluído, cliente confirmou, pediu para reagendar ou quer agendar.",
                                  isOn: $notifier.changesOn)
                        Divider().overlay(Brand.line)
                        toggleRow(icon: "alarm.fill", color: Brand.amber, title: "Lembrete antes do serviço",
                                  detail: "Avisa um pouco antes de cada horário marcado.",
                                  isOn: $notifier.remindersOn)
                        if notifier.remindersOn {
                            HStack(spacing: 8) {
                                ForEach(leads, id: \.self) { m in
                                    let on = notifier.leadMinutes == m
                                    Button { notifier.leadMinutes = m } label: {
                                        Text(leadText(m))
                                            .font(.system(size: 13, weight: on ? .bold : .medium))
                                            .foregroundColor(on ? .white : Brand.blue)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(on ? Brand.blue : Brand.blueSoft)
                                            .clipShape(RoundedRectangle(cornerRadius: 9))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.leading, 46)
                        }
                        Divider().overlay(Brand.line)
                        toggleRow(icon: "sun.max.fill", color: Color(hex: 0xD99A00), title: "Resumo do dia às 7h30",
                                  detail: "Quantos serviços tem no dia e os primeiros horários.",
                                  isOn: $notifier.dailyOn)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Como funciona no iPhone", systemImage: "info.circle.fill")
                            .font(.system(size: 14, weight: .bold)).foregroundColor(Brand.ink)
                        Text("Lembretes e resumo do dia chegam na hora certa, mesmo com o app fechado.")
                        Text("Mudanças na agenda chegam na hora com o app aberto ou em segundo plano. Com o app fechado há muito tempo, chegam quando o iPhone deixa o app atualizar (pode atrasar). Para deixar mais rápido: Ajustes do iPhone → Geral → Atualização em 2º plano → ligado para Car Doce Car.")
                    }
                    .font(.system(size: 13)).foregroundColor(Brand.text)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.blueBorder))
                }
                .padding(16)
                .animation(.easeInOut(duration: 0.2), value: notifier.remindersOn)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Notificações")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() }.fontWeight(.semibold) } }
            .task { await notifier.refreshPermission() }
        }
    }

    @ViewBuilder private var statusCard: some View {
        let allowed = notifier.permission == .allowed
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: allowed ? "bell.fill" : "bell.slash.fill")
                    .font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .background(allowed ? Brand.green : Brand.danger)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(allowed ? "Notificações ligadas" : "Notificações desligadas")
                        .font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink)
                    Text(allowed ? "Este iPhone vai receber os avisos da agenda." : "Ligue para receber os avisos da agenda.")
                        .font(.system(size: 13)).foregroundColor(Brand.muted)
                }
            }
            if allowed {
                ActionButton(label: testSent ? "Enviada! Olhe o topo da tela" : "Enviar notificação de teste", systemImage: "paperplane.fill",
                             color: Brand.blue, background: Brand.blueSoft, bold: true, fullWidth: true) {
                    notifier.sendTest()
                    testSent = true
                }
            } else if notifier.permission == .denied {
                ActionButton(label: "Abrir Ajustes do iPhone", systemImage: "gearshape.fill", color: .white, background: Brand.blue, bold: true, fullWidth: true) {
                    notifier.openSystemSettings()
                }
            } else {
                ActionButton(label: "Ligar notificações", systemImage: "bell.fill", color: .white, background: Brand.blue, bold: true, fullWidth: true) {
                    Task { await notifier.requestIfNeeded() }
                }
            }
        }
        .padding(16)
        .card()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.8).foregroundColor(Brand.muted)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(16)
                .card()
        }
    }

    private func toggleRow(icon: String, color: Color, title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(color).clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Brand.ink)
                    Text(detail).font(.system(size: 12.5)).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Brand.green)
    }
}
