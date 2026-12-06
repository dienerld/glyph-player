# Implantação do histórico na nuvem

A sincronização é opcional. O banco local continua sendo usado pelo player.
O envio de títulos/progresso só começa ao entrar na conta pela tela de
Configurações. Nenhuma chave de administração deve ser distribuída no app.

## Serviço

1. Aplicar `supabase/migrations/202612060001_history.sql` no projeto Supabase.
   A migração cria apenas tabelas e funções com prefixo `glyph_`.
2. Configurar SMTP próprio no Auth. Para Resend: domínio validado, remetente no
   domínio, servidor `smtp.resend.com`, porta TLS 465 e usuário `resend`; a senha
   é a chave privada do Resend. Guardá-la somente na configuração do serviço.
3. Os modelos de confirmação e magic link precisam apresentar `{{ .Token }}`,
   para o usuário digitar o código no app, sem depender de deep links no desktop.
4. Compilar passando `SUPABASE_URL` e `SUPABASE_PUBLISHABLE_KEY`. A segunda é a
   chave **publicável/anon**, sujeita às permissões do servidor. Nunca utilizar
   `service_role`, chave privada do Resend ou token da Management API no cliente.

O script `tool/verify_history_sync.py` aplica e verifica o contrato usando o
arquivo externo de token passado em `--token-file`, o projeto em `--project`
e `--deploy`. Com `--smtp-token-file` e `--sender`, também configura Resend.
Ele não imprime as chaves e remove as contas temporárias que criar.
`--build-config /caminho/fora/do/repo/config.json` salva só a configuração pública
para compilar com `flutter build linux --dart-define-from-file=...`.

O workflow de release lê a variável `SUPABASE_URL` e o secret
`SUPABASE_PUBLISHABLE_KEY` do repositório. Sem eles, a compilação funciona como
player local, com aviso de sincronização não configurada. Alterar o workflow
não publica uma release nem configura essas variáveis remotamente.

## Desenvolvimento local no Linux

As variáveis do GitHub Actions não são carregadas pelo VS Code. Para depurar
com sincronização, selecione **Glyph Linux — histórico na nuvem** e inicie
uma nova execução com F5. Esse perfil lê o arquivo externo
`~/.config/glyph-player/history-build.json`, com `SUPABASE_URL` e
`SUPABASE_PUBLISHABLE_KEY`. Não coloque o arquivo no repositório.

No terminal, a execução equivalente é:

```bash
flutter run -d linux --dart-define-from-file="$HOME/.config/glyph-player/history-build.json"
```

Encerre a execução anterior antes de iniciar esse perfil. Hot reload não altera
os valores definidos na compilação. O perfil **Glyph — apenas local** continua
disponível para executar sem o serviço.

## Identidade e dados

`history_identity.dart` produz metadados limitados e uma chave SHA-256 a partir
de tipo, título normalizado, ano e temporada/episódio. IDs e URLs do provedor
ficam somente nos vínculos SQLite. Episódios com título, temporada e número
iguais podem ser associados mesmo sem ano. Quando informado, o ano também
precisa coincidir. Filmes sem ano e episódios sem número ficam separados por um
identificador aleatório até confirmação. Séries homônimas sem ano podem exigir
uma associação TMDB para distinguir obras diferentes.
Uma associação manual é salva na conta e reaproveitada por outra lista. O ID do
TMDB só entra na identidade canônica quando confirmado explicitamente.

Após receber o histórico, a projeção atualiza o progresso local e invalida as
listas de episódios e Continuar assistindo. Uma tela de série já aberta passa
a mostrar o visto dos episódios concluídos e a barra dos parcialmente assistidos.

Associações nesta versão são por filme/episódio. Renomear uma série inteira não
associa automaticamente episódios nunca confirmados. Qualidades com os mesmos
metadados compartilham progresso; edições com cortes diferentes podem exigir
uma associação/revisão manual do ponto de retomada.

O SQLite mantém `history_bindings`, `history_shadow`, `history_aliases`,
`history_outbox`, `history_conflicts`, `history_observed` e `history_detached`. A fila é gravada na mesma transação que
o progresso/ocultação. Eventos novos substituem a pendência anterior do mesmo
conteúdo, mas um ACK só elimina o evento que foi efetivamente enviado.

Se outra lista reutilizar um ID para uma obra diferente, o vínculo antigo é
desfeito. O checkpoint anterior é arquivado localmente e preservado na fila,
sem ser aplicado ao título novo. Uma associação já confirmada pode manter o
vínculo quando apenas o nome tiver mudado.

Checkpoints sem mudança de posição/duração/estado não geram novos envios: um
aparelho pausado não disputa a retomada em outro dispositivo. Ao fechar uma
sessão sem alterações locais pendentes, a projeção adota o checkpoint remoto
que tiver chegado durante a reprodução.

O Supabase mantém revisões monotônicas por conta. Uma escrita com base antiga
retorna conflito sem modificar a posição remota; a fila local é mantida para a
escolha do usuário. Não se usa o maior minuto nem o relógio do aparelho como
critério de resolução. Eventos aceitos são idempotentes. A sessão de reprodução
ativa conserva sua revisão-base; receber uma posição remota não altera o vídeo
em andamento silenciosamente.

Tabelas têm RLS e nenhum acesso direto de anon/authenticated. RPCs executam com
`search_path` fixo, validam os campos e filtram exclusivamente por `auth.uid()`.
Tokens ficam em `flutter_secure_storage`. O serviço conhece os títulos e o
histórico: não é uma solução com criptografia de ponta a ponta.

Cada instalação fica vinculada à primeira conta. Sair remove os tokens locais
e desativa o worker, preservando banco e fila para a mesma conta. Alternar
perfis/contas no mesmo banco não faz parte desta entrega.

## Verificação

- `flutter analyze` e `flutter test`: identidade, migração, fila offline,
  concorrência com ACKs, duas réplicas, revisões, conta, ocultações e associação.
- `tool/verify_history_sync.py --live-flutter /caminho/flutter ...`: usa contas
  descartáveis no Supabase e testa o transporte Flutter real entre dois bancos
  SQLite, incluindo conflito e retomada para trás. Arquivos temporários de sessão
  ficam fora do repositório e são removidos. Esta prova exige acesso ao serviço;
  o teste correspondente fica desativado na suíte comum sem a configuração.
- O script gera/verifica OTPs administrativamente, sem enviar mensagens. SMTP
  pode ser autenticado sem enviar e-mail; entrega em caixa de entrada depende
  do provedor e deve ser confirmada por um login real do usuário.
- Android é um destino futuro. Não há nesta entrega build ou teste nativo de
  Android, nem validação manual do Windows neste computador Linux.
