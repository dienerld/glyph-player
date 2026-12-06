# Validação — 2026-12-06

- Analyze: sem problemas.
- Suíte comum: 308 testes aprovados; duas provas externas opt-in desativadas
  (lista real e serviço real sem sessões descartáveis configuradas).
- Prova externa executada separadamente: OTP real gerado administrativamente,
  RPCs, RLS/acesso direto recusado, contas isoladas, idempotência, revisões,
  associação de nomes/TMDB e duas réplicas SQLite com conflito e retomada.
- Todas as contas descartáveis foram removidas; nenhuma mensagem de teste foi
  enviada. Resend configurado com domínio validado; TLS e autenticação SMTP
  verificados. Entrega na caixa postal ainda não validada.
- Release Linux compilada com configuração pública de nuvem externa ao repo.
- Tela renderizada e inspecionada com dados fictícios. Fluxos de conta,
  logout e associação manual cobertos por testes de widgets.
- IDs reutilizados: checkpoints antigos arquivados e preservados sem migrar
  para o filme novo. Pausa/handoff, variantes offline e ACKs concorrentes
  cobertos por testes específicos.
- Gachiakuta sem ano: dois bancos, grupos e IDs distintos; a tela de série já
  aberta recebe o visto de E01, barra de progresso de E02 e Continuar assistindo.
  E03 permanece intocado. Histórico antigo sem associação é reaplicado do cache
  na inicialização sem conexão e sem precisar assistir novamente.
- Chaves privadas conferidas contra os arquivos alterados: nenhuma encontrada.
- Sem commits, push ou release publicada nesta tarefa. Configuração de builds
  de release preparada para variáveis/secrets do GitHub. Em tarefa posterior,
  SUPABASE_URL e SUPABASE_PUBLISHABLE_KEY foram configurados pelo GitHub CLI.
- Windows e Android não foram compilados ou testados nativamente aqui.
