# Sincronização do histórico

Aprovado pelo usuário em 2026-12-06: Supabase gerenciado; Linux/Windows agora,
Android no futuro; listas e nomes podem diferir. Sincronização opcional, com
SQLite continuando disponível offline. Não implementar favoritos ou arquivos
baixados nesta etapa. Não criar commits sem nova solicitação.

- H1: progresso, conclusão e ocultação de Continuar assistindo são sincronizados.
- H2: gravação do histórico e da fila é atômica; fila sobrevive ao reinício.
- H3: metadados normalizados identificam o conteúdo sem IDs/URLs do provedor;
  associação manual e TMDB confirmado pelo usuário resolvem nomes diferentes.
- H4: login por código; sessões no cofre do sistema. Separação de contas no
  servidor e na fila. Uma instalação vincula seu histórico a uma conta para
  impedir envio acidental dos dados de outra conta.
- H5: revisões de servidor e eventos idempotentes; sessões offline antigas não
  sobrescrevem outras sessões sem uma decisão do usuário.
- H6: associação persiste na conta e é reutilizada nos outros dispositivos.
- H7: login, sincronizar, pendências, conflitos e associação acessíveis nas
  configurações. Nenhuma espera de rede no player ou no fechamento do app.
- H8: RLS/RPCs isolam usuários; autenticação, credenciais da lista, caminhos e
  IDs brutos do provedor não integram o histórico enviado.

Arquivos: novos módulos data/history_identity, history_store, history_remote,
history_sync; integração em database, providers, app e vod_player_page; nova
página features/sync ligada a settings; SQL Supabase; testes e documentação.
Sucesso: testes de identidade, persistência, duas réplicas offline, conflitos,
reenvios e isolamento por conta; validação do SQL no Supabase; analyze, suíte
Flutter, build Linux. Windows e Android não podem ser declarados testados aqui.
