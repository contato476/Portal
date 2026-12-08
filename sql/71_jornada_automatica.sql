-- ════════════════════════════════════════════════════════════════════
-- 71 · JORNADA AUTOMÁTICA (etapas 1 e 2) · 08/12/2026
-- Rode este arquivo INTEIRO no SQL Editor do Supabase DO SISTEMA
-- (jvtjhfganuuefswbnbrk). Pode rodar mais de uma vez sem estragar nada.
--
-- Antes: a jornada só começava se a janela do ganho fosse confirmada no
-- CRM, e cada passo era marcado à mão.
--
-- Agora o banco cuida disso, venha o ganho de onde vier (CRM ou Asaas):
--   1. Negócio de Mentoria ou Clube foi para Ganho: o banco cadastra a
--      pessoa no portal (já ligada ao negócio), copia os passos da jornada
--      e marca o contato como cliente ativa.
--   2. Cada passo pode ter um "o que conclui": quando aquilo acontece no
--      portal (acesso gerado, primeiro acesso, aula vista, encontro
--      agendado ou realizado, tarefa concluída, check-in), o passo é
--      marcado sozinho no CRM.
--   3. Tudo o que acontece fica numa linha do tempo por cliente
--      (crm_jornada_eventos), que a etapa 5 vai mostrar na tela.
--
-- O financeiro e a tarefa do contrato continuam na janela do ganho,
-- porque a forma de pagamento muda de cliente para cliente.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. COLUNAS E TABELA NOVAS ────────────

-- O negócio passa a saber quem é a pessoa no portal. Uma pessoa pode ter
-- mais de um negócio (ex.: mentoria agora, renovação do Clube depois).
alter table public.crm_deals
  add column if not exists membro_id uuid references public.mn_membros(id) on delete set null;
create index if not exists crm_deals_membro_idx on public.crm_deals (membro_id);

-- Primeiro e último acesso ao portal (dado de uso, só para acompanhar a jornada).
alter table public.mn_membros
  add column if not exists primeiro_acesso_em timestamptz,
  add column if not exists ultimo_acesso_em   timestamptz;

-- "O que conclui" cada passo. 'manual' = só você marca.
-- conclui_num: o número do encontro, ou a quantidade (aulas, tarefas, check-ins).
alter table public.crm_jornada_passos
  add column if not exists conclui     text not null default 'manual',
  add column if not exists conclui_num int  not null default 1;
alter table public.crm_jornada_itens
  add column if not exists conclui     text not null default 'manual',
  add column if not exists conclui_num int  not null default 1,
  add column if not exists feito_auto  boolean not null default false;  -- marcado pelo sistema

do $$
declare t text;
begin
  foreach t in array array['crm_jornada_passos','crm_jornada_itens'] loop
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_conclui_check');
    execute format($f$alter table public.%I add constraint %I check (conclui in
      ('manual','acesso_gerado','primeiro_acesso','aulas_vistas','encontro_agendado',
       'encontro_realizado','tarefas_concluidas','checkin'))$f$, t, t || '_conclui_check');
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_conclui_num_check');
    execute format('alter table public.%I add constraint %I check (conclui_num between 1 and 99)', t, t || '_conclui_num_check');
  end loop;
end $$;

-- Linha do tempo de cada cliente: o que aconteceu e quando.
create table if not exists public.crm_jornada_eventos (
  id         uuid primary key default gen_random_uuid(),
  deal_id    uuid references public.crm_deals(id) on delete cascade,
  membro_id  uuid references public.mn_membros(id) on delete set null,
  tipo       text not null,   -- ganho, portal, pendencia, passo, reaberto, acesso, erro
  texto      text not null,
  created_at timestamptz not null default now()
);
create index if not exists crm_jornada_eventos_deal_idx   on public.crm_jornada_eventos (deal_id, created_at desc);
create index if not exists crm_jornada_eventos_membro_idx on public.crm_jornada_eventos (membro_id, created_at desc);

-- Só a admin lê e mexe. Quem grava são as funções abaixo (security definer).
alter table public.crm_jornada_eventos enable row level security;
drop policy if exists admin_all on public.crm_jornada_eventos;
create policy admin_all on public.crm_jornada_eventos for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.crm_jornada_eventos from anon;


-- ──────────── 2. MARCAR SOZINHO OS PASSOS QUE JÁ ACONTECERAM ────────────
-- Olha o estado atual da pessoa no portal e marca os passos pendentes que
-- já estão cumpridos. Como olha o ESTADO (e não o clique), pode rodar
-- quantas vezes for: nunca marca duas vezes e serve para quem já estava dentro.
create or replace function public.jornada__reavaliar(p_membro uuid)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  m     public.mn_membros%rowtype;
  i     record;
  v_ok  boolean;
  v_n   int := 0;
begin
  select * into m from public.mn_membros where id = p_membro;
  if m.id is null then return 0; end if;

  for i in
    select it.id, it.conclui, it.conclui_num
      from public.crm_jornada_itens it
      join public.crm_deals d on d.id = it.deal_id
     where d.membro_id = p_membro and it.feito_em is null and it.conclui <> 'manual'
  loop
    v_ok := case i.conclui
      when 'acesso_gerado'   then m.user_id is not null
      when 'primeiro_acesso' then m.primeiro_acesso_em is not null
      when 'aulas_vistas'    then (select count(*) from public.mn_aulas_vistas v where v.membro_id = p_membro) >= i.conclui_num
      when 'encontro_agendado' then exists (
             select 1 from public.mn_encontros e
              where e.membro_id = p_membro and e.numero = i.conclui_num and e.arquivado_em is null
                and ((e.status = 'agendado' and e.data is not null) or e.status = 'realizado'))
      when 'encontro_realizado' then exists (
             select 1 from public.mn_encontros e
              where e.membro_id = p_membro and e.numero = i.conclui_num and e.arquivado_em is null
                and e.status = 'realizado')
      when 'tarefas_concluidas' then (
             select count(*) from public.mn_tarefas t
              where t.membro_id = p_membro and t.concluida_em is not null and t.arquivado_em is null) >= i.conclui_num
      when 'checkin' then (select count(*) from public.mn_checkins c where c.membro_id = p_membro) >= i.conclui_num
      else false
    end;
    if v_ok then
      update public.crm_jornada_itens set feito_em = now(), feito_auto = true where id = i.id;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

revoke all on function public.jornada__reavaliar(uuid) from public, anon, authenticated;


-- ──────────── 3. COMEÇAR A JORNADA DE UM NEGÓCIO GANHO ────────────
-- Função interna (só o banco chama). Faz, sem repetir o que já existe:
--   a) cadastro no portal, ligado ao negócio;
--   b) cópia dos passos do produto, com os prazos;
--   c) contato vira cliente ativa;
--   d) marca os passos que já estão cumpridos.
-- p_inicio: de quando contam os prazos e o acesso (padrão: dia do ganho).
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
  -- "for update" trava o negócio: dois pedidos ao mesmo tempo não duplicam nada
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
        -- Acesso ao Clube: do início até o último dia do período (início + meses, menos um dia).
        -- Produto sem meses de Clube: a data fica no dia anterior, ou seja, sem acesso.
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
        -- Já existia (ex.: mentorada comprando o Clube, ou renovação).
        v_mentoria_ativa := ex.tipo = 'mentorada' and ex.status = 'ativa' and ex.arquivado_em is null;
        -- Renovação: o período novo começa no dia seguinte ao fim do atual, para não perder dias.
        v_base := case when ex.arquivado_em is null and ex.clube_ate is not null and ex.clube_ate >= v_inicio
                       then ex.clube_ate + 1 else v_inicio end;
        v_ate := case when ex.clube_ate is null and ex.arquivado_em is null then null   -- já era sem prazo: continua
                      when pr.meses_clube > 0 then (v_base + make_interval(months => pr.meses_clube))::date - 1
                      else ex.clube_ate end;
        if pr.portal_tipo = 'mentorada' then
          update public.mn_membros
             set tipo = 'mentorada', plano = coalesce(pr.portal_plano, 'mentoria'), status = 'ativa',
                 inicio = v_inicio, total_encontros = pr.total_encontros, clube_ate = v_ate, arquivado_em = null
           where id = ex.id;
        elsif v_mentoria_ativa then
          -- Mentorada ativa que comprou o Clube: continua mentorada, só ganha mais tempo de Clube.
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
    insert into public.crm_jornada_itens (deal_id, passo_id, titulo, descricao, ordem, prazo, conclui, conclui_num)
    select d.id, p.id, p.titulo, p.descricao,
           (row_number() over (order by p.ordem, p.created_at))::int - 1,
           v_inicio + coalesce(p.dias, 0), p.conclui, p.conclui_num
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

-- A versão que as telas chamam: só a admin.
create or replace function public.jornada_iniciar(p_deal uuid, p_inicio date default null, p_com_jornada boolean default true)
returns jsonb
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Sem permissão'; end if;
  return public.jornada__iniciar(p_deal, p_inicio, p_com_jornada);
end $$;

revoke all on function public.jornada_iniciar(uuid, date, boolean) from public, anon;
grant execute on function public.jornada_iniciar(uuid, date, boolean) to authenticated;


-- ──────────── 4. GATILHO: NEGÓCIO FOI PARA GANHO ────────────
-- Dispara quando a etapa, o produto ou o pipeline mudam. Se a automação
-- falhar por qualquer motivo, o ganho é salvo do mesmo jeito e o erro fica
-- na linha do tempo (o "exception" abaixo).
create or replace function public.jornada__ao_ganhar()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.stage = 'fechado' and new.pipeline = 'ia' and new.produto_id is not null
     and coalesce(current_setting('jornada.pular', true), '') <> '1'
     and (tg_op = 'INSERT'
          or old.stage is distinct from new.stage
          or old.produto_id is distinct from new.produto_id
          or old.pipeline is distinct from new.pipeline) then
    begin
      perform public.jornada__iniciar(new.id, null, true);
    exception when others then
      insert into public.crm_jornada_eventos (deal_id, tipo, texto)
      values (new.id, 'erro', 'A jornada automática não rodou: ' || left(sqlerrm, 300));
    end;
  end if;
  return new;
end $$;

drop trigger if exists crm_deals_jornada on public.crm_deals;
create trigger crm_deals_jornada
  after insert or update of stage, produto_id, pipeline on public.crm_deals
  for each row execute function public.jornada__ao_ganhar();


-- ──────────── 5. GATILHOS: O QUE ACONTECE NO PORTAL MARCA O PASSO ────────────
-- Dois gatilhos: um para o cadastro da pessoa (mn_membros) e outro para as
-- tabelas que têm a coluna membro_id (encontros, tarefas, check-ins, aulas vistas).
-- Se der erro aqui, a ação da pessoa no portal NÃO é desfeita.
create or replace function public.jornada__ao_mexer_no_membro()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  begin
    if old.user_id is null and new.user_id is not null then
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      select d.id, new.id, 'acesso', 'Link de acesso ao portal gerado.'
        from public.crm_deals d where d.membro_id = new.id;
    end if;
    if old.primeiro_acesso_em is null and new.primeiro_acesso_em is not null then
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      select d.id, new.id, 'acesso', 'Entrou no portal pela primeira vez.'
        from public.crm_deals d where d.membro_id = new.id;
    end if;
    perform public.jornada__reavaliar(new.id);
  exception when others then
    raise warning 'jornada: %', sqlerrm;
  end;
  return new;
end $$;

create or replace function public.jornada__ao_mexer_no_portal()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  begin
    perform public.jornada__reavaliar(new.membro_id);
  exception when others then
    raise warning 'jornada: %', sqlerrm;
  end;
  return new;
end $$;

drop trigger if exists mn_membros_jornada on public.mn_membros;
create trigger mn_membros_jornada
  after update of user_id, primeiro_acesso_em on public.mn_membros
  for each row execute function public.jornada__ao_mexer_no_membro();

drop trigger if exists mn_encontros_jornada on public.mn_encontros;
create trigger mn_encontros_jornada
  after insert or update of status, data, numero, arquivado_em on public.mn_encontros
  for each row execute function public.jornada__ao_mexer_no_portal();

drop trigger if exists mn_tarefas_jornada on public.mn_tarefas;
create trigger mn_tarefas_jornada
  after insert or update of concluida_em on public.mn_tarefas
  for each row execute function public.jornada__ao_mexer_no_portal();

drop trigger if exists mn_checkins_jornada on public.mn_checkins;
create trigger mn_checkins_jornada
  after insert on public.mn_checkins
  for each row execute function public.jornada__ao_mexer_no_portal();

drop trigger if exists mn_aulas_vistas_jornada on public.mn_aulas_vistas;
create trigger mn_aulas_vistas_jornada
  after insert on public.mn_aulas_vistas
  for each row execute function public.jornada__ao_mexer_no_portal();


-- ──────────── 6. O PORTAL AVISA QUE A PESSOA ENTROU ────────────
-- Chamada pelo portal quando a pessoa abre uma página. Grava no máximo uma
-- vez por dia, e só no cadastro de quem está logada.
create or replace function public.mn_registrar_acesso()
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  update public.mn_membros
     set primeiro_acesso_em = coalesce(primeiro_acesso_em, now()),
         ultimo_acesso_em   = now()
   where user_id = auth.uid()
     and arquivado_em is null
     and (ultimo_acesso_em is null or (ultimo_acesso_em at time zone 'America/Sao_Paulo')::date < v_hoje);
end $$;

revoke all on function public.mn_registrar_acesso() from public, anon;
grant execute on function public.mn_registrar_acesso() to authenticated;


-- ──────────── 7. LINHA DO TEMPO: PASSO MARCADO OU REABERTO ────────────
-- Vale para o passo marcado por você (CRM) e para o marcado pelo sistema.
create or replace function public.jornada__ao_marcar_passo()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.feito_em is not distinct from old.feito_em then return new; end if;
  if new.feito_em is null then new.feito_auto := false; end if;
  -- Marcado à mão: o sistema só deixa feito_auto = true quando ele mesmo marca.
  if new.feito_em is not null and old.feito_em is null and new.feito_por is not null then new.feito_auto := false; end if;
  insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
  select new.deal_id, d.membro_id,
         case when new.feito_em is null then 'reaberto' else 'passo' end,
         case when new.feito_em is null then 'Passo reaberto: ' || new.titulo
              when new.feito_auto then 'Passo concluído sozinho: ' || new.titulo
              else 'Passo concluído: ' || new.titulo end
    from public.crm_deals d where d.id = new.deal_id;
  return new;
end $$;

drop trigger if exists crm_jornada_itens_evento on public.crm_jornada_itens;
create trigger crm_jornada_itens_evento
  before update of feito_em on public.crm_jornada_itens
  for each row execute function public.jornada__ao_marcar_passo();

revoke all on function public.jornada__ao_ganhar() from public, anon, authenticated;
revoke all on function public.jornada__ao_mexer_no_portal() from public, anon, authenticated;
revoke all on function public.jornada__ao_mexer_no_membro() from public, anon, authenticated;
revoke all on function public.jornada__ao_marcar_passo() from public, anon, authenticated;


-- ──────────── 8. VENDA DO CLUBE PELO ASAAS USA O MESMO CAMINHO ────────────
-- Igual à do sql/44, com uma diferença: em vez de copiar os passos aqui,
-- chama a jornada__iniciar. Assim a compradora também entra no portal
-- sozinha, com o acesso contado do dia de liberar (liberar_em do link).
create or replace function public.clube_venda_para_crm(p_venda_id uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v         public.clube_vendas%rowtype;
  v_prod    public.crm_produtos%rowtype;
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

  v_prefixo := case when v.teste then 'TESTE · ' else '' end;
  v_nota := 'Comprou o Clube Mãos na IA pelo Asaas em ' || to_char(v.pago_em, 'DD/MM/YYYY') || '.';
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
  insert into public.crm_deals (contact_id, title, value, stage, closed_at, notes, pipeline, produto_id)
  values (
    v_contato,
    v_prefixo || v_prod.nome || ' · ' || v.nome,
    v.valor, 'fechado', v.created_at,
    'Venda automática pelo Asaas (' ||
      case v.forma when 'pix' then 'Pix à vista'
                   when 'cartao' then 'cartão' || case when coalesce(v.parcelas, 1) > 1 then ' em ' || v.parcelas || 'x' else ' à vista' end
                   when 'boleto' then 'boleto' else 'outra forma' end || ').',
    'ia', v_prod.id
  )
  returning id into v_deal;
  perform set_config('jornada.pular', '0', true);

  -- 3) Portal e jornada. Os prazos contam do dia de liberar o acesso;
  --    se a compra for depois dele, contam do dia da compra.
  select greatest(coalesce(l.liberar_em, v.pago_em), v.pago_em) into v_base
    from (select 1) x left join public.clube_links_asaas l on l.link_id = v.link_id;
  v_base := coalesce(v_base, v.pago_em, (now() at time zone 'America/Sao_Paulo')::date);
  perform public.jornada__iniciar(v_deal, v_base, true);

  -- 4) Liga a tarefa, o aviso e a venda ao negócio
  update public.tasks     set deal_id = v_deal where id = v.task_id;
  update public.novidades set contact_id = v_contato, deal_id = v_deal where id = v.novidade_id;
  update public.clube_vendas
     set contact_id = v_contato, deal_id = v_deal, updated_at = now()
   where id = v.id;

  return v_deal;
end $$;

revoke all on function public.clube_venda_para_crm(uuid) from public, anon, authenticated;


-- ──────────── 9. PASSOS QUE JÁ EXISTEM GANHAM O "O QUE CONCLUI" ────────────
-- Só os dois que dá para ligar com segurança pelo título. O resto continua
-- manual até você escolher em Configurações > Jornada.
update public.crm_jornada_passos
   set conclui = 'acesso_gerado'
 where conclui = 'manual' and titulo = 'Liberar o portal e mandar o acesso';

update public.crm_jornada_passos
   set conclui = 'encontro_agendado', conclui_num = 1
 where conclui = 'manual' and titulo = 'Agendar o 1º encontro';

-- Quem já está na jornada recebe a mesma regra do passo de origem.
update public.crm_jornada_itens it
   set conclui = p.conclui, conclui_num = p.conclui_num
  from public.crm_jornada_passos p
 where p.id = it.passo_id and it.conclui = 'manual' and p.conclui <> 'manual';
