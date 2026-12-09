-- ════════════════════════════════════════════════════════════════════
-- 75 · Clube: plano anual e plano semestral na venda pelo Asaas (08/12/2026)
--
-- ANTES: toda venda do Clube pelo Asaas virava o mesmo produto, com o
-- mesmo prazo de acesso no portal (os "meses de Clube" do produto).
-- AGORA: cada link de pagamento diz qual é o plano e quantos meses de
-- acesso ele dá. O produto e a jornada continuam um só ("Clube Mãos na
-- IA"), para você não manter duas listas de passos.
--
-- O que muda:
--   clube_links_asaas   ganha "plano" e "meses" (vazio = usa o produto)
--   crm_deals           ganha "portal_plano" e "meses_clube": o plano e o
--                       prazo DESTA venda (vazio = usa o produto)
--   crm_produtos        a lista de planos aceita 'clube_semestral'; o
--                       produto Clube passa de 6 para 12 meses (anual)
--   jornada__iniciar    igual à do sql/73, e respeita o plano da venda
--   clube_venda_para_crm  igual à do sql/71, e leva o plano do link
--
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase (banco do
-- sistema), depois do sql/74.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. LINKS: QUAL PLANO E QUANTOS MESES ────────────
alter table public.clube_links_asaas
  add column if not exists plano text,
  add column if not exists meses int;

alter table public.clube_links_asaas drop constraint if exists clube_links_asaas_plano_check;
alter table public.clube_links_asaas add constraint clube_links_asaas_plano_check
  check (plano is null or plano in ('clube_anual', 'clube_semestral'));

alter table public.clube_links_asaas drop constraint if exists clube_links_asaas_meses_check;
alter table public.clube_links_asaas add constraint clube_links_asaas_meses_check
  check (meses is null or meses between 1 and 60);


-- ──────────── 2. NEGÓCIO: O PLANO E O PRAZO DESTA VENDA ────────────
alter table public.crm_deals
  add column if not exists portal_plano text,
  add column if not exists meses_clube int;

alter table public.crm_deals drop constraint if exists crm_deals_portal_plano_check;
alter table public.crm_deals add constraint crm_deals_portal_plano_check
  check (portal_plano is null or portal_plano in ('clube_anual', 'clube_semestral'));

alter table public.crm_deals drop constraint if exists crm_deals_meses_clube_check;
alter table public.crm_deals add constraint crm_deals_meses_clube_check
  check (meses_clube is null or meses_clube between 1 and 60);


-- ──────────── 3. PRODUTOS: A LISTA DE PLANOS ACEITA O SEMESTRAL ────────────
do $$
declare v_nome text;
begin
  -- Acha a regra atual da coluna portal_plano, qualquer que seja o nome, e remove.
  for v_nome in
    select conname from pg_constraint
     where conrelid = 'public.crm_produtos'::regclass and contype = 'c'
       and pg_get_constraintdef(oid) ilike '%portal_plano%'
  loop
    execute format('alter table public.crm_produtos drop constraint %I', v_nome);
  end loop;
end $$;

alter table public.crm_produtos add constraint crm_produtos_portal_plano_check
  check (portal_plano in ('mentoria', 'permuta', 'clube_mensal', 'clube_anual', 'clube_semestral', 'cortesia'));

-- O produto Clube é o plano anual: 12 meses. Só mexe se ainda estiver
-- com os 6 meses do cadastro inicial (se você já mudou, fica como está).
update public.crm_produtos
   set meses_clube = 12, portal_plano = coalesce(portal_plano, 'clube_anual')
 where codigo = 'clube' and meses_clube = 6;


-- ──────────── 4. A JORNADA RESPEITA O PLANO DA VENDA ────────────
-- Igual à do sql/73. A única diferença está marcada com NOVO (sql/75):
-- se o negócio traz plano ou meses próprios, eles valem no lugar dos do produto.
create or replace function public.jornada__iniciar(p_deal uuid, p_inicio date default null, p_com_jornada boolean default true)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  d   public.crm_deals%rowtype;
  pr  public.crm_produtos%rowtype;
  ct  public.crm_contacts%rowtype;
  ex  public.mn_membros%rowtype;
  v_hoje    date := (now() at time zone 'America/Sao_Paulo')::date;
  v_inicio  date;
  v_email   text;
  v_nome    text;
  v_membro  uuid;
  v_portal  text := 'nao_se_aplica';
  v_passos  int := 0;
  v_base    date;
  v_ate     date;
  v_mentoria_ativa boolean;
begin
  select * into d from public.crm_deals where id = p_deal for update;
  if d.id is null then return jsonb_build_object('ok', false, 'motivo', 'negocio_nao_encontrado'); end if;
  if d.pipeline <> 'ia' or d.stage <> 'fechado' or d.produto_id is null then
    return jsonb_build_object('ok', false, 'motivo', 'nao_esta_em_ganho');
  end if;

  select * into pr from public.crm_produtos where id = d.produto_id;
  -- NOVO (sql/75): o plano e o prazo desta venda valem no lugar dos do produto
  if pr.portal_tipo = 'clube' then
    pr.portal_plano := coalesce(d.portal_plano, pr.portal_plano);
    pr.meses_clube  := coalesce(d.meses_clube, pr.meses_clube);
  end if;
  if d.contact_id is not null then
    select * into ct from public.crm_contacts where id = d.contact_id;
  end if;
  v_inicio := coalesce(p_inicio, (d.closed_at at time zone 'America/Sao_Paulo')::date, v_hoje);
  v_membro := d.membro_id;

  -- a) Portal ----------------------------------------------------------
  if v_membro is not null then
    v_portal := 'ja_ligado';
  elsif pr.portal_tipo is not null then
    v_email := lower(btrim(coalesce(ct.email, '')));
    if v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
      v_portal := 'sem_email';
      insert into public.crm_jornada_eventos (deal_id, tipo, texto)
      values (d.id, 'pendencia', 'Cadastro no portal pendente: o contato está sem e-mail. Complete pelo botão "Ações do ganho".');
    else
      v_nome := coalesce(nullif(btrim(ct.name), ''), d.title);
      select * into ex from public.mn_membros where lower(email) = v_email;

      if ex.id is null then
        v_ate := case when pr.meses_clube > 0
                      then (v_inicio + make_interval(months => pr.meses_clube))::date - 1
                      else v_inicio - 1 end;
        insert into public.mn_membros (nome, email, whatsapp, negocio, tipo, plano, status, inicio, clube_ate, total_encontros)
        values (v_nome, v_email, nullif(btrim(ct.phone), ''), nullif(btrim(ct.company), ''),
                pr.portal_tipo, coalesce(pr.portal_plano, case pr.portal_tipo when 'clube' then 'clube_anual' else 'mentoria' end),
                'ativa', v_inicio, v_ate,
                case when pr.portal_tipo = 'mentorada' then pr.total_encontros else 0 end)
        returning id into v_membro;
        v_portal := 'criado';
      else
        v_mentoria_ativa := ex.tipo = 'mentorada' and ex.status = 'ativa' and ex.arquivado_em is null;
        v_base := case when ex.arquivado_em is null and ex.clube_ate is not null and ex.clube_ate >= v_inicio
                       then ex.clube_ate + 1 else v_inicio end;
        v_ate := case when ex.clube_ate is null and ex.arquivado_em is null then null
                      when pr.meses_clube > 0 then (v_base + make_interval(months => pr.meses_clube))::date - 1
                      else ex.clube_ate end;
        if pr.portal_tipo = 'mentorada' then
          update public.mn_membros
             set tipo = 'mentorada', plano = coalesce(pr.portal_plano, 'mentoria'), status = 'ativa',
                 inicio = v_inicio, total_encontros = pr.total_encontros, clube_ate = v_ate, arquivado_em = null
           where id = ex.id;
        elsif v_mentoria_ativa then
          update public.mn_membros set clube_ate = v_ate where id = ex.id;
        else
          update public.mn_membros
             set tipo = 'clube', plano = coalesce(pr.portal_plano, 'clube_anual'), status = 'ativa',
                 inicio = v_inicio, total_encontros = 0, clube_ate = v_ate, arquivado_em = null
           where id = ex.id;
        end if;
        v_membro := ex.id;
        v_portal := 'atualizado';
      end if;

      update public.crm_deals set membro_id = v_membro where id = d.id;
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      values (d.id, v_membro, 'portal',
              case v_portal when 'criado' then 'Cadastro criado no portal.' else 'Cadastro do portal atualizado.' end);
    end if;
  end if;

  -- b) Jornada: cópia dos passos ativos do produto (só se ainda não tem) --
  if p_com_jornada and not exists (select 1 from public.crm_jornada_itens where deal_id = d.id) then
    insert into public.crm_jornada_itens (deal_id, passo_id, titulo, descricao, ordem, prazo, conclui, conclui_num,
                                          visivel_cliente, titulo_cliente, mensagem)             -- NOVO: mensagem
    select d.id, p.id, p.titulo, p.descricao,
           (row_number() over (order by p.ordem, p.created_at))::int - 1,
           v_inicio + coalesce(p.dias, 0), p.conclui, p.conclui_num,
           p.visivel_cliente, p.titulo_cliente, p.mensagem                                       -- NOVO: mensagem
      from public.crm_jornada_passos p
     where p.produto_id = d.produto_id and p.arquivado_em is null;
    get diagnostics v_passos = row_count;
    if v_passos > 0 then
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      values (d.id, v_membro, 'ganho', 'Jornada iniciada: ' || v_passos || ' passos de ' || pr.nome || '.');
    end if;
  end if;

  -- c) Contato vira cliente ativa
  if ct.id is not null and ct.status <> 'ativo' then
    update public.crm_contacts set status = 'ativo' where id = ct.id;
  end if;

  -- d) O que já aconteceu no portal marca os passos na hora
  if v_membro is not null then
    perform public.jornada__reavaliar(v_membro);
  end if;

  return jsonb_build_object('ok', true, 'portal', v_portal, 'membro_id', v_membro, 'passos', v_passos);
end $$;

revoke all on function public.jornada__iniciar(uuid, date, boolean) from public, anon, authenticated;


-- ──────────── 5. A VENDA DO ASAAS LEVA O PLANO DO LINK ────────────
-- Igual à do sql/71, com o plano e os meses do link gravados no negócio.
create or replace function public.clube_venda_para_crm(p_venda_id uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v         public.clube_vendas%rowtype;
  v_prod    public.crm_produtos%rowtype;
  v_link    public.clube_links_asaas%rowtype;   -- NOVO (sql/75)
  v_rotulo  text;                               -- NOVO (sql/75): "anual" ou "semestral"
  v_contato uuid;
  v_deal    uuid;
  v_fone    text;
  v_base    date;
  v_prefixo text;
  v_nota    text;
begin
  select * into v from public.clube_vendas where id = p_venda_id for update;
  if v.id is null then return null; end if;
  if v.deal_id is not null then return v.deal_id; end if;

  select * into v_prod from public.crm_produtos where codigo = 'clube';
  if v_prod.id is null then return null; end if;

  -- NOVO (sql/75): o link diz o plano. Link antigo, sem plano, usa o do produto.
  select * into v_link from public.clube_links_asaas where link_id = v.link_id;
  v_rotulo := case v_link.plano when 'clube_anual' then 'anual' when 'clube_semestral' then 'semestral' end;

  v_prefixo := case when v.teste then 'TESTE · ' else '' end;
  v_nota := 'Comprou o Clube Mãos na IA' || coalesce(' (plano ' || v_rotulo || ')', '') ||
            ' pelo Asaas em ' || to_char(v.pago_em, 'DD/MM/YYYY') || '.';
  v_fone := regexp_replace(regexp_replace(coalesce(v.telefone, ''), '\D', '', 'g'), '^55(?=\d{10,11}$)', '');

  -- 1) Contato: o mais antigo com o mesmo e-mail ou o mesmo telefone
  select c.id into v_contato
    from public.crm_contacts c
   where (v.email is not null and lower(btrim(c.email)) = v.email)
      or (v_fone <> '' and
          regexp_replace(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), '^55(?=\d{10,11}$)', '') = v_fone)
   order by c.created_at
   limit 1;

  if v_contato is null then
    insert into public.crm_contacts (name, email, phone, origin, status, notes)
    values (v.nome, v.email, v.telefone, 'clube (asaas)', 'ativo', v_nota)
    returning id into v_contato;
  else
    update public.crm_contacts
       set status = 'ativo',
           email  = coalesce(nullif(btrim(email), ''), v.email),
           phone  = coalesce(nullif(btrim(phone), ''), v.telefone),
           notes  = left(concat_ws(E'\n\n', nullif(notes, ''), v_nota), 8000)
     where id = v_contato;
  end if;

  -- 2) Negócio já em Ganho. O aviso "jornada.pular" segura o gatilho do
  --    ganho só nesta inserção: a jornada é chamada logo abaixo, com a data certa.
  perform set_config('jornada.pular', '1', true);
  insert into public.crm_deals (contact_id, title, value, stage, closed_at, notes, pipeline, produto_id,
                                portal_plano, meses_clube)                       -- NOVO (sql/75)
  values (
    v_contato,
    v_prefixo || v_prod.nome || coalesce(' (' || v_rotulo || ')', '') || ' · ' || v.nome,
    v.valor, 'fechado', v.created_at,
    'Venda automática pelo Asaas (' ||
      case v.forma when 'pix' then 'Pix à vista'
                   when 'cartao' then 'cartão' || case when coalesce(v.parcelas, 1) > 1 then ' em ' || v.parcelas || 'x' else ' à vista' end
                   when 'boleto' then 'boleto' else 'outra forma' end || ').',
    'ia', v_prod.id,
    v_link.plano, v_link.meses                                                   -- NOVO (sql/75)
  )
  returning id into v_deal;
  perform set_config('jornada.pular', '0', true);

  -- 3) Portal e jornada. Os prazos contam do dia de liberar o acesso;
  --    se a compra for depois dele, contam do dia da compra.
  v_base := greatest(coalesce(v_link.liberar_em, v.pago_em), v.pago_em);
  v_base := coalesce(v_base, v.pago_em, (now() at time zone 'America/Sao_Paulo')::date);
  perform public.jornada__iniciar(v_deal, v_base, true);

  -- 4) Liga a tarefa, o aviso e a venda ao negócio.
  --    NOVO (sql/75): a tarefa diz o plano certo e que o cadastro já foi feito.
  update public.tasks
     set deal_id = v_deal,
         description = replace(description,
           'Cadastrar em mentoria.jpgestaodescomplicada.com (plano Clube anual) e colocar no grupo.',
           'O sistema já cadastrou no portal' || coalesce(' (plano ' || v_rotulo || ')', '') ||
           '. Conferir o acesso e colocar no grupo.')
   where id = v.task_id;
  update public.novidades set contact_id = v_contato, deal_id = v_deal where id = v.novidade_id;
  update public.clube_vendas
     set contact_id = v_contato, deal_id = v_deal, updated_at = now()
   where id = v.id;

  return v_deal;
end $$;

revoke all on function public.clube_venda_para_crm(uuid) from public, anon, authenticated;


-- ──────────── 6. CONFERÊNCIA ────────────
-- Deve mostrar o produto Clube com 12 meses e os links com o plano de cada um.
select 'produto' as o_que, nome, portal_plano as plano, meses_clube as meses, null::date as liberar_em, null::boolean as ativo
  from public.crm_produtos where codigo = 'clube'
union all
select 'link', nome, plano, meses, liberar_em, ativo
  from public.clube_links_asaas
 order by 1 desc, 2;


-- ──────────── 7. DEPOIS: CADASTRAR OS 4 LINKS NOVOS ────────────
-- Rode "node scripts/asaas-links.mjs" na pasta do sistema: ele mostra os
-- links da conta e escreve o INSERT pronto, neste formato:
--
-- insert into public.clube_links_asaas (link_id, nome, teste, liberar_em, plano, meses) values
--   ('CODIGO', 'Clube anual · Pix à vista',          false, null, 'clube_anual',     12),
--   ('CODIGO', 'Clube anual · Cartão parcelado',     false, null, 'clube_anual',     12),
--   ('CODIGO', 'Clube semestral · Pix à vista',      false, null, 'clube_semestral',  6),
--   ('CODIGO', 'Clube semestral · Cartão parcelado', false, null, 'clube_semestral',  6)
-- on conflict (link_id) do update set nome = excluded.nome, plano = excluded.plano, meses = excluded.meses;
