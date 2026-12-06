# Contrato

SQLite contém vínculos locais (type/id -> content_key), cópia das revisões
remotas, fila coalescida por conteúdo e conflitos. Dados são particionados por
usuário; a primeira conta vincula a instalação. Conteúdo canônico usa somente
metadados normalizados (incluindo ano/temporada/episódio); IDs TMDB só são
confirmados manualmente, pois a busca existente escolhe o primeiro resultado.
Aliases de metadados são sincronizados; comparação aproximada apenas sugere.
Para episódios, título normalizado, temporada e número bastam sem ano. Um ano
informado continua diferenciando obras homônimas; filmes exigem ano ou associação.
A projeção atualiza também a tela da série (visto/progresso) e Continuar assistindo,
inclusive quando já abertos. Na inicialização, reaplica o histórico em cache.

Supabase Auth REST fornece OTP e renovação de sessão. Tokens ficam no cofre;
URL e chave publicável são parâmetros de compilação. Nenhuma chave de
administração integra o app ou o repositório.

RPC push valida payload e usa expected_revision + event_id. Escritas por conta
são serializadas e recebem revisão monotônica; pull pagina por essa revisão.
Aliases não usam IDs do provedor. Conflitos preservam a fila local; escolher
local gera novo evento baseado na revisão atual; escolher nuvem aplica sua
cópia no banco e descarta somente a pendência escolhida.

Gravações em voo têm event_id: um ACK não apaga alterações feitas depois do
envio. O player registra sessões; pull não substitui a projeção de uma sessão
ativa e a próxima gravação detecta uma revisão remota concorrente. Mudanças
locais depois de um ACK próprio herdam a revisão aceita, sem falso conflito.

O worker roda a cada 30 s, ao entrar/voltar ao app e por comando. A gravação
local já existente continua a cada 10 s. Aplicação de dados remotos não gera
nova fila. Importar outra lista reaplica aliases e histórico remoto disponível.
