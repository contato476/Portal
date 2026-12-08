# Sistema de gestão (Jenneffer Prazeres)

## Objetivo
Sistema interno de gestão do meu negócio: projetos, tarefas, tempo, CRM, financeiro, contratos, agendamento, marketing, automações, novidades dos formulários e o Playbook comercial. Inclui o portal do cliente (admin.html e portal.html).

## Cliente
Projeto meu (uso interno, só admin entra nas telas de gestão).

## Identidade visual
O sistema já tem tema próprio, e as telas novas seguem ele (não o padrão #00d286/#242637):
- Fundo escuro: #0D1117, #161B22, #21262D. Bordas #30363D.
- Verde: #1A7A4A e #22A060. Textos #E6EDF3, #8B949E, #6E7681.
- Fontes: DM Sans (texto) e Cormorant Garamond (títulos).
- Ícones: SVG no estilo Lucide, desenhados direto no código.
- Tudo em `assets/shared.css`.

## Stack
- HTML + JavaScript puro, uma página por módulo. Funções puras em `assets/helpers.js`; conexão, login e menu em `assets/shared.js`.
- Supabase (banco, auth). Projeto `jvtjhfganuuefswbnbrk`.
- Vercel: publica sozinho a cada push no `main`. Funções serverless em `api/`.
- Scripts do banco em `sql/`, numerados. Cada um roda uma vez no SQL Editor do Supabase.

## Links
- Repositório: https://github.com/contato476/Portal
- Mãos na IA (formulários): https://maosnaia.jpgestaodescomplicada.com/painel
- Portal da mentoria: https://mentoria.jpgestaodescomplicada.com/entrar (usa o mesmo banco, tabelas `mn_`)

## Segurança
- Toda tela de gestão chama `requireAdmin()`, e o banco garante com RLS `public.is_admin()` em todas as tabelas.
- Páginas com `noindex`.

## Módulos recentes
- **CRM** (`crm.html`): funil Novo, Contato, Reunião agendada, Proposta, Negociação, Fechado, Perdido. A etapa Reunião agendada entrou em 21/10/2026 (`sql/31`).
- **Playbook** (`playbook.html`, `sql/32_playbook.sql`), 21/10/2026:
  - Copys: mensagens prontas separadas por serviço, canal, momento e tipo. Botão copiar, campos [entre colchetes] destacados, fixar, arquivar e lixeira.
  - Jornadas: etapas de cada serviço em ordem, com "quando", etapa do CRM e as copys da etapa.
  - Sistemas: atalhos para os outros sistemas com números (mentoria: tabelas `mn_`; Mãos na IA: tabela `novidades`).
  - Listas: serviços, canais, momentos e tipos editáveis na tela. Item em uso só arquiva.
  - Histórico de alterações em `pb_historico` (gatilho no banco).
  - Serviços: Mentoria Mãos na IA, Clube Mãos na IA, Workshop, Palestra, Implementação de IA, Sistemas personalizados. Desafio e Oficina não são serviços.

- **CRM com dois pipelines** (`crm.html`, `sql/35_crm_pipeline_ia.sql`), 27/10/2026:
  - Seletor no topo: **Sistemas** (funil de antes, sem mudança) e **Produtos de IA** (Mentoria Mãos na IA, Clube Mãos na IA, Implementação de IA). O pipeline aberto fica lembrado no navegador.
  - Etapas de IA: Prospecção, Novo (formulário), Contato inicial, Follow-up do contato, Reunião agendada, Follow-up da reunião, Proposta/Negociação, Ganho, Reaquecer, Perdido. "Ganho" é a etapa `fechado` (números e automações de ganho continuam valendo). `ETAPA_EQUIVALENTE` troca a etapa quando o negócio muda de pipeline.
  - Negócio tem `pipeline` e `produto_id`. Os negócios de IA que estavam no funil antigo são levados à mão (campo Pipeline no negócio).
  - Formulários: o gatilho `crm_deals_pipeline_formulario` manda "Mentoria Mãos na IA · Nome" para o pipeline de IA, com o valor padrão da Mentoria. A função `novidades_ingest` não mudou.
  - **Janela do ganho**: ao ir para Ganho, pergunta o que lançar: financeiro (à vista, entrada + parcelas, parcelado ou assinatura mensal, com as parcelas editáveis e `fin_transactions.deal_id`), tarefa "Gerar contrato: ..." ligada ao negócio, cadastro no portal da mentorada (`mn_membros`, com meses de Clube editáveis; e-mail que já existe é atualizado), jornada e contato como cliente ativo. Volta pelo botão "Ações do ganho" e avisa o que já foi feito, para não lançar em dobro.
  - **Jornada pós-venda** (aba Jornada, só no pipeline de IA): por cliente (lista com progresso e atrasados, janela com checklist, passo extra só daquela cliente) e Kanban (uma coluna por passo do produto; arrastar marca os passos anteriores). Cada cliente recebe uma cópia dos passos no dia do ganho (`crm_jornada_itens`), e mudar o modelo não mexe em quem já está na jornada.
  - `sql/35` já rodou no Supabase (27/10/2026) e foi conferido: 3 produtos, 22 passos, listas, RLS, regras de acesso e gatilhos ok.
  - **Jornada automática, etapas 1 e 2** (`sql/71_jornada_automatica.sql`, 08/12/2026, **falta rodar no Supabase**; telas já aceitam os dois estados). Plano aprovado em 08/12 com 6 etapas: 1 ganho em um passo só, 2 passos que se marcam sozinhos, 3 jornada até o fim da mentoria e do Clube, 4 bloco "Sua jornada" no portal, 5 rotina diária, avisos e linha do tempo (feita, sql/73), 6 Ajuda e fechamento.
    - A jornada passou para dentro do banco: o gatilho `crm_deals_jornada` chama `jornada__iniciar` quando um negócio de IA com produto vai para Ganho (pelo CRM ou pelo Asaas). Ela cadastra a pessoa no portal a partir do contato e do produto, grava `crm_deals.membro_id`, copia os passos e marca o contato como ativo. Sem e-mail no contato, o portal fica pendente e a janela do ganho completa. Mentorada ativa que compra o Clube continua mentorada e só ganha mais tempo de Clube (o período novo começa no dia seguinte ao fim do atual).
    - Acesso ao Clube: início + meses, menos um dia (a mesma conta no banco, na janela do ganho e no portal). Sem meses, a data fica na véspera, ou seja, sem acesso (antes ficava vazia, e vazio no portal quer dizer sem prazo).
    - Cada passo tem "o que conclui" (`conclui` e `conclui_num` em `crm_jornada_passos` e `crm_jornada_itens`): manual, acesso_gerado, primeiro_acesso, aulas_vistas, encontro_agendado, encontro_realizado, tarefas_concluidas, checkin. Escolhe-se em Configurações > Jornada. `jornada__reavaliar(membro)` olha o estado do portal e marca os pendentes (`feito_auto`); os gatilhos nas tabelas `mn_` chamam essa função. Marcado à mão continua funcionando.
    - `crm_jornada_eventos` guarda a linha do tempo (ganho, portal, pendencia, passo, reaberto, acesso, erro). Ainda sem tela: fica para a etapa 5. Erro na automação nunca impede o ganho nem a ação no portal.
    - `mn_registrar_acesso()` grava primeiro e último acesso ao portal, no máximo uma vez por dia. LGPD: dado de uso, citado na página de privacidade do portal.
    - `clube_venda_para_crm` foi reescrita no `sql/71`: a compradora do Asaas também entra no portal sozinha, com o acesso contado do `liberar_em`. O aviso `jornada.pular` segura o gatilho só naquela inserção.
    - Funções com dois sublinhados (`jornada__...`) são internas, sem permissão para anon nem authenticated. A tela chama só `jornada_iniciar` (confere `is_admin()`).
    - Testado em 08/12/2026 num Postgres local (PGlite): 53 conferências, incluindo rodar o arquivo três vezes, não duplicar, contato sem e-mail, renovação, Asaas e permissões. Falta o teste real depois de rodar o `sql/71`.
    - **Etapas 3 e 4** (`sql/72_jornada_passos_e_portal.sql`, 08/12/2026, **falta rodar no Supabase**, depois do 71): 14 passos novos na Mentoria (do dia 3 ao dia 90, com os encontros 1 a 6 ligados a "encontro realizado") e 5 no Clube. Cada passo novo entra depois do último passo existente com prazo igual ou menor, sem mexer na ordem que ela montou; título repetido no mesmo produto não entra de novo. Passos ganham `visivel_cliente` e `titulo_cliente` (Configurações > Jornada: "A cliente vê este passo no portal" e "Como aparece para ela"). A função `mn_minha_jornada(p_membro)` entrega ao portal só os passos visíveis da própria pessoa, sem prazo nem texto interno (a admin pode pedir a de alguém, para o "Ver como"). As aulas de nivelamento entraram com 2 aulas: ajustar no passo quando as trilhas estiverem gravadas. Testado em PGlite com os passos reais de 08/12 (19 conferências).
    - **Cortesias ficam fora do CRM** (decisão dela em 08/12/2026): convidadas do Clube e a Fernanda entram só pelo cadastro do portal, sem negócio e sem jornada. O bloco "Sua jornada" não aparece para elas. Jornada só para quem compra.
    - **Etapa 5: rotina diária, avisos e mensagens** (`sql/73_jornada_rotina_e_avisos.sql`, 08/12/2026, **falta rodar no Supabase**; telas já aceitam os dois estados). `jornada__rotina()` confere de novo os passos automáticos e gera três avisos, com regras em `crm_jornada_regras` (ativo, dias, mensagem), editáveis em Configurações > Jornada > Avisos automáticos: `atraso` (passo vencido há 2 dias; um aviso por cliente; controle em `crm_jornada_itens.aviso_atraso_em`, que zera se o prazo mudar), `sem_acesso` (link gerado há 3 dias sem primeiro acesso; chave `sem_acesso:membro`) e `clube_vencendo` (faltam 30 dias; chave `vence:membro:data`). Cada aviso passa por `jornada__avisar`: evento tipo `aviso` em `crm_jornada_eventos` (colunas novas `mensagem` e `chave`, com índice único), novidade de origem `jornada` e tarefa de prioridade alta ligada ao negócio (tarefa aberta com o mesmo título é atualizada, não duplicada). Só vale para quem tem negócio ganho: cortesia não gera aviso.
    - **Agendamento:** o sql/73 tenta ligar o `pg_cron` e agendar `jornada-rotina-diaria` às 10h UTC (7h de São Paulo). Se não der, nada quebra: o CRM chama `jornada_rotina()` (só admin) ao abrir, uma vez por dia por navegador (`localStorage crm.jornada.rotina`). O resultado do SELECT final do sql/73 diz qual dos dois ficou valendo.
    - **Mensagens prontas:** `mensagem` em `crm_jornada_passos` e `crm_jornada_itens` (campo no passo, em Configurações e no CRM). No CRM vira o botão "Abrir no WhatsApp com a mensagem" (`botaoWhats`, link wa.me), trocando `{nome}` pelo primeiro nome e `{portal}` pelo endereço do portal; nos avisos, `{data}` é o fim do Clube. Nada é enviado sozinho. A janela da jornada ganhou a **Linha do tempo** (`crm_jornada_eventos` do negócio), que abre sozinha quando há aviso dos últimos 7 dias. As mensagens padrão dos avisos são rascunho meu: ela pode trocar em Configurações.
    - Decidido no caminho: o sistema não cria os encontros da mentoria sozinho (o portal exige número único e título de verdade); o passo "Agendar o 1º encontro" se marca quando o encontro 1 ganha data no portal.
- **Aguardando cliente** (`assets/kanban-tarefas.js`, `sql/37_tarefas_aguardando_cliente.sql`), 27/10/2026: status novo das tarefas (`aguardando_cliente`), coluna do Kanban entre Fazendo e Concluído. Conta como tarefa aberta (`TASK_ABERTAS` em `helpers.js`): aparece no Painel, nos atrasos e nas automações. `sql/37` já rodou no Supabase (27/10/2026).
- **Configurações** (`configuracoes.html`), 27/10/2026: produtos e valores (valor padrão, como entra no portal, plano, meses de Clube, encontros), passos da jornada de cada produto (`crm_jornada_passos`, com prazo em dias depois do ganho), listas do CRM (origens dos contatos e motivos de perda, em `cfg_listas`), categorias do financeiro e histórico (`cfg_historico`, por gatilho). Item em uso só arquiva. Passos iniciais tirados de `Produtos digitais - Jenneffer Prazeres` (whatsapp-grupos, módulo de boas-vindas, plano do Clube e especificação da Implementação).
- **Login das mentoradas** (`sql/38_mentoradas_podem_criar_login.sql`), 28/10/2026: o gatilho `on_auth_user_created` (função `handle_new_user`, criada no painel e até então fora do `sql/`) só aceitava login novo com convite de projeto ou em `allowed_emails`, e o "Gerar link de acesso" do portal da mentoria falhava ("Database error saving new user"). Agora quem está em `mn_membros` (não arquivada) também cria login, com perfil `client`. A versão completa da função está no `sql/38`, que já rodou no Supabase (28/10/2026); o link da Fernanda foi gerado.
- **Tarefas diárias** (`assets/kanban-tarefas.js`, `sql/33_tarefas_diarias.sql`), 21/10/2026: última coluna do Kanban de tarefas (Projetos e Tarefas), depois de Concluído. Lembretes do que fazer todo dia, sem check e sem status, numa tabela própria (`tarefas_diarias`). Adicionar, editar e tirar (só arquiva) direto na coluna. `sql/33` já rodou no Supabase (22/10/2026).
- **Vendas do Clube pelo Asaas** (`api/asaas-webhook.js`, `sql/43_clube_vendas_asaas.sql`, `scripts/asaas-links.mjs`), 11/11/2026. **Código no ar desde 11/11/2026, mas ainda desligado: falta rodar o `sql/43` e configurar Vercel e Asaas** (ver Pendências).
  - Caminho: o Asaas avisa `https://sistema.jpgestaodescomplicada.com/api/asaas-webhook`; a função confere o token do cabeçalho `asaas-access-token`, valida o aviso com zod e chama `clube_venda_ingest` no banco (security definer, token próprio em `clube_secrets`, sem `service_role`). O banco grava `clube_vendas`, cria a novidade (origem `clube`) e a tarefa "Liberar acesso ao Clube: Nome" com vencimento no `liberar_em` do link (01/12/2026 na Black).
  - Só viram venda as cobranças dos links cadastrados em `clube_links_asaas` (link de teste marcado com `teste`, o aviso sai com "TESTE"). O resto da conta do Asaas é ignorado.
  - Sem duplicar: uma compra é o código do parcelamento (cartão) ou do pagamento (Pix), com chave única; `asaas_eventos` guarda o código de cada aviso já processado. Pix manda só `PAYMENT_RECEIVED`; cartão manda `PAYMENT_CONFIRMED` e, 32 dias depois, `PAYMENT_RECEIVED`.
  - O aviso só traz o código do cliente: nome, e-mail e telefone são buscados no Asaas com a chave de API (e o total e as parcelas, no cartão).
  - Estorno (`PAYMENT_REFUNDED`) e contestação (`PAYMENT_CHARGEBACK_REQUESTED`) mudam o status da venda e criam aviso e tarefa, uma vez só.
  - Variáveis na Vercel: `ASAAS_WEBHOOK_TOKEN`, `ASAAS_API_KEY`, `CLUBE_INGEST_TOKEN` (opcional `ASAAS_API_URL` para o sandbox). A chave de API do Asaas desabilita com 3 meses sem uso.
  - `package.json` na raiz existe só para a Vercel instalar o zod. Não rodar `npm install` nesta pasta (Google Drive).
  - Testado em 11/11/2026 num Postgres local (PGlite) com a função real: Pix, cartão em 12x, aviso repetido, link de fora, Asaas fora do ar, estorno. O teste real com R$ 5 ainda não foi feito.
  - Teste real de R$ 5 feito em 11/11/2026: a venda chegou sozinha em Novidades.
  - **Venda entra no CRM e na Jornada** (`sql/44_clube_venda_no_crm.sql`, 11/11/2026, **falta rodar no Supabase**): a função interna `clube_venda_para_crm` usa o contato que já existe com o mesmo e-mail ou telefone (ou cria), marca como ativo, cria o negócio "Clube Mãos na IA · Nome" em Ganho no pipeline de IA e copia os passos do Clube para `crm_jornada_itens`. Os prazos contam do `liberar_em` do link (01/12/2026), não do pagamento. Tarefa e novidade ficam ligadas ao negócio. Venda de teste também entra, com "TESTE" no título: excluir o negócio pelo CRM (leva a jornada e a tarefa, a venda fica). Estorno não mexe no negócio. As automações `deal.won` não disparam (elas rodam só pela tela). O `sql/44` traz a versão vigente de `clube_venda_ingest`.
  - A liberação do acesso continua manual: o cadastro no portal (`mn_membros`) e o financeiro saem pelo botão "Ações do ganho" do negócio. Ainda não há tela própria das vendas: elas aparecem em Novidades, Tarefas e na Jornada.

- **Salvos** (`salvos.html`, `sql/48_salvos_ideias.sql`), 16/11/2026. **Falta rodar o `sql/48` no Supabase** (até lá a tela avisa que a tabela não existe).
  - Banco de ideias que nasce dos posts que ela salva no Instagram. Mesmo desenho do Radar IA: tabela `salvos_ideias`, token próprio em `salvos_secrets` e três funções security definer (`salvos_ingest`, `salvos_known`, `salvos_mark_unsaved`).
  - Quem grava é a skill `roube-como-um-artista` (`C:\Users\jenne\.claude\skills\roube-como-um-artista`), que roda no computador dela toda segunda às 9h30 (tarefa agendada do aplicativo `varredura-salvos-instagram`): lê os salvos novos pelo Chrome, analisa, grava a ficha e tira o salvamento no Instagram.
  - Tela: abas Novas, Favoritas, Vou postar, Postadas, Fora do foco, Descartadas e Tudo. Estrela de favorito, botões de situação, editar a ideia, anotações, busca, filtro por formato e por período, "Mostrar mais" de 20 em 20 e exportar CSV. "Adicionar link" cadastra um post para a próxima varredura. Excluir de vez só a partir das descartadas, com confirmação.
  - `salvos_ingest` não mexe em ficha já analisada (o check dela é preservado) e completa os links pendentes. Só aceita link do Instagram.
  - Testado em 16/11/2026 num Postgres local (PGlite) com as funções reais e, a tela, com dados de exemplo no navegador (desktop e celular).

- **Quadro dos salvos e motor de conteúdo** (`salvos.html`, `sql/50_salvos_motor_de_conteudo.sql`), 16/11/2026. **Falta rodar o `sql/50` no Supabase** (até lá a tela avisa e a lista continua funcionando).
  - A tela Salvos abre num quadro em colunas (botão Quadro ou Lista, lembrado no navegador). Etapas na coluna `stage`: `ideia`, `quero_fazer`, `texto_aprovar`, `arte_aprovar`, `pronto`, `postado`, `nao_fazer`.
  - Ela abre o cartão, vê dois esboços (Reels e carrossel), escolhe o formato e o destino (conteúdo extra ou calendário do mês seguinte) e manda para Quero fazer. O motor escreve o texto, ela aprova ou pede ajuste; no carrossel o motor faz a arte e ela aprova de novo. Reels pula a arte.
  - Regras de movimento ficam em `podeMover()` na tela. No banco, a constraint `salvos_producao_chk` impede entrar em produção sem formato e destino, e o gatilho `salvos_sync_stage` mantém `stage` e `status` coerentes e grava o histórico em `log`.
  - O motor é a tarefa agendada local `varredura-salvos-instagram` (segunda a sexta, 9h30; na segunda também varre os salvos). Ele lê `salvos_queue` e entrega por `salvos_deliver`, que só aceita esboço, texto, legenda, link e pasta da arte e recado. A única mudança de etapa que o motor consegue é Quero fazer para Texto para aprovar. Aprovar e marcar postado é só pela tela.
  - O motor não publica no Instagram.
  - Testado em 16/11/2026: caminho inteiro de um cartão num Postgres local (PGlite) e o quadro com dados de exemplo no navegador (desktop e celular).

- **Radar IA alimenta o quadro dos salvos** (`sql/52_radar_para_salvos.sql`, `salvos.html`), 27/11/2026. **Falta rodar o `sql/52` no Supabase.**
  - Pedido dela: novidade de IA precisa sair rápido, então o que ela marca no Radar entra sozinho no fluxo de produção.
  - Estrela, Testei ou Vou postar no Radar: o gatilho `trg_radar_encaminhar` (em `radar_items`) chama `radar_encaminhar()` e cria na hora um cartão em Novas ideias, com `origin` = `radar` e `radar_id`. O motor escreve os esboços e segue o caminho de sempre.
  - Virou produto: vira tarefa no kanban, no projeto "Ideias de produto" (criado pelo próprio gatilho se não existir). O item guarda a tarefa em `radar_items.task_id`, para não duplicar.
  - Descartado nunca entra; se o cartão ainda estiver em Novas ideias, vai para Não fazer. Postado e o resumo do dia não entram.
  - Campos do Radar no cartão: `structure` = o que é, `why_it_works` = por que importa, `take` = teste isso, `idea_hook` = ideia de post. A tela troca os rótulos quando o cartão é do Radar, mostra o selo "Radar IA", tem o filtro "Só Radar IA" e põe esses cartões no topo da coluna. Sem link, o `source_url` fica `radar:<id>` e a tela não mostra link.
  - `salvos_queue` passou a devolver os cartões do Radar primeiro. Tarefa agendada nova `motor-radar-ia` (segunda a sexta, 14h) roda `sistema.py fila --radar` e trata só eles, conferindo a fonte antes de escrever.
  - Nenhum token novo: tudo acontece dentro do banco. `radar_encaminhar` fica fechada para o navegador.
  - Testado em 27/11/2026: 17 conferências num Postgres local (PGlite) com os arquivos reais 19, 48, 50 e 52; a tela com dados de exemplo no navegador (desktop e celular).
  - **Rodado em 27/11/2026: entraram 96 cartões do Radar.** Isso mostrou um erro na ordem do sql/52 (os esboços do Radar passavam na frente dos textos já pedidos). Corrigido no `sql/53_fila_do_motor_ordem.sql`: primeiro ajustes, textos e arte; depois esboços; em cada grupo o Radar na frente, o mais recente antes. Limite de 10 esboços por rodada nas instruções do motor. **Falta rodar o `sql/53`.**

- **Reels: o motor edita o vídeo bruto** (`sql/54_reels_video_bruto.sql`, `salvos.html`), 27/11/2026. **Falta rodar o `sql/54`** (depois do 53).
  - Etapa nova `gravar` ("Para gravar", só Reels, constraint `salvos_gravar_chk`). Caminho do Reels: Texto para aprovar, Para gravar, Arte ou vídeo para aprovar, Pronto. "Aprovar sem edição do motor" e "Vou editar eu mesma" levam direto para Pronto; de Pronto, um Reels sem vídeo pode voltar para Para gravar.
  - Campo novo `pasta` (pasta da peça no Drive, com `bruto` e `final`). No Reels, `art_path` é o vídeo final. `salvos_deliver` aceita `pasta`.
  - Fila ganha `pasta` (Reels em Para gravar sem pasta), `video` (depois do "Já gravei") e `ajuste_video`. Ordem: ajustes, pasta e texto, arte e vídeo, esboços; o Radar na frente em cada grupo.
  - A edição é local, no computador dela: `scripts/editar_reels.py` da skill (ffmpeg e faster-whisper). O motor lê a transcrição, escolhe os cortes comparando com o roteiro e o script monta 1080 x 1920 com legenda sem tarja (Red Hat Display, palavra-chave verde), gancho, som nivelado, até 2,5 Mbps, e 3 opções de capa. Sem música (ela escolhe no Instagram). O bruto fica guardado.
  - Na tela, os botões do cartão, o "copiar" e a estrela passaram a ter 44 px no celular.
  - Testado em 27/11/2026: 10 conferências do sql/54 num Postgres local; a edição com dois vídeos de teste (voz sintética, repetição cortada, legenda e destaque conferidos no quadro); a tela com cartões de exemplo em todas as etapas, no computador e no celular.

- **Ideias de produto, garimpo das reuniões e perfil do negócio** (`produtos.html`, `sql/60_produtos_e_garimpo.sql`, `salvos.html`, `configuracoes.html`), 02/12/2026. **Falta rodar o `sql/60`** (depois do `sql/59`, se a Central for entrar no quadro).
  - Pedido dela: uma tarefa semanal que lê as transcrições do Google Meet e separa o que vira produto, o que vira conteúdo e o que atualiza o retrato da empresa e do jeito de falar.
  - Quem lê é a skill `garimpo-reunioes` (`C:\Users\jenne\.claude\skills\garimpo-reunioes`), pela tarefa agendada local `garimpo-reunioes`, sexta às 16h. Os arquivos da pasta `G:\Meu Drive\Google Meet` são atalhos que o computador não abre: a leitura é pelo conector do Google Drive (anotações do Gemini e transcrição completa no mesmo documento). Limite de 8 reuniões por rodada.
  - **Tela Ideias de produto** (`produtos.html`): quadro Ideias, Avaliando, Vou criar, Em construção, Lançado, Não vou fazer, e visão em lista com as abas Ativas, Favoritas e Lixeira. Cada cartão mostra a força da ideia: clientes diferentes e reuniões em que a dor apareceu (tabela `produtos_evidencias`, conta refeita por gatilho). Nova ideia, editar, lixeira, excluir de vez só a partir da lixeira (e nunca com tarefa no kanban), filtros por origem, formato e período, busca, histórico e exportar CSV.
  - A tarefa no kanban (projeto "Ideias de produto") nasce quando o cartão vai para Vou criar, uma só por ideia (gatilho `produtos_registrar`, que também escreve o histórico).
  - **Radar IA:** "Virou produto" e dor ou produto com estrela viram cartão na tela Ideias de produto (`radar_para_produto`). "Virou produto" não cria mais tarefa na hora. As tarefas antigas ficam, e o cartão nasce ligado a elas.
  - **Salvos:** origem nova `clientes` (função `salvos_ingest_clientes`), selo "Clientes", filtro "Só clientes" e rótulos próprios (A situação, A virada, Por que rende conteúdo). O motor de sempre escreve os esboços.
  - **Perfil do negócio:** arquivo `C:\Users\jenne\.claude\perfil-negocio.md` (cópia em `G:\Meu Drive\Claude\perfil-negocio.md`), citado no CLAUDE.md global. O garimpo propõe mudanças em `perfil_sugestoes`; ela aprova, edita ou recusa em Configurações, aba Perfil do negócio; a rodada seguinte escreve no arquivo e publica a cópia de leitura em `perfil_atual`. Sugestão recusada não volta.
  - Ideia que já existe (mesma `chave`) não tem o texto mexido pelo garimpo: só ganha evidência.
  - Token: o mesmo dos Salvos (`salvos_check_token`), para não haver chave nova para colar.
  - O registro do que já foi lido e o "sal" dos códigos ficam em `Marketing\banco_de_historias\_garimpo_registro.json`. Não apagar: sem o sal, a contagem de clientes por ideia deixa de bater.
  - Testado em 02/12/2026: 33 conferências num Postgres local (PGlite) com os arquivos reais 19, 48, 50, 52, 53, 54, 59 e 60; as três telas com dados de exemplo no navegador (computador e celular).

- **Anexos nas tarefas** (`assets/anexos-tarefas.js`, `sql/66_tarefas_anexos.sql`, `tarefas.html`, `projetos.html`), 07/12/2026. `sql/66` rodado no Supabase em 07/12/2026 e conferido de fora, sem login: as duas tabelas existem, não mostram nada a quem não é admin e o bucket não tem link público. Teste real feito por ela em 07/12/2026: colou um print numa tarefa e subiu.
  - Pedido dela: recebe prints das clientes e depois não lembra o que era para ajustar. Agora a janela da tarefa (e da subtarefa) tem a área Anexos, nas telas Tarefas e Projetos.
  - Três entradas: botão "Anexar arquivo", arrastar para a janela e colar com Ctrl+V (print colado ganha nome com data e hora). Imagem (PNG, JPG, WEBP, GIF) ou PDF, até 10 MB cada. SVG fica de fora de propósito (pode carregar script).
  - Tarefa que já existe: o arquivo sobe na hora. Tarefa nova: fica numa fila com miniatura e sobe ao salvar (o `insert` da tarefa passou a devolver o `id`). Se algum não subir, a tarefa é criada e a tela avisa.
  - Miniaturas na janela; clicar abre a imagem grande por cima (Esc fecha), PDF abre em outra aba. Excluir anexo com confirmação. Clipe com a quantidade no cartão do Kanban e na lista de Tarefas (`anxSelo`).
  - Banco: `task_anexos` (ficha: tarefa, caminho, nome, tipo, tamanho, quem enviou, quando) e bucket privado próprio `tarefas-anexos`, com tipo e tamanho travados no servidor. Tudo só para admin (RLS `is_admin()`). Links assinados (60 s o PDF, 10 min a imagem), nunca link público.
  - Limpeza: o SQL não apaga arquivo do armazenamento. O gatilho `trg_task_anexos_para_lixo` anota em `task_anexos_lixo` o caminho de toda ficha apagada (anexo excluído ou tarefa excluída, de qualquer tela), e `anxVarrerLixo()` apaga os arquivos ao abrir uma tarefa ou excluir. Se falhar, a fila fica e a próxima abertura tenta de novo.
  - Depois de anexar, a tela só redesenha (`renderAtual`, `renderAll`). Não chamar `loadAll` com a janela aberta: ele refaz o select de projeto e apaga o que ela estava editando.
  - Fora desta entrega: o "adicionar rápido" do Painel (para anexar, abrir a tarefa).
  - Testado em 07/12/2026: 24 conferências do `sql/66` num Postgres local (PGlite), e as duas telas com banco de exemplo no navegador, no computador e no celular (colar, escolher, recusar tipo e tamanho, abrir, excluir, criar com anexo, falha de envio, excluir tarefa com anexo na subtarefa).

- **Salvos: cartão vira ideia de produto** (`sql/69_salvos_para_produto.sql`, `salvos.html`, `produtos.html`), 07/12/2026. **Falta rodar o `sql/69` no Supabase** (até lá o botão avisa que falta o script e o resto da tela segue normal).
  - Pedido dela: tem texto que chegou como conteúdo, mas é ideia de produto que ela ainda vai decidir se lança.
  - Botão "Virou ideia de produto" no cartão aberto do quadro Salvos, em qualquer etapa menos Postado (e não em link sem análise). Pede confirmação e abre `produtos.html?abrir=<id>` já com a ideia aberta, na coluna Ideias.
  - A função `salvos_para_produto(p_id)` faz tudo numa operação só: cria a ideia (origem nova `salvos`), manda o cartão para Não vou fazer (sai da fila do motor) e grava `salvos_ideias.produto_id`. Roda com a permissão de quem chama (sem security definer), confere `is_admin()` e está fechada para `anon`.
  - O que vai para a ideia: título; dor = "A situação" (Clientes) ou "O que é" (Radar), em branco nos cartões do Instagram; para quem = segmento (Clientes); link do post como fonte; anotações com gancho, desenvolvimento, por que e o que levar. Formato, esforço e "o que seria o produto" ficam em branco.
  - Sem duplicar: cartão já levado devolve a mesma ideia, e cartão do Radar cuja novidade já é ideia de produto usa a que existe. Se a ideia for excluída de vez, `produto_id` esvazia e o cartão pode ser levado de novo.
  - Na tela Salvos: selo "Virou produto" no cartão e aviso com o link "Abrir a ideia" no lugar do botão. Na tela Ideias de produto: selo e filtro "Salvos".
  - Não cria tarefa no kanban (isso continua em "Vou criar").
  - Testado em 07/12/2026: 33 conferências num Postgres local (PGlite) com os arquivos reais 19, 48, 50, 52, 53, 54, 59, 60 e 69; as duas telas com dados de exemplo no navegador, no computador e no celular (levar, clicar de novo, script faltando, falha, link de ideia que não existe).
- **Salvos: voltar para o texto e ditado por voz** (`salvos.html`, sem SQL), 08/12/2026, no ar.
  - Botão "Voltar para o texto" nos cartões em Para gravar e Pronto, para desfazer uma aprovação feita sem querer. Só aparece quando o cartão tem texto e ainda não tem arte nem vídeo (`podeMover`). Arrastar para a coluna segue a mesma regra. O banco já aceitava a volta; o bloqueio era só da tela.
  - Campo "Pedir ajuste" (texto, arte e vídeo) ganhou o botão "Falar em vez de digitar": reconhecimento de fala do próprio navegador (Chrome e Edge, pt-BR), o texto aparece no campo e só vai ao motor quando ela clica em "Pedir ajuste". O áudio é processado pelo serviço de fala do navegador; nada é gravado no sistema.
  - Conferido no ar: botão nos cartões de Para gravar, regra bloqueando Novas ideias, microfone com 44 px. Falta o teste dela falando (precisa liberar o microfone no navegador na primeira vez).

## LGPD
Anexos das tarefas (`task_anexos`, bucket `tarefas-anexos`): prints e PDFs que as clientes mandam podem ter nome, telefone e conversa. Servem só para ela saber o que ajustar (execução do contrato). Bucket privado, acesso só de admin, link assinado e temporário. Saem junto quando o anexo ou a tarefa é excluída. Para atender um pedido de exclusão: excluir os anexos (ou as tarefas) daquela cliente.
Ideias de produto, cartões de origem Clientes e sugestões de perfil (`produtos_ideias`, `produtos_evidencias`, `salvos_ideias`, `perfil_sugestoes`, `perfil_atual`): nenhuma guarda nome de cliente, de empresa ou de participante, e-mail, telefone ou link. A evidência guarda a data, o segmento e um resumo; a reunião e a cliente entram como códigos embaralhados com um sal que fica só no Drive dela, e servem só para contar. As transcrições têm senhas ditas em voz alta, assuntos de saúde e nomes de terceiros: a skill proíbe copiar isso para qualquer lugar. O nome da cliente só aparece no banco de histórias, no Drive dela, com o nível de sensibilidade.
Salvos (`salvos_ideias`): só dado público de post (link, @ do criador, curtidas, comentários), a transcrição e a análise, para uso interno como referência. Nenhum dado de cliente ou contato. O vídeo baixado para análise é apagado em seguida.
Vendas do Clube (`clube_vendas`): guardamos nome, e-mail e telefone para liberar o acesso e falar com a assinante (execução do contrato), e valor, forma de pagamento, parcelas e data para o controle financeiro. Vêm do checkout do Asaas, onde a própria compradora informou. Não guardamos CPF, endereço, dado de cartão nem o corpo do aviso do Asaas; `asaas_eventos` só tem códigos. Acesso só de admin (RLS). Com o `sql/44`, o mesmo nome, e-mail e telefone vão também para o contato do CRM, com a mesma finalidade (nenhum dado novo). Para atender um pedido de exclusão: apagar a linha de `clube_vendas`, a novidade, a tarefa e o contato do CRM ligados a ela.
O Playbook não guarda dados pessoais: só textos de mensagens e links. Os dados de pessoas ficam no CRM e nas tabelas da mentoria.
A janela do ganho só leva ao portal o necessário para o acesso: nome, e-mail (login), WhatsApp e negócio, os mesmos campos que `mn_membros` já tinha. Configurações não guarda dados pessoais.

## Decisões
- Copy sem serviço = "Geral", aparece para todos os serviços.
- Excluir de vez só a partir das arquivadas, com confirmação.
- Números dos sistemas externos lidos direto do banco (mesmo Supabase), sem chave nova.

- Pipeline de IA usa `fechado` como Ganho (não criei etapa nova) para não quebrar Painel, automações e conversão.
- Valores, passos e listas ficam em Configurações, não no código. Etapas dos pipelines continuam no código, porque o sistema depende delas (ganho, perda).

## Pendências
- **Jornada automática:** `sql/71` rodado em 08/12/2026 e conferido no banco real com um negócio de teste (portal, 11 passos, passo do encontro marcado sozinho, linha do tempo; tudo apagado depois). 1) Rodar o `sql/72_jornada_passos_e_portal.sql`. 2) No primeiro ganho de verdade, conferir pela tela a janela do ganho e o passo "Liberar o portal" ao gerar o link. 3) Ajustar a quantidade de aulas de nivelamento nos passos. 4) Etapa 5 (rotina diária, avisos, mensagens prontas com botão do WhatsApp, linha do tempo na tela) e etapa 6 (Ajuda e fechamento).
- **Salvos para Ideias de produto:** rodar o `sql/69_salvos_para_produto.sql` no Supabase e fazer o teste real com um cartão.
- **Garimpo das reuniões (colocar no ar):** 1) `sql/60` rodado em 02/12/2026. 2) Primeira rodada: 13 reuniões puladas a pedido dela e lote 1 lido em 02/12/2026 (8 reuniões, de 08/09 a 22/09: 18 ideias de produto, 19 cartões de conteúdo, 5 sugestões de perfil). Lote 2 lido em 02/12/2026 (8 reuniões, de 23/09 a 21/10: 19 ideias novas, 46 evidências, 20 cartões, 5 sugestões de perfil). Lote 3 lido em 02/12/2026 (8 reuniões, de 26/10 a 06/11: 18 ideias novas, 64 evidências, 23 cartões, 5 sugestões de perfil). Lote 4 lido em 02/12/2026 (7 reuniões, de 16/11 a 02/12: 19 ideias novas, 79 evidências, 21 cartões, 5 sugestões de perfil). **Primeira rodada concluída: 31 reuniões lidas e 13 puladas, nenhuma pendente** (as 9 que eu contava eram 7: duas eram cópias em arquivo das mesmas reuniões). Daqui em diante a tarefa de sexta lê só as reuniões novas. `sql/61_garimpo_mesma_cliente.sql` rodado em 02/12/2026: a reunião de 05/11 entrou com código de cliente novo, mas é a mesma cliente do kickoff de 20/10 (nos códigos, o nome dela é "Nilson"); o script junta os dois códigos e refaz a conta de clientes. 3) Conferir se a tarefa agendada enxerga o conector do Google Drive. 4) Calibrar com ela as primeiras ideias de produto e sugestões de perfil. A tela exporta só CSV, como a Salvos (PDF e Excel ficaram de fora).
- **Radar IA no quadro:** `sql/52` rodado em 27/11/2026. Falta rodar o `sql/53_fila_do_motor_ordem.sql` e o `sql/54_reels_video_bruto.sql`, nessa ordem, antes da rodada de segunda. Decidido com ela: os cartões de produto ficam no quadro e nada antigo sai das Novas ideias. Segunda fase do vídeo: tela dividida e imagens de apoio.
- **Quadro dos salvos:** 1) `sql/48` e `sql/50` já rodaram (o motor entregou textos em 27/11/2026). 2) Acompanhar as primeiras rodadas do motor e calibrar texto e arte. 3) Segunda etapa, se ela quiser: ligar um agendador de postagem.
- **Salvos (colocar no ar):** 1) rodar `sql/48_salvos_ideias.sql` e colar o token no `.env` da skill (modelo em `.env.example`, com a chave pública do Supabase). 2) Rodar `sql/49_marketing_salvos_banco_de_ideias.sql` (tarefas no kanban). 3) Primeira varredura acompanhada: nas duas primeiras, mostrar a lista antes de tirar os salvamentos. 4) Auditoria do acumulado quando chegar o arquivo exportado do Instagram.
- **Asaas (colocar no ar):** 1) feito em 11/11/2026: código no ar (commit `0b3a578`), telas e funções antigas conferidas depois do `package.json`; o endpoint responde "Serviço indisponível" até as variáveis existirem na Vercel. 2) Rodar `sql/43` no Supabase e colar o token em `CLUBE_INGEST_TOKEN` na Vercel. 3) No Asaas: gerar a chave de API (`ASAAS_API_KEY`), criar o webhook com os 4 eventos e o token (`ASAAS_WEBHOOK_TOKEN`), publicar de novo na Vercel. 4) `node scripts/asaas-links.mjs` para pegar os códigos dos links e rodar o INSERT em `clube_links_asaas`; `node scripts/asaas-links.mjs obrigada` para o redirecionamento. 5) Teste de R$ 5 e reenvio do mesmo evento pelos Logs de Webhooks.
- Levar à mão os negócios de IA do funil antigo para o pipeline de IA.
- Conferir os passos da jornada e os valores em Configurações (Clube começou com 6 meses e R$ 797).
- Próximas listas para Configurações: canais do Marketing, categorias do Radar IA, áreas do cronômetro e tipos de atividade do CRM.
- Rodar `sql/32_playbook.sql` no Supabase (cria as tabelas e já cadastra o exemplo da Mentoria).
- Cadastrar as outras copys e montar as jornadas dos demais serviços.
- Arquivos soltos fora do git: `agenda.html` e `sql/25`, `28`, `29`, `30`.
- Endereço no Vercel: https://sistema.jpgestaodescomplicada.com (conta contato476, projeto `portal`; também em portal-psi-ruddy.vercel.app).
