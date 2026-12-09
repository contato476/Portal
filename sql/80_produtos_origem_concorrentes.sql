-- ════════════════════════════════════════════════════════════════════
-- 80 · IDEIAS DE PRODUTO: ORIGEM "CONCORRENTES"
-- Rodar no SQL Editor do Supabase, depois do sql/69. Pode rodar de novo.
--
-- O motor mensal de novidades passa a olhar a pasta Ideias_concorrentes
-- também com a pergunta "isso vira produto meu?". As ideias entram na tela
-- Ideias de produto com a etiqueta "Concorrentes", para você saber de onde
-- vieram (antes, tudo o que entrava por essa porta era marcado como Reuniões).
--
-- O que muda:
--   1. produtos_ideias aceita a origem "concorrente".
--   2. produtos_ingest aceita "origin" em cada ideia: "reuniao" (padrão, como
--      o garimpo já usa) ou "concorrente". Qualquer outro valor vira "reuniao".
--      Ideia que já existe não muda de origem.
-- ════════════════════════════════════════════════════════════════════

-- ──────────── 1. ORIGEM NOVA ────────────
alter table public.produtos_ideias drop constraint if exists produtos_ideias_origin_check;
alter table public.produtos_ideias drop constraint if exists produtos_origin_chk;
alter table public.produtos_ideias add  constraint produtos_origin_chk
  check (origin in ('reuniao','radar','manual','salvos','concorrente'));


-- ──────────── 2. A ENTRADA DAS IDEIAS ────────────
-- Igual à do sql/60, lendo a origem de cada ideia.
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
      values (case when i->>'origin' = 'concorrente' then 'concorrente' else 'reuniao' end,   -- NOVO
        v_chave,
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

revoke all on function public.produtos_ingest(text, jsonb) from public;
grant execute on function public.produtos_ingest(text, jsonb) to anon, authenticated;

-- Conferência: ideias de produto por origem.
select origin as origem, count(*) as ideias from public.produtos_ideias group by origin order by 2 desc;
