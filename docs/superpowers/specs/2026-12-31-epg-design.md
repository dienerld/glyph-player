# Guia de programação (EPG) no Ao vivo

Status: aprovado e implementado em 2026-12-31.

## Intenção

Saber o que está passando em cada canal sem precisar abri-lo, e o que vem depois.

## O que foi medido (lista e guia reais, 2026-12-31)

- A lista agora traz `tvg-id` preenchido em 1.243 dos 2.822 canais (em outubro vinha vazio). Não traz `url-tvg` no cabeçalho.
- O servidor tem o guia em `xmltv.php`, com o mesmo login da lista: 3,5 MB compactado (25 MB aberto), baixado em 2 s.
- 455 canais no guia, 55.762 programas, de 2 dias atrás a 5 dias à frente. Todo `tvg-id` da lista existe no guia.
- Cobertura: 1.230 canais com programa agora, 1.243 em 24 h e 1.054 em 48 h. Por isso a atualização é diária.
- Canais sem guia são quase todos adultos, rádios, 24 h e eventos por demanda. Deduzir pelo nome das variantes recuperaria só 2 canais.
- Título em todos os programas; descrição em 79%. Sem imagens. Horários em UTC. Há 222 sobreposições de horário.

## Abordagens

1. **`tvg-id` da lista + `xmltv.php` (escolhida).** Um download traz tudo; funciona offline depois; a ligação é exata.
2. **API do servidor, canal a canal.** Sempre fresca, mas é um pedido por card visível: lenta ao rolar e pesada para o servidor.
3. **Guia público de outro site, ligado pelo nome.** Serviria a listas sem guia, mas erra a ligação e envia pedidos a terceiros. Desnecessária aqui.

## O que o usuário vê

Card: nome do canal e, embaixo, o programa atual com uma barra fina de andamento. Sem guia, o card fica como hoje.

    [      logo      ]
    SporTV 2 FHD
    Décima Segunda Etapa
    ======--------

Player, junto com os controles (janela e tela cheia):

    SporTV 2 FHD
    Agora     21:30–23:00  Décima Segunda Etapa
    A seguir  23:00        Redação SporTV

Passar o mouse sobre esse texto mostra os 4 próximos programas.

Lista lateral do player: programa atual sob o nome de cada canal.

Programação do canal: um botão no card (ao passar o mouse) e na lista lateral abre um modal com tudo que o guia tem para o canal, separado por dia, a partir do programa atual.

## Como funciona

- **Ligação:** `m3u_parser` lê `tvg-id`; coluna nova `guide_id` em `streams`, criada por migração. Bancos existentes a preenchem na próxima atualização da lista.
- **Endereço:** derivado da URL da lista quando ela é `…/get.php?username=…&password=…`, trocando só o arquivo por `xmltv.php`. Outro formato: sem guia, sem erro. A URL tem credenciais: nunca aparece em log, erro ou banco.
- **Banco:** tabela `programmes(guide_id, start, stop, title)`, com horários em segundos UTC e chave `(guide_id, start)`. Guarda só programas que ainda não acabaram. A descrição ficou de fora porque nenhuma tela a mostra.
- **Importação:** em Isolate, como a lista, com leitura por eventos (pacote `xml`, já presente como dependência indireta). Troca tudo numa transação: se falhar, o guia anterior continua.
- **Quando:** ao abrir o app, se o guia tiver mais de 12 h, e depois de atualizar a lista. Em segundo plano, sem bloquear. Falha é silenciosa; Configurações mostra a data da última atualização.
- **Consulta:** uma só busca traz agora/a seguir de todos os canais, refeita a cada minuto. Em sobreposição, vale o programa que começou por último.

## Não-metas

Grade de horários com todos os canais, gravação, lembretes, reprise, busca por programa, guia de outros sites, imagens de programa. A grade é a continuação natural e usa a mesma tabela.

## Etapas

1. Parser, migração e coluna `guide_id`, com testes.
2. Endereço do guia, leitura do XMLTV e gravação, com testes de fuso, sobreposição, arquivo cortado e troca segura.
3. Atualização em segundo plano e data em Configurações.
4. Agora/a seguir nos cards (Ao vivo, categoria e busca).
5. Agora/a seguir no player e na lista lateral.
6. README, PRODUCT, changelog e site (hoje dizem "sem EPG").

## Pronto quando

- Com a lista real, mais de 1.200 canais mostram o programa atual no horário local.
- Atualizar o guia não trava a rolagem nem o vídeo.
- Sem rede ou sem guia, o app se comporta como hoje.
