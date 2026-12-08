-- ════════════════════════════════════════════════════════════════════
-- 72 · JORNADA ATÉ O FIM E "SUA JORNADA" NO PORTAL (etapas 3 e 4) · 08/12/2026
-- Rode este arquivo INTEIRO no SQL Editor do Supabase DO SISTEMA
-- (jvtjhfganuuefswbnbrk), DEPOIS do 71. Pode rodar mais de uma vez.
--
--   1. Cada passo ganha "a cliente vê no portal" e o texto que aparece
--      para ela (o título interno pode ser diferente).
--   2. Entram os passos novos da Mentoria (do dia 3 ao encerramento) e
--      do Clube, cada um no seu lugar pela ordem dos prazos. Os passos
--      que você já tinha não mudam.
--   3. A função mn_minha_jornada entrega ao portal só os passos
--      visíveis da própria pessoa. A tabela continua fechada para ela.
--
-- Quem entra de cortesia direto pelo portal (sem negócio no CRM) não
-- tem jornada: o bloco "Sua jornada" simplesmente não aparece.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. O QUE A CLIENTE VÊ ────────────
alter table public.crm_jornada_passos
  add column if not exists visivel_cliente boolean not null default false,
  add column if not exists titulo_cliente  text;
alter table public.crm_jornada_itens
  add column if not exists visivel_cliente boolean not null default false,
  add column if not exists titulo_cliente  text;


-- ──────────── 2. PASSOS NOVOS, CADA UM NO SEU LUGAR ────────────
-- Cada passo novo entra logo depois do último passo já existente com prazo
-- igual ou menor. Assim a ordem que você montou continua valendo.
-- Passo com o mesmo título no mesmo produto não entra de novo.
do $$
declare
  v_prod uuid;
  r      record;
  v_pos  numeric;
  v_seq  int;
  v_novo boolean;
begin
  drop table if exists _novos;
  drop table if exists _regua;
  create temp table _novos (codigo text, titulo text, titulo_cliente text, descricao text, dias int, conclui text, conclui_num int, visivel boolean, seq int) on commit drop;
  insert into _novos values
    -- Mentoria
    ('mentoria', 'Entrou no portal', 'Primeiro acesso ao portal', null, 3, 'primeiro_acesso', 1, true, 1),
    ('mentoria', 'Assistiu às aulas de nivelamento', 'Aulas de nivelamento assistidas', 'Comece por aqui e Configuração Inicial. Ajuste a quantidade de aulas neste passo.', 7, 'aulas_vistas', 2, true, 2),
    ('mentoria', 'Registrou o ponto de partida (horas por semana)', 'Ponto de partida registrado', 'Primeiro registro em Evolução, no portal.', 7, 'checkin', 1, true, 3),
    ('mentoria', 'Encontro 1', 'Encontro 1', null, 7, 'encontro_realizado', 1, true, 4),
    ('mentoria', 'Encontro 2', 'Encontro 2', null, 21, 'encontro_realizado', 2, true, 5),
    ('mentoria', 'Encontro 3', 'Encontro 3', null, 35, 'encontro_realizado', 3, true, 6),
    ('mentoria', 'Mensagem do meio: "Como está até aqui?"', null, 'Perguntar o que já ficou mais leve e o que ainda trava.', 45, 'manual', 1, false, 7),
    ('mentoria', 'Encontro 4', 'Encontro 4', null, 49, 'encontro_realizado', 4, true, 8),
    ('mentoria', 'Encontro 5', 'Encontro 5', null, 63, 'encontro_realizado', 5, true, 9),
    ('mentoria', 'Encontro 6', 'Encontro 6', null, 77, 'encontro_realizado', 6, true, 10),
    ('mentoria', 'Registrou a evolução final (antes e depois)', 'Evolução final registrada', 'Segundo registro em Evolução, para comparar com o ponto de partida.', 80, 'checkin', 2, true, 11),
    ('mentoria', 'Pedir depoimento', null, null, 80, 'manual', 1, false, 12),
    ('mentoria', 'Encerramento: resultado e próximos passos', 'Encerramento: seu resultado e próximos passos', null, 84, 'manual', 1, true, 13),
    ('mentoria', 'Convite "Leva uma amiga"', null, null, 90, 'manual', 1, false, 14),
    -- Clube
    ('clube', 'Entrou no portal', 'Primeiro acesso ao portal', null, 2, 'primeiro_acesso', 1, true, 1),
    ('clube', 'Apresentou-se no grupo', 'Apresentação no grupo', null, 3, 'manual', 1, true, 2),
    ('clube', 'Assistiu às aulas de nivelamento', 'Aulas de nivelamento assistidas', 'Comece por aqui e Configuração Inicial. Ajuste a quantidade de aulas neste passo.', 14, 'aulas_vistas', 2, true, 3),
    ('clube', 'Participou do 1º encontro ao vivo', 'Primeiro encontro ao vivo', null, 30, 'manual', 1, true, 4),
    ('clube', 'Mensagem do dia 90: o que já aplicou, pedir depoimento', null, null, 90, 'manual', 1, false, 5);

  for v_prod in select id from public.crm_produtos where codigo in ('mentoria','clube') loop
    v_novo := false;
    -- Régua provisória: os passos que já existem ficam em 0, 1, 2... na ordem atual
    create temp table _regua on commit drop as
      select p.id, (row_number() over (order by p.ordem, p.created_at))::numeric - 1 as pos, p.dias, p.arquivado_em
        from public.crm_jornada_passos p where p.produto_id = v_prod;

    for r in
      select n.* from _novos n join public.crm_produtos pr on pr.codigo = n.codigo
       where pr.id = v_prod
         and not exists (select 1 from public.crm_jornada_passos p where p.produto_id = v_prod and p.titulo = n.titulo)
       order by n.seq
    loop
      -- depois do último passo ativo já existente com prazo igual ou menor
      select coalesce(max(g.pos), -1) into v_pos from _regua g where g.dias <= r.dias and g.arquivado_em is null and g.pos = floor(g.pos);
      v_seq := r.seq;
      insert into public.crm_jornada_passos (produto_id, titulo, descricao, dias, ordem, conclui, conclui_num, visivel_cliente, titulo_cliente)
      values (v_prod, r.titulo, r.descricao, r.dias, 0, r.conclui, r.conclui_num, r.visivel, r.titulo_cliente);
      insert into _regua
        select p.id, v_pos + 0.5 + v_seq * 0.001, p.dias, null
          from public.crm_jornada_passos p where p.produto_id = v_prod and p.titulo = r.titulo;
      v_novo := true;
    end loop;

    -- Só renumera se entrou passo novo
    if v_novo then
      update public.crm_jornada_passos p
         set ordem = x.nova
        from (select g.id, (row_number() over (order by g.pos))::int - 1 as nova from _regua g) x
       where x.id = p.id and p.ordem is distinct from x.nova;
    end if;
    drop table _regua;
  end loop;
end $$;


-- ──────────── 3. A CÓPIA DOS PASSOS LEVA O QUE A CLIENTE VÊ ────────────
-- Igual à do sql/71, com as duas colunas novas na cópia (marcado com NOVO).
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
                                          visivel_cliente, titulo_cliente)                       -- NOVO
    select d.id, p.id, p.titulo, p.descricao,
           (row_number() over (order by p.ordem, p.created_at))::int - 1,
           v_inicio + coalesce(p.dias, 0), p.conclui, p.conclui_num,
           p.visivel_cliente, p.titulo_cliente                                                   -- NOVO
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


-- ──────────── 4. O PORTAL LÊ A JORNADA DA PRÓPRIA PESSOA ────────────
-- Devolve só os passos marcados como visíveis, com o texto para a cliente.
-- A pessoa logada recebe a própria jornada. A admin pode pedir a de alguém
-- (é o "Ver como" do portal). Prazos e textos internos não saem daqui.
create or replace function public.mn_minha_jornada(p_membro uuid default null)
returns table (id uuid, produto text, titulo text, feito_em timestamptz, conclui text, ordem int)
language sql stable security definer set search_path = public
as $$
  select it.id, pr.nome,
         coalesce(nullif(btrim(it.titulo_cliente), ''), it.titulo),
         it.feito_em, it.conclui, it.ordem
    from public.crm_jornada_itens it
    join public.crm_deals d      on d.id = it.deal_id
    join public.crm_produtos pr  on pr.id = d.produto_id
   where it.visivel_cliente
     and d.stage = 'fechado'
     and d.membro_id = case when public.is_admin() and p_membro is not null then p_membro
                            else public.mn_meu_membro_id() end
   order by d.closed_at, d.id, it.ordem;
$$;

revoke all on function public.mn_minha_jornada(uuid) from public, anon;
grant execute on function public.mn_minha_jornada(uuid) to authenticated;
