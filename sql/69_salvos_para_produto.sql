-- ════════════════════════════════════════════════════════════════════
-- 69. SALVOS: CARTÃO DE CONTEÚDO QUE NA VERDADE É IDEIA DE PRODUTO
--
-- O QUE FAZ
--   Liga o botão "Virou ideia de produto" do cartão aberto no quadro
--   Salvos. Ao clicar, o cartão:
--     1. vira uma ideia na tela Ideias de produto (coluna Ideias),
--        com a origem "Salvos";
--     2. vai para "Não vou fazer" no quadro Salvos, para o motor não
--        escrever post dele;
--     3. guarda qual ideia nasceu dele, para não criar duas.
--   As três coisas acontecem juntas: ou tudo, ou nada.
--
-- O QUE NÃO FAZ
--   Não mexe em nenhum cartão nem em nenhuma ideia que já existe.
--   Não cria tarefa no kanban (isso continua sendo em "Vou criar").
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo. Precisa do sql/60 já rodado.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. ORIGEM NOVA NA TELA IDEIAS DE PRODUTO: SALVOS ────────────
alter table public.produtos_ideias drop constraint if exists produtos_ideias_origin_check;
alter table public.produtos_ideias drop constraint if exists produtos_origin_chk;
alter table public.produtos_ideias add  constraint produtos_origin_chk
  check (origin in ('reuniao','radar','manual','salvos'));


-- ──────────── 2. O CARTÃO LEMBRA QUAL IDEIA NASCEU DELE ────────────
-- Se a ideia for excluída de vez, o campo esvazia sozinho e o cartão
-- pode ser transferido de novo.
alter table public.salvos_ideias
  add column if not exists produto_id uuid references public.produtos_ideias(id) on delete set null;
create index if not exists idx_salvos_produto on public.salvos_ideias(produto_id) where produto_id is not null;


-- ──────────── 3. A TRANSFERÊNCIA ────────────
-- Devolve o código da ideia de produto (a nova, ou a que já existia).
-- Roda com as permissões de quem chama: as regras de acesso (RLS) das
-- duas tabelas continuam valendo, e só admin passa.
create or replace function public.salvos_para_produto(p_id uuid)
returns uuid
language plpgsql set search_path = public
as $$
declare
  s        public.salvos_ideias%rowtype;
  v_id     uuid;
  v_quem   text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'email', 'sistema');
  v_quando text := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
  v_porque text;
  v_levar  text;
begin
  if not public.is_admin() then
    raise exception 'Sem permissão';
  end if;

  select * into s from public.salvos_ideias where id = p_id for update;
  if not found then
    raise exception 'Cartão não encontrado';
  end if;

  -- Já foi transferido: devolve a ideia que existe.
  v_id := s.produto_id;

  -- Cartão do Radar cuja novidade já é ideia de produto: usa a que existe.
  if v_id is null and s.radar_id is not null then
    select id into v_id from public.produtos_ideias where radar_id = s.radar_id;
  end if;

  if v_id is null then
    if s.stage = 'postado' then
      raise exception 'Cartão já postado não vira ideia de produto';
    end if;
    if nullif(trim(s.idea_title), '') is null then
      raise exception 'Cartão ainda sem análise';
    end if;

    -- Os rótulos mudam conforme a origem do cartão, como na tela.
    v_porque := case s.origin when 'radar' then 'Por que importa' when 'clientes' then 'Por que rende conteúdo' else 'Por que funciona' end;
    v_levar  := case s.origin when 'radar' then 'Teste isso'      when 'clientes' then 'A virada'               else 'O que levar' end;

    insert into public.produtos_ideias
      (origin, source_url, title, pain, audience, notes, log)
    values (
      'salvos',
      case when s.source_url ~ '^https://' then s.source_url end,
      left(trim(s.idea_title), 200),
      -- A dor: só quando o cartão descreve uma situação (Clientes) ou uma novidade (Radar).
      case when s.origin in ('clientes','radar') then nullif(trim(s.structure), '') end,
      -- Para quem: o segmento, nos cartões que vieram das reuniões.
      case when s.origin = 'clientes' and s.creator <> 'Reunião com cliente' then s.creator end,
      nullif(left(concat_ws(E'\n\n',
        case when nullif(trim(s.idea_hook), '')    is not null then 'Gancho: '          || trim(s.idea_hook) end,
        case when nullif(trim(s.idea_outline), '') is not null then 'Desenvolvimento: ' || trim(s.idea_outline) end,
        case when nullif(trim(s.why_it_works), '') is not null then v_porque || ': '    || trim(s.why_it_works) end,
        case when nullif(trim(s.take), '')         is not null then v_levar  || ': '    || trim(s.take) end,
        case when nullif(trim(s.notes), '')        is not null then 'Anotações do cartão: ' || trim(s.notes) end
      ), 3000), ''),
      jsonb_build_array(jsonb_build_object('quando', v_quando, 'quem', v_quem,
        'o_que', 'trouxe do quadro Salvos')))
    returning id into v_id;
  end if;

  -- O gatilho do quadro (salvos_sync_stage) anota a mudança de etapa no histórico do cartão.
  update public.salvos_ideias
     set produto_id = v_id,
         stage = case when stage = 'postado' then stage else 'nao_fazer' end
   where id = p_id;

  return v_id;
end $$;


-- ──────────── 4. QUEM PODE CHAMAR ────────────
revoke all on function public.salvos_para_produto(uuid) from public, anon;
grant execute on function public.salvos_para_produto(uuid) to authenticated;


-- Conferência
select 'coluna produto_id no cartão' as o_que,
       (select count(*) from information_schema.columns
         where table_schema = 'public' and table_name = 'salvos_ideias' and column_name = 'produto_id') as quantos
union all
select 'função salvos_para_produto', count(*) from pg_proc where proname = 'salvos_para_produto';
