# Car Doce Car — app iPhone (nativo, SwiftUI)

App nativo em Swift, igual ao app Android: login (com código do autenticador), agenda em tempo real,
pedidos pelo WhatsApp, lembretes, clientes para chamar e lixeira. Usa o mesmo Firebase e o mesmo Worker.

## Gerar a IPA
GitHub → Actions → **Gerar IPA** → Run workflow (também roda sozinho a cada push).
Baixe o artefato `CarDoceCar-ipa`, extraia o `.zip` e instale o `CarDoceCar.ipa` com Sideloadly/AltStore.

A IPA sai sem assinatura; o Sideloadly assina com o seu Apple ID. Notificações push no iPhone
precisam de conta paga de desenvolvedor Apple.
