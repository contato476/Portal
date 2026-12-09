-- ════════════════════════════════════════════════════════════════════
-- 79 · CALENDÁRIO: PASTA E MATERIAL DE CADA PEÇA
-- Rodar no SQL Editor do Supabase, depois do sql/77. Pode rodar de novo.
--
-- O que muda:
--   1. Toda peça do calendário passa a ter a pasta dela no Drive (antes só o
--      Reels tinha, e só em "Para gravar"). Dentro: "material" (o que você
--      manda: fotos, prints, depoimentos), "bruto" (takes do Reels) e "final".
--   2. Campo novo "material_pedido": o que o motor precisa de você para aquela
--      peça. Aparece no cartão, com o caminho da pasta.
--   3. Campo novo "material_em": quando você clicou em "Já mandei o material".
--      Fica no histórico do cartão.
--   4. O motor passa a criar a pasta de qualquer peça do calendário e pode
--      dizer o que falta (salvos_deliver aceita "material_pedido").
--   5. O motor mensal pode propor a pauta já com o material ("material").
-- ════════════════════════════════════════════════════════════════════

-- ──────────── 1. CAMPOS NOVOS ────────────
alter table public.salvos_ideias
  add column if not exists material_pedido text,
  add column if not exists material_em     timestamptz;

alter table public.salvos_ideias drop constraint if exists salvos_material_chk;
alter table public.salvos_ideias add constraint salvos_material_chk
  check (material_pedido is null or char_length(material_pedido) <= 1500);


-- ──────────── 2. HISTÓRICO: "MATERIAL ENVIADO" ────────────
-- Mesmo gatilho do sql/77 (pedidos de ajuste), agora também anotando quando
-- você avisa que mandou o material.
create or replace function public.salvos_log_ajuste()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_quando text := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
begin
  if new.adjust_request is not null
     and new.adjust_request is distinct from old.adjust_request then
    new.log := coalesce(new.log, '[]'::jsonb) || jsonb_build_object(
      'quando', v_quando, 'etapa', new.stage, 'ajuste', left(new.adjust_request, 1000));
  end if;
  if new.material_em is not null
     and new.material_em is distinct from old.material_em then
    new.log := coalesce(new.log, '[]'::jsonb) || jsonb_build_object(
      'quando', v_quando, 'etapa', new.stage, 'material', 'enviado');
  end if;
  return new;
end $$;

revoke all on function public.salvos_log_ajuste() from public, anon, authenticated;


-- ──────────── 3. A FILA DO MOTOR DIÁRIO ────────────
-- Igual à do sql/77, com uma tarefa a mais no fim: peça do calendário que já
-- passou da pauta e ainda não tem pasta pede a tarefa "pasta".
-- Stories só ganham pasta quando há material pedido (a maioria é só falar no dia).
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
        when s.destino = 'calendario' and s.pasta is null
             and s.stage in ('texto_aprovar', 'pronto')
             and (s.chosen_format <> 'stories' or s.material_pedido is not null) then 'pasta'   -- NOVO
        when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
             and s.origin <> 'calendario'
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


-- ──────────── 4. A ENTREGA DO MOTOR ────────────
-- Igual à do sql/54, aceitando também "material_pedido". Quando o motor muda
-- o que pede, o aviso "já mandei" é zerado, porque o pedido é outro.
create or replace function public.salvos_deliver(p_token text, p_id uuid, p_patch jsonb)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  r public.salvos_ideias%rowtype;
  v_url text := nullif(p_patch->>'art_url', '');
  v_mat text := left(nullif(trim(p_patch->>'material_pedido'), ''), 1500);
begin
  perform public.salvos_check_token(p_token);
  select * into r from public.salvos_ideias where id = p_id for update;
  if not found then raise exception 'ficha não encontrada'; end if;
  if v_url is not null and v_url !~ '^https://' then
    raise exception 'art_url precisa começar com https://';
  end if;

  update public.salvos_ideias set
    sketch_reels     = coalesce(nullif(p_patch->>'sketch_reels', ''),     sketch_reels),
    sketch_carrossel = coalesce(nullif(p_patch->>'sketch_carrossel', ''), sketch_carrossel),
    final_text       = coalesce(nullif(p_patch->>'final_text', ''),       final_text),
    caption          = coalesce(nullif(p_patch->>'caption', ''),          caption),
    art_url          = coalesce(v_url,                                     art_url),
    art_path         = coalesce(nullif(p_patch->>'art_path', ''),         art_path),
    pasta            = coalesce(left(nullif(p_patch->>'pasta', ''), 500), pasta),
    motor_note       = coalesce(nullif(p_patch->>'motor_note', ''),       motor_note),
    material_pedido  = coalesce(v_mat, material_pedido),
    material_em      = case when v_mat is not null and v_mat is distinct from r.material_pedido then null else material_em end,
    stage = case when r.stage = 'quero_fazer' and nullif(p_patch->>'final_text', '') is not null
                 then 'texto_aprovar' else stage end,
    adjust_request = case
      when r.stage = 'texto_aprovar' and nullif(p_patch->>'final_text', '') is not null then null
      when r.stage = 'arte_aprovar'  and (v_url is not null or nullif(p_patch->>'art_path', '') is not null) then null
      else adjust_request end
  where id = p_id;

  return (select stage from public.salvos_ideias where id = p_id);
end $$;

revoke all on function public.salvos_deliver(text, uuid, jsonb) from public;
grant execute on function public.salvos_deliver(text, uuid, jsonb) to anon, authenticated;


-- ──────────── 5. MOTOR MENSAL: PROPOR JÁ COM O MATERIAL ────────────
-- Igual à do sql/77, aceitando também "material" em cada pauta.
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
       chosen_format, destino, stage, status, analyzed_at, material_pedido)
    values
      ('calendario', i->>'chave', (i->>'data')::date, 'central:' || (i->>'chave'), 'Calendário do mês',
       left(trim(i->>'titulo'), 300), nullif(left(i->>'gancho', 600), ''), nullif(left(i->>'resumo', 3000), ''),
       i->>'formato', i->>'acdv', i->>'territorio', nullif(left(i->>'nota', 1500), ''), 5,
       i->>'formato', 'calendario', 'ideia', 'novo', now(), nullif(left(trim(i->>'material'), 1500), ''))
    on conflict do nothing;
    if found then v_count := v_count + 1; end if;
  end loop;
  return v_count;
end $$;

revoke all on function public.calendario_propor(text, jsonb) from public;
grant execute on function public.calendario_propor(text, jsonb) to anon, authenticated;


-- ──────────── 6. PASTA E MATERIAL DAS PEÇAS QUE JÁ EXISTEM ────────────
-- Dezembro, recesso e as pautas de janeiro. As pastas já foram criadas no
-- Drive em 09/12/2026. Só preenche o que está vazio: não desfaz o que você
-- ou o motor já mudaram.
update public.salvos_ideias s set
  pasta           = coalesce(s.pasta, v.pasta),
  material_pedido = coalesce(s.material_pedido, v.material)
from (values
    ($t$cal-1211-processo$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_processo_nao_prompt$t$, null),
    ($t$cal-1213-tres-coisas$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_3_coisas_antes_do_ano_acabar$t$, null),
    ($t$cal-1214-explicacao$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_mesma_explicacao_todo_dia$t$, null),
    ($t$cal-1215-mentorada$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_o_que_a_mentorada_recebe$t$, $t$Gravação de tela ou capturas do que a mentorada recebe depois da sessão, sem nome, rosto ou dado dela.$t$),
    ($t$cal-1217-caos$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_automatizar_o_caos$t$, null),
    ($t$cal-1219-entrega$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_entrega_termina_no_arquivo$t$, $t$Opcional: captura de um material ou portal de entrega seu, sem dado de cliente.$t$),
    ($t$cal-1221-recesso$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_recesso_claude_trabalhando$t$, $t$Capturas das tarefas agendadas que rodam de verdade no seu recesso, sem dado de cliente.$t$),
    ($t$cal-1223-relatorio$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_relatorio_nao_e_decisao$t$, null),
    ($t$cal-1228-sabido-antes$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_gostaria_de_ter_sabido$t$, null),
    ($t$cal-1230-claude-2027$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_claude_em_2027$t$, $t$Gravação de tela de cada recurso citado, feita por você no seu Claude.$t$),
    ($t$cal-0101-ano-novo$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\post_frase_de_ano_novo$t$, null),
    ($t$cal-0103-recuperar$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_o_que_se_recupera$t$, null),
    ($t$cal-2027-01-05-primeira-semana$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_0501_primeira_semana$t$, null),
    ($t$cal-2027-01-05-stories-voltei$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_0501_voltei$t$, null),
    ($t$cal-2027-01-06-nao-e-falta-de-ferramenta$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_0601_nao_e_falta_de_ferramenta$t$, null),
    ($t$cal-2027-01-07-ia-a-favor-da-operacao$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\carrossel_0701_ia_a_favor_da_operacao$t$, $t$Um ou dois prints de uma tarefa recorrente sua no Claude (projeto ou tarefa agendada), sem dado de cliente.$t$),
    ($t$cal-2027-01-08-mentora-de-ia-nutricionista$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_0801_mentora_de_ia_nutricionista$t$, null),
    ($t$cal-2027-01-09-stories-bastidor-mentoria$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_0901_bastidor_mentoria$t$, $t$Opcional: foto ou vídeo curto do seu preparo para o encontro, sem tela com dado de mentorada.$t$),
    ($t$cal-2027-01-10-equipe-enxuta$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1001_equipe_enxuta$t$, null),
    ($t$cal-2027-01-11-claude-com-contexto$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1101_claude_com_contexto$t$, $t$Gravação da sua tela com o mesmo pedido feito sem contexto e com contexto, usando dados de exemplo.$t$),
    ($t$cal-2027-01-12-stories-depoimento-1$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_1201_depoimento_1$t$, $t$O print ou o vídeo do depoimento e a autorização da pessoa (sem autorização, a peça vira bastidor).$t$),
    ($t$cal-2027-01-13-conhecer-nao-e-aplicar$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1301_conhecer_nao_e_aplicar$t$, null),
    ($t$cal-2027-01-14-5-perguntas-antes-de-automatizar$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\carrossel_1401_5_perguntas_antes_de_automatizar$t$, null),
    ($t$cal-2027-01-15-mais-uma-aula-solta$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1501_mais_uma_aula_solta$t$, null),
    ($t$cal-2027-01-16-stories-convite-aula$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_1601_convite_aula$t$, $t$Data, horário, tema e link da aula aberta, em um arquivo de texto ou nas anotações do cartão.$t$),
    ($t$cal-2027-01-17-por-que-criei-o-clube$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1701_por_que_criei_o_clube$t$, $t$Opcional: fotos do workshop ou da aula fechada de dezembro, sem rosto de participante sem autorização.$t$),
    ($t$cal-2027-01-18-convite-aula-aberta$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1801_convite_aula_aberta$t$, $t$Data, horário, tema e link da aula aberta, em um arquivo de texto ou nas anotações do cartão.$t$),
    ($t$cal-2027-01-19-produzir-mais-ou-gerir-melhor$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_1901_produzir_mais_ou_gerir_melhor$t$, null),
    ($t$cal-2027-01-20-stories-dia-da-aula$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_2001_dia_da_aula$t$, null),
    ($t$cal-2027-01-21-mentoria-clube-ou-implementacao$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2101_mentoria_clube_ou_implementacao$t$, null),
    ($t$cal-2027-01-22-por-dentro-do-clube$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\carrossel_2201_por_dentro_do_clube$t$, $t$De 4 a 6 capturas do portal do Clube (trilhas, encontros, materiais), sem nome nem foto de aluna.$t$),
    ($t$cal-2027-01-23-stories-prova-clube$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_2301_prova_clube$t$, $t$O print ou o vídeo do depoimento e a autorização da pessoa (sem autorização, a peça vira bastidor).$t$),
    ($t$cal-2027-01-24-programa-de-negocios$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2401_programa_de_negocios$t$, $t$O nome do programa e a situação que você quer comentar, nas anotações do cartão. Sem trecho do programa.$t$),
    ($t$cal-2027-01-25-mentora-de-ia-arquiteta$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2501_mentora_de_ia_arquiteta$t$, null),
    ($t$cal-2027-01-26-stories-bastidor-mentoria-2$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_2601_bastidor_mentoria_2$t$, $t$Opcional: foto ou vídeo curto do seu preparo para o encontro, sem tela com dado de mentorada.$t$),
    ($t$cal-2027-01-27-dashboard-bonito$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2701_dashboard_bonito$t$, $t$Opcional: gravação de tela de um painel com dados fictícios.$t$),
    ($t$cal-2027-01-28-quando-buscar-mentoria$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2801_quando_buscar_mentoria$t$, null),
    ($t$cal-2027-01-29-entrega-mais-valiosa$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\reels_2901_entrega_mais_valiosa$t$, $t$Um exemplo da sua entrega (captura de portal, painel ou material), sem dado de cliente.$t$),
    ($t$cal-2027-01-30-stories-duvidas-clube$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\stories_3001_duvidas_clube$t$, null),
    ($t$cal-2027-01-31-frase-de-domingo$t$, $t$G:\Meu Drive\Claude\Projects\Marketing\post_3101_frase_de_domingo$t$, null)
) as v(chave, pasta, material)
where s.central_id = v.chave and s.destino = 'calendario';

-- Conferência: peças do calendário com pasta e com material pedido.
select count(*) filter (where pasta is not null)           as com_pasta,
       count(*) filter (where material_pedido is not null) as com_material_pedido,
       count(*)                                            as pecas_do_calendario
from public.salvos_ideias where destino = 'calendario' and central_id like 'cal-%';
