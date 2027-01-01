# Changelog

## 0.8.0 - 2027-01-01

- **Guia de programação no Ao vivo:** os canais mostram o programa que está no ar, com o andamento, e o player mostra também o que vem a seguir, com os 4 próximos ao passar o mouse. O botão **Programação**, no card e na lista lateral do player, abre a lista completa do canal. O guia vem do mesmo servidor da sua lista, quando ele oferece, e se atualiza sozinho. **Depois de instalar esta versão, atualize a lista uma vez** em Configurações para ligar os canais ao guia.
- **Áudio e legendas em filmes e séries:** um botão novo na barra do player, também em tela cheia, lista os idiomas de áudio e as legendas que vêm no arquivo. O app lembra a escolha e a aplica aos próximos filmes e episódios. Legendas em imagem, comuns em cópias de Blu-ray e DVD, também aparecem.

## 0.7.2 - 2026-12-31

- **Próximo episódio também em tela cheia:** o aviso "A seguir", no último minuto, e a contagem para o próximo episódio agora aparecem em tela cheia.
- **Atalhos do player funcionam desde a abertura:** em janela, os filmes e séries ignoravam o teclado, e o ao vivo ignorava espaço e `M`. Agora todos respondem em janela e em tela cheia, e segurar uma tecla como `F` ou espaço não repete a ação.
- **Episódio não continua tocando ao voltar:** sair de um filme ou episódio deixava o vídeo rodando em segundo plano, e cada novo episódio aberto somava mais um player. Agora ele é encerrado ao voltar.

## 0.7.1 - 2026-12-06

- **Novidades após atualização:** na primeira abertura depois de atualizar, o app exibe um modal com as alterações da nova versão.

## 0.7.0 - 2026-12-06

- **Episódios sincronizados nas telas:** marcações de assistido, progresso e Continuar assistindo refletem o histórico recebido de outro dispositivo. Episódios com mesmo título, temporada e número são associados mesmo quando a lista não informa o ano.

- **Histórico na nuvem (opcional):** conta com código por e-mail, fila local que funciona offline, retomada entre Linux e Windows, associações de nomes/TMDB e resolução explícita de conflitos. Progresso, conclusão e ocultações de Continuar assistindo acompanham a conta; URLs, credenciais e arquivos baixados permanecem locais. Compilações precisam da configuração do Supabase.

- **Remover downloads:** clique em **Baixado** e confirme **Remover download** para apagar a cópia local de um filme ou episódio. O título, o histórico e os favoritos são preservados, e o botão volta a **Baixar**.

- **Baixar filmes e episódios:** arquivos diretos salvos em Downloads/Glyph Player, com progresso, cancelamento e até dois downloads simultâneos. Assistir usa o arquivo local após concluir. HLS/DASH não são suportados; transferências interrompidas podem ser iniciadas novamente.


## 0.6.0 - 2026-10-24

- **Versões de um canal ficam juntas:** "ESPN FHD" e "ESPN H265" não vão mais para depois de "ESPN 10". Cada canal aparece seguido das suas versões, na ordem SD, HD, FHD, 4K e H265, e as marcadas com [L] vêm por último.

- **Indicador de carregamento no player:** ao abrir ou trocar de canal, filme ou episódio, um círculo de carregamento aparece no lugar da tela preta até o vídeo começar, e volta se a transmissão parar para carregar. Também aparece em tela cheia.
- **Nova tentativa automática ao abrir:** se o servidor recusar a conexão ou não começar a mandar o vídeo em 15 segundos, o player tenta de novo, até 3 vezes, e mostra na tela qual tentativa está em andamento. Se as 3 falharem, aparece o aviso "Não foi possível abrir" com o botão **Tentar de novo**.
- **Reconexão automática no ao vivo:** se a transmissão cair, congelar ou ficar repetindo o mesmo trecho por 15 segundos, o player reconecta sozinho, com até 3 tentativas mostradas na tela ("Reconectando: tentativa 1 de 3"). Pausar não dispara a reconexão, e filmes e séries não são afetados.
- **Transmissões não travam mais quando a rede oscila:** o player esperava só 5 segundos por dados do servidor. Se a pausa passasse disso, o ao vivo congelava no último quadro e não voltava, e filmes ou episódios contavam como terminados. Agora ele espera até 60 segundos e continua de onde parou.

## 0.5.0 - 2026-10-20

- **Ordenação de filmes e séries:** seletor nas categorias com Adicionados recentes, A → Z e Z → A. A escolha fica salva.
- **Grades carregam aos poucos:** filmes e séries mostram 60 itens por vez e carregam mais conforme a rolagem, em vez de carregar a categoria inteira.
- **Busca em filmes e séries:** campo de busca nas telas de Filmes e de Séries, que procura em todas as categorias, e dentro de uma categoria ou distribuidora, só nela. Ignora acentos e maiúsculas. Com uma ou duas letras, mostra os títulos que começam por elas; a partir de três, acha qualquer trecho do título.
- **Metadados do TMDB (opcional):** com uma chave gratuita da API do TMDB colada em Configurações, a grade de filmes mostra pôster (quando a lista não traz) e nota, e um clique no filme abre os detalhes na própria lista, logo abaixo da linha dele, com ano, nota, sinopse e o botão **Assistir** (Esc ou o mesmo clique fecham). Séries mostram nota e sinopse. Continuar assistindo e Recentes continuam abrindo o player direto. Os resultados ficam em cache local, com o botão **Limpar cache de metadados**. Sem a chave, nada muda e nada sai do computador; com ela, só os títulos e anos que você navega são enviados ao TMDB.

## 0.4.2 - 2026-10-13

- **Listas com URL `/play/<token>`:** o app passa a ler listas em que o tipo não vem no caminho da URL. `/play/<token>/ts` é ao vivo; `/play/<token>` com `SxxExx` no nome é série; os demais são filmes. O formato com `/live/`, `/movie/` e `/series/` continua funcionando. A seção "Formatos de lista aceitos" do README explica os dois padrões.

## 0.4.1 - 2026-10-13

- **Tela cheia com `F`:** a tecla `F` entra e sai da tela cheia no Ao vivo e em filmes e séries, igual ao botão.

## 0.4.0 - 2026-10-13

Atualização automática.

- **Atualização automática:** ao abrir, o app verifica se há versão nova e mostra um aviso com **Atualizar e reiniciar**. Em **Configurações → Atualizações** você vê a versão atual e verifica na hora.
  - Instalado na sua pasta (script do Linux ou `.tar.gz` extraído): baixa, troca os arquivos e reabre.
  - Windows instalado pelo `setup.exe`: baixa e executa o instalador em modo silencioso.
  - `.deb`, Arch e `.zip` portátil: o botão abre a página da release.
- **Linux:** `linux/install.sh` instala na pasta do usuário, sem `sudo`, para o app poder se atualizar.
- **Player:** a lista de canais lateral só abre quando o mouse fica 300 ms na borda direita, sem cobrir o botão de tela cheia.
- **Recentes:** guarda só os 20 últimos canais; remover um não traz de volta os mais antigos.

## 0.3.0 - 2026-10-13

Ao vivo mais fácil de navegar.

- **Ao vivo:** seletor **Linhas | Categorias** (a escolha fica salva). Em Categorias, você escolhe a categoria/emissora primeiro e só então vê os canais.
- **Ordem dos canais:** ordem natural pelo nome (10, 11, 20, 100 em vez de 10, 100, 101, 20).
- **Mouse:** as linhas horizontais agora rolam arrastando com o mouse, não só no touchpad.
- **Player:** a lista lateral abre centralizada no canal que está tocando e acompanha a troca de canal.

## 0.2.0 - 2026-10-07

Instaladores.

- **Windows:** instalador `-setup.exe` (Arquivos de Programas, atalho no Menu Iniciar, desinstalador). O `.zip` continua como versão portátil.
- **Debian/Ubuntu:** pacote `.deb` (`/opt/glyph-player`, comando `glyph_player` e entrada no menu).
- **Arch Linux:** `PKGBUILD` em `linux/arch/`.

## 0.1.0 - 2026-10-06

Primeira versão.

- **Ao vivo:** canais por categoria, busca, recentes, favoritos, troca de canal com ↑/↓ e painel lateral. Entradas "ao vivo" que são vídeos permitem avançar e voltar 10 s.
- **Filmes:** categorias, grade por gênero, busca, favoritos, "Continuar assistindo" e retomada de onde parou.
- **Séries:** por distribuidora, depois série → temporada → episódio. Favoritos, "Continuar assistindo", episódio anterior/próximo e auto-avançar.
- **Listas:** remover itens de "Recentes" e "Continuar assistindo"; conteúdo adulto oculto por padrão.
- **Lista grande sem travar:** importação em segundo plano de listas M3U_plus de 50 MB ou mais, num banco local com busca.
- **Miniaturas salvas em disco** (limite de 400 MB).
- **Identidade Glyph:** ícone, paleta e fontes da marca.
- Linux e Windows. Dados só locais; a URL da lista fica no cofre de senhas do sistema.
