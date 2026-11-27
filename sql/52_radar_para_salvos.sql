-- ════════════════════════════════════════════════════════════════════
-- 52_RADAR_PARA_SALVOS.SQL
-- O que você marca no Radar IA vai sozinho para onde vira trabalho (27/11/2026).
-- Depende do sql/19 (Radar IA), sql/48 e sql/50 (Salvos e motor).
--
-- POR QUÊ ISTO EXISTE: novidade de IA perde valor rápido. Antes, o que você
-- marcava no Radar ficava parado lá. Agora, no momento em que você marca:
--
--   Estrela, Testei ou Vou postar  vira cartão em "Novas ideias" no quadro
--                                  Salvos. O motor escreve os dois esboços e,
--                                  dali em diante, é o caminho de sempre.
--   Virou produto                  vira tarefa no kanban, no projeto
--                                  "Ideias de produto".
--   Descartado                     nunca entra. Se já tinha virado cartão e o
--                                  cartão ainda está em "Novas ideias", ele
--                                  vai para "Não fazer".
--   Postado                        não entra (já foi feito).
--
-- COMO FUNCIONA: um gatilho (regra que dispara sozinha no banco) olha cada
-- mudança de estrela ou de situação no Radar e chama radar_encaminhar().
-- Tudo acontece dentro do banco: nenhuma senha nem token novo.
--
-- Os cartões do Radar passam na frente na fila do motor.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo. Na primeira vez, o que você já tinha marcado no
-- Radar entra de uma vez.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. COLUNAS NOVAS ────────────
-- O cartão sabe de qual item do Radar veio (e o mesmo item não vira dois cartões).
alter table public.salvos_ideias
  add column if not exists radar_id uuid references public.radar_items(id) on delete set null;
create unique index if not exists uq_salvos_radar on public.salvos_ideias(radar_id) where radar_id is not null;

-- O item do Radar sabe qual tarefa do kanban ele virou.
alter table public.radar_items
  add column if not exists task_id uuid references public.tasks(id) on delete set null;

-- Nova origem do cartão: radar.
alter table public.salvos_ideias drop constraint if exists salvos_ideias_origin_check;
alter table public.salvos_ideias drop constraint if exists salvos_origin_chk;
alter table public.salvos_ideias add  constraint salvos_origin_chk
  check (origin in ('varredura','link','exportacao','radar'));


-- ──────────── 2. ENCAMINHAR UM ITEM DO RADAR ────────────
create or replace function public.radar_encaminhar(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  r       public.radar_items%rowtype;
  v_proj  uuid;
  v_task  uuid;
  c_proj  constant text := 'Ideias de produto';
begin
  select * into r from public.radar_items where id = p_id;
  if not found or r.category = 'resumo' then return; end if;

  -- Descartado: tira do caminho o cartão que ainda é só ideia.
  if r.status = 'descartado' then
    update public.salvos_ideias set stage = 'nao_fazer'
     where radar_id = r.id and stage = 'ideia';
    return;
  end if;

  -- Virou produto: tarefa no kanban (uma só por item).
  if r.status = 'virou_produto' then
    if r.task_id is null or not exists (select 1 from public.tasks where id = r.task_id) then
      select id into v_proj from public.projects where name = c_proj limit 1;
      if v_proj is null then
        insert into public.projects (name, description, status, start_date, color, priority)
        values (c_proj,
          'Ideias de produto que nascem do Radar IA. Cada item marcado como "Virou produto" no Radar entra aqui como tarefa.',
          'em_andamento', (now() at time zone 'America/Sao_Paulo')::date, '#00d286', 'media')
        returning id into v_proj;
      end if;

      insert into public.tasks (title, description, project_id, start_date, priority, order_num)
      values (
        left('Produto do Radar: ' || r.title, 200),
        concat_ws(E'\n\n',
          nullif(r.summary, ''),
          case when nullif(r.why_it_matters, '') is not null then 'Por que importa: ' || r.why_it_matters end,
          case when nullif(r.try_this, '')       is not null then 'Teste isso: '      || r.try_this end,
          case when nullif(r.source_url, '')     is not null then 'Fonte: ' || coalesce(r.source_name || ' ', '') || r.source_url end,
          'Veio do Radar IA de ' || to_char(r.radar_date, 'DD/MM/YYYY') || '.'),
        v_proj, (now() at time zone 'America/Sao_Paulo')::date, 'media', 0)
      returning id into v_task;

      update public.radar_items set task_id = v_task where id = r.id;
    end if;
    return;
  end if;

  -- Estrela, Testei ou Vou postar: cartão no quadro Salvos.
  if r.status in ('testei','vou_postar') or (r.favorite and r.status = 'novo') then
    -- Se você tinha descartado e voltou atrás, o cartão volta para as ideias.
    update public.salvos_ideias set stage = 'ideia'
     where radar_id = r.id and stage = 'nao_fazer';

    insert into public.salvos_ideias
      (origin, radar_id, source_url, creator, hook_type, fit,
       structure, why_it_works, take, idea_title, idea_hook, notes,
       status, analyzed_at)
    values
      ('radar', r.id,
       coalesce(nullif(r.source_url, ''), 'radar:' || r.id::text),
       left(r.source_name, 80),
       'novidade',
       r.relevance,
       r.summary,          -- o que é
       r.why_it_matters,   -- por que importa
       r.try_this,         -- teste isso
       left(r.title, 300),
       r.post_idea,
       r.notes,
       'novo', now())      -- analyzed_at preenchido: o motor já escreve os esboços
    on conflict do nothing;
  end if;
end $$;

create or replace function public.radar_encaminhar_trg()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform public.radar_encaminhar(new.id);
  return null;
end $$;

drop trigger if exists trg_radar_encaminhar on public.radar_items;
create trigger trg_radar_encaminhar
  after insert or update of favorite, status on public.radar_items
  for each row execute function public.radar_encaminhar_trg();

revoke all on function public.radar_encaminhar(uuid)  from public, anon, authenticated;
revoke all on function public.radar_encaminhar_trg()  from public, anon, authenticated;


-- ──────────── 3. A FILA DO MOTOR (Radar na frente) ────────────
-- Igual à do sql/50, com uma mudança: os cartões do Radar vêm primeiro.
create or replace function public.salvos_queue(p_token text)
returns table(tarefa text, ficha jsonb)
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return query
    select t.tarefa, to_jsonb(s) - 'log'
    from public.salvos_ideias s
    cross join lateral (select case
        when s.stage = 'quero_fazer'                                        then 'texto'
        when s.stage = 'texto_aprovar' and s.adjust_request is not null     then 'ajuste_texto'
        when s.stage = 'arte_aprovar'  and s.adjust_request is not null     then 'ajuste_arte'
        when s.stage = 'arte_aprovar'  and s.art_url is null and s.art_path is null then 'arte'
        when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
             and (s.sketch_reels is null or s.sketch_carrossel is null)     then 'esbocos'
      end as tarefa) t
    where t.tarefa is not null
    order by (s.origin = 'radar') desc,
             case t.tarefa when 'ajuste_texto' then 1 when 'ajuste_arte' then 2 when 'texto' then 3 when 'arte' then 4 else 5 end,
             s.stage_changed_at;
end $$;

revoke all on function public.salvos_queue(text) from public;
grant execute on function public.salvos_queue(text) to anon, authenticated;


-- ──────────── 4. O QUE VOCÊ JÁ TINHA MARCADO ────────────
select public.radar_encaminhar(id)
  from public.radar_items
 where favorite or status in ('testei','vou_postar','virou_produto');

-- Conferência
select 'cartões do Radar no quadro' as o_que, count(*) as quantos from public.salvos_ideias where origin = 'radar'
union all
select 'tarefas de produto no kanban', count(*) from public.radar_items where task_id is not null;
