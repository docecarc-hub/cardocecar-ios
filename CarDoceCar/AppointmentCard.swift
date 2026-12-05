import SwiftUI

/// Ações do cartão (nil = não aparece para este cargo).
struct CardActions {
    var onToggleComplete: (() -> Void)?
    var onToggleStar: (() -> Void)?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?
    var onWhatsApp: (() -> Void)?
    var onSendReminder: (() -> Void)?
}

/// Cartão de agendamento, igual ao do site e do Android.
struct AppointmentCard: View {
    let a: Appointment
    let todayIso: String
    let now: Date
    let actions: CardActions

    private var isDone: Bool { a.isCompleted }
    private var isOverdue: Bool { !isDone && a.date < todayIso }
    private var timePassed: Bool { !isDone && a.date == todayIso && !a.time.isEmpty && a.time <= hhmm(now) }
    private var stripe: Color { isDone ? Brand.green : isOverdue ? Brand.danger : Brand.blue }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(a.time.isEmpty ? "--:--" : a.time)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(isDone ? Brand.muted : isOverdue ? Brand.danger : Brand.blue)
                    .frame(minWidth: 56, minHeight: 40)
                    .padding(.horizontal, 6)
                    .background(isDone ? Brand.greenSoft : isOverdue ? Brand.dangerSoft : Brand.blueSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 0) {
                    if a.priceCents > 0 || a.isStarred || actions.onToggleStar != nil {
                        HStack {
                            if a.priceCents > 0 {
                                Text(formatBRL(a.price))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Brand.green)
                                    .padding(.horizontal, 10).padding(.vertical, 3)
                                    .background(Brand.greenSoft).clipShape(Capsule())
                                    .opacity(isDone ? 0.75 : 1)
                            }
                            Spacer()
                            if actions.onToggleStar != nil || a.isStarred {
                                Button { actions.onToggleStar?() } label: {
                                    Image(systemName: a.isStarred ? "star.fill" : "star")
                                        .font(.system(size: 19))
                                        .foregroundColor(a.isStarred ? Color(hex: 0xFBBF24) : Color(hex: 0x7E858E))
                                }
                                .buttonStyle(.plain)
                                .disabled(actions.onToggleStar == nil)
                            }
                        }
                        .padding(.bottom, 6)
                    }

                    // Nome + situação.
                    VStack(alignment: .leading, spacing: 6) {
                        Text(a.client.isEmpty ? "Sem nome" : a.client)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(isDone ? Brand.muted : Brand.ink)
                        if isDone {
                            let at = a.completedAt.map { formatDate($0, "dd/MM 'às' HH:mm") }
                            Pill(text: at.map { "Concluído · \($0)" } ?? "Concluído", color: Brand.green, background: Brand.greenSoft)
                        } else if isOverdue {
                            Pill(text: "Aguardando confirmação", color: Brand.danger, background: Brand.dangerSoft)
                        } else if timePassed {
                            Pill(text: "Horário passou", color: Brand.amber, background: Brand.amberSoft)
                        }
                    }

                    // Carro, serviço, vendedor, telefone.
                    VStack(alignment: .leading, spacing: 6) {
                        if !a.car.isEmpty { info("car.fill", a.car) }
                        if !a.service.isEmpty { info("wrench.and.screwdriver.fill", a.service) }
                        if !a.sellerName.isEmpty { info("person.fill", "Vendedor: \(a.sellerName)", muted: true) }
                        if !a.phone.isEmpty { info("phone.fill", formatPhone(a.phone), muted: true) }
                    }
                    .padding(.top, 10)
                    .opacity(isDone ? 0.75 : 1)

                    if !a.description.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "note.text").font(.system(size: 13)).foregroundColor(Color(hex: 0x8A93AB))
                            Text(a.description).font(.system(size: 13)).foregroundColor(Color(hex: 0x4B5563))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(isDone ? Brand.surface : Brand.tint)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isDone ? Brand.line : .clear))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 12)
                        .opacity(isDone ? 0.75 : 1)
                    }

                    // Lembrete do WhatsApp e resposta do cliente.
                    if !isDone {
                        WhatsAppStrip(a: a, now: now, onReschedule: actions.onEdit)
                    }
                }
            }

            footer
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.top, 14).padding(.bottom, 12)
        .background(a.isStarred ? Color(hex: 0xFFFDF6) : isDone ? Brand.tint : Brand.surface)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 4).fill(stripe).frame(width: 4).padding(.vertical, 14)
        }
        .card(border: a.isStarred ? Color(hex: 0xF3D58A) : Brand.line)
    }

    @ViewBuilder private var footer: some View {
        let hasFooter = actions.onToggleComplete != nil || actions.onEdit != nil || actions.onWhatsApp != nil ||
            actions.onDelete != nil || actions.onSendReminder != nil
        if hasFooter {
            Divider().overlay(Brand.line).padding(.top, 14).padding(.bottom, 12)

            if let toggle = actions.onToggleComplete {
                if isDone {
                    ActionButton(label: "Reabrir", color: Brand.muted, background: Brand.surface, border: Brand.lineStrong, fullWidth: true, action: toggle)
                } else {
                    ActionButton(label: isOverdue ? "Confirmar realizado" : "Serviço realizado", systemImage: "checkmark",
                                 color: .white, background: Brand.green, bold: true, fullWidth: true, action: toggle)
                }
                Spacer().frame(height: 10)
            }

            HStack(spacing: 6) {
                if let whats = actions.onWhatsApp {
                    ActionButton(label: isDone ? "Carro pronto" : isClientConfirmed(a) ? "Conversar" : "Confirmar",
                                 systemImage: "message.fill", color: Brand.whats, background: Brand.whatsSoft, action: whats)
                }
                if let edit = actions.onEdit {
                    ActionButton(label: "Editar", systemImage: "pencil", color: Brand.blue, action: edit)
                }
                let remind = isDone || a.date < todayIso ? nil : actions.onSendReminder
                if remind != nil || actions.onDelete != nil {
                    Menu {
                        if let remind {
                            Button {
                                remind()
                            } label: {
                                Label(a.whatsApp.reminderFor == a.slotKey ? "Reenviar lembrete ao cliente" : "Enviar lembrete ao cliente agora",
                                      systemImage: "paperplane")
                            }
                        }
                        if let delete = actions.onDelete {
                            Button(role: .destructive, action: delete) { Label("Excluir", systemImage: "trash") }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(Brand.muted)
                            .frame(width: 36, height: 36)
                    }
                }
            }
        }
    }

    private func info(_ icon: String, _ text: String, muted: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(Color(hex: 0x8A93AB)).frame(width: 16)
            Text(text).font(.system(size: muted ? 13 : 14)).foregroundColor(muted ? Brand.muted : Brand.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Faixa do WhatsApp

private struct TonePalette {
    let accent: Color, background: Color, border: Color, ink: Color
}

private func palette(_ tone: WhatsTone) -> TonePalette {
    switch tone {
    case .info: return TonePalette(accent: Color(hex: 0x128C4A), background: Color(hex: 0xF3FBF6), border: Color(hex: 0xCDEBD9), ink: Color(hex: 0x0F5132))
    case .ok: return TonePalette(accent: Color(hex: 0x15803D), background: Color(hex: 0xECFAF1), border: Color(hex: 0xB8E6C9), ink: Color(hex: 0x14532D))
    case .warn: return TonePalette(accent: Color(hex: 0xB45309), background: Color(hex: 0xFFF7EA), border: Color(hex: 0xF6D9A8), ink: Color(hex: 0x7A3B00))
    case .fail: return TonePalette(accent: Color(hex: 0xC62828), background: Color(hex: 0xFDF0EF), border: Color(hex: 0xF5C6C2), ink: Color(hex: 0x8A1C1C))
    }
}

/// Faixa "WhatsApp do cliente" (igual à do site): etapa do lembrete e resposta do cliente.
struct WhatsAppStrip: View {
    let a: Appointment
    let now: Date
    let onReschedule: (() -> Void)?

    var body: some View {
        if let state = whatsAppState(a, now: now) {
            let p = palette(state.tone)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: icon(state.tone))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(p.accent)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.title).font(.system(size: 14, weight: .bold)).foregroundColor(p.ink)
                        Text(state.detail).font(.system(size: 12.5)).foregroundColor(Brand.muted).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }

                // Etapas só enquanto espera a resposta.
                if state.tone == .info && (0...2).contains(state.step) {
                    Divider().overlay(p.border).padding(.vertical, 8)
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(reminderSteps.enumerated()), id: \.offset) { index, label in
                            let done = index <= state.step
                            VStack(spacing: 4) {
                                HStack(spacing: 0) {
                                    Rectangle().fill(index == 0 ? .clear : done ? p.accent : Brand.lineStrong).frame(height: 2)
                                    Circle()
                                        .fill(done ? p.accent : Brand.surface)
                                        .overlay(Circle().stroke(done ? p.accent : Brand.lineStrong, lineWidth: 2))
                                        .frame(width: index == state.step ? 12 : 10, height: index == state.step ? 12 : 10)
                                    Rectangle().fill(index == reminderSteps.count - 1 ? .clear : index < state.step ? p.accent : Brand.lineStrong).frame(height: 2)
                                }
                                Text(label)
                                    .font(.system(size: 11, weight: index == state.step ? .bold : .medium))
                                    .foregroundColor(done ? p.ink : Brand.muted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                if state.canReschedule, let onReschedule {
                    ActionButton(label: "Remarcar", systemImage: "pencil", color: .white, background: p.accent, bold: true, fullWidth: true, action: onReschedule)
                        .padding(.top, 10)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(p.background)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.border, lineWidth: 1))
            .padding(.top, 12)
        }
    }

    private func icon(_ tone: WhatsTone) -> String {
        switch tone {
        case .info: return "message.fill"
        case .ok: return "checkmark"
        case .warn: return "calendar"
        case .fail: return "exclamationmark"
        }
    }
}
