-- ════════════════════════════════════════════════════════════════════
-- 76 · DIAGNÓSTICO MÃOS NA IA (página /diagnostico do site) VIRA LEAD
-- Rode no SQL Editor do Supabase DO SISTEMA (jvtjhfganuuefswbnbrk),
-- ANTES do supabase-setup-diagnostico.sql do banco dos formulários.
-- Pode rodar mais de uma vez.
--
-- O que este arquivo faz:
--   1. A tela Novidades passa a aceitar a origem "diagnostico".
--   2. Função nova diagnostico_ingest: quando alguém conclui o diagnóstico
--      no site, cria a novidade, o lead no CRM (com o diagnóstico completo
--      nas anotações) e a tarefa "Chamar no WhatsApp" para hoje.
--      Se o WhatsApp já existe no CRM, não duplica: acrescenta o
--      diagnóstico nas anotações do contato que já existe.
--
-- A função novidades_ingest (aplicação, teste, desafio) não é alterada.
-- ════════════════════════════════════════════════════════════════════

-- 1) Origem nova
alter table public.novidades drop constraint if exists novidades_origem_check;
alter table public.novidades add constraint novidades_origem_check
  check (origem in ('aplicacao','masterclass','teste','desafio','clube','jornada','diagnostico'));

-- 2) Entrada do diagnóstico
create or replace function public.diagnostico_ingest(
  p_token text, p_source_id uuid, p_dados jsonb
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_id      uuid;
  v_contato uuid;
  v_nome    text := left(coalesce(nullif(btrim(p_dados->>'nome'), ''), 'Sem nome'), 120);
  v_fone    text := regexp_replace(regexp_replace(coalesce(p_dados->>'whatsapp', ''), '\D', '', 'g'), '^55(?=\d{10,11}$)', '');
  v_hoje    date := (now() at time zone 'America/Sao_Paulo')::date;
  v_quando  text := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
  v_notas   text;
begin
  if p_token is null or p_token <> (select token from public.novidades_secrets where id = 1) then
    raise exception 'token inválido';
  end if;
  if p_source_id is null or p_dados is null or jsonb_typeof(p_dados) <> 'object' then
    raise exception 'dados inválidos';
  end if;

  v_notas := left(concat_ws(E'\n',
    'Fez o Diagnóstico Mãos na IA no site (' || v_quando || ')',
    'Caminho indicado: '       || nullif(p_dados->>'recomendacao', ''),
    'Começa por: '             || nullif(p_dados->>'area_inicio', ''),
    'Primeiro passo: '         || nullif(p_dados->>'primeiro_passo', ''),
    'Tipo de negócio: '        || nullif(p_dados->>'tipo_negocio', ''),
    'Equipe: '                 || nullif(p_dados->>'equipe', ''),
    'IA na rotina: '           || nullif(p_dados->>'uso_ia', ''),
    'Como prefere avançar: '   || nullif(p_dados->>'jeito', ''),
    'Tarefas que mais pesam: ' || nullif(p_dados->>'tarefas', ''),
    'Tarefa que entregaria amanhã: ' || nullif(p_dados->>'tarefa_entregar', ''),
    'Veio por: '               || nullif(p_dados->>'origem', '')
  ), 4000);

  insert into public.novidades (origem, source_id, titulo, resumo, dados, link)
  values (
    'diagnostico', p_source_id,
    'Diagnóstico Mãos na IA · ' || v_nome,
    left(concat_ws(' · ',
      'Caminho indicado: ' || nullif(p_dados->>'recomendacao', ''),
      'Começa por ' || nullif(p_dados->>'area_inicio', ''),
      nullif(p_dados->>'tipo_negocio', '')), 500),
    p_dados,
    'https://maosnaia.jpgestaodescomplicada.com/painel/diagnostico'
  )
  on conflict (origem, source_id) do nothing
  returning id into v_id;

  if v_id is null then
    return null;   -- este diagnóstico já tinha chegado
  end if;

  -- O WhatsApp já está no CRM? Então não duplica o contato.
  if char_length(v_fone) between 10 and 11 then
    select c.id into v_contato
      from public.crm_contacts c
     where regexp_replace(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), '^55(?=\d{10,11}$)', '') = v_fone
     order by c.created_at
     limit 1;
  end if;

  if v_contato is null then
    insert into public.crm_contacts (name, phone, origin, status, notes)
    values (v_nome, left(p_dados->>'whatsapp', 30), 'diagnóstico do site', 'lead', v_notas)
    returning id into v_contato;
  else
    update public.crm_contacts
       set notes = left(concat_ws(E'\n\n', v_notas, nullif(btrim(notes), '')), 8000)
     where id = v_contato;
  end if;

  insert into public.tasks (title, description, priority, status, start_date, due_date)
  values (
    'Chamar no WhatsApp: ' || v_nome || ' (diagnóstico)',
    left(concat_ws(E'\n',
      'WhatsApp: ' || coalesce(p_dados->>'whatsapp', 'não informado'),
      'Caminho indicado: ' || nullif(p_dados->>'recomendacao', ''),
      'Primeiro passo: ' || nullif(p_dados->>'primeiro_passo', ''),
      'O diagnóstico completo está nas anotações do lead no CRM.'), 2000),
    'alta', 'pendente', v_hoje, v_hoje
  );

  update public.novidades set contact_id = v_contato where id = v_id;
  return v_id;
end $$;

revoke all on function public.diagnostico_ingest(text, uuid, jsonb) from public;
grant execute on function public.diagnostico_ingest(text, uuid, jsonb) to anon, authenticated;

-- 3) Conferência: deve mostrar a função e a origem nova na regra da tabela
select 'função' as item, proname as nome from pg_proc
 where proname = 'diagnostico_ingest' and pronamespace = 'public'::regnamespace
union all
select 'origens aceitas', pg_get_constraintdef(oid) from pg_constraint where conname = 'novidades_origem_check';
