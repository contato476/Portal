-- ════════════════════════════════════════════════════════════════════
-- 54_REELS_VIDEO_BRUTO.SQL
-- O motor edita o vídeo bruto do Reels (27/11/2026).
-- Depende do sql/50 e do sql/52 (pode rodar com ou sem o sql/53).
--
-- POR QUÊ ISTO EXISTE: antes, o Reels parava no roteiro aprovado. Agora:
--
--   Texto para aprovar   você aprova o roteiro do Reels
--   Para gravar (nova)   o motor cria a pasta da peça no Drive; você grava,
--                        sobe os vídeos em "bruto" e clica em "Já gravei"
--   Arte ou vídeo        o motor edita (corta silêncio e repetição, legenda,
--   para aprovar         capas) e deixa o vídeo em "final"; você aprova
--                        ou pede ajuste
--   Pronto / Postado     como antes
--
-- CAMPOS
--   pasta     pasta da peça no Drive (com "bruto" e "final" dentro)
--   art_path  no Reels, o vídeo editado (no carrossel continua sendo a arte)
--
-- A FILA DO MOTOR ganha três tarefas:
--   pasta         Reels em "Para gravar" ainda sem pasta: criar
--   video         Reels em "vídeo para aprovar" sem vídeo: editar
--   ajuste_video  você pediu ajuste no vídeo
-- O motor continua sem poder aprovar ou mover cartão para frente: quem
-- leva para "Para gravar" e clica em "Já gravei" é você.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo. Não mexe em nenhum cartão.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. ETAPA NOVA E CAMPO DA PASTA ────────────
alter table public.salvos_ideias
  add column if not exists pasta text;   -- pasta da peça no Drive

alter table public.salvos_ideias drop constraint if exists salvos_stage_chk;
alter table public.salvos_ideias add  constraint salvos_stage_chk
  check (stage in ('ideia','quero_fazer','texto_aprovar','gravar','arte_aprovar','pronto','postado','nao_fazer'));

-- "Para gravar" é só de Reels.
alter table public.salvos_ideias drop constraint if exists salvos_gravar_chk;
alter table public.salvos_ideias add  constraint salvos_gravar_chk
  check (stage <> 'gravar' or chosen_format = 'reels');


-- ──────────── 2. A FILA DO MOTOR ────────────
-- Ordem: o que você já escolheu (ajustes, pasta, textos, arte e vídeo),
-- depois os esboços. Em cada grupo o Radar IA na frente, o mais novo antes.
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
             and (s.sketch_reels is null or s.sketch_carrossel is null)     then 'esbocos'
      end as tarefa) t
    where t.tarefa is not null
    order by case t.tarefa
               when 'ajuste_texto' then 1 when 'ajuste_arte' then 2 when 'ajuste_video' then 2
               when 'pasta' then 3 when 'texto' then 3
               when 'arte' then 4 when 'video' then 4 else 5 end,
             (s.origin = 'radar') desc,
             r.radar_date desc nulls last,
             s.stage_changed_at;
end $$;


-- ──────────── 3. A ENTREGA DO MOTOR ────────────
-- Igual à do sql/50, aceitando também "pasta".
-- No Reels, entregar o vídeo é preencher art_path com o arquivo final.
create or replace function public.salvos_deliver(p_token text, p_id uuid, p_patch jsonb)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  r public.salvos_ideias%rowtype;
  v_url text := nullif(p_patch->>'art_url', '');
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
    stage = case when r.stage = 'quero_fazer' and nullif(p_patch->>'final_text', '') is not null
                 then 'texto_aprovar' else stage end,
    adjust_request = case
      when r.stage = 'texto_aprovar' and nullif(p_patch->>'final_text', '') is not null then null
      when r.stage = 'arte_aprovar'  and (v_url is not null or nullif(p_patch->>'art_path', '') is not null) then null
      else adjust_request end
  where id = p_id;

  return (select stage from public.salvos_ideias where id = p_id);
end $$;

revoke all on function public.salvos_queue(text)                from public;
revoke all on function public.salvos_deliver(text, uuid, jsonb) from public;
grant execute on function public.salvos_queue(text)                to anon, authenticated;
grant execute on function public.salvos_deliver(text, uuid, jsonb) to anon, authenticated;

-- Conferência: Reels por etapa.
select stage as etapa, count(*) as reels from public.salvos_ideias
 where chosen_format = 'reels' group by stage order by 1;
