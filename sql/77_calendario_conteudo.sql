-- ════════════════════════════════════════════════════════════════════
-- 77_CALENDARIO_CONTEUDO.SQL
-- Tela Calendário de conteúdo e motor mensal (09/12/2026).
-- Depende do sql/48, 50, 52, 54, 59 e 60.
--
-- POR QUÊ ISTO EXISTE: o conteúdo passa a ter dois caminhos.
--   Calendário  o planejado do mês, com data, a partir dos direcionamentos
--               da mentoria. Fica na tela nova (calendario.html).
--   Salvos      os extras: salvos do Instagram, Radar IA e reuniões.
-- Os dois usam a MESMA tabela (salvos_ideias). Por isso o motor que já
-- escreve texto, cria a pasta e edita o vídeo continua funcionando igual.
--
-- O QUE MUDA
--   1. Cartão ganha "territorio" (um dos cinco territórios editoriais).
--   2. Formatos novos no cartão: stories e post (além de reels e carrossel).
--   3. Tabela nova "calendario_datas": datas especiais, aulas, lançamentos,
--      recesso. Aparecem na visão de mês da tela.
--   4. O pedido de ajuste passa a ficar guardado no histórico do cartão.
--      Antes ele era apagado na entrega, e o motor não aprendia com ele.
--   5. O motor mensal ganha duas funções: ler o contexto (o que você
--      aprovou, ajustou, descartou e postou) e propor as pautas do mês
--      seguinte. Ele só consegue criar cartão na coluna "Pautas propostas".
--   6. Pauta do calendário não recebe "dois esboços" do motor diário:
--      ela já chega com formato definido.
--   7. Entram as peças de 11/12/2026 a 03/01/2027 e as datas do período.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo: não duplica cartão nem data, e não volta a etapa
-- de nenhum cartão que você já moveu.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. TERRITÓRIO E FORMATOS NOVOS ────────────
alter table public.salvos_ideias
  add column if not exists territorio text;

alter table public.salvos_ideias drop constraint if exists salvos_territorio_chk;
alter table public.salvos_ideias add  constraint salvos_territorio_chk
  check (territorio is null or territorio in ('estrutura','gestao','dados','entrega','bastidores'));

alter table public.salvos_ideias drop constraint if exists salvos_chosen_format_chk;
alter table public.salvos_ideias add  constraint salvos_chosen_format_chk
  check (chosen_format is null or chosen_format in ('reels','carrossel','stories','post'));

-- Stories não têm arte nem vídeo feitos pelo motor: do texto aprovado vão direto para Pronto.
alter table public.salvos_ideias drop constraint if exists salvos_stories_chk;
alter table public.salvos_ideias add  constraint salvos_stories_chk
  check (chosen_format is distinct from 'stories' or stage not in ('gravar','arte_aprovar'));


-- ──────────── 2. DATAS ESPECIAIS ────────────
create table if not exists public.calendario_datas (
  id         uuid primary key default gen_random_uuid(),
  data       date not null,
  data_fim   date,                              -- só para períodos (recesso, semana de lançamento)
  tipo       text not null default 'data'
             check (tipo in ('data','aula','lancamento','recesso','gravacao')),
  titulo     text not null check (char_length(titulo) between 1 and 120),
  nota       text check (nota is null or char_length(nota) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (data_fim is null or data_fim >= data)
);
create unique index if not exists uq_calendario_datas on public.calendario_datas(data, titulo);

alter table public.calendario_datas enable row level security;
drop policy if exists "admin_all" on public.calendario_datas;
create policy "admin_all" on public.calendario_datas
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop trigger if exists trg_calendario_datas_updated on public.calendario_datas;
create trigger trg_calendario_datas_updated
  before update on public.calendario_datas
  for each row execute function public.radar_touch_updated();


-- ──────────── 3. O PEDIDO DE AJUSTE FICA NO HISTÓRICO ────────────
-- Roda depois do gatilho de etapa (a ordem é alfabética, por isso o "z").
create or replace function public.salvos_log_ajuste()
returns trigger language plpgsql as $$
begin
  if new.adjust_request is not null and new.adjust_request is distinct from old.adjust_request then
    new.log := coalesce(new.log, '[]'::jsonb) || jsonb_build_object(
      'quando', to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
      'etapa',  new.stage,
      'ajuste', left(new.adjust_request, 1000));
  end if;
  return new;
end $$;

drop trigger if exists trg_salvos_z_ajuste on public.salvos_ideias;
create trigger trg_salvos_z_ajuste
  before update on public.salvos_ideias
  for each row execute function public.salvos_log_ajuste();

revoke all on function public.salvos_log_ajuste() from public, anon, authenticated;


-- ──────────── 4. A FILA DO MOTOR DIÁRIO ────────────
-- Igual à do sql/59, com uma diferença: pauta do calendário não entra na
-- tarefa "esbocos" (ela já chega com o formato escolhido).
create or replace function public.salvos_queue(p_token text)
returns table(tarefa text, ficha jsonb)
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return query
    select t.tarefa, to_jsonb(s) - 'log'
    from public.salvos_ideias s
    left join public.radar_items r on r.id = s.radar_id
    cross join lateral (select case
        when s.stage = 'quero_fazer'                                        then 'texto'
        when s.stage = 'texto_aprovar' and s.adjust_request is not null     then 'ajuste_texto'
        when s.stage = 'gravar' and s.pasta is null                         then 'pasta'
        when s.stage = 'arte_aprovar' and s.chosen_format = 'reels' and s.adjust_request is not null then 'ajuste_video'
        when s.stage = 'arte_aprovar' and s.chosen_format = 'reels' and s.art_path is null            then 'video'
        when s.stage = 'arte_aprovar'  and s.adjust_request is not null     then 'ajuste_arte'
        when s.stage = 'arte_aprovar'  and s.art_url is null and s.art_path is null then 'arte'
        when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
             and s.origin <> 'calendario'                                   -- NOVO
             and (s.sketch_reels is null or s.sketch_carrossel is null)     then 'esbocos'
      end as tarefa) t
    where t.tarefa is not null
    order by case t.tarefa
               when 'ajuste_texto' then 1 when 'ajuste_arte' then 2 when 'ajuste_video' then 2
               when 'pasta' then 3 when 'texto' then 3
               when 'arte' then 4 when 'video' then 4 else 5 end,
             s.post_date nulls last,
             (s.origin = 'radar') desc,
             r.radar_date desc nulls last,
             s.stage_changed_at;
end $$;

revoke all on function public.salvos_queue(text) from public;
grant execute on function public.salvos_queue(text) to anon, authenticated;


-- ──────────── 5. MOTOR MENSAL: LER O CONTEXTO ────────────
-- Devolve o que o motor precisa para aprender e planejar:
--   cartoes  tudo o que mudou de etapa ou tem data desde p_desde, com o
--            histórico (aprovações, ajustes pedidos, descartes, postagens)
--   datas    as datas especiais a partir de p_desde
-- Não devolve transcrição nem texto de referência de terceiros.
create or replace function public.calendario_contexto(p_token text, p_desde date)
returns jsonb
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  if p_desde is null or p_desde < current_date - 400 then
    raise exception 'p_desde precisa ser uma data dos últimos 400 dias';
  end if;
  return jsonb_build_object(
    'cartoes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id, 'origem', s.origin, 'titulo', s.idea_title, 'formato', coalesce(s.chosen_format, s.idea_format),
        'acdv', s.idea_acdv, 'territorio', s.territorio, 'etapa', s.stage, 'postar_em', s.post_date,
        'destino', s.destino, 'favorita', s.favorite, 'anotacoes', s.notes, 'historico', s.log,
        'mudou_em', s.stage_changed_at) order by s.stage_changed_at desc)
      from (select * from public.salvos_ideias
             where status <> 'fora_do_foco'
               and (stage_changed_at >= p_desde or post_date >= p_desde)
             order by stage_changed_at desc limit 600) s), '[]'::jsonb),
    'datas', coalesce((
      select jsonb_agg(jsonb_build_object('data', d.data, 'data_fim', d.data_fim, 'tipo', d.tipo, 'titulo', d.titulo, 'nota', d.nota) order by d.data)
      from public.calendario_datas d where coalesce(d.data_fim, d.data) >= p_desde), '[]'::jsonb));
end $$;


-- ──────────── 6. MOTOR MENSAL: PROPOR AS PAUTAS ────────────
-- p_items: lista JSON. Cada pauta: chave (única, ex.: "cal-2027-02-03-titulo"),
-- data (AAAA-MM-DD), formato (reels, carrossel, stories, post), acdv (A, C, D ou V),
-- territorio, titulo, resumo, gancho, nota.
-- A pauta entra SEMPRE em "Pautas propostas" (stage ideia). O motor não
-- aprova, não muda data de pauta existente e não mexe em cartão que você já moveu.
create or replace function public.calendario_propor(p_token text, p_items jsonb)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_count int := 0;
  i jsonb;
begin
  perform public.salvos_check_token(p_token);
  if jsonb_typeof(p_items) <> 'array' then raise exception 'p_items precisa ser uma lista'; end if;
  if jsonb_array_length(p_items) > 80 then raise exception 'no máximo 80 pautas por vez'; end if;

  for i in select * from jsonb_array_elements(p_items) loop
    if coalesce(i->>'chave','') !~ '^cal-[a-z0-9-]{3,60}$' then raise exception 'chave inválida: %', i->>'chave'; end if;
    if coalesce(i->>'formato','') not in ('reels','carrossel','stories','post') then raise exception 'formato inválido em %', i->>'chave'; end if;
    if coalesce(i->>'territorio','') not in ('estrutura','gestao','dados','entrega','bastidores') then raise exception 'território inválido em %', i->>'chave'; end if;
    if coalesce(i->>'acdv','') !~ '^[ACDV]$' then raise exception 'acdv inválido em %', i->>'chave'; end if;
    if nullif(trim(i->>'titulo'), '') is null then raise exception 'pauta sem título em %', i->>'chave'; end if;
    if (i->>'data')::date < current_date or (i->>'data')::date > current_date + 120 then
      raise exception 'data fora do intervalo em %', i->>'chave';
    end if;

    insert into public.salvos_ideias
      (origin, central_id, post_date, source_url, creator,
       idea_title, idea_hook, idea_outline, idea_format, idea_acdv, territorio, notes, fit,
       chosen_format, destino, stage, status, analyzed_at)
    values
      ('calendario', i->>'chave', (i->>'data')::date, 'central:' || (i->>'chave'), 'Calendário do mês',
       left(trim(i->>'titulo'), 300), nullif(left(i->>'gancho', 600), ''), nullif(left(i->>'resumo', 3000), ''),
       i->>'formato', i->>'acdv', i->>'territorio', nullif(left(i->>'nota', 1500), ''), 5,
       i->>'formato', 'calendario', 'ideia', 'novo', now())
    on conflict do nothing;
    if found then v_count := v_count + 1; end if;
  end loop;
  return v_count;
end $$;

revoke all on function public.calendario_contexto(text, date)  from public;
revoke all on function public.calendario_propor(text, jsonb)   from public;
grant execute on function public.calendario_contexto(text, date) to anon, authenticated;
grant execute on function public.calendario_propor(text, jsonb)  to anon, authenticated;


-- ──────────── 7. DATAS DE DEZEMBRO E JANEIRO ────────────
insert into public.calendario_datas (data, data_fim, tipo, titulo, nota)
select * from (values
    (date '2026-12-16', null, $t$aula$t$, $t$Aula fechada das convidadas do Clube$t$, $t$Tema: Seu Claude pronto para 2027.$t$),
    (date '2026-12-19', null, $t$gravacao$t$, $t$Último dia para gravar os vídeos do recesso$t$, $t$Depois disso, agendar as peças de 21/12 a 03/01.$t$),
    (date '2026-12-21', date '2027-01-04', $t$recesso$t$, $t$Recesso$t$, $t$Posts agendados. Stories do dia a dia ela faz na hora.$t$),
    (date '2026-12-25', null, $t$data$t$, $t$Natal$t$, null),
    (date '2027-01-01', null, $t$data$t$, $t$Ano novo$t$, null),
    (date '2027-01-05', null, $t$data$t$, $t$Volta do recesso$t$, $t$Reaquecer quem pediu para conversar em 2027.$t$),
    (date '2027-01-20', null, $t$lancamento$t$, $t$Aula aberta e abertura do Clube Mãos na IA$t$, $t$Data provisória, do planejamento de 02/12/2026. Confirmar.$t$)
) as v(data, data_fim, tipo, titulo, nota)
on conflict (data, titulo) do nothing;


-- ──────────── 8. PEÇAS DE 11/12/2026 A 03/01/2027 ────────────
-- Reels de 11 a 19/12: texto aprovado em 09/12, entram em "Para gravar", já com a pasta.
-- Peças do recesso: entram em "Texto para aprovar".
-- Stories com tema: texto aprovado, entram em "Pronto" (ela fala no dia).
-- Quem já entrou numa rodada anterior deste arquivo não é tocado.
insert into public.salvos_ideias
  (origin, central_id, post_date, source_url, creator,
   idea_title, idea_format, idea_acdv, territorio, fit,
   chosen_format, destino, stage, status, analyzed_at,
   final_text, caption, motor_note, pasta)
select 'calendario', v.chave, v.data, 'central:' || v.chave, 'Calendário do mês',
       v.titulo, v.formato, v.acdv, v.territorio, 5,
       v.formato, 'calendario', v.etapa, 'vou_postar', now(),
       v.texto, v.legenda, v.nota, v.pasta
from (values
    ($t$cal-1211-processo$t$, date '2026-12-11', $t$reels$t$, $t$A$t$, $t$estrutura$t$, $t$gravar$t$, $t$Você não precisa de mais prompts. Precisa de processo.$t$, $t$1. Gancho: "Se você já usa o Claude e ainda explica tudo de novo todos os dias, o que falta não é mais um prompt."
2. "Eu vejo isso em muitas empresárias: conhecem a ferramenta, salvam prompts, e continuam abrindo o chat para recomeçar do zero."
3. "Usar IA para responder uma tarefa é uma coisa. Estruturar um processo com IA é outra."
4. "Antes de qualquer prompt, eu olho três pontos: qual tarefa se repete, o que a ferramenta precisa saber sobre o negócio e qual resultado ela precisa entregar."
5. "Com isso organizado, você para de começar do zero. Você passa a ter uma forma de trabalhar."
6. Fecho: "Qual tarefa você explica de novo toda semana? Me conte nos comentários."$t$, $t$Você já usa IA, salva prompts, testa ferramenta. E mesmo assim abre o chat todos os dias para explicar tudo outra vez.

O que falta não é mais um prompt. É processo.

Antes de pedir qualquer coisa, eu olho três pontos:
1. Qual tarefa se repete no negócio.
2. O que a ferramenta precisa saber sobre a empresa.
3. Qual resultado ela precisa entregar.

Com isso organizado, a IA deixa de ser um lugar onde você pede coisas e passa a apoiar a sua rotina.

Qual tarefa você explica de novo toda semana? Me conte nos comentários.

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Roteiro 01 do Guia ACDV da Pri, adaptado. Stories de contexto: sequência 1 (modo manual).$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_processo_nao_prompt$t$),
    ($t$cal-1213-tres-coisas$t$, date '2026-12-13', $t$reels$t$, $t$C$t$, $t$bastidores$t$, $t$gravar$t$, $t$3 coisas que eu faria no meu negócio antes de o ano acabar$t$, $t$1. Gancho: "Três coisas que eu faria no meu negócio antes de 2026 acabar. Nenhuma delas é aprender uma ferramenta nova."
2. "Primeira: listar as tarefas que se repetiram o ano inteiro e escolher uma só para estruturar."
3. "Segunda: registrar no Claude como o meu negócio funciona. Quem é a minha cliente, o que eu entrego, qual é o meu padrão. Assim janeiro não começa com explicação."
4. "Terceira: olhar os números do ano com uma pergunta definida. Sem pergunta, relatório é só papel."
5. Fecho: "Tenho mais três, que eu mesma estou fazendo esta semana. Comente CLAUDE que eu envio."$t$, $t$Antes de o ano acabar, eu faria três coisas no meu negócio. Nenhuma delas é aprender uma ferramenta nova.

1. Listar as tarefas que se repetiram o ano inteiro e escolher uma para estruturar.
2. Registrar no Claude como o negócio funciona, para janeiro não começar com explicação.
3. Olhar os números do ano com uma pergunta definida.

Tenho mais três, que estou fazendo nesta semana. Comente CLAUDE que eu envio.

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$PENDENTE DELA: confirmar se as três são as dela e dizer as três do bônus (testadas). Isca CLAUDE com 3 mensagens de direct no arquivo da pasta.$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_3_coisas_antes_do_ano_acabar$t$),
    ($t$cal-1214-explicacao$t$, date '2026-12-14', $t$reels$t$, $t$C$t$, $t$estrutura$t$, $t$gravar$t$, $t$Você contrataria alguém e repetiria a mesma explicação todos os dias?$t$, $t$1. Gancho: "Você contrataria alguém e repetiria a mesma explicação todos os dias?"
2. "Com uma pessoa da equipe, você apresenta o processo, mostra o padrão, acompanha e ajusta. Você não recomeça a cada manhã."
3. "Com a IA, muita empresária faz o contrário: abre o chat, explica, pede, corrige, fecha. No dia seguinte, tudo de novo."
4. "O Claude não é funcionário e precisa da sua supervisão. Mas ele pode guardar o contexto, as instruções e a rotina."
5. "Se você ainda conduz cada pequena etapa, existe espaço para estruturar melhor esse uso."
6. Fecho: "O que você mais repete hoje: para a equipe ou para a IA?"$t$, $t$Com alguém da equipe, você apresenta o processo, mostra o padrão, acompanha e ajusta. Você não recomeça a cada manhã.

Com a IA, muita empresária faz o contrário: abre o chat, explica, pede, corrige e fecha. No dia seguinte, tudo de novo.

O Claude não é funcionário e precisa da sua supervisão. Mas ele pode guardar o contexto do negócio, as instruções e a rotina.

O que você mais repete hoje: para a equipe ou para a IA?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Roteiro 05 do Guia ACDV. A comparação é dela, dita na sessão.$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_mesma_explicacao_todo_dia$t$),
    ($t$cal-1215-mentorada$t$, date '2026-12-15', $t$reels$t$, $t$D$t$, $t$entrega$t$, $t$gravar$t$, $t$Foram 2 horas de sessão. Veja o que a minha mentorada recebe depois.$t$, $t$1. Gancho: "Terminei uma sessão de 2 horas de mentoria. O trabalho da minha mentorada não é rever a gravação inteira."
2. Mostrando a tela (portal fictício ou tela dela, sem nome de cliente): "Ela recebe a sessão separada por assunto, a transcrição e as tarefas do que combinamos."
3. "E um plano de ação com o próximo passo, no nível em que ela está."
4. "Eu faço assim porque o valor de um encontro não pode depender da memória de quem participou."
5. Virada: "Agora pense no seu serviço. Isso você também pode entregar para a sua cliente, a sua paciente, a sua mentorada."
6. Fecho: "O que a sua cliente leva para casa depois do atendimento?"$t$, $t$Uma sessão de mentoria comigo dura 2 horas. E o trabalho da mentorada não é rever a gravação inteira.

Depois do encontro, ela recebe a sessão separada por assunto, a transcrição, as tarefas combinadas e um plano de ação com o próximo passo.

O valor de um encontro não pode depender da memória de quem participou.

Agora pense no seu serviço: isso você também pode entregar para a sua cliente.

O que ela leva para casa depois do atendimento?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Bastidor semanal da mentoria (pedido da Pri). Tela: portal fictício ou captura dela sem nome, rosto ou dado de mentorada.$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_o_que_a_mentorada_recebe$t$),
    ($t$cal-1217-caos$t$, date '2026-12-17', $t$reels$t$, $t$A$t$, $t$gestao$t$, $t$gravar$t$, $t$Automatizar o caos não resolve o problema$t$, $t$1. Gancho: "Eu não automatizaria um processo que ninguém consegue explicar direito."
2. "Parece estranho vindo de quem trabalha com IA. Mas se as etapas são confusas e as informações estão espalhadas, a ferramenta só acelera a confusão."
3. "Antes, eu quero entender quatro coisas: o que inicia esse processo, quais informações ele usa, quem confere e o que é uma entrega bem feita."
4. "Isso é gestão. É o que eu trago da Administração e do financeiro para dentro da IA."
5. Fecho: "A pergunta não é o que dá para automatizar. É qual processo merece ser organizado primeiro."$t$, $t$Eu não automatizaria um processo que ninguém consegue explicar direito.

Se as etapas são confusas e as informações estão espalhadas, a ferramenta só acelera a confusão.

Antes, eu quero entender quatro coisas:
1. O que inicia esse processo.
2. Quais informações ele usa.
3. Quem confere.
4. O que é uma entrega bem feita.

Isso é gestão, e é o que eu trago da Administração e do financeiro para dentro da IA.

Qual processo do seu negócio merece ser organizado primeiro?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Roteiro 03 do Guia ACDV. Stories de contexto: sequência 4 (olhar de gestão).$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_automatizar_o_caos$t$),
    ($t$cal-1219-entrega$t$, date '2026-12-19', $t$reels$t$, $t$D$t$, $t$entrega$t$, $t$gravar$t$, $t$Sua entrega termina quando você envia o arquivo?$t$, $t$1. Gancho: "Sua entrega termina quando você envia o arquivo?"
2. "Quem vende serviço sabe quanto conhecimento existe por trás de uma entrega. A cliente, muitas vezes, só enxerga a reunião e o arquivo no final."
3. "Ela consegue acompanhar o que foi feito? Sabe o próximo passo? Encontra as informações com facilidade?"
4. "A IA pode ajudar a organizar isso: um espaço de acompanhamento, um painel, um material que a cliente usa de verdade."
5. "Não é tecnologia para impressionar. É tornar a entrega mais clara, e isso muda a percepção de valor."
6. Fecho: "Quer saber se você ainda usa a IA só no modo manual? Comente ESTRUTURA."$t$, $t$Quem vende serviço sabe quanto conhecimento existe por trás de uma entrega. A cliente, muitas vezes, só enxerga a reunião e o arquivo no final.

Ela consegue acompanhar o que foi feito? Sabe o próximo passo? Encontra as informações com facilidade?

A IA pode ajudar a organizar isso: um espaço de acompanhamento, um painel, um material que ela usa de verdade.

Não é tecnologia para impressionar. É tornar a entrega mais clara, e isso muda a percepção de valor.

Comente ESTRUTURA e eu envio os 7 sinais de que a sua empresa ainda usa IA no modo manual.

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Carrossel 04 do Guia ACDV, em vídeo. Isca ESTRUTURA (7 sinais) com 3 mensagens de direct no arquivo da pasta. PENDENTE: ela testar a isca antes de postar.$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_entrega_termina_no_arquivo$t$),
    ($t$cal-1221-recesso$t$, date '2026-12-21', $t$reels$t$, $t$D$t$, $t$estrutura$t$, $t$texto_aprovar$t$, $t$Estou de recesso, e o Claude continua trabalhando por mim$t$, $t$1. Gancho: "Eu estou de recesso. E uma parte do meu trabalho continua acontecendo sem mim."
2. "Não é mágica e não é a IA decidindo tudo. É rotina estruturada."
3. "Antes de sair, eu deixei tarefas com hora marcada: [dizer só o que fica rodando de verdade no recesso, por exemplo o resumo das novidades de IA]."
4. "Quando eu voltar, eu não começo do zero. Eu abro, confiro e aprovo."
5. "Isso só funciona porque o processo estava claro antes. Quem decide continuo sendo eu."
6. Fecho: "O que no seu negócio poderia continuar andando enquanto você descansa?"$t$, $t$Estou de recesso, e uma parte do meu trabalho continua acontecendo.

Não é mágica e não é a IA decidindo tudo. É rotina estruturada: tarefas com hora marcada, que eu deixei prontas antes de sair.

Quando eu voltar, eu abro, confiro e aprovo. Quem decide continuo sendo eu.

O que no seu negócio poderia continuar andando enquanto você descansa?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$ATENÇÃO À VERDADE: a cena 3 só pode citar o que roda com o computador desligado. Completar o colchete antes de gravar. Gravar antes de 19/12 e agendar.$t$, null),
    ($t$cal-1223-relatorio$t$, date '2026-12-23', $t$reels$t$, $t$A$t$, $t$dados$t$, $t$texto_aprovar$t$, $t$Relatório não é decisão$t$, $t$1. Gancho: "O Claude organiza os seus dados e monta um relatório em minutos. E depois, você sabe o que fazer com ele?"
2. "Relatório, sozinho, não é gestão. Painel cheio de número também não."
3. "No financeiro e na análise de dados eu aprendi uma ordem: primeiro a pergunta que você quer responder, depois os dados, só então a decisão."
4. "A IA acelera esse caminho. O olhar de gestão continua sendo seu."
5. Fecho: "Os números que você acompanha hoje ajudam a decidir, ou só ocupam uma planilha?"$t$, $t$O Claude organiza os seus dados e monta um relatório em minutos. E depois?

Relatório, sozinho, não é gestão. Painel cheio de número também não.

No financeiro e na análise de dados eu aprendi uma ordem: primeiro a pergunta que você quer responder, depois os dados, só então a decisão.

A IA acelera esse caminho. O olhar de gestão continua sendo seu.

Os números que você acompanha hoje ajudam a decidir, ou só ocupam uma planilha?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Roteiro 02 do Guia ACDV. Gravar antes de 19/12 e agendar.$t$, null),
    ($t$cal-1228-sabido-antes$t$, date '2026-12-28', $t$reels$t$, $t$C$t$, $t$bastidores$t$, $t$texto_aprovar$t$, $t$O que eu gostaria de ter sabido antes sobre o Claude$t$, $t$1. Gancho: "Três coisas que eu gostaria de ter sabido no meu primeiro mês com o Claude."
2. "Uma: ele trabalha melhor quando conhece o meu negócio. Eu perdi tempo explicando tudo a cada conversa."
3. "Duas: dá para deixar tarefa com hora marcada. Eu demorei para sair do chat."
4. "Três: resposta bonita não é resposta certa. Conferir faz parte."
5. [Se quiser, troque uma delas por um aprendizado seu deste ano, com a sua história.]
6. Fecho: "Qual dessas você ainda não usa? Me conte."$t$, $t$Três coisas que eu gostaria de ter sabido no meu primeiro mês com o Claude:

1. O Claude trabalha melhor quando conhece o negócio. Eu perdi tempo explicando tudo a cada conversa.
2. Dá para deixar tarefa com hora marcada. Eu demorei para sair do chat.
3. Resposta bonita não é resposta certa. Conferir faz parte.

Qual dessas você ainda não usa?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Pauta da Pri, sem a promessa de dinheiro. PENDENTE DELA: confirmar se os três aprendizados são dela. Gravar antes de 19/12 e agendar.$t$, null),
    ($t$cal-1230-claude-2027$t$, date '2026-12-30', $t$reels$t$, $t$A$t$, $t$estrutura$t$, $t$texto_aprovar$t$, $t$O que o Claude já faz hoje e vai importar no seu negócio em 2027$t$, $t$1. Gancho: "Três coisas que o Claude já faz hoje e que vão pesar no seu negócio em 2027. Todas eu uso."
2. "Tarefa com hora marcada: você define uma vez e ele executa no dia combinado."
3. "Contexto do negócio guardado: ele parte do que já sabe sobre a sua empresa."
4. "Painel no lugar de texto: você pede a informação organizada para decidir, não um parágrafo."
5. "Nenhuma delas é novidade de última hora. A diferença está em quem estrutura isso antes."
6. Fecho: "Qual você quer ver funcionando primeiro no seu negócio? Comente o número."$t$, $t$Três coisas que o Claude já faz hoje e que vão pesar no seu negócio em 2027. Todas eu uso.

1. Tarefa com hora marcada: você define uma vez e ele executa no dia combinado.
2. Contexto do negócio guardado: ele parte do que já sabe sobre a sua empresa.
3. Painel no lugar de texto: a informação organizada para decidir.

Nenhuma delas é novidade de última hora. A diferença está em quem estrutura isso antes.

Qual você quer ver funcionando primeiro? Comente o número.

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$PENDENTE: conferir a fonte de cada item na véspera da gravação e ela confirmar que usa os três. Se algum não se confirmar, trocar o item. Gravar antes de 19/12 e agendar.$t$, null),
    ($t$cal-0101-ano-novo$t$, date '2027-01-01', $t$post$t$, $t$C$t$, $t$bastidores$t$, $t$texto_aprovar$t$, $t$Frase de ano novo$t$, $t$Arte única, sem gravação. Duas opções de frase:

Opção 1: "Em 2027, menos tarefa repetida. Mais decisão sua."
Opção 2: "Que 2027 comece com o seu negócio organizado, e não com você explicando tudo de novo."$t$, $t$Feliz 2027.

Que o seu ano tenha menos tarefa repetida e mais espaço para as decisões que só você toma.

Eu volto no dia 5.

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Formato post (arte). Linha visual: frase de domingo. Escolher a opção no pedido de ajuste ou aprovar a 1.$t$, null),
    ($t$cal-0103-recuperar$t$, date '2027-01-03', $t$reels$t$, $t$D$t$, $t$gestao$t$, $t$texto_aprovar$t$, $t$O que uma empresária recupera quando organiza a operação$t$, $t$1. Gancho: "A pergunta que eu faria no começo do ano não é quantas tarefas a IA consegue fazer."
2. "É outra: o que você faria se não precisasse conduzir cada etapa da operação?"
3. "Talvez acompanhar melhor os seus números. Melhorar a experiência das clientes. Tomar aquela decisão que está sendo adiada."
4. "A tecnologia tem valor quando devolve a sua atenção para o que só você resolve."
5. Fecho: "O que está ocupando a sua atenção e não deveria depender de você?"$t$, $t$No começo do ano, a pergunta que eu faria não é quantas tarefas a IA consegue fazer.

É outra: o que você faria se não precisasse conduzir cada etapa da operação?

Talvez acompanhar melhor os números. Melhorar a experiência das clientes. Tomar aquela decisão que está sendo adiada.

A tecnologia tem valor quando devolve a sua atenção para o que só você resolve.

O que está ocupando a sua atenção e não deveria depender de você?

#inteligenciaartificial #claudeai #iaparanegocios #gestaodenegocios #empresarias #negociosdeservico$t$, $t$Roteiro 10 do Guia ACDV. Aquece a volta em 05/01. Gravar antes de 19/12 e agendar.$t$, null),
    ($t$cal-st-1214-manual$t$, date '2026-12-14', $t$stories$t$, $t$C$t$, $t$estrutura$t$, $t$pronto$t$, $t$Stories: Você já usa IA, mas ainda trabalha no modo manual?$t$, $t$Tela 1: "Hoje eu quero falar com quem já usa o Claude ou o ChatGPT no negócio."
Tela 2: "Você abre o chat, explica, recebe, ajusta, e amanhã faz tudo de novo?"
Tela 3: enquete "Sim, faço isso" / "Já tenho rotinas estruturadas".
Tela 4: "Isso não é usar errado. É sinal de que dá para estruturar melhor."
Tela 5: "O próximo nível não é salvar mais prompts. Me responda ESTRUTURA."$t$, null, $t$Sequência 1 do Guia ACDV. Pode repetir no dia 15.$t$, null),
    ($t$cal-st-1215-testo$t$, date '2026-12-15', $t$stories$t$, $t$A$t$, $t$bastidores$t$, $t$pronto$t$, $t$Stories: Eu testo antes de falar$t$, $t$Tela 1: "Uma coisa sobre mim: eu não ensino o que eu não testei."
Tela 2: contar a vez em que pesquisou um recurso antes de postar e viu que ainda não funcionava no Brasil (sem citar perfis).
Tela 3: "Prefiro chegar um dia depois e falar o que é verdade."
Tela 4: caixa de pergunta: "Qual função de IA você viu por aí e não conseguiu usar?"$t$, null, $t$Honestidade tecnológica, valor dela registrado no dossiê.$t$, null),
    ($t$cal-st-1216-aula$t$, date '2026-12-16', $t$stories$t$, $t$D$t$, $t$bastidores$t$, $t$pronto$t$, $t$Stories: bastidor da aula do Clube Mãos na IA$t$, $t$Tela 1: você preparando a aula, tela ou mesa.
Tela 2: "Hoje tem aula fechada com as convidadas do Clube Mãos na IA: Seu Claude pronto para 2027."
Tela 3: depois da aula, uma reação sua, do seu jeito.
Tela 4: "Em janeiro eu conto como participar."$t$, null, $t$Sem mostrar rosto, nome ou tela de participante sem autorização.$t$, null),
    ($t$cal-st-1217-gestao$t$, date '2026-12-17', $t$stories$t$, $t$A$t$, $t$gestao$t$, $t$pronto$t$, $t$Stories: o olhar de gestão$t$, $t$Tela 1: "Antes de automatizar qualquer tarefa, eu quero entender como ela funciona hoje."
Tela 2: "Quem inicia? Que informações entram? O que precisa ser conferido?"
Tela 3: "Se isso não está claro, a ferramenta só acelera o retrabalho."
Tela 4: "É por isso que a minha experiência em Administração, finanças e dados faz parte de como eu ensino IA."$t$, null, $t$Sequência 3 do Guia ACDV. Postar antes do Reels do dia.$t$, null),
    ($t$cal-st-1218-financeiro$t$, date '2026-12-18', $t$stories$t$, $t$C$t$, $t$bastidores$t$, $t$pronto$t$, $t$Stories: Antes da IA, eu era do financeiro$t$, $t$Tela 1: foto antiga ou do dia a dia. "Poucas pessoas sabem: eu comecei em contas a pagar e receber."
Tela 2: "Foi ali que eu me apaixonei por fórmula de planilha e comecei a montar painéis."
Tela 3: "Sempre me incomodou fazer à mão o que podia ser organizado."
Tela 4: "A IA não foi o começo. Foi a continuação."
Tela 5: caixa de pergunta: "O que você ainda faz à mão e não aguenta mais?"$t$, null, $t$Trajetória (dossiê, mapa da jornada). Não citar o nome das empresas. No mesmo dia: primeiro depoimento, se houver print e autorização na pasta depoimentos.$t$, null)
) as v(chave, data, formato, acdv, territorio, etapa, titulo, texto, legenda, nota, pasta)
on conflict do nothing;


-- Conferência: o calendário, na ordem das datas.
select to_char(post_date, 'DD/MM/YYYY') as postar_em, chosen_format as formato, idea_acdv as acdv,
       territorio, stage as etapa, left(idea_title, 70) as pauta
  from public.salvos_ideias
 where destino = 'calendario' and post_date >= date '2026-12-10'
 order by post_date, chosen_format;
