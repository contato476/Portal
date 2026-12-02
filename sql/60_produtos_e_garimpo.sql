-- ════════════════════════════════════════════════════════════════════
-- 60_PRODUTOS_E_GARIMPO.SQL
-- Ideias de produto, conteúdo que nasce das reuniões e perfil do negócio
-- (02/12/2026). Depende do sql/19 (Radar IA), sql/48, sql/50, sql/52 e,
-- se você for usar a Central no quadro, rode o sql/59 ANTES deste.
--
-- POR QUÊ ISTO EXISTE: toda sexta o Claude, no seu computador, lê as
-- reuniões novas da pasta do Google Meet (o "garimpo") e separa:
--
--   1. Ideias de produto     dores que as clientes repetem e que podem
--                            virar modelo, aula, mini sistema ou serviço.
--                            Vão para a tela Ideias de produto.
--   2. Ideias de conteúdo    viram cartão no quadro Salvos, com o selo
--                            "Clientes". O motor de sempre escreve.
--   3. Sugestões de perfil   o que mudou na sua empresa e no seu jeito
--                            de falar. Você aprova em Configurações.
--
-- O Radar IA também alimenta a tela de produtos: "Virou produto" e as
-- dores e produtos que você favoritar entram lá. A tarefa no kanban
-- deixa de nascer na hora e passa a nascer quando você mover o cartão
-- para "Vou criar".
--
-- LGPD: nenhuma tabela daqui guarda nome de cliente, de empresa ou de
-- participante. A evidência de uma reunião guarda só a data, o segmento
-- (ex.: "consultoria de gestão") e um resumo. A reunião e a cliente
-- entram como códigos embaralhados, que servem só para contar "quantas
-- reuniões" e "quantas clientes diferentes" sem dizer quem são.
--
-- O TOKEN é o mesmo dos Salvos (sql/48): nada novo para colar.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. AS IDEIAS DE PRODUTO ────────────
create table if not exists public.produtos_ideias (
  id               uuid primary key default gen_random_uuid(),
  captured_date    date not null default (now() at time zone 'America/Sao_Paulo')::date,

  -- De onde veio: garimpo das reuniões, Radar IA ou cadastrada por você
  origin           text not null default 'manual'
                   check (origin in ('reuniao','radar','manual')),
  chave            text,     -- nome curto e fixo da dor, para o garimpo não duplicar
  radar_id         uuid references public.radar_items(id) on delete set null,
  source_url       text,     -- fonte da novidade, quando veio do Radar

  -- A ideia
  title            text not null,
  pain             text,     -- a dor observada
  audience         text,     -- para quem (segmento, nunca nome)
  solution         text,     -- o que seria o produto
  format           text check (format in ('modelo','mini_sistema','aula','isca','servico','mentoria','outro')),
  effort           text check (effort in ('baixo','medio','alto')),

  -- A força da ideia (calculada a partir das evidências)
  meetings_count   int  not null default 0,
  clients_count    int  not null default 0,
  last_seen        date,

  -- O seu check
  stage            text not null default 'ideia'
                   check (stage in ('ideia','avaliando','vou_criar','construindo','lancado','nao_fazer')),
  favorite         boolean not null default false,
  notes            text,
  task_id          uuid references public.tasks(id) on delete set null,   -- tarefa do kanban, criada em "Vou criar"
  archived_at      timestamptz,                                           -- lixeira

  stage_changed_at timestamptz not null default now(),
  log              jsonb not null default '[]'::jsonb,   -- histórico: quando, quem, o quê
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create unique index if not exists uq_produtos_chave on public.produtos_ideias(chave)    where chave is not null;
create unique index if not exists uq_produtos_radar on public.produtos_ideias(radar_id) where radar_id is not null;
create index        if not exists idx_produtos_stage on public.produtos_ideias(stage);

alter table public.produtos_ideias enable row level security;
drop policy if exists "admin_all" on public.produtos_ideias;
create policy "admin_all" on public.produtos_ideias
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());


-- ──────────── 2. AS EVIDÊNCIAS (uma por reunião em que a dor apareceu) ────────────
create table if not exists public.produtos_evidencias (
  id           uuid primary key default gen_random_uuid(),
  produto_id   uuid not null references public.produtos_ideias(id) on delete cascade,
  meeting_ref  text not null,   -- código embaralhado da reunião
  client_ref   text,            -- código embaralhado da cliente
  meeting_date date,
  segment      text,            -- ex.: consultoria de gestão, arquitetura
  summary      text,            -- o que apareceu, sem nome de ninguém
  created_at   timestamptz not null default now(),
  unique (produto_id, meeting_ref)
);
create index if not exists idx_prod_evid_produto on public.produtos_evidencias(produto_id);

alter table public.produtos_evidencias enable row level security;
drop policy if exists "admin_all" on public.produtos_evidencias;
create policy "admin_all" on public.produtos_evidencias
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());


-- ──────────── 3. HISTÓRICO, ETAPA E TAREFA NO KANBAN ────────────
-- Roda antes de cada alteração de uma ideia. Anota quem mudou o quê e,
-- quando você leva o cartão para "Vou criar", cria a tarefa no projeto
-- "Ideias de produto" do kanban (uma só por ideia).
create or replace function public.produtos_registrar()
returns trigger language plpgsql as $$
declare
  v_quem   text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'email', 'sistema');
  v_quando text := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
  v_campos text[] := '{}';
  v_proj   uuid;
  c_proj   constant text := 'Ideias de produto';
begin
  new.updated_at := now();

  if new.title    is distinct from old.title    then v_campos := array_append(v_campos, 'título'); end if;
  if new.pain     is distinct from old.pain     then v_campos := array_append(v_campos, 'dor'); end if;
  if new.audience is distinct from old.audience then v_campos := array_append(v_campos, 'para quem'); end if;
  if new.solution is distinct from old.solution then v_campos := array_append(v_campos, 'o que seria o produto'); end if;
  if new.format   is distinct from old.format   then v_campos := array_append(v_campos, 'formato'); end if;
  if new.effort   is distinct from old.effort   then v_campos := array_append(v_campos, 'esforço'); end if;
  if array_length(v_campos, 1) > 0 then
    new.log := new.log || jsonb_build_object('quando', v_quando, 'quem', v_quem,
      'o_que', 'editou ' || array_to_string(v_campos, ', '));
  end if;

  if new.archived_at is distinct from old.archived_at then
    new.log := new.log || jsonb_build_object('quando', v_quando, 'quem', v_quem,
      'o_que', case when new.archived_at is null then 'tirou da lixeira' else 'mandou para a lixeira' end);
  end if;

  if new.stage is distinct from old.stage then
    new.stage_changed_at := now();
    new.log := new.log || jsonb_build_object('quando', v_quando, 'quem', v_quem,
      'o_que', 'moveu', 'de', old.stage, 'para', new.stage);

    if new.stage = 'vou_criar'
       and (new.task_id is null or not exists (select 1 from public.tasks where id = new.task_id)) then
      select id into v_proj from public.projects where name = c_proj limit 1;
      if v_proj is null then
        insert into public.projects (name, description, status, start_date, color, priority)
        values (c_proj,
          'Ideias de produto que você decidiu criar. Cada cartão levado para "Vou criar" na tela Ideias de produto entra aqui como tarefa.',
          'em_andamento', (now() at time zone 'America/Sao_Paulo')::date, '#00d286', 'media')
        returning id into v_proj;
      end if;

      insert into public.tasks (title, description, project_id, start_date, priority, order_num)
      values (
        left('Produto: ' || new.title, 200),
        concat_ws(E'\n\n',
          case when nullif(new.pain, '')     is not null then 'Dor: '          || new.pain end,
          case when nullif(new.audience, '') is not null then 'Para quem: '    || new.audience end,
          case when nullif(new.solution, '') is not null then 'O que seria: '  || new.solution end,
          case when new.meetings_count > 0 then
            'Apareceu em ' || new.meetings_count || ' reunião(ões), de ' || new.clients_count || ' cliente(s) diferente(s).' end,
          'Veio da tela Ideias de produto.'),
        v_proj, (now() at time zone 'America/Sao_Paulo')::date, 'media', 0)
      returning id into new.task_id;
    end if;
  end if;

  return new;
end $$;

drop trigger if exists trg_produtos_registrar on public.produtos_ideias;
create trigger trg_produtos_registrar
  before update on public.produtos_ideias
  for each row execute function public.produtos_registrar();


-- ──────────── 4. A FORÇA DA IDEIA SE RECALCULA SOZINHA ────────────
-- Cada evidência nova ou apagada refaz a conta de reuniões e de clientes.
create or replace function public.produtos_recontar()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_id uuid := coalesce(new.produto_id, old.produto_id);
begin
  update public.produtos_ideias p set
    meetings_count = (select count(*)                   from public.produtos_evidencias e where e.produto_id = v_id),
    clients_count  = (select count(distinct client_ref) from public.produtos_evidencias e where e.produto_id = v_id),
    last_seen      = (select max(meeting_date)          from public.produtos_evidencias e where e.produto_id = v_id),
    log = case when tg_op = 'INSERT' then p.log || jsonb_build_object(
            'quando', to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
            'quem', 'garimpo das reuniões',
            'o_que', 'nova evidência' || coalesce(', reunião de ' || to_char(new.meeting_date, 'DD/MM/YYYY'), ''))
          else p.log end
  where p.id = v_id;
  return null;
end $$;

drop trigger if exists trg_produtos_recontar on public.produtos_evidencias;
create trigger trg_produtos_recontar
  after insert or delete on public.produtos_evidencias
  for each row execute function public.produtos_recontar();


-- ──────────── 5. O GARIMPO GRAVA AS IDEIAS DE PRODUTO ────────────
-- p_items: lista JSON. Cada item:
--   chave, title, pain, audience, solution, format, effort,
--   evidencias: [{meeting_ref, client_ref, meeting_date, segment, summary}]
-- Ideia nova entra em "Ideias". Ideia que já existe (mesma chave) NÃO tem
-- o texto mexido, porque você pode ter editado: só ganha a evidência nova.
create or replace function public.produtos_ingest(p_token text, p_items jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  i        jsonb;
  e        jsonb;
  v_chave  text;
  v_id     uuid;
  v_novas  int := 0;
  v_evid   int := 0;
  v_linhas int;
begin
  perform public.salvos_check_token(p_token);
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'p_items precisa ser uma lista';
  end if;

  for i in select * from jsonb_array_elements(p_items) loop
    v_chave := nullif(left(lower(trim(i->>'chave')), 80), '');
    if v_chave is null or nullif(trim(i->>'title'), '') is null then continue; end if;

    select id into v_id from public.produtos_ideias where chave = v_chave;
    if v_id is null then
      insert into public.produtos_ideias (origin, chave, title, pain, audience, solution, format, effort)
      values ('reuniao', v_chave,
        left(trim(i->>'title'), 200),
        left(i->>'pain', 2000), left(i->>'audience', 300), left(i->>'solution', 2000),
        case when i->>'format' in ('modelo','mini_sistema','aula','isca','servico','mentoria','outro') then i->>'format' end,
        case when i->>'effort' in ('baixo','medio','alto') then i->>'effort' end)
      returning id into v_id;
      v_novas := v_novas + 1;
    end if;

    if jsonb_typeof(i->'evidencias') = 'array' then
      for e in select * from jsonb_array_elements(i->'evidencias') loop
        if nullif(e->>'meeting_ref', '') is null then continue; end if;
        insert into public.produtos_evidencias (produto_id, meeting_ref, client_ref, meeting_date, segment, summary)
        values (v_id, left(e->>'meeting_ref', 64), left(e->>'client_ref', 64),
                (e->>'meeting_date')::date, left(e->>'segment', 80), left(e->>'summary', 600))
        on conflict (produto_id, meeting_ref) do nothing;
        get diagnostics v_linhas = row_count;
        v_evid := v_evid + v_linhas;
      end loop;
    end if;
  end loop;

  return jsonb_build_object('ideias_novas', v_novas, 'evidencias_novas', v_evid);
end $$;

-- O que já existe, para o garimpo juntar a dor repetida na ideia certa.
create or replace function public.produtos_known(p_token text)
returns table(chave text, title text, pain text, stage text, origin text)
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return query
    select p.chave, p.title, p.pain, p.stage, p.origin
    from public.produtos_ideias p
    where p.chave is not null
    order by p.created_at desc;
end $$;


-- ──────────── 6. O GARIMPO GRAVA AS IDEIAS DE CONTEÚDO NO QUADRO SALVOS ────────────
-- Nova origem do cartão: clientes. (As outras continuam: se o sql/59 ainda
-- não rodou, "calendario" fica só liberada, sem efeito.)
alter table public.salvos_ideias drop constraint if exists salvos_ideias_origin_check;
alter table public.salvos_ideias drop constraint if exists salvos_origin_chk;
alter table public.salvos_ideias add  constraint salvos_origin_chk
  check (origin in ('varredura','link','exportacao','radar','calendario','clientes'));

-- p_items: lista JSON. Cada item:
--   chave, segment, idea_title, idea_hook, idea_outline, idea_format,
--   situacao, virada, por_que, fit, idea_acdv
-- O cartão entra em "Novas ideias" e o motor escreve os dois esboços.
-- A mesma chave não entra duas vezes.
create or replace function public.salvos_ingest_clientes(p_token text, p_items jsonb)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_count int;
begin
  perform public.salvos_check_token(p_token);
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'p_items precisa ser uma lista';
  end if;

  insert into public.salvos_ideias
    (origin, source_url, creator, hook_type, fit,
     structure, why_it_works, take,
     idea_title, idea_hook, idea_outline, idea_format, idea_acdv,
     status, analyzed_at)
  select
    'clientes',
    'clientes:' || left(lower(trim(i->>'chave')), 80),
    left(coalesce(nullif(i->>'segment', ''), 'Reunião com cliente'), 80),
    'bastidor',
    case when i->>'fit' is null then null else least(5, greatest(1, (i->>'fit')::int)) end,
    i->>'situacao',     -- a situação que apareceu na reunião
    i->>'por_que',      -- por que rende conteúdo
    i->>'virada',       -- a virada: o que mudou ou o que foi construído
    left(i->>'idea_title', 300), i->>'idea_hook', i->>'idea_outline',
    case when i->>'idea_format' in ('reels','carrossel','post','stories') then i->>'idea_format' end,
    left(i->>'idea_acdv', 20),
    'novo', now()
  from jsonb_array_elements(p_items) as i
  where nullif(trim(i->>'chave'), '') is not null
    and nullif(trim(i->>'idea_title'), '') is not null
  on conflict (source_url) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end $$;


-- ──────────── 7. PERFIL DO NEGÓCIO ────────────
-- O que o Claude propõe mudar no arquivo do seu perfil. Nada entra no
-- perfil sem o seu "aprovar" em Configurações.
create table if not exists public.perfil_sugestoes (
  id           uuid primary key default gen_random_uuid(),
  chave        text not null unique,   -- para a mesma sugestão não voltar toda semana
  area         text not null default 'outro'
               check (area in ('empresa','servicos','publico','posicionamento','jeito_de_falar','expressoes','evitar','outro')),
  suggestion   text not null,          -- a frase que entraria no perfil (você pode editar)
  basis        text,                   -- de onde veio, sem nome de cliente
  meeting_date date,
  status       text not null default 'nova'
               check (status in ('nova','aprovada','recusada','aplicada')),
  decided_at   timestamptz,
  applied_at   timestamptz,
  created_at   timestamptz not null default now()
);
alter table public.perfil_sugestoes enable row level security;
drop policy if exists "admin_all" on public.perfil_sugestoes;
create policy "admin_all" on public.perfil_sugestoes
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Cópia de leitura do perfil em vigor, para você ver na tela o que o Claude sabe.
create table if not exists public.perfil_atual (
  id         int primary key default 1 check (id = 1),
  content    text not null,
  updated_at timestamptz not null default now()
);
alter table public.perfil_atual enable row level security;
drop policy if exists "admin_read" on public.perfil_atual;
create policy "admin_read" on public.perfil_atual
  for select to authenticated using (public.is_admin());

-- Gravar sugestões (a mesma chave não entra de novo, nem depois de recusada).
create or replace function public.perfil_ingest(p_token text, p_items jsonb)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_count int;
begin
  perform public.salvos_check_token(p_token);
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'p_items precisa ser uma lista';
  end if;

  insert into public.perfil_sugestoes (chave, area, suggestion, basis, meeting_date)
  select
    left(lower(trim(i->>'chave')), 80),
    case when i->>'area' in ('empresa','servicos','publico','posicionamento','jeito_de_falar','expressoes','evitar')
         then i->>'area' else 'outro' end,
    left(trim(i->>'suggestion'), 1000),
    left(i->>'basis', 600),
    (i->>'meeting_date')::date
  from jsonb_array_elements(p_items) as i
  where nullif(trim(i->>'chave'), '') is not null
    and nullif(trim(i->>'suggestion'), '') is not null
  on conflict (chave) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end $$;

-- O que você aprovou e ainda não entrou no arquivo do perfil.
create or replace function public.perfil_aprovadas(p_token text)
returns table(id uuid, area text, suggestion text)
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return query
    select s.id, s.area, s.suggestion
    from public.perfil_sugestoes s
    where s.status = 'aprovada'
    order by s.decided_at;
end $$;

-- Marca que as aprovadas já entraram no arquivo e guarda a cópia de leitura.
create or replace function public.perfil_aplicar(p_token text, p_ids uuid[], p_content text)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_count int;
begin
  perform public.salvos_check_token(p_token);
  update public.perfil_sugestoes
     set status = 'aplicada', applied_at = now()
   where id = any(coalesce(p_ids, '{}')) and status = 'aprovada';
  get diagnostics v_count = row_count;

  if nullif(trim(p_content), '') is not null then
    insert into public.perfil_atual (id, content) values (1, left(p_content, 60000))
    on conflict (id) do update set content = excluded.content, updated_at = now();
  end if;
  return v_count;
end $$;


-- ──────────── 8. O RADAR IA ALIMENTA A TELA DE PRODUTOS ────────────
-- Leva um item do Radar para a tela Ideias de produto (uma vez só).
create or replace function public.radar_para_produto(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  r public.radar_items%rowtype;
begin
  select * into r from public.radar_items where id = p_id;
  if not found or r.category = 'resumo' or r.status = 'descartado' then return; end if;

  insert into public.produtos_ideias
    (origin, radar_id, chave, source_url, captured_date, title, pain, solution, notes, task_id)
  values
    ('radar', r.id, 'radar-' || r.id::text,
     nullif(r.source_url, ''), r.radar_date,
     left(r.title, 200),
     r.summary,
     nullif(concat_ws(E'\n\n',
       case when nullif(r.why_it_matters, '') is not null then 'Por que importa: ' || r.why_it_matters end,
       case when nullif(r.try_this, '')       is not null then 'Teste isso: '      || r.try_this end), ''),
     r.notes,
     r.task_id)     -- se já tinha virado tarefa no kanban, o cartão fica ligado a ela
  on conflict do nothing;
end $$;

-- Mesma função do sql/52, com duas mudanças:
--   "Virou produto" vai para a tela Ideias de produto (não cria mais tarefa na hora);
--   dor ou produto com estrela também vai para lá, além de virar cartão de conteúdo.
create or replace function public.radar_encaminhar(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  r public.radar_items%rowtype;
begin
  select * into r from public.radar_items where id = p_id;
  if not found or r.category = 'resumo' then return; end if;

  -- Descartado: tira do caminho o que ainda é só ideia, nos dois quadros.
  if r.status = 'descartado' then
    update public.salvos_ideias set stage = 'nao_fazer'
     where radar_id = r.id and stage = 'ideia';
    update public.produtos_ideias set stage = 'nao_fazer'
     where radar_id = r.id and stage = 'ideia';
    return;
  end if;

  -- Virou produto: cartão na tela Ideias de produto.
  if r.status = 'virou_produto' then
    perform public.radar_para_produto(r.id);
    return;
  end if;

  -- Dor ou produto com estrela: também é ideia de produto.
  if r.favorite and r.category in ('dor','produto') then
    perform public.radar_para_produto(r.id);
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


-- ──────────── 9. QUEM PODE CHAMAR O QUÊ ────────────
revoke all on function public.produtos_registrar()                 from public, anon, authenticated;
revoke all on function public.produtos_recontar()                  from public, anon, authenticated;
revoke all on function public.radar_para_produto(uuid)             from public, anon, authenticated;
revoke all on function public.radar_encaminhar(uuid)               from public, anon, authenticated;
revoke all on function public.produtos_ingest(text, jsonb)         from public;
revoke all on function public.produtos_known(text)                 from public;
revoke all on function public.salvos_ingest_clientes(text, jsonb)  from public;
revoke all on function public.perfil_ingest(text, jsonb)           from public;
revoke all on function public.perfil_aprovadas(text)               from public;
revoke all on function public.perfil_aplicar(text, uuid[], text)   from public;
grant execute on function public.produtos_ingest(text, jsonb)        to anon, authenticated;
grant execute on function public.produtos_known(text)                to anon, authenticated;
grant execute on function public.salvos_ingest_clientes(text, jsonb) to anon, authenticated;
grant execute on function public.perfil_ingest(text, jsonb)          to anon, authenticated;
grant execute on function public.perfil_aprovadas(text)              to anon, authenticated;
grant execute on function public.perfil_aplicar(text, uuid[], text)  to anon, authenticated;


-- ──────────── 10. O QUE VOCÊ JÁ TINHA MARCADO NO RADAR ────────────
-- Só a parte de produto: nenhum cartão de conteúdo é mexido.
select public.radar_para_produto(id)
  from public.radar_items
 where status = 'virou_produto'
    or (favorite and category in ('dor','produto') and status <> 'descartado');

-- Conferência
select 'ideias de produto vindas do Radar' as o_que, count(*) as quantos from public.produtos_ideias where origin = 'radar'
union all
select 'delas, já com tarefa no kanban', count(*) from public.produtos_ideias where origin = 'radar' and task_id is not null;
